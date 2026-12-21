[CmdletBinding()]
param(
	[Parameter(Mandatory = $true)]
	[string]$Apk,
	[Parameter(Mandatory = $true)]
	[ValidateSet('x86_64', 'armeabi-v7a', 'arm64-v8a', 'arm')]
	[string]$Abi,
	[string]$VersionName = ''
)

$ErrorActionPreference = 'Stop'

if(-not (Test-Path -LiteralPath $Apk -PathType Leaf)) {
	throw "APK not found: $Apk"
}

$androidHome = if($env:ANDROID_HOME) { $env:ANDROID_HOME } else { 'C:/Android/Sdk' }
$buildTools = Get-ChildItem (Join-Path $androidHome 'build-tools') -Directory -ErrorAction SilentlyContinue |
	Sort-Object { try { [version]$_.Name } catch { [version]'0.0.0' } } |
	Select-Object -Last 1
if($null -eq $buildTools) {
	throw "No build-tools found under $androidHome/build-tools"
}
$aapt2 = Join-Path $buildTools.FullName 'aapt2.exe'
$apksigner = Join-Path $buildTools.FullName 'apksigner.bat'

$badging = & $aapt2 dump badging $Apk 2>&1
if($LASTEXITCODE -ne 0) {
	throw "aapt2 dump badging failed for $Apk"
}

$expectedPackage = 'org.ddnet.mobile'
$packageLine = ($badging | Select-String -Pattern "^package: " | Select-Object -First 1).Line
if(-not $packageLine) {
	throw "Could not read package metadata from $Apk"
}
$actualPackage = if($packageLine -match "^package: name='([^']*)'") { $Matches[1] } else { '' }
$actualVersion = if($packageLine -match "versionName='([^']*)'") { $Matches[1] } else { '' }
$actualCode = if($packageLine -match "versionCode='([^']*)'") { $Matches[1] } else { '' }

if($actualPackage -ne $expectedPackage) {
	throw "Package mismatch in $Apk`: expected '$expectedPackage', got '$actualPackage'"
}

$nativeLine = ($badging | Select-String -Pattern '^\s*native-code:' | Select-Object -First 1).Line
$actualAbis = @()
if($nativeLine) {
	$actualAbis = [regex]::Matches($nativeLine, "'([^']+)'") | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique
}

$expectedAbis = if($Abi -eq 'arm') {
	@('arm64-v8a', 'armeabi-v7a')
} else {
	@($Abi)
}
$expectedAbis = $expectedAbis | Sort-Object -Unique

if(($actualAbis -join ',') -ne ($expectedAbis -join ',')) {
	throw "ABI mismatch in $Apk`: expected [$($expectedAbis -join ', ')], got [$($actualAbis -join ', ')]"
}

if($VersionName -and $actualVersion -ne $VersionName) {
	throw "Version mismatch in $Apk`: expected '$VersionName', got '$actualVersion'"
}

$signerOutput = & $apksigner verify --print-certs $Apk 2>&1
if($LASTEXITCODE -ne 0) {
	throw "Signature verification failed for $Apk`:`n$($signerOutput -join [Environment]::NewLine)"
}
$certLine = ($signerOutput | Select-String -Pattern 'certificate SHA-256 digest: (.+)' | Select-Object -First 1).Line
$certDigest = if($certLine -match 'digest: (.+)$') { $Matches[1].Trim() } else { '<unknown>' }

Write-Host "APK verified: $Apk"
Write-Host "  package:     $actualPackage"
Write-Host "  versionName: $actualVersion ($actualCode)"
Write-Host "  abis:        $($actualAbis -join ', ')"
Write-Host "  signer:      $certDigest"
