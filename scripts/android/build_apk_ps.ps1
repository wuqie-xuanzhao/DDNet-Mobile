[CmdletBinding()]
param(
	[ValidateSet('x86_64', 'arm64-v8a', 'all')]
	[string]$Abi = 'all',
	[ValidateSet('Debug')]
	[string]$BuildType = 'Debug'
)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
Set-Location $root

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

if(-not (Test-Path 'ddnet-libs/sdl/android') -or -not (Test-Path 'ddnet-libs/sdl/java')) {
	throw "ddnet-libs is missing. Fetch the submodule at commit 1a649aa6 or run the Android library setup first."
}

$env:ANDROID_HOME = $androidHome
$env:ANDROID_SDK_ROOT = $androidHome
$env:ANDROID_NDK_HOME = $ndk.FullName
$env:JAVA_HOME = $javaHome
$env:PATH = "$($javaHome)\bin;$($ndk.FullName)\toolchains\llvm\prebuilt\windows-x86_64\bin;$($env:USERPROFILE)\.cargo\bin;$env:PATH"
$gradleHome = if($env:GRADLE_HOME) { $env:GRADLE_HOME } else { Join-Path $root 'build-android/tools/gradle-8.14.3' }
$gradleBat = Join-Path $gradleHome 'bin/gradle.bat'
if(-not (Test-Path $gradleBat)) {
	$toolsDir = Join-Path $root 'build-android/tools'
	$gradleZip = Join-Path $toolsDir 'gradle-8.14.3-bin.zip'
	New-Item -ItemType Directory -Force -Path $toolsDir | Out-Null
	if(-not (Test-Path $gradleZip)) {
		$aria2 = Get-Command aria2c -ErrorAction SilentlyContinue
		$proxyArgs = @()
		if($env:HTTPS_PROXY) {
			$proxyArgs = @("--all-proxy=$($env:HTTPS_PROXY)")
		}
		if($aria2) {
			Invoke-Checked 'aria2c' (@('-x', '16', '-s', '16', '-k', '1M') + $proxyArgs + @('-d', $toolsDir, '-o', 'gradle-8.14.3-bin.zip', 'https://services.gradle.org/distributions/gradle-8.14.3-bin.zip'))
		} else {
			Invoke-Checked 'curl.exe' @('-L', '--retry', '3', '-o', $gradleZip, 'https://services.gradle.org/distributions/gradle-8.14.3-bin.zip')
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
	'arm64-v8a' = @{
		BuildDir = 'build-android/arm64'
		Abi = 'arm64-v8a'
		Cargo = 'aarch64-linux-android'
		Neon = $true
	}
}

$selected = @(if($Abi -eq 'all') { @('x86_64', 'arm64-v8a') } else { @($Abi) })

foreach($name in $selected) {
	$target = $targets[$name]
	$buildDir = $target.BuildDir
	New-Item -ItemType Directory -Force -Path $buildDir | Out-Null
	if(-not (Test-Path (Join-Path $buildDir 'CMakeCache.txt'))) {
		$arguments = @(
			'-S', '.',
			'-B', $buildDir,
			'-G', 'Ninja',
			'-DCMAKE_BUILD_TYPE=Debug',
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
			'-DANDROID_PACKAGE_NAME=org.ddnet.client',
			'-DANDROID_PACKAGE_NAME_JNI=org_ddnet_client',
			'-DIPO=OFF',
			'-DPREFER_BUNDLED_LIBS=ON',
			'-DSERVER=ON',
			'-DTOOLS=OFF',
			'-DVULKAN=ON',
			'-DVIDEORECORDER=OFF'
		)
		if($target.Neon) {
			$arguments += '-DANDROID_ARM_NEON=ON'
		}
		Invoke-Checked 'cmake' $arguments
	}
	Invoke-Checked 'cmake' @('--build', $buildDir, '--target', 'game-client', 'game-server', '-j', "$([Environment]::ProcessorCount)")
}

$apkKey = if($Abi -eq 'all') { 'universal' } else { $Abi }
$apkDir = "build-android/project-$apkKey"
$clientJavaDir = Join-Path $apkDir 'src/main/java/org/ddnet/client'
if([IO.Directory]::Exists($clientJavaDir)) {
	[IO.Directory]::Delete($clientJavaDir, $true)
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

Copy-Item 'scripts/android/files/build.gradle', 'scripts/android/files/build.sh', 'scripts/android/files/gradle.properties', 'scripts/android/files/gradlew', 'scripts/android/files/gradlew.bat', 'scripts/android/files/proguard-rules.pro', 'scripts/android/files/settings.gradle' $apkDir -Force
Copy-Item 'scripts/android/files/gradle/wrapper/*' "$apkDir/gradle/wrapper" -Force
Copy-Item 'scripts/android/files/AndroidManifest.xml' "$apkDir/src/main/AndroidManifest.xml" -Force
Copy-Item 'scripts/android/files/java/org' "$apkDir/src/main/java" -Recurse -Force
Copy-Item 'ddnet-libs/sdl/java/org/*' "$apkDir/src/main/java/org" -Recurse -Force
Copy-Item 'scripts/android/files/res/*' "$apkDir/src/main/res" -Recurse -Force
Copy-Item 'other/icons/DDNet_256x256x32.png' "$apkDir/src/main/res/mipmap/ic_launcher.png" -Force
Copy-Item 'other/icons/DDNet_256x256x32.png' "$apkDir/src/main/res/mipmap/ic_launcher_round.png" -Force

$versionCode = Get-Date -Format 'yyyyMMdd'
$buildGradle = Get-Content -Raw "$apkDir/build.gradle"
$buildGradle = $buildGradle.Replace('TW_VERSION_CODE', $versionCode)
$buildGradle = $buildGradle.Replace('"TW_VERSION_NAME"', '"0.2.0-mvp"')
$buildGradle = $buildGradle.Replace('TW_KEY_NAME', 'debug.keystore')
$buildGradle = $buildGradle.Replace('TW_KEY_PW', 'android')
$buildGradle = $buildGradle.Replace('TW_KEY_ALIAS', 'androiddebugkey')
Set-Content -Path "$apkDir/build.gradle" -Value $buildGradle -NoNewline -Encoding utf8

$sdlActivity = "$apkDir/src/main/java/org/libsdl/app/SDLActivity.java"
$sdlText = Get-Content -Raw $sdlActivity
$sdlText = $sdlText.Replace('mHIDDeviceManager = HIDDeviceManager.acquire(this);', 'mHIDDeviceManager=null;')
Set-Content -Path $sdlActivity -Value $sdlText -NoNewline -Encoding utf8

$dataSource = Join-Path $targets[$selected[0]].BuildDir 'data'
$dataTarget = "$apkDir/assets/asset_integrity_files/data"
New-Item -ItemType Directory -Force -Path $dataTarget | Out-Null
Copy-Item (Join-Path $dataSource '*') $dataTarget -Recurse -Force
foreach($name in $selected) {
	$target = $targets[$name]
	Copy-Item (Join-Path $target.BuildDir 'libDDNet.so') "$apkDir/lib/$name/libDDNet.so" -Force
	Copy-Item (Join-Path $target.BuildDir 'libDDNet-Server.so') "$apkDir/lib/$name/libDDNet-Server.so" -Force
}

Push-Location $apkDir
try {
	Invoke-Checked 'python' @('../../scripts/android/generate_asset_integrity_index.py')
	Invoke-Checked $gradleBat @('--no-daemon', 'assembleDebug')
} finally {
	Pop-Location
}

$output = Join-Path $apkDir 'build/outputs/apk/debug/DDNet-debug.apk'
$final = "build-android/DDNet-mobile-$apkKey-debug.apk"
Copy-Item $output $final -Force
$size = [math]::Round((Get-Item $final).Length / 1MB, 1)
Write-Host "APK: $final ($size MB)"
