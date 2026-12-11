param(
	[string]$HostName = 'macmini',
	[string]$RemoteRoot = 'ddnet-mobile-ios',
	[string]$Simulator = '',
	[string]$FriendName = '',
	[string]$Tab = '',
	[string]$BuildDir = 'build-ios-sim',
	[switch]$SkipSync,
	[switch]$SkipBuild,
	[switch]$FetchApp
)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$outDir = Join-Path $root 'build-ios-acceptance'

function Invoke-Ssh {
	param([string]$Command)
	& ssh $HostName $Command
	if($LASTEXITCODE -ne 0) {
		throw "ssh command failed ($LASTEXITCODE): $Command"
	}
}

function Send-Source {
	param([string]$RelativePath, [string]$RemotePath, [string[]]$Excludes)
	$source = if($RelativePath) { Join-Path $root $RelativePath } else { $root }
	$excludeArgs = ($Excludes | ForEach-Object { "--exclude=$_" }) -join ' '
	$command = 'tar.exe -czf - -C "' + $source + '" ' + $excludeArgs + ' . | ssh ' + $HostName +
		' "mkdir -p ' + $RemotePath + ' && tar -xzf - -C ' + $RemotePath + '"'
	& cmd.exe /c $command
	if($LASTEXITCODE -ne 0) {
		throw "source sync failed ($LASTEXITCODE): $RelativePath"
	}
}

& ssh -o BatchMode=yes -o ConnectTimeout=8 $HostName 'uname -m'
if($LASTEXITCODE -ne 0) {
	throw "cannot reach $HostName over ssh"
}

if(-not $SkipSync) {
	Write-Host "Syncing tracked sources to ${HostName}:${RemoteRoot}"
	Send-Source '' $RemoteRoot @(
		'.git', '.git/*', 'build-*', 'build-*/*', 'mobile/harmonyos/lobby/entry/build',
		'mobile/harmonyos/lobby/entry/build/*', 'ddnet-libs', 'ddnet-libs/*',
		'mobile/harmonyos/lobby/build-profile.json5',
		'build-ios-acceptance', 'build-ios-acceptance/*', '*.apk', '*.hap', '*.ipa'
	)
	$libsPresent = & ssh $HostName "test -f $RemoteRoot/ddnet-libs/curl/include/curl/curl.h && echo yes || echo no"
	if($libsPresent.Trim() -ne 'yes') {
		Write-Host 'Syncing ddnet-libs (first run)'
		Send-Source 'ddnet-libs' "$RemoteRoot/ddnet-libs" @()
	}
}

$remoteScript = "$RemoteRoot/scripts/ios/acceptance_remote.sh"
$remoteArgs = @($BuildDir, $Simulator, $FriendName, $Tab) | ForEach-Object { "'" + $_ + "'" }
$skipBuildFlag = if($SkipBuild) { 'SKIP_BUILD=1 ' } else { '' }
Invoke-Ssh "cd $RemoteRoot && ${skipBuildFlag}bash scripts/ios/acceptance_remote.sh $($remoteArgs -join ' ')"

New-Item -ItemType Directory -Force -Path $outDir | Out-Null
$effectiveTab = if($Tab) { $Tab } elseif($FriendName) { 'friends' } else { '' }
$screenshot = switch($effectiveTab) {
	'friends' { 'ios-friends.png' }
	'settings' { 'ios-settings.png' }
	'community' { 'ios-community.png' }
	'demos' { 'ios-demos.png' }
	default { 'ios-lobby.png' }
}
$artifacts = @($screenshot, 'ios-console.log', 'ios-stderr.log')
foreach($file in $artifacts) {
	& scp "${HostName}:${RemoteRoot}/${file}" $outDir
	if($LASTEXITCODE -ne 0) {
		throw "failed to fetch $file"
	}
}
if($FetchApp) {
	& scp -r "${HostName}:${RemoteRoot}/build-ios-sim/Debug-iphonesimulator/DDNet.app" $outDir
	if($LASTEXITCODE -ne 0) {
		throw 'failed to fetch DDNet.app'
	}
}

Write-Host "Artifacts: $outDir"
