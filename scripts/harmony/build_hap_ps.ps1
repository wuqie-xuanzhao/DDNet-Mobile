[CmdletBinding()]
param(
	[ValidateSet('debug', 'release')]
	[string]$BuildMode = 'release',
	[string]$CMakePath = '',
	[switch]$SkipEngine,
	[switch]$SkipSigning,
	[switch]$DryRun
)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
Set-Location $root
. (Join-Path $root 'scripts/mobile-version.ps1')
. (Join-Path $PSScriptRoot 'HarmonySigning.ps1')

$devecoHome = $env:DEVECO_SDK_HOME
if([string]::IsNullOrWhiteSpace($devecoHome)) {
	throw 'DEVECO_SDK_HOME is not set. Point it to <DevEco Studio>/sdk.'
}
$devecoRoot = Split-Path -Parent ($devecoHome.TrimEnd('\', '/'))
$javaHome = $env:JAVA_HOME
if([string]::IsNullOrWhiteSpace($javaHome)) {
	$bundledJbr = Join-Path $devecoRoot 'jbr'
	if(Test-Path -LiteralPath (Join-Path $bundledJbr 'bin/java.exe')) {
		$javaHome = $bundledJbr
	} else {
		throw "JAVA_HOME is not set and bundled JBR not found at $bundledJbr. Set JAVA_HOME to JDK 21."
	}
}
$hvigor = $env:HVIGORW
if([string]::IsNullOrWhiteSpace($hvigor)) {
	$hvigor = Join-Path $devecoRoot 'tools/hvigor/bin/hvigorw.bat'
}
$toolchain = Join-Path $devecoHome 'default/openharmony/native/build/cmake/ohos.toolchain.cmake'
$lobby = Join-Path $root 'mobile/harmonyos/lobby'
$profilePath = Join-Path $lobby 'build-profile.json5'
$appJsonPath = Join-Path $lobby 'AppScope/app.json5'
$engineDir = Join-Path $root 'build-harmony/arm64'
$stageDir = Join-Path $lobby 'entry/libs/arm64-v8a'

if(-not (Test-Path -LiteralPath $toolchain)) {
	throw "OpenHarmony CMake toolchain not found: $toolchain. Set DEVECO_SDK_HOME."
}
if(-not (Test-Path -LiteralPath $hvigor)) {
	throw "hvigorw not found: $hvigor. Install DevEco Studio in the standard layout (sdk beside tools), or set HVIGORW to the hvigorw.bat path."
}

$harmonyPrebuilt = Join-Path $root 'mobile/harmonyos/prebuilt/arm64-v8a.tar.gz'
$harmonyLibDir = Join-Path $root 'ddnet-libs/harmonyos/arm64-v8a'
if(-not $SkipEngine -and (-not (Test-Path (Join-Path $harmonyLibDir 'lib/libcurl.a')) -or -not (Test-Path (Join-Path $harmonyLibDir 'debug/lib/libeverest.a')))) {
	if(-not (Test-Path -LiteralPath $harmonyPrebuilt)) {
		throw "HarmonyOS prebuilt libraries missing: $harmonyPrebuilt"
	}
	New-Item -ItemType Directory -Force -Path $harmonyLibDir | Out-Null
	& tar.exe -xzf $harmonyPrebuilt -C $harmonyLibDir
	if($LASTEXITCODE -ne 0) {
		throw "Failed to extract HarmonyOS prebuilt libraries: $harmonyPrebuilt"
	}
}

$versionName = '0.4.2'
if(-not [string]::IsNullOrWhiteSpace($env:DDNET_VERSION_NAME)) {
	$versionName = Resolve-MobileVersionName $env:DDNET_VERSION_NAME
}
# Version code follows the semantic version, not the build date.
[long]$versionCode = Resolve-MobileVersionCode $versionName

$signingValues = @{}
foreach($name in 'HARMONY_STORE_FILE', 'HARMONY_STORE_PASSWORD', 'HARMONY_KEY_ALIAS', 'HARMONY_CERT_FILE', 'HARMONY_PROFILE_FILE', 'HARMONY_KEY_PASSWORD') {
	$signingValues[$name] = [Environment]::GetEnvironmentVariable($name)
}
$signingState = Resolve-HarmonySigning -Values $signingValues -SkipSigning:$SkipSigning
$signing = $signingState.Signing
$signRequested = $signingState.SignRequested
foreach($name in $signingState.Signing.Keys) {
	if($signRequested -and $name -like '*_FILE' -and -not (Test-Path -LiteralPath $signing[$name])) {
		throw "$name does not point to an existing file: $($signing[$name])"
	}
}

if($DryRun) {
	Write-Host "Build mode: $BuildMode"
	Write-Host "Version: $versionName ($versionCode)"
	Write-Host "Engine build: $(-not $SkipEngine)"
	$passwordMode = if($signingState.IndependentKeyPassword) { 'independent key password' } else { 'store password as key password' }
	Write-Host "Signing: $(if($signRequested) { "local signing config injected from HARMONY_* variables ($passwordMode)" } else { 'unsigned HAP' })"
	Write-Host "HAP output: $(Get-HarmonyHapFileName -Signed $signRequested)"
	if($signingState.MissingVars.Count -gt 0) {
		Write-Host "Missing signing variables: $($signingState.MissingVars -join ', ')"
	}
	exit 0
}

$cmakeExe = $CMakePath
if(-not $cmakeExe) {
	$portableCMake = Join-Path $root 'build-android/tools/cmake-py/cmake/data/bin/cmake.exe'
	$cmakeExe = if(Test-Path $portableCMake) { $portableCMake } else { 'cmake' }
}

function Invoke-Checked([string]$Exe, [string[]]$Arguments) {
	& $Exe @Arguments
	if($LASTEXITCODE -ne 0) {
		throw "$Exe failed with exit code $LASTEXITCODE"
	}
}

$env:DEVECO_SDK_HOME = $devecoHome
$env:JAVA_HOME = $javaHome
$env:Path = "$($javaHome)\bin;$($devecoHome)\default\openharmony\native\llvm\bin;$env:Path"

if(-not $SkipEngine) {
	$libPrefix = (Resolve-Path 'ddnet-libs/harmonyos/arm64-v8a').Path.Replace('\', '/')
	New-Item -ItemType Directory -Force -Path $engineDir | Out-Null
	Invoke-Checked $cmakeExe @(
		'-S', '.',
		'-B', $engineDir,
		'-G', 'Ninja',
		"-DCMAKE_TOOLCHAIN_FILE=$toolchain",
		'-DOHOS_ARCH=arm64-v8a',
		'-DOHOS_STL=c++_shared',
		"-DCMAKE_BUILD_TYPE=$(if($BuildMode -eq 'release') { 'Release' } else { 'Debug' })",
		"-DCMAKE_PREFIX_PATH=$libPrefix",
		'-DCMAKE_FIND_ROOT_PATH_MODE_LIBRARY=BOTH',
		'-DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=BOTH',
		'-DPREFER_BUNDLED_LIBS=OFF',
		'-DSERVER=OFF',
		'-DTOOLS=OFF',
		'-DVULKAN=ON',
		'-DVIDEORECORDER=OFF',
		'-DIPO=OFF'
	)
	Invoke-Checked $cmakeExe @('--build', $engineDir, '--target', 'harmony-stage-client', '-j', "$([Environment]::ProcessorCount)")
} elseif(-not (Test-Path (Join-Path $stageDir 'libmain.so'))) {
	throw "entry/libs/arm64-v8a/libmain.so is missing. Run without -SkipEngine first."
}

$profileBackup = [IO.File]::ReadAllText($profilePath)
$appBackup = [IO.File]::ReadAllText($appJsonPath)
try {
	if($signRequested) {
		$storeFile = $signing['HARMONY_STORE_FILE'].Replace('\', '/')
		$certFile = $signing['HARMONY_CERT_FILE'].Replace('\', '/')
		$profileFile = $signing['HARMONY_PROFILE_FILE'].Replace('\', '/')
		$profile = @"
{
  app: {
    products: [
      {
        name: 'default',
        signingConfig: 'ddnet',
        compatibleSdkVersion: '5.0.4(16)',
        targetSdkVersion: '5.0.4(16)',
        runtimeOS: 'HarmonyOS',
      },
    ],
    buildModeSet: [
      {
        name: 'debug',
      },
      {
        name: 'release',
      },
    ],
    signingConfigs: [
      {
        name: 'ddnet',
        type: 'HarmonyOS',
        material: {
          certpath: '$certFile',
          keyAlias: '$($signing['HARMONY_KEY_ALIAS'])',
          keyPassword: '$($signing['HARMONY_KEY_PASSWORD'])',
          profile: '$profileFile',
          signAlg: 'SHA256withECDSA',
          storeFile: '$storeFile',
          storePassword: '$($signing['HARMONY_STORE_PASSWORD'])',
        },
      },
    ],
  },
  modules: [
    {
      name: 'entry',
      srcPath: './entry',
      targets: [
        {
          name: 'default',
          applyToProducts: [
            'default',
          ],
        },
      ],
    },
  ],
}
"@
		[IO.File]::WriteAllText($profilePath, $profile)
	}

	$appJson = [IO.File]::ReadAllText($appJsonPath)
	$appJson = [regex]::Replace($appJson, '"versionCode":\s*\d+', "`"versionCode`": $versionCode")
	$appJson = [regex]::Replace($appJson, '"versionName":\s*"[^"]*"', "`"versionName`": `"$versionName`"")
	[IO.File]::WriteAllText($appJsonPath, $appJson)

	# 清掉上一次构建残留的 HAP，避免按文件名误判本次是否签名。
	$outputDir = Join-Path $lobby 'entry/build/default/outputs/default'
	Remove-Item -LiteralPath (Join-Path $outputDir 'entry-default-signed.hap'), (Join-Path $outputDir 'entry-default-unsigned.hap') -Force -ErrorAction SilentlyContinue
	Push-Location $lobby
	try {
		Invoke-Checked $hvigor @('--mode', 'module', '-p', 'product=default', '-p', 'module=entry@default', '-p', "buildMode=$BuildMode", 'assembleHap')
	} finally {
		Pop-Location
	}
} finally {
	[IO.File]::WriteAllText($profilePath, $profileBackup)
	[IO.File]::WriteAllText($appJsonPath, $appBackup)
}

$expectedHap = if($signRequested) { 'entry-default-signed.hap' } else { 'entry-default-unsigned.hap' }
$hap = Join-Path $outputDir $expectedHap
if(-not (Test-Path -LiteralPath $hap)) {
	throw "Expected $expectedHap under $outputDir (signing requested: $signRequested)"
}

$outDir = Join-Path $root 'build-harmony'
New-Item -ItemType Directory -Force -Path $outDir | Out-Null
$final = Join-Path $outDir (Get-HarmonyHapFileName -Signed $signRequested)
# 删除相反签名状态的旧产物，保证 build-harmony 里只有本次构建结果。
Remove-Item -LiteralPath (Join-Path $outDir (Get-HarmonyHapFileName -Signed (-not $signRequested))) -Force -ErrorAction SilentlyContinue
Copy-Item -LiteralPath $hap -Destination $final -Force
$size = [math]::Round((Get-Item $final).Length / 1MB, 1)
Write-Host "HAP: $final ($size MB, $(if($signRequested) { 'signed' } else { 'unsigned' }))"
