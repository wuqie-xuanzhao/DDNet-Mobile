[CmdletBinding()]
param(
	[ValidateSet('x86_64', 'armeabi-v7a', 'arm64-v8a', 'arm', 'all')]
	[string]$Abi = 'all',
	[ValidateSet('Debug', 'RelWithDebInfo', 'Release')]
	[string]$BuildType = 'RelWithDebInfo',
	[string]$CMakePath = '',
	[switch]$Release,
	[switch]$DebugRelease,
	[switch]$Lint,
	[switch]$DryRun
)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
Set-Location $root

$apkKind = if($Release) { 'release' } else { 'debug' }
$gradleTask = if($Release) { 'assembleRelease' } else { 'assembleDebug' }
$gradleTasks = @($gradleTask, 'testDebugUnitTest')
if($Lint -and -not $Release) {
	$gradleTasks += 'lintDebug'
}
$apkKey = if($Abi -eq 'all') { 'universal' } else { $Abi }
$apkSuffix = if($Abi -eq 'arm') { '' } else { "-$apkKey" }
$kindSuffix = if($Release) {
	if($DebugRelease) { '-debuggable' } else { '' }
} else {
	'-debug'
}
$final = "build-android/DDNet-mobile$apkSuffix$kindSuffix.apk"

if($DebugRelease -and -not $Release) {
	throw "-DebugRelease must be used with -Release."
}
if($Release -and $BuildType -eq 'Debug') {
	throw "-Release cannot be combined with -BuildType Debug."
}

if($Release) {
	$missingSigning = @()
	foreach($name in 'DDNET_KEYSTORE', 'DDNET_KEYSTORE_PASSWORD', 'DDNET_KEY_ALIAS') {
		if([string]::IsNullOrWhiteSpace([Environment]::GetEnvironmentVariable($name))) {
			$missingSigning += $name
		}
	}
	if($missingSigning.Count -gt 0) {
		throw "Release signing requires environment variables: $($missingSigning -join ', '). Refusing to fall back to debug signing."
	}
	$keystorePath = [Environment]::GetEnvironmentVariable('DDNET_KEYSTORE')
	if(-not (Test-Path -LiteralPath $keystorePath -PathType Leaf)) {
		throw "DDNET_KEYSTORE does not point to an existing file: $keystorePath"
	}
	$env:DDNET_KEYSTORE = (Resolve-Path -LiteralPath $keystorePath).Path
}

[int]$versionCode = 0
if([Environment]::GetEnvironmentVariable('DDNET_VERSION_CODE')) {
	$versionCodeText = [Environment]::GetEnvironmentVariable('DDNET_VERSION_CODE')
	if(-not [int]::TryParse($versionCodeText, [ref]$versionCode) -or $versionCode -le 0) {
		throw "DDNET_VERSION_CODE must be a positive integer, got '$versionCodeText'."
	}
} else {
	# Date * 10 + sequence keeps release versionCode monotonic across same-day releases.
	$versionCode = [int](Get-Date -Format 'yyyyMMdd') * 10 + 1
}

$versionName = '0.4.1'
$versionNameOverride = [Environment]::GetEnvironmentVariable('DDNET_VERSION_NAME')
if(-not [string]::IsNullOrWhiteSpace($versionNameOverride)) {
	$versionName = $versionNameOverride.Trim()
} elseif($Release) {
	$versionName = '0.4.1'
}

if($DryRun) {
	Write-Host 'Dry run: no build or signing will be performed.'
	Write-Host "ABI: $Abi"
	Write-Host "Gradle tasks: $($gradleTasks -join ', ')"
	Write-Host "Version name: $versionName"
	Write-Host "Version code: $versionCode"
	Write-Host "Output: $final"
	if($Release) {
		Write-Host 'Signing: release keystore provided via DDNET_KEYSTORE'
		if($DebugRelease) {
			Write-Host 'Debug mode: enabled (local debuggable release build; never use in CI)'
		}
	} else {
		Write-Host 'Signing: debug keystore'
	}
	exit 0
}

$cmakeExe = $CMakePath
if(-not $cmakeExe) {
	$portableCMake = Join-Path $root 'build-android/tools/cmake-py/cmake/data/bin/cmake.exe'
	$cmakeExe = if(Test-Path $portableCMake) { $portableCMake } else { 'cmake' }
} elseif(Test-Path $cmakeExe) {
	$cmakeExe = (Resolve-Path $cmakeExe).Path
}

function Invoke-Checked([string]$Exe, [string[]]$Arguments) {
	& $Exe @Arguments
	if($LASTEXITCODE -ne 0) {
		throw "$Exe failed with exit code $LASTEXITCODE"
	}
}

$androidHome = if($env:ANDROID_HOME) { $env:ANDROID_HOME } else { 'C:/Android/Sdk' }
$ndkRoot = Join-Path $androidHome 'ndk'
if(-not (Test-Path $ndkRoot)) {
	throw "Android NDK not found under $ndkRoot"
}
$ndk = Get-ChildItem $ndkRoot -Directory | Sort-Object Name | Select-Object -Last 1
if($null -eq $ndk) {
	throw "No NDK version installed under $ndkRoot"
}

$javaHome = $env:JAVA_HOME
if(-not $javaHome -or -not (Test-Path (Join-Path $javaHome 'bin/java.exe'))) {
	$javaCandidates = Get-ChildItem 'C:/Android/Java' -Directory -Filter 'jdk-*' -ErrorAction SilentlyContinue | Sort-Object Name
	if($javaCandidates) {
		$javaHome = ($javaCandidates | Select-Object -Last 1).FullName
	}
}
if(-not $javaHome -or -not (Test-Path (Join-Path $javaHome 'bin/java.exe'))) {
	throw "JDK 21 not found. Set JAVA_HOME or install a JDK under C:/Android/Java."
}

if(-not (Test-Path 'ddnet-libs/curl/android')) {
	throw "ddnet-libs is missing. Fetch the submodule at commit 1a649aa6 or run the Android library setup first."
}

$env:ANDROID_HOME = $androidHome
$env:ANDROID_SDK_ROOT = $androidHome
$env:ANDROID_NDK_HOME = $ndk.FullName
$env:JAVA_HOME = $javaHome
$env:PATH = "$($javaHome)\bin;$($ndk.FullName)\toolchains\llvm\prebuilt\windows-x86_64\bin;$($env:USERPROFILE)\.cargo\bin;$env:PATH"
$gradleVersion = '9.3.1'
$gradleDistribution = "gradle-$gradleVersion-bin.zip"
$gradleHome = if($env:GRADLE_HOME) { $env:GRADLE_HOME } else { Join-Path $root "build-android/tools/gradle-$gradleVersion" }
$gradleBat = Join-Path $gradleHome 'bin/gradle.bat'
if(-not (Test-Path $gradleBat)) {
	$toolsDir = Join-Path $root 'build-android/tools'
	$gradleZip = Join-Path $toolsDir $gradleDistribution
	New-Item -ItemType Directory -Force -Path $toolsDir | Out-Null
	if(-not (Test-Path $gradleZip)) {
		$aria2 = Get-Command aria2c -ErrorAction SilentlyContinue
		$proxyArgs = @()
		if($env:HTTPS_PROXY) {
			$proxyArgs = @("--all-proxy=$($env:HTTPS_PROXY)")
		}
		if($aria2) {
			Invoke-Checked 'aria2c' (@('-x', '16', '-s', '16', '-k', '1M') + $proxyArgs + @('-d', $toolsDir, '-o', $gradleDistribution, "https://services.gradle.org/distributions/$gradleDistribution"))
		} else {
			Invoke-Checked 'curl.exe' @('-L', '--retry', '3', '-o', $gradleZip, "https://services.gradle.org/distributions/$gradleDistribution")
		}
	}
	New-Item -ItemType Directory -Force -Path $gradleHome | Out-Null
	Invoke-Checked 'tar.exe' @('-xf', $gradleZip, '-C', $gradleHome, '--strip-components=1')
}

$targets = @{
	'x86_64' = @{
		BuildDir = 'build-android/x86_64'
		Abi = 'x86_64'
		Cargo = 'x86_64-linux-android'
		Neon = $false
	}
	'armeabi-v7a' = @{
		BuildDir = 'build-android/armv7'
		Abi = 'armeabi-v7a'
		Cargo = 'armv7-linux-androideabi'
		Neon = $false
	}
	'arm64-v8a' = @{
		BuildDir = 'build-android/arm64'
		Abi = 'arm64-v8a'
		Cargo = 'aarch64-linux-android'
		Neon = $true
	}
}

$selected = @(switch($Abi) {
	'all' { @('x86_64', 'armeabi-v7a', 'arm64-v8a') }
	'arm' { @('armeabi-v7a', 'arm64-v8a') }
	default { @($Abi) }
})
$abiFilters = (($selected | ForEach-Object { $targets[$_].Abi }) -join ',')

foreach($name in $selected) {
	$target = $targets[$name]
	$buildDir = $target.BuildDir
	New-Item -ItemType Directory -Force -Path $buildDir | Out-Null
		$arguments = @(
			'-S', '.',
			'-B', $buildDir,
			'-G', 'Ninja',
			"-DCMAKE_BUILD_TYPE=$BuildType",
			'-DANDROID_PLATFORM=android-24',
			"-DCMAKE_TOOLCHAIN_FILE=$($ndk.FullName)/build/cmake/android.toolchain.cmake",
			"-DANDROID_NDK=$($ndk.FullName)",
			"-DANDROID_ABI=$($target.Abi)",
			'-DANDROID_SUPPORT_FLEXIBLE_PAGE_SIZES=ON',
			"-DCMAKE_ANDROID_NDK=$($ndk.FullName)",
			'-DCMAKE_SYSTEM_NAME=Android',
			'-DCMAKE_SYSTEM_VERSION=24',
			"-DCMAKE_ANDROID_ARCH_ABI=$($target.Abi)",
			"-DCARGO_NDK_TARGET=$($target.Cargo)",
			'-DCARGO_NDK_API=24',
			'-DANDROID_PACKAGE_NAME=org.ddnet.mobile',
			'-DANDROID_PACKAGE_NAME_JNI=org_ddnet_client',
			'-DIPO=OFF',
			'-DPREFER_BUNDLED_LIBS=ON',
			'-DSERVER=OFF',
			'-DTOOLS=OFF',
			'-DVULKAN=ON',
			'-DVIDEORECORDER=OFF'
		)
		if($target.Neon) {
			$arguments += '-DANDROID_ARM_NEON=ON'
		}
		if(Get-Command sccache -ErrorAction SilentlyContinue) {
			$arguments += '-DCMAKE_C_COMPILER_LAUNCHER=sccache'
			$arguments += '-DCMAKE_CXX_COMPILER_LAUNCHER=sccache'
		}
		Invoke-Checked $cmakeExe $arguments
	Invoke-Checked $cmakeExe @('--build', $buildDir, '--target', 'game-client', '-j', "$([Environment]::ProcessorCount)")
}

$apkDir = "build-android/project-$apkKey"
$clientJavaDir = Join-Path $apkDir 'src/main/java/org/ddnet/client'
if([IO.Directory]::Exists($clientJavaDir)) {
	[IO.Directory]::Delete($clientJavaDir, $true)
}
$clientTestDir = Join-Path $apkDir 'src/test'
if([IO.Directory]::Exists($clientTestDir)) {
	[IO.Directory]::Delete($clientTestDir, $true)
}
foreach($name in $selected) {
	$serverSo = Join-Path $apkDir "lib/$name/libDDNet-Server.so"
	if(Test-Path $serverSo) {
		Remove-Item -LiteralPath $serverSo -Force
	}
}
foreach($resDir in 'layout', 'drawable', 'color') {
	$resPath = Join-Path $apkDir "src/main/res/$resDir"
	if([IO.Directory]::Exists($resPath)) {
		[IO.Directory]::Delete($resPath, $true)
	}
}
$directories = @(
	"$apkDir/src/main/java",
	"$apkDir/src/main/res",
	"$apkDir/src/main/assets/asset_integrity_files",
	"$apkDir/gradle/wrapper"
)
foreach($name in $selected) {
	$directories += "$apkDir/lib/$name"
}
foreach($directory in $directories) {
	New-Item -ItemType Directory -Force -Path $directory | Out-Null
}
New-Item -ItemType Directory -Force -Path "$apkDir/src/main/res/mipmap" | Out-Null
if(Test-Path 'mobile/android/test') {
	Copy-Item 'mobile/android/test' $clientTestDir -Recurse -Force
}

Copy-Item 'mobile/android/build.gradle', 'mobile/android/build.sh', 'mobile/android/gradle.properties', 'mobile/android/gradlew', 'mobile/android/gradlew.bat', 'mobile/android/proguard-rules.pro', 'mobile/android/settings.gradle' $apkDir -Force
Copy-Item 'mobile/android/lint.xml' $apkDir -Force
Copy-Item 'mobile/android/gradle/wrapper/*' "$apkDir/gradle/wrapper" -Force
Copy-Item 'mobile/android/AndroidManifest.xml' "$apkDir/src/main/AndroidManifest.xml" -Force
Copy-Item 'mobile/android/java/org' "$apkDir/src/main/java" -Recurse -Force
$sdlBuildDir = $targets[$selected[0]].BuildDir
$sdlJava = Get-Content -Raw (Join-Path $sdlBuildDir 'sdl3-android-java.txt')
$sdlJavaTarget = Join-Path $apkDir 'src/main/java/org/libsdl'
if([IO.Directory]::Exists($sdlJavaTarget)) {
	$validatedTarget = (Resolve-Path -LiteralPath $sdlJavaTarget).Path
	$projectRoot = (Resolve-Path -LiteralPath $apkDir).Path + [IO.Path]::DirectorySeparatorChar
	if(-not $validatedTarget.StartsWith($projectRoot, [StringComparison]::OrdinalIgnoreCase)) {
		throw "Refusing to replace SDL Java sources outside $projectRoot"
	}
	Remove-Item -LiteralPath $validatedTarget -Recurse -Force
}
Copy-Item (Join-Path $sdlJava 'libsdl') $sdlJavaTarget -Recurse
Copy-Item 'mobile/android/res/*' "$apkDir/src/main/res" -Recurse -Force
Copy-Item 'other/icons/DDNet_256x256x32.png' "$apkDir/src/main/res/mipmap/ic_launcher.png" -Force
Copy-Item 'other/icons/DDNet_256x256x32.png' "$apkDir/src/main/res/mipmap/ic_launcher_round.png" -Force

$buildGradle = Get-Content -Raw "$apkDir/build.gradle"
$buildGradle = $buildGradle.Replace('TW_VERSION_CODE', "$versionCode")
$escapedVersionName = $versionName.Replace('\', '\\').Replace('"', '\"').Replace('$', '\$')
$buildGradle = $buildGradle.Replace('"TW_VERSION_NAME"', '"' + $escapedVersionName + '"')
[IO.File]::WriteAllText("$apkDir/build.gradle", $buildGradle)

$sdlActivity = "$apkDir/src/main/java/org/libsdl/app/SDLActivity.java"
$sdlText = Get-Content -Raw $sdlActivity
$sdlText = $sdlText.Replace('mHIDDeviceManager = HIDDeviceManager.acquire(this);', 'mHIDDeviceManager=null;')
[IO.File]::WriteAllText($sdlActivity, $sdlText)

$dataSource = Join-Path $targets[$selected[0]].BuildDir 'data'
$dataTarget = "$apkDir/assets/asset_integrity_files/data"
New-Item -ItemType Directory -Force -Path $dataTarget | Out-Null
Copy-Item (Join-Path $dataSource '*') $dataTarget -Recurse -Force
Copy-Item 'mobile/android/map-difficulty.json' (Join-Path $dataTarget 'ddnet-map-difficulty.json') -Force
$legacyTouchLayout = Join-Path $dataTarget 'touch_controls_spectator.json'
if(Test-Path -LiteralPath $legacyTouchLayout) {
	Remove-Item -LiteralPath $legacyTouchLayout -Force
}
$mapResources = Join-Path $dataTarget 'mapres'
Copy-Item (Join-Path $dataSource 'editor/entities_clear') $mapResources -Recurse -Force
Copy-Item (Join-Path $dataSource 'editor/speed_arrow_array.png') $mapResources -Force
$dataRoot = (Resolve-Path $dataTarget).Path
$workspaceRoot = (Resolve-Path $root).Path
if(-not $dataRoot.StartsWith($workspaceRoot, [StringComparison]::OrdinalIgnoreCase)) {
	throw "Refusing to trim data outside workspace: $dataRoot"
}
foreach($name in 'maps', 'maps7', 'editor') {
	$path = Join-Path $dataRoot $name
	if(Test-Path $path) {
		Remove-Item -LiteralPath $path -Recurse -Force
	}
}
$autoexecServer = Join-Path $dataRoot 'autoexec_server.cfg'
if(Test-Path $autoexecServer) {
	Remove-Item -LiteralPath $autoexecServer -Force
}
foreach($name in $selected) {
	$target = $targets[$name]
	$apkSo = "$apkDir/lib/$name/libDDNet.so"
	Copy-Item (Join-Path $target.BuildDir 'libDDNet.so') $apkSo -Force
	if($BuildType -ne 'Debug') {
		$strip = Join-Path $ndk.FullName 'toolchains/llvm/prebuilt/windows-x86_64/bin/llvm-strip.exe'
		if(Test-Path $strip) {
			Invoke-Checked $strip @('--strip-unneeded', $apkSo)
		}
	}
}

Push-Location $apkDir
try {
	$env:DDNET_ABI_FILTERS = $abiFilters
	$env:DDNET_DEBUGGABLE_RELEASE = if($DebugRelease) { 'true' } else { 'false' }
	if($Lint -and -not $Release) {
		$env:DDNET_LINT_STRICT = 'true'
	}
	Invoke-Checked 'python' @('../../scripts/android/generate_asset_integrity_index.py')
	Invoke-Checked $gradleBat (@('--no-daemon') + $gradleTasks)
} finally {
	Pop-Location
}

$output = Join-Path $apkDir "build/outputs/apk/$apkKind/DDNet-$apkKind.apk"
Copy-Item $output $final -Force
$size = [math]::Round((Get-Item $final).Length / 1MB, 1)
Write-Host "APK: $final ($size MB)"
