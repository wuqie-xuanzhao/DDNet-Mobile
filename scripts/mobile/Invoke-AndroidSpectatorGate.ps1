[CmdletBinding()]
param(
	[string]$Serial = '67e9b9e3',
	[string]$Apk = 'build-android\DDNet-mobile-arm64-v8a-debug.apk',
	[string]$ServerAddress = '',
	[ValidateRange(1, 1000)]
	[int]$Cycles = 3,
	[ValidateRange(1, 86400)]
	[int]$SpectateSeconds = 60,
	[string]$ScreenshotDir = 'screenshots',
	[string]$Adb = 'C:\Android\Sdk\platform-tools\adb.exe',
	[int]$EnterX = -1,
	[int]$EnterY = -1,
	[ValidateRange(0, 86400)]
	[int]$BackgroundSeconds = 5,
	[ValidateRange(1, 600)]
	[int]$LaunchTimeoutSeconds = 60,
	[ValidateRange(0, 600)]
	[int]$ManualTimeoutSeconds = 180,
	[ValidateRange(0, 120)]
	[int]$LobbySettleSeconds = 8,
	[ValidateRange(1, 600)]
	[int]$ExitTimeoutSeconds = 30,
	[ValidateSet('ForceStop', 'Manual')]
	[string]$ExitMode = 'ForceStop',
	[switch]$Manual,
	[switch]$DryRun,
	[switch]$SkipInstall,
	[switch]$IncludeWeakNetworkHint,
	[string]$OutputRoot = 'build-android'
)

$ErrorActionPreference = 'Stop'

if($Manual -and -not $PSBoundParameters.ContainsKey('ExitMode')) {
	$ExitMode = 'Manual'
}

$script:PackageName = 'org.ddnet.client'
$script:LobbyComponent = 'org.ddnet.client/.LobbyActivity'
$script:ClientComponent = 'org.ddnet.client/.ClientActivity'
$script:ClientProcessName = 'org.ddnet.client:client_process'
$script:RepoRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..')).Path
$script:Utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$script:Serial = $Serial
$script:AdbParameter = $Adb
$script:EntryMode = 'none'
$script:DeviceUsable = $false
$script:DeviceInfo = $null
$script:ScreenSize = $null
$script:RunLogPath = $null

function New-List {
	return New-Object 'System.Collections.Generic.List[object]'
}

function Add-RunLog {
	param([string]$Message)
	$line = '[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss.fff'), $Message
	Write-Host $line
	if(-not [string]::IsNullOrWhiteSpace($script:RunLogPath)) {
		[IO.File]::AppendAllText($script:RunLogPath, $line + "`r`n", $script:Utf8NoBom)
	}
}

function Add-Check {
	param(
		[object]$Checks,
		[string]$Name,
		[string]$Status,
		[string]$Detail
	)
	$Checks.Add([ordered]@{
		name = $Name
		status = $Status
		detail = $Detail
	}) | Out-Null
}

function Get-WorstStatus {
	param([object[]]$Statuses)
	$hasFail = $false
	$hasSkip = $false
	foreach($status in $Statuses) {
		if($status -eq 'FAIL') {
			$hasFail = $true
		} elseif($status -eq 'SKIPPED') {
			$hasSkip = $true
		}
	}
	if($hasFail) {
		return 'FAIL'
	}
	if($hasSkip) {
		return 'SKIPPED'
	}
	return 'PASS'
}

function Get-CheckWorstStatus {
	param([object]$Checks)
	$statuses = New-List
	foreach($check in $Checks) {
		$statuses.Add($check.status) | Out-Null
	}
	return Get-WorstStatus -Statuses $statuses.ToArray()
}

function Get-FirstCheckStatus {
	param(
		[object]$Checks,
		[string]$Name
	)
	foreach($check in $Checks) {
		if($check.name -eq $Name) {
			return $check.status
		}
	}
	return 'SKIPPED'
}

function Get-PrefixCheckStatus {
	param(
		[object]$Checks,
		[string]$Prefix
	)
	$statuses = New-List
	foreach($check in $Checks) {
		if($check.name.StartsWith($Prefix, [StringComparison]::Ordinal)) {
			$statuses.Add($check.status) | Out-Null
		}
	}
	if($statuses.Count -eq 0) {
		return 'SKIPPED'
	}
	return Get-WorstStatus -Statuses $statuses.ToArray()
}

function ConvertTo-ProcessArgument {
	param([string]$Value)
	if([string]::IsNullOrEmpty($Value)) {
		return '""'
	}
	if($Value -notmatch '[\s"]') {
		return $Value
	}
	$builder = New-Object System.Text.StringBuilder
	[void]$builder.Append('"')
	$backslashes = 0
	foreach($character in $Value.ToCharArray()) {
		if($character -eq '\') {
			$backslashes++
			continue
		}
		if($character -eq '"') {
			[void]$builder.Append(('\' * ($backslashes * 2 + 1)))
			[void]$builder.Append('"')
			$backslashes = 0
			continue
		}
		if($backslashes -gt 0) {
			[void]$builder.Append(('\' * $backslashes))
			$backslashes = 0
		}
		[void]$builder.Append($character)
	}
	if($backslashes -gt 0) {
		[void]$builder.Append(('\' * ($backslashes * 2)))
	}
	[void]$builder.Append('"')
	return $builder.ToString()
}

function ConvertTo-CommandLine {
	param(
		[string]$FilePath,
		[string[]]$Arguments
	)
	$quoted = New-List
	foreach($argument in $Arguments) {
		$quoted.Add((ConvertTo-ProcessArgument -Value $argument)) | Out-Null
	}
	return $FilePath + ' ' + ($quoted.ToArray() -join ' ')
}

function Invoke-NativeText {
	param(
		[string]$FilePath,
		[string[]]$Arguments,
		[int]$TimeoutSeconds = 30,
		[switch]$Quiet
	)
	$commandLine = ConvertTo-CommandLine -FilePath $FilePath -Arguments $Arguments
	if(-not $Quiet) {
		Add-RunLog ('$ ' + $commandLine)
	}
	$startInfo = New-Object System.Diagnostics.ProcessStartInfo
	$startInfo.FileName = $FilePath
	$startInfo.Arguments = ($Arguments | ForEach-Object { ConvertTo-ProcessArgument -Value $_ }) -join ' '
	$startInfo.UseShellExecute = $false
	$startInfo.CreateNoWindow = $true
	$startInfo.RedirectStandardOutput = $true
	$startInfo.RedirectStandardError = $true
	$process = New-Object System.Diagnostics.Process
	$process.StartInfo = $startInfo
	try {
		[void]$process.Start()
	} catch {
		return [pscustomobject]@{
			ExitCode = -1
			TimedOut = $false
			StdOut = ''
			StdErr = $_.Exception.Message
			CommandLine = $commandLine
			StartError = $_.Exception.Message
		}
	}
	$stdoutTask = $process.StandardOutput.ReadToEndAsync()
	$stderrTask = $process.StandardError.ReadToEndAsync()
	$timedOut = $false
	if(-not $process.WaitForExit($TimeoutSeconds * 1000)) {
		$timedOut = $true
		try {
			$process.Kill()
		} catch {
		}
		[void]$process.WaitForExit(5000)
	}
	$stdout = ''
	$stderr = ''
	try {
		$stdout = $stdoutTask.GetAwaiter().GetResult()
	} catch {
		$stderr = $stderr + $_.Exception.Message
	}
	try {
		$stderr = $stderr + $stderrTask.GetAwaiter().GetResult()
	} catch {
		$stderr = $stderr + $_.Exception.Message
	}
	$exitCode = if($timedOut) { -1 } else { $process.ExitCode }
	if(-not $Quiet) {
		if($timedOut) {
			Add-RunLog ('  timeout after {0}s' -f $TimeoutSeconds)
		} elseif($exitCode -ne 0) {
			Add-RunLog ('  exit={0} stderr={1}' -f $exitCode, $stderr.Trim())
		}
	}
	return [pscustomobject]@{
		ExitCode = $exitCode
		TimedOut = $timedOut
		StdOut = $stdout
		StdErr = $stderr
		CommandLine = $commandLine
		StartError = $null
	}
}

function Invoke-NativeToFile {
	param(
		[string]$FilePath,
		[string[]]$Arguments,
		[string]$OutputPath,
		[int]$TimeoutSeconds = 60,
		[switch]$Quiet
	)
	$commandLine = ConvertTo-CommandLine -FilePath $FilePath -Arguments $Arguments
	if(-not $Quiet) {
		Add-RunLog ('$ ' + $commandLine + ' > ' + $OutputPath)
	}
	$parent = Split-Path -Parent $OutputPath
	if(-not [string]::IsNullOrWhiteSpace($parent)) {
		New-Item -ItemType Directory -Force -Path $parent | Out-Null
	}
	$startInfo = New-Object System.Diagnostics.ProcessStartInfo
	$startInfo.FileName = $FilePath
	$startInfo.Arguments = ($Arguments | ForEach-Object { ConvertTo-ProcessArgument -Value $_ }) -join ' '
	$startInfo.UseShellExecute = $false
	$startInfo.CreateNoWindow = $true
	$startInfo.RedirectStandardOutput = $true
	$startInfo.RedirectStandardError = $true
	$process = New-Object System.Diagnostics.Process
	$process.StartInfo = $startInfo
	$outputStream = [IO.File]::Open($OutputPath, [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::Read)
	try {
		[void]$process.Start()
	} catch {
		$outputStream.Dispose()
		$message = $_.Exception.Message
		[IO.File]::WriteAllText($OutputPath, $message, $script:Utf8NoBom)
		return [pscustomobject]@{
			ExitCode = -1
			TimedOut = $false
			StdErr = $message
			CommandLine = $commandLine
			OutputPath = $OutputPath
		}
	}
	$copyTask = $process.StandardOutput.BaseStream.CopyToAsync($outputStream)
	$stderrTask = $process.StandardError.ReadToEndAsync()
	$timedOut = $false
	if(-not $process.WaitForExit($TimeoutSeconds * 1000)) {
		$timedOut = $true
		try {
			$process.Kill()
		} catch {
		}
		[void]$process.WaitForExit(5000)
	}
	$stderr = ''
	try {
		$copyTask.GetAwaiter().GetResult()
		$outputStream.Flush()
	} catch {
		$stderr = $stderr + $_.Exception.Message
	}
	try {
		$stderr = $stderr + $stderrTask.GetAwaiter().GetResult()
	} catch {
		$stderr = $stderr + $_.Exception.Message
	}
	$outputStream.Dispose()
	$exitCode = if($timedOut) { -1 } else { $process.ExitCode }
	if(-not $Quiet) {
		if($timedOut) {
			Add-RunLog ('  timeout after {0}s' -f $TimeoutSeconds)
		} elseif($exitCode -ne 0) {
			Add-RunLog ('  exit={0} stderr={1}' -f $exitCode, $stderr.Trim())
		}
	}
	return [pscustomobject]@{
		ExitCode = $exitCode
		TimedOut = $timedOut
		StdErr = $stderr
		CommandLine = $commandLine
		OutputPath = $OutputPath
	}
}

function Resolve-AdbPath {
	param([string]$Candidate)
	if([string]::IsNullOrWhiteSpace($Candidate)) {
		return $null
	}
	if([IO.Path]::IsPathRooted($Candidate)) {
		if(Test-Path -LiteralPath $Candidate -PathType Leaf) {
			return (Resolve-Path -LiteralPath $Candidate).Path
		}
		return $null
	}
	$command = Get-Command $Candidate -ErrorAction SilentlyContinue
	if($null -ne $command) {
		return $command.Source
	}
	return $null
}

function Invoke-Adb {
	param(
		[string[]]$AdbArguments,
		[int]$TimeoutSeconds = 30,
		[switch]$AllowFailure,
		[switch]$Quiet
	)
	$allArguments = @('-s', $script:Serial) + $AdbArguments
	$result = Invoke-NativeText -FilePath $script:AdbPath -Arguments $allArguments -TimeoutSeconds $TimeoutSeconds -Quiet:$Quiet
	if($result.ExitCode -ne 0 -and -not $AllowFailure) {
		throw ('adb failed ({0}): {1}' -f $result.ExitCode, $result.StdErr.Trim())
	}
	return $result
}

function Invoke-AdbToFile {
	param(
		[string[]]$AdbArguments,
		[string]$OutputPath,
		[int]$TimeoutSeconds = 60,
		[switch]$Quiet
	)
	$allArguments = @('-s', $script:Serial) + $AdbArguments
	return Invoke-NativeToFile -FilePath $script:AdbPath -Arguments $allArguments -OutputPath $OutputPath -TimeoutSeconds $TimeoutSeconds -Quiet:$Quiet
}

function Resolve-WorkspacePath {
	param([string]$Path)
	if([string]::IsNullOrWhiteSpace($Path)) {
		return ''
	}
	if([IO.Path]::IsPathRooted($Path)) {
		return [IO.Path]::GetFullPath($Path)
	}
	return [IO.Path]::GetFullPath((Join-Path $script:RepoRoot $Path))
}

function Get-RelativeArtifactPath {
	param([string]$Path)
	if([string]::IsNullOrWhiteSpace($Path)) {
		return ''
	}
	if($Path.StartsWith($script:RunDir, [StringComparison]::OrdinalIgnoreCase)) {
		return $Path.Substring($script:RunDir.Length).TrimStart('\', '/')
	}
	return $Path
}

function Get-DeviceProperty {
	param([string]$Name)
	$result = Invoke-Adb -AdbArguments @('shell', 'getprop', $Name) -AllowFailure -Quiet
	if($result.ExitCode -ne 0) {
		return ''
	}
	return $result.StdOut.Trim()
}

function Get-ScreenSize {
	$result = Invoke-Adb -AdbArguments @('shell', 'wm', 'size') -AllowFailure -Quiet
	if($result.ExitCode -ne 0) {
		return $null
	}
	$override = [regex]::Match($result.StdOut, 'Override size:\s*(\d+)x(\d+)')
	$physical = [regex]::Match($result.StdOut, 'Physical size:\s*(\d+)x(\d+)')
	$match = if($override.Success) { $override } else { $physical }
	if(-not $match.Success) {
		return $null
	}
	return [pscustomobject]@{
		Width = [int]$match.Groups[1].Value
		Height = [int]$match.Groups[2].Value
		Raw = $result.StdOut.Trim()
	}
}

function Get-DisplayState {
	$power = Invoke-Adb -AdbArguments @('shell', 'dumpsys', 'power') -AllowFailure -Quiet
	$policy = Invoke-Adb -AdbArguments @('shell', 'dumpsys', 'window', 'policy') -AllowFailure -Quiet
	$awake = $null
	$screenOn = $null
	$keyguard = $null
	if($power.ExitCode -eq 0) {
		if($power.StdOut -match 'mWakefulness=(\w+)') {
			$awake = ($matches[1] -eq 'Awake')
		}
		if($power.StdOut -match 'Display Power: state=(ON|OFF)') {
			$screenOn = ($matches[1] -eq 'ON')
		}
	}
	if($policy.ExitCode -eq 0) {
		$patterns = @(
			'mIsShowing=(true|false)',
			'mKeyguardShowing=(true|false)',
			'mShowingLockscreen=(true|false)',
			'^\s*showing=(true|false)'
		)
		foreach($pattern in $patterns) {
			if($policy.StdOut -match $pattern) {
				$keyguard = ($matches[1] -eq 'true')
				break
			}
		}
	}
	return [pscustomobject]@{
		Awake = $awake
		ScreenOn = $screenOn
		KeyguardShowing = $keyguard
		PowerOk = ($power.ExitCode -eq 0)
		PolicyOk = ($policy.ExitCode -eq 0)
	}
}

function Test-DisplayReady {
	$state = Get-DisplayState
	$ready = $true
	$reasons = New-List
	if(-not $state.PowerOk -and -not $state.PolicyOk) {
		$ready = $false
		$reasons.Add('display state could not be read') | Out-Null
	}
	if($state.Awake -eq $false) {
		$ready = $false
		$reasons.Add('screen is not awake') | Out-Null
	}
	if($state.ScreenOn -eq $false) {
		$ready = $false
		$reasons.Add('display power is OFF') | Out-Null
	}
	if($state.KeyguardShowing -eq $true) {
		$ready = $false
		$reasons.Add('keyguard is showing') | Out-Null
	}
	$detail = if($reasons.Count -gt 0) { $reasons.ToArray() -join '; ' } else { 'awake and unlocked' }
	return [pscustomobject]@{
		Ready = $ready
		Detail = $detail
		State = $state
	}
}

function Get-TopActivity {
	$result = Invoke-Adb -AdbArguments @('shell', 'dumpsys', 'activity', 'activities') -AllowFailure -Quiet
	if($result.ExitCode -ne 0) {
		return [pscustomobject]@{
			Package = ''
			FullActivity = ''
			Component = ''
			Raw = ''
			Error = $result.StdErr.Trim()
		}
	}
	$lines = @($result.StdOut -split "`r?`n")
	$resumeLine = $lines | Where-Object { $_ -match 'topResumedActivity=' } | Select-Object -First 1
	if($null -eq $resumeLine) {
		$resumeLine = $lines | Where-Object { $_ -match 'ResumedActivity:' } | Select-Object -First 1
	}
	if($null -eq $resumeLine) {
		$window = Invoke-Adb -AdbArguments @('shell', 'dumpsys', 'window', 'windows') -AllowFailure -Quiet
		if($window.ExitCode -eq 0) {
			$resumeLine = @($window.StdOut -split "`r?`n") | Where-Object { $_ -match 'mCurrentFocus=' } | Select-Object -First 1
		}
	}
	if($null -eq $resumeLine) {
		return [pscustomobject]@{
			Package = ''
			FullActivity = ''
			Component = ''
			Raw = ''
			Error = 'top activity not found'
		}
	}
	$match = [regex]::Match($resumeLine, '([A-Za-z0-9_.]+)/([A-Za-z0-9_.$]+)')
	if(-not $match.Success) {
		return [pscustomobject]@{
			Package = ''
			FullActivity = ''
			Component = ''
			Raw = $resumeLine.Trim()
			Error = 'top activity could not be parsed'
		}
	}
	$package = $match.Groups[1].Value
	$activity = $match.Groups[2].Value
	$fullActivity = if($activity.StartsWith('.')) { $package + $activity } else { $activity }
	return [pscustomobject]@{
		Package = $package
		FullActivity = $fullActivity
		Component = $package + '/' + $activity
		Raw = $resumeLine.Trim()
		Error = $null
	}
}

function Test-TopActivity {
	param(
		[object]$Top,
		[string]$ActivityName
	)
	if($null -eq $Top) {
		return $false
	}
	return $Top.Package -eq $script:PackageName -and $Top.FullActivity -eq ($script:PackageName + '.' + $ActivityName)
}

function Wait-ForActivity {
	param(
		[string]$ActivityName,
		[int]$TimeoutSeconds
	)
	$deadline = (Get-Date).AddSeconds($TimeoutSeconds)
	$last = $null
	while((Get-Date) -lt $deadline) {
		$last = Get-TopActivity
		if(Test-TopActivity -Top $last -ActivityName $ActivityName) {
			return $last
		}
		Start-Sleep -Milliseconds 750
	}
	return $last
}

function Wait-ForNotActivity {
	param(
		[string]$ActivityName,
		[int]$TimeoutSeconds
	)
	$deadline = (Get-Date).AddSeconds($TimeoutSeconds)
	$last = $null
	while((Get-Date) -lt $deadline) {
		$last = Get-TopActivity
		if(-not (Test-TopActivity -Top $last -ActivityName $ActivityName)) {
			return $last
		}
		Start-Sleep -Milliseconds 750
	}
	return $last
}

function Get-AppPid {
	param([string]$ProcessName)
	$result = Invoke-Adb -AdbArguments @('shell', 'pidof', $ProcessName) -AllowFailure -Quiet
	if($result.ExitCode -ne 0) {
		return ''
	}
	$tokens = @($result.StdOut.Trim() -split '\s+' | Where-Object { $_ -ne '' })
	if($tokens.Count -eq 0) {
		return ''
	}
	return $tokens[0]
}

function Test-PackageInstalled {
	$result = Invoke-Adb -AdbArguments @('shell', 'pm', 'path', $script:PackageName) -AllowFailure -Quiet
	return $result.ExitCode -eq 0 -and $result.StdOut -match '(?m)^package:'
}

function Read-ManualPrompt {
	param([string]$Message)
	if($DryRun) {
		Write-Host ('[DRY RUN] MANUAL: ' + $Message) -ForegroundColor Yellow
		return $true
	}
	if([Console]::IsInputRedirected) {
		return $false
	}
	Write-Host ''
	Write-Host ('MANUAL: ' + $Message) -ForegroundColor Yellow
	[void](Read-Host 'Press Enter when done')
	return $true
}

function Save-Screenshot {
	param([string]$Path)
	$result = Invoke-AdbToFile -AdbArguments @('exec-out', 'screencap', '-p') -OutputPath $Path -TimeoutSeconds 30
	$validPng = $false
	if(Test-Path -LiteralPath $Path -PathType Leaf) {
		try {
			$stream = [IO.File]::OpenRead($Path)
			try {
				$header = New-Object byte[] 8
				$read = $stream.Read($header, 0, $header.Length)
				if($read -eq 8) {
					$validPng = $header[0] -eq 0x89 -and $header[1] -eq 0x50 -and $header[2] -eq 0x4E -and $header[3] -eq 0x47 -and
						$header[4] -eq 0x0D -and $header[5] -eq 0x0A -and $header[6] -eq 0x1A -and $header[7] -eq 0x0A
				}
			} finally {
				$stream.Dispose()
			}
		} catch {
			$validPng = $false
		}
	}
	return [pscustomobject]@{
		ExitCode = $result.ExitCode
		TimedOut = $result.TimedOut
		ValidPng = $validPng
		Path = $Path
		StdErr = $result.StdErr
	}
}

function Save-AdbText {
	param(
		[string[]]$AdbArguments,
		[string]$Path,
		[int]$TimeoutSeconds = 60
	)
	return Invoke-AdbToFile -AdbArguments $AdbArguments -OutputPath $Path -TimeoutSeconds $TimeoutSeconds
}

function Write-Utf8File {
	param(
		[string]$Path,
		[string]$Text
	)
	$parent = Split-Path -Parent $Path
	if(-not [string]::IsNullOrWhiteSpace($parent)) {
		New-Item -ItemType Directory -Force -Path $parent | Out-Null
	}
	[IO.File]::WriteAllText($Path, $Text, $script:Utf8NoBom)
}

function Format-MdCell {
	param([object]$Value)
	if($null -eq $Value) {
		return ''
	}
	$text = [string]$Value
	$text = $text -replace "`r?`n", '<br>'
	$text = $text -replace '\|', '\|'
	return $text.Trim()
}

function Add-MdLine {
	param(
		[object]$Builder,
		[string]$Line = ''
	)
	[void]$Builder.AppendLine($Line)
}

function Get-RoundCheckDetail {
	param(
		[object]$Checks,
		[string]$Name
	)
	foreach($check in $Checks) {
		if($check.name -eq $Name) {
			return $check
		}
	}
	return $null
}

function Get-ExitInfoReasonCounts {
	param([string]$Path)
	$counts = [ordered]@{
		Crash = 0
		Anr = 0
		Available = $false
	}
	if(-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
		return $counts
	}
	try {
		$text = [IO.File]::ReadAllText($Path)
		$counts.Available = $true
		$counts.Crash = ([regex]::Matches($text, 'REASON_CRASH')).Count
		$counts.Anr = ([regex]::Matches($text, 'REASON_ANR')).Count
	} catch {
		$counts.Available = $false
	}
	return $counts
}

function Find-LogcatEvidence {
	param(
		[string]$Path,
		[string]$Kind
	)
	$evidence = New-List
	if(-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
		return $evidence
	}
	$lines = @([IO.File]::ReadAllLines($Path))
	if($Kind -eq 'crash') {
		$pattern = 'FATAL EXCEPTION|E/AndroidRuntime|am_crash|Fatal signal|Force finishing activity|REASON_CRASH'
	} else {
		$pattern = 'ANR in |am_anr|REASON_ANR|Input dispatching timed out'
	}
	$packageEscaped = [regex]::Escape($script:PackageName)
	for($index = 0; $index -lt $lines.Length; $index++) {
		if($lines[$index] -notmatch $pattern) {
			continue
		}
		$start = [Math]::Max(0, $index - 12)
		$end = [Math]::Min($lines.Length - 1, $index + 36)
		$context = @($lines[$start..$end])
		$joined = $context -join "`n"
		if($joined -match $packageEscaped) {
			$evidence.Add(($context | Select-Object -First 18) -join "`n") | Out-Null
			if($evidence.Count -ge 5) {
				break
			}
		}
	}
	return $evidence
}

function Add-Scenario {
	param(
		[string]$Name,
		[string]$Status,
		[string]$Detail
	)
	$script:Run.scenarios.Add([ordered]@{
		name = $Name
		status = $Status
		detail = $Detail
	}) | Out-Null
}

function Show-DryRunPlan {
	Write-Host ''
	Write-Host 'DRY RUN PLAN' -ForegroundColor Cyan
	Write-Host ('  adb: ' + $script:AdbParameter)
	Write-Host ('  serial: ' + $Serial)
	Write-Host ('  apk: ' + $script:ApkPath)
	Write-Host ('  server: ' + $ServerAddress)
	Write-Host ('  cycles: ' + $Cycles)
	Write-Host ('  spectate seconds: ' + $SpectateSeconds)
	Write-Host ('  background seconds: ' + $BackgroundSeconds)
	Write-Host ('  entry: ' + $script:EntryMode)
	Write-Host ('  exit mode: ' + $ExitMode)
	if($script:EntryMode -eq 'none') {
		Write-Host '  entry configuration: SKIPPED (provide -EnterX/-EnterY or -Manual)' -ForegroundColor Yellow
	}
	for($index = 1; $index -le $Cycles; $index++) {
		Write-Host ''
		Write-Host ('Round {0}/{1}' -f $index, $Cycles) -ForegroundColor Cyan
		Write-Host ('  1. adb -s {0} shell am force-stop {1}' -f $Serial, $script:PackageName)
		Write-Host ('  2. adb -s {0} logcat -b all -c' -f $Serial)
		Write-Host ('  3. adb -s {0} shell am start -W -n {1}' -f $Serial, $script:LobbyComponent)
		Write-Host ('  4. wait for LobbyActivity, sleep {0}s, screenshot lobby' -f $LobbySettleSeconds)
		if($script:EntryMode -eq 'coordinates') {
			Write-Host ('  5. adb -s {0} shell input tap {1} {2}' -f $Serial, $EnterX, $EnterY)
		} elseif($script:EntryMode -eq 'manual') {
			Write-Host '  5. pause for manual entry into spectator'
		} else {
			Write-Host '  5. SKIPPED: no entry coordinates and -Manual not set' -ForegroundColor Yellow
		}
		Write-Host ('  6. wait for ClientActivity and process {0}' -f $script:ClientProcessName)
		Write-Host '  7. capture meminfo entry'
		if($BackgroundSeconds -gt 0) {
			Write-Host ('  8. KEYCODE_HOME, wait {0}s, resume with --activity-reorder-to-front, compare PID' -f $BackgroundSeconds)
		} else {
			Write-Host '  8. background resume check SKIPPED (BackgroundSeconds=0)'
		}
		Write-Host ('  9. poll top activity/process/display for {0}s' -f $SpectateSeconds)
		Write-Host ' 10. capture meminfo end, gfxinfo, soak screenshot'
		if($ExitMode -eq 'Manual') {
			Write-Host ' 11. pause for manual normal exit, verify LobbyActivity'
		} else {
			Write-Host (' 11. adb -s {0} shell am force-stop {1}' -f $Serial, $script:PackageName)
		}
		Write-Host ' 12. dump logcat/crash buffer/exit-info, scan app crash and ANR'
		Write-Host ' 13. screenshot after exit and force-stop cleanup'
	}
	if($IncludeWeakNetworkHint) {
		Write-Host ''
		Write-Host 'Weak network / offline state is manual-only; see summary.md.' -ForegroundColor Yellow
	}
}

function Invoke-DryRun {
	$preflight = New-List
	$script:Run.preflight = $preflight
	Add-Check $preflight 'adb' 'SKIPPED' 'DryRun: adb not executed'
	Add-Check $preflight 'device' 'SKIPPED' 'DryRun: device not queried'
	Add-Check $preflight 'real-device' 'SKIPPED' 'DryRun: emulator check not executed'
	Add-Check $preflight 'display' 'SKIPPED' 'DryRun: screen/keyguard not queried'
	Add-Check $preflight 'apk' 'SKIPPED' 'DryRun: APK not checked'
	Add-Check $preflight 'install' 'SKIPPED' 'DryRun: install not executed'
	if($script:EntryMode -eq 'none') {
		Add-Check $preflight 'entry' 'SKIPPED' 'No coordinates and -Manual not set'
	} else {
		Add-Check $preflight 'entry' 'SKIPPED' ('DryRun: {0} entry selected' -f $script:EntryMode)
	}
	Add-Check $preflight 'exit' 'SKIPPED' ('DryRun: {0} exit selected' -f $ExitMode)
	if($IncludeWeakNetworkHint) {
		Add-Check $preflight 'weak-network' 'SKIPPED' 'Manual-only hint requested'
	}
	for($index = 1; $index -le $Cycles; $index++) {
		$checks = New-List
		Add-Check $checks 'round' 'SKIPPED' 'DryRun: no adb command executed'
		$script:Run.rounds.Add([ordered]@{
			index = $index
			status = 'SKIPPED'
			entryMode = $script:EntryMode
			checks = $checks
			artifacts = [ordered]@{}
			crashEvidence = New-List
			anrEvidence = New-List
		}) | Out-Null
		if($script:EntryMode -eq 'manual') {
			Add-Check $checks 'entry.manual' 'SKIPPED' 'DryRun: manual entry not executed'
		}
	}
	Add-Scenario 'continuous-enter-exit' 'SKIPPED' 'DryRun: not executed'
	Add-Scenario 'background-resume' 'SKIPPED' 'DryRun: not executed'
	Add-Scenario 'long-spectate' 'SKIPPED' ('DryRun: requested {0}s per round' -f $SpectateSeconds)
	Add-Scenario 'weak-network-empty' 'SKIPPED' 'Manual-only; not executed'
	$script:Run.status = 'SKIPPED'
	Show-DryRunPlan
}

function Invoke-Preflight {
	$checks = New-List
	$script:Run.preflight = $checks
	$script:ApkPath = Resolve-WorkspacePath -Path $Apk

	if([string]::IsNullOrWhiteSpace($script:Serial)) {
		Add-Check $checks 'device' 'SKIPPED' 'adb serial is empty'
		return [pscustomobject]@{ Ok = $false; Status = 'SKIPPED' }
	}
	if([string]::IsNullOrWhiteSpace($script:AdbPath) -or -not (Test-Path -LiteralPath $script:AdbPath -PathType Leaf)) {
		Add-Check $checks 'adb' 'SKIPPED' ('adb not found: ' + $script:AdbParameter)
		return [pscustomobject]@{ Ok = $false; Status = 'SKIPPED' }
	}
	Add-Check $checks 'adb' 'PASS' $script:AdbPath

	$devices = Invoke-NativeText -FilePath $script:AdbPath -Arguments @('devices', '-l') -TimeoutSeconds 20
	if($devices.ExitCode -ne 0) {
		Add-Check $checks 'device' 'SKIPPED' ('adb devices failed: ' + $devices.StdErr.Trim())
		return [pscustomobject]@{ Ok = $false; Status = 'SKIPPED' }
	}
	$deviceLine = @($devices.StdOut -split "`r?`n") |
		Where-Object { $_ -match ('^' + [regex]::Escape($script:Serial) + '\s+') } |
		Select-Object -First 1
	if($null -eq $deviceLine) {
		Add-Check $checks 'device' 'SKIPPED' ('device not attached: ' + $script:Serial)
		return [pscustomobject]@{ Ok = $false; Status = 'SKIPPED' }
	}
	$deviceParts = @($deviceLine -split '\s+')
	$deviceState = if($deviceParts.Count -gt 1) { $deviceParts[1] } else { 'unknown' }
	if($deviceState -ne 'device') {
		Add-Check $checks 'device' 'SKIPPED' ('device state is ' + $deviceState + ', expected device')
		return [pscustomobject]@{ Ok = $false; Status = 'SKIPPED' }
	}
	Add-Check $checks 'device' 'PASS' $deviceLine.Trim()

	$qemu = Get-DeviceProperty 'ro.kernel.qemu'
	$bootQemu = Get-DeviceProperty 'ro.boot.qemu'
	$hardware = Get-DeviceProperty 'ro.hardware'
	$isEmulator = $script:Serial -match '^emulator-' -or $qemu -eq '1' -or $bootQemu -eq '1' -or $hardware -match 'goldfish|ranchu'
	if($isEmulator) {
		Add-Check $checks 'real-device' 'SKIPPED' ('emulator rejected: serial={0} qemu={1} boot.qemu={2} hardware={3}' -f $script:Serial, $qemu, $bootQemu, $hardware)
		return [pscustomobject]@{ Ok = $false; Status = 'SKIPPED' }
	}
	Add-Check $checks 'real-device' 'PASS' 'physical device detected'
	$script:DeviceUsable = $true

	$script:ScreenSize = Get-ScreenSize
	$screenText = if($null -eq $script:ScreenSize) { 'unknown' } else { '{0}x{1}' -f $script:ScreenSize.Width, $script:ScreenSize.Height }
	$script:DeviceInfo = [ordered]@{
		serial = $script:Serial
		product = Get-DeviceProperty 'ro.product.model'
		manufacturer = Get-DeviceProperty 'ro.product.manufacturer'
		androidSdk = Get-DeviceProperty 'ro.build.version.sdk'
		fingerprint = Get-DeviceProperty 'ro.build.fingerprint'
		abi = Get-DeviceProperty 'ro.product.cpu.abi'
		hardware = $hardware
		qemu = $qemu
		bootQemu = $bootQemu
		screen = $screenText
	}
	$deviceInfoText = New-List
	foreach($key in $script:DeviceInfo.Keys) {
		$deviceInfoText.Add(('{0}={1}' -f $key, $script:DeviceInfo[$key])) | Out-Null
	}
	Write-Utf8File -Path (Join-Path $script:RunDir 'device-info.txt') -Text (($deviceInfoText.ToArray() -join "`r`n") + "`r`n")

	$display = Test-DisplayReady
	if(-not $display.Ready) {
		$manualOk = $false
		if($Manual) {
			$manualOk = Read-ManualPrompt ('Unlock/awake the device manually. Do not use adb keyevent or lock settings. Current: ' + $display.Detail)
			if($manualOk) {
				$display = Test-DisplayReady
			}
		}
		if(-not $display.Ready) {
			$detail = $display.Detail + '; unlock manually, then rerun. The script does not call wm dismiss-keyguard or keyevent 82.'
			Add-Check $checks 'display' 'SKIPPED' $detail
			return [pscustomobject]@{ Ok = $false; Status = 'SKIPPED' }
		}
	}
	Add-Check $checks 'display' 'PASS' $display.Detail

	$entryHasCoordinates = $EnterX -ge 0 -and $EnterY -ge 0
	$entryHasAnyCoordinate = $EnterX -ge 0 -or $EnterY -ge 0
	if($entryHasCoordinates) {
		if($null -eq $script:ScreenSize) {
			Add-Check $checks 'entry' 'SKIPPED' 'entry coordinates provided, but wm size could not be read'
			return [pscustomobject]@{ Ok = $false; Status = 'SKIPPED' }
		}
		if($EnterX -ge $script:ScreenSize.Width -or $EnterY -ge $script:ScreenSize.Height) {
			Add-Check $checks 'entry' 'SKIPPED' ('entry coordinates ({0},{1}) outside {2}x{3}' -f $EnterX, $EnterY, $script:ScreenSize.Width, $script:ScreenSize.Height)
			return [pscustomobject]@{ Ok = $false; Status = 'SKIPPED' }
		}
		$script:EntryMode = 'coordinates'
		Add-Check $checks 'entry' 'PASS' ('coordinates ({0},{1})' -f $EnterX, $EnterY)
	} elseif($entryHasAnyCoordinate) {
		Add-Check $checks 'entry' 'SKIPPED' 'Both -EnterX and -EnterY are required'
		return [pscustomobject]@{ Ok = $false; Status = 'SKIPPED' }
	} elseif($Manual) {
		$script:EntryMode = 'manual'
		Add-Check $checks 'entry' 'PASS' 'manual entry selected'
	} else {
		Add-Check $checks 'entry' 'SKIPPED' 'no entry coordinates and -Manual not set'
		return [pscustomobject]@{ Ok = $false; Status = 'SKIPPED' }
	}

	if(($script:EntryMode -eq 'manual' -or $ExitMode -eq 'Manual') -and [Console]::IsInputRedirected) {
		Add-Check $checks 'manual-console' 'SKIPPED' 'manual mode requires an interactive console'
		return [pscustomobject]@{ Ok = $false; Status = 'SKIPPED' }
	}
	Add-Check $checks 'manual-console' 'PASS' 'interactive prompt path available'

	if([string]::IsNullOrWhiteSpace($ServerAddress)) {
		Add-Check $checks 'server-address' 'SKIPPED' 'not provided; target server must be chosen by the operator'
	} else {
		Add-Check $checks 'server-address' 'PASS' $ServerAddress
	}

	if($SkipInstall) {
		if(Test-PackageInstalled) {
			Add-Check $checks 'install' 'PASS' 'SkipInstall: existing package found'
		} else {
			Add-Check $checks 'install' 'SKIPPED' 'SkipInstall set, but org.ddnet.client is not installed'
			return [pscustomobject]@{ Ok = $false; Status = 'SKIPPED' }
		}
	} else {
		if([string]::IsNullOrWhiteSpace($script:ApkPath) -or -not (Test-Path -LiteralPath $script:ApkPath -PathType Leaf)) {
			Add-Check $checks 'apk' 'SKIPPED' ('APK not found: ' + $script:ApkPath)
			return [pscustomobject]@{ Ok = $false; Status = 'SKIPPED' }
		}
		Add-Check $checks 'apk' 'PASS' $script:ApkPath
		$install = Invoke-Adb -AdbArguments @('install', '-r', $script:ApkPath) -TimeoutSeconds 300 -AllowFailure
		$installed = $install.ExitCode -eq 0 -and $install.StdOut -match '(?m)^Success'
		if(-not $installed) {
			Add-Check $checks 'install' 'FAIL' ('adb install failed: ' + ($install.StdOut + ' ' + $install.StdErr).Trim())
			return [pscustomobject]@{ Ok = $false; Status = 'FAIL' }
		}
		Add-Check $checks 'install' 'PASS' 'adb install -r succeeded'
	}

	$script:Run.parameters.apkPath = $script:ApkPath
	$script:Run.parameters.entryMode = $script:EntryMode
	$script:Run.parameters.exitMode = $ExitMode
	return [pscustomobject]@{ Ok = $true; Status = 'PASS' }
}

function Test-ProcessGone {
	param([string]$ProcessName)
	$deadline = (Get-Date).AddSeconds(8)
	while((Get-Date) -lt $deadline) {
		if([string]::IsNullOrWhiteSpace((Get-AppPid -ProcessName $ProcessName))) {
			return $true
		}
		Start-Sleep -Milliseconds 500
	}
	return $false
}

function Invoke-GateRound {
	param([int]$Index)
	$roundStart = Get-Date
	$roundDir = Join-Path $script:RoundsDir ('round-{0:D2}' -f $Index)
	New-Item -ItemType Directory -Force -Path $roundDir | Out-Null
	$checks = New-List
	$round = [ordered]@{
		index = $Index
		startedAt = $roundStart.ToString('o')
		finishedAt = $null
		durationSeconds = $null
		status = 'PENDING'
		entryMode = $script:EntryMode
		checks = $checks
		artifacts = [ordered]@{
			directory = $roundDir
		}
		crashEvidence = New-List
		anrEvidence = New-List
	}
	$entryDone = $false
	$exitInfoBefore = Join-Path $roundDir 'exit-info-before.txt'
	$exitInfoAfter = Join-Path $roundDir 'exit-info-after.txt'
	try {
		$preStop = Invoke-Adb -AdbArguments @('shell', 'am', 'force-stop', $script:PackageName) -AllowFailure -Quiet
		if($preStop.ExitCode -ne 0) {
			Add-Check $checks 'cleanup.preStop' 'FAIL' ('force-stop failed: ' + $preStop.StdErr.Trim())
			return $round
		}
		Add-Check $checks 'cleanup.preStop' 'PASS' 'stale package process stopped'
		Start-Sleep -Milliseconds 800

		$clear = Invoke-Adb -AdbArguments @('logcat', '-b', 'all', '-c') -AllowFailure -TimeoutSeconds 20 -Quiet
		if($clear.ExitCode -ne 0) {
			$clear = Invoke-Adb -AdbArguments @('logcat', '-c') -AllowFailure -TimeoutSeconds 20 -Quiet
			if($clear.ExitCode -ne 0) {
				Add-Check $checks 'logcat.clear' 'FAIL' ('logcat clear failed: ' + $clear.StdErr.Trim())
				return $round
			}
		}
		Add-Check $checks 'logcat.clear' 'PASS' 'logcat buffers cleared'

		$before = Save-AdbText -AdbArguments @('shell', 'dumpsys', 'activity', 'exit-info', $script:PackageName) -Path $exitInfoBefore -TimeoutSeconds 30
		if($before.ExitCode -eq 0) {
			$round.artifacts.exitInfoBefore = $exitInfoBefore
		}

		$start = Invoke-Adb -AdbArguments @('shell', 'am', 'start', '-W', '-n', $script:LobbyComponent) -TimeoutSeconds 60 -AllowFailure
		if($start.ExitCode -ne 0) {
			Add-Check $checks 'lobby.launch' 'FAIL' ('am start failed: ' + ($start.StdOut + ' ' + $start.StdErr).Trim())
			return $round
		}
		$top = Wait-ForActivity -ActivityName 'LobbyActivity' -TimeoutSeconds $LaunchTimeoutSeconds
		if(-not (Test-TopActivity -Top $top -ActivityName 'LobbyActivity')) {
			$raw = if($null -eq $top) { 'no activity' } else { $top.Raw }
			Add-Check $checks 'lobby.launch' 'FAIL' ('LobbyActivity not resumed: ' + $raw)
			return $round
		}
		Add-Check $checks 'lobby.launch' 'PASS' $top.Raw

		if($LobbySettleSeconds -gt 0) {
			Start-Sleep -Seconds $LobbySettleSeconds
		}
		$lobbyScreenshot = Join-Path $script:ScreenshotRoot ('round-{0:D2}-lobby.png' -f $Index)
		$shot = Save-Screenshot -Path $lobbyScreenshot
		$round.artifacts.lobbyScreenshot = $lobbyScreenshot
		if($shot.ExitCode -ne 0 -or -not $shot.ValidPng) {
			Add-Check $checks 'lobby.screenshot' 'FAIL' ('screenshot failed: ' + $shot.StdErr.Trim())
			return $round
		}
		Add-Check $checks 'lobby.screenshot' 'PASS' (Get-RelativeArtifactPath $lobbyScreenshot)

		if($script:EntryMode -eq 'coordinates') {
			if($Manual) {
				$promptOk = Read-ManualPrompt ('Press Enter to send tap ({0},{1}) on the lobby server row.' -f $EnterX, $EnterY)
				if(-not $promptOk) {
					Add-Check $checks 'entry' 'SKIPPED' 'manual prompt unavailable in coordinates mode'
					return $round
				}
			}
			$tap = Invoke-Adb -AdbArguments @('shell', 'input', 'tap', ([string]$EnterX), ([string]$EnterY)) -AllowFailure -TimeoutSeconds 20
			if($tap.ExitCode -ne 0) {
				Add-Check $checks 'entry' 'FAIL' ('input tap failed: ' + $tap.StdErr.Trim())
				return $round
			}
			Add-Check $checks 'entry.coordinates' 'PASS' ('tap ({0},{1})' -f $EnterX, $EnterY)
		} else {
			$target = if([string]::IsNullOrWhiteSpace($ServerAddress)) { 'the target server' } else { $ServerAddress }
			$promptOk = Read-ManualPrompt ('On the device, open ' + $target + ' and wait until the spectator view is visible. Press Enter after the game is visible.')
			if(-not $promptOk) {
				Add-Check $checks 'entry.manual' 'SKIPPED' 'manual prompt unavailable'
				return $round
			}
			Add-Check $checks 'entry.manual' 'PASS' 'operator confirmed manual entry'
		}

		$entryTimeout = if($script:EntryMode -eq 'manual') { $ManualTimeoutSeconds } else { $LaunchTimeoutSeconds }
		$top = Wait-ForActivity -ActivityName 'ClientActivity' -TimeoutSeconds $entryTimeout
		if(-not (Test-TopActivity -Top $top -ActivityName 'ClientActivity')) {
			$raw = if($null -eq $top) { 'no activity' } else { $top.Raw }
			Add-Check $checks 'entry.activity' 'FAIL' ('ClientActivity not resumed: ' + $raw)
			return $round
		}
		Add-Check $checks 'entry.activity' 'PASS' $top.Raw

		$clientPid = ''
		$pidDeadline = (Get-Date).AddSeconds(15)
		while((Get-Date) -lt $pidDeadline) {
			$clientPid = Get-AppPid -ProcessName $script:ClientProcessName
			if(-not [string]::IsNullOrWhiteSpace($clientPid)) {
				break
			}
			Start-Sleep -Milliseconds 500
		}
		if([string]::IsNullOrWhiteSpace($clientPid)) {
			Add-Check $checks 'entry.process' 'FAIL' ($script:ClientProcessName + ' is not running')
			return $round
		}
		$entryDone = $true
		$round.entryPid = $clientPid
		Add-Check $checks 'entry.process' 'PASS' ('pid=' + $clientPid)

		$entryScreenshot = Join-Path $script:ScreenshotRoot ('round-{0:D2}-entered.png' -f $Index)
		$shot = Save-Screenshot -Path $entryScreenshot
		$round.artifacts.entryScreenshot = $entryScreenshot
		if($shot.ExitCode -ne 0 -or -not $shot.ValidPng) {
			Add-Check $checks 'entry.screenshot' 'FAIL' ('screenshot failed: ' + $shot.StdErr.Trim())
			return $round
		}
		Add-Check $checks 'entry.screenshot' 'PASS' (Get-RelativeArtifactPath $entryScreenshot)

		$meminfoEntry = Join-Path $roundDir 'meminfo-entry.txt'
		$meminfoMain = Save-AdbText -AdbArguments @('shell', 'dumpsys', 'meminfo', $script:PackageName) -Path $meminfoEntry -TimeoutSeconds 30
		$meminfoClient = Join-Path $roundDir 'meminfo-client-entry.txt'
		$meminfoClientResult = Save-AdbText -AdbArguments @('shell', 'dumpsys', 'meminfo', $script:ClientProcessName) -Path $meminfoClient -TimeoutSeconds 30
		$round.artifacts.meminfoEntry = $meminfoEntry
		$round.artifacts.meminfoClientEntry = $meminfoClient
		if($meminfoMain.ExitCode -ne 0 -and $meminfoClientResult.ExitCode -ne 0) {
			Add-Check $checks 'meminfo.entry' 'FAIL' 'both meminfo commands failed'
		} else {
			Add-Check $checks 'meminfo.entry' 'PASS' 'captured entry memory snapshots'
		}

		if($BackgroundSeconds -gt 0) {
			$pidBeforeBackground = Get-AppPid -ProcessName $script:ClientProcessName
			$home = Invoke-Adb -AdbArguments @('shell', 'input', 'keyevent', 'KEYCODE_HOME') -AllowFailure -TimeoutSeconds 20
			if($home.ExitCode -ne 0) {
				Add-Check $checks 'background.home' 'FAIL' ('KEYCODE_HOME failed: ' + $home.StdErr.Trim())
			} else {
				Start-Sleep -Seconds 2
				$homeTop = Wait-ForNotActivity -ActivityName 'ClientActivity' -TimeoutSeconds 8
				if(Test-TopActivity -Top $homeTop -ActivityName 'ClientActivity') {
					Add-Check $checks 'background.home' 'FAIL' 'ClientActivity is still resumed after HOME'
				} else {
					Add-Check $checks 'background.home' 'PASS' ('backgrounded; top=' + $homeTop.Component)
				}
			}
			$remaining = [Math]::Max(0, $BackgroundSeconds - 2)
			if($remaining -gt 0) {
				Start-Sleep -Seconds $remaining
			}
			$resume = Invoke-Adb -AdbArguments @('shell', 'am', 'start', '-W', '--activity-reorder-to-front', '-n', $script:ClientComponent) -AllowFailure -TimeoutSeconds 60
			if($resume.ExitCode -ne 0) {
				Add-Check $checks 'background.resume' 'FAIL' ('resume command failed: ' + $resume.StdErr.Trim())
			} else {
				$resumedTop = Wait-ForActivity -ActivityName 'ClientActivity' -TimeoutSeconds 20
				if(Test-TopActivity -Top $resumedTop -ActivityName 'ClientActivity') {
					Add-Check $checks 'background.resume' 'PASS' $resumedTop.Raw
				} else {
					$raw = if($null -eq $resumedTop) { 'no activity' } else { $resumedTop.Raw }
					Add-Check $checks 'background.resume' 'FAIL' ('ClientActivity not resumed: ' + $raw)
				}
			}
			$pidAfterBackground = Get-AppPid -ProcessName $script:ClientProcessName
			if($pidBeforeBackground -and $pidAfterBackground -and $pidBeforeBackground -eq $pidAfterBackground) {
				Add-Check $checks 'background.pid' 'PASS' ('pid preserved: ' + $pidAfterBackground)
			} else {
				Add-Check $checks 'background.pid' 'FAIL' ('pid changed or missing: before={0} after={1}' -f $pidBeforeBackground, $pidAfterBackground)
			}
			$resumeScreenshot = Join-Path $script:ScreenshotRoot ('round-{0:D2}-resumed.png' -f $Index)
			$shot = Save-Screenshot -Path $resumeScreenshot
			$round.artifacts.resumeScreenshot = $resumeScreenshot
			if($shot.ExitCode -ne 0 -or -not $shot.ValidPng) {
				Add-Check $checks 'background.screenshot' 'FAIL' ('screenshot failed: ' + $shot.StdErr.Trim())
			} else {
				Add-Check $checks 'background.screenshot' 'PASS' (Get-RelativeArtifactPath $resumeScreenshot)
			}
		} else {
			Add-Check $checks 'background.resume' 'SKIPPED' 'BackgroundSeconds=0'
		}

		$soakStart = Get-Date
		$remaining = $SpectateSeconds
		$soakStopped = $false
		while($remaining -gt 0) {
			$sleepSeconds = [Math]::Min(10, $remaining)
			Start-Sleep -Seconds $sleepSeconds
			$remaining -= $sleepSeconds
			$display = Test-DisplayReady
			if(-not $display.Ready) {
				Add-Check $checks 'soak.display' 'SKIPPED' ('display became unavailable: ' + $display.Detail + '; unlock manually and rerun')
				$soakStopped = $true
				break
			}
			$currentTop = Get-TopActivity
			if(-not (Test-TopActivity -Top $currentTop -ActivityName 'ClientActivity')) {
				$raw = if($null -eq $currentTop) { 'no activity' } else { $currentTop.Raw }
				Add-Check $checks 'soak.top' 'FAIL' ('ClientActivity lost during soak: ' + $raw)
				$soakStopped = $true
				break
			}
			$currentPid = Get-AppPid -ProcessName $script:ClientProcessName
			if([string]::IsNullOrWhiteSpace($currentPid)) {
				Add-Check $checks 'soak.process' 'FAIL' ($script:ClientProcessName + ' died during soak')
				$soakStopped = $true
				break
			}
		}
		if(-not $soakStopped) {
			$actualSoak = ((Get-Date) - $soakStart).TotalSeconds
			Add-Check $checks 'soak.duration' 'PASS' ('observed {0:N1}s of {1}s' -f $actualSoak, $SpectateSeconds)
		}

		$soakScreenshot = Join-Path $script:ScreenshotRoot ('round-{0:D2}-soak.png' -f $Index)
		$shot = Save-Screenshot -Path $soakScreenshot
		$round.artifacts.soakScreenshot = $soakScreenshot
		if($shot.ExitCode -ne 0 -or -not $shot.ValidPng) {
			Add-Check $checks 'soak.screenshot' 'FAIL' ('screenshot failed: ' + $shot.StdErr.Trim())
		} else {
			Add-Check $checks 'soak.screenshot' 'PASS' (Get-RelativeArtifactPath $soakScreenshot)
		}

		$meminfoEnd = Join-Path $roundDir 'meminfo-end.txt'
		$meminfoEndResult = Save-AdbText -AdbArguments @('shell', 'dumpsys', 'meminfo', $script:PackageName) -Path $meminfoEnd -TimeoutSeconds 30
		$meminfoClientEnd = Join-Path $roundDir 'meminfo-client-end.txt'
		$meminfoClientEndResult = Save-AdbText -AdbArguments @('shell', 'dumpsys', 'meminfo', $script:ClientProcessName) -Path $meminfoClientEnd -TimeoutSeconds 30
		$round.artifacts.meminfoEnd = $meminfoEnd
		$round.artifacts.meminfoClientEnd = $meminfoClientEnd
		if($meminfoEndResult.ExitCode -ne 0 -and $meminfoClientEndResult.ExitCode -ne 0) {
			Add-Check $checks 'meminfo.end' 'FAIL' 'both meminfo end commands failed'
		} else {
			Add-Check $checks 'meminfo.end' 'PASS' 'captured end memory snapshots'
		}

		$gfxinfo = Join-Path $roundDir 'gfxinfo.txt'
		$gfxinfoResult = Save-AdbText -AdbArguments @('shell', 'dumpsys', 'gfxinfo', $script:PackageName) -Path $gfxinfo -TimeoutSeconds 30
		$round.artifacts.gfxinfo = $gfxinfo
		if($gfxinfoResult.ExitCode -ne 0) {
			Add-Check $checks 'gfxinfo' 'FAIL' ('gfxinfo failed: ' + $gfxinfoResult.StdErr.Trim())
		} else {
			Add-Check $checks 'gfxinfo' 'PASS' (Get-RelativeArtifactPath $gfxinfo)
		}

		if($ExitMode -eq 'Manual') {
			$promptOk = Read-ManualPrompt 'On the device, leave the spectator view and return to the lobby normally. Press Enter after LobbyActivity is visible.'
			if(-not $promptOk) {
				Add-Check $checks 'exit.lobbyReturn' 'SKIPPED' 'manual prompt unavailable'
			} else {
				$lobbyTop = Wait-ForActivity -ActivityName 'LobbyActivity' -TimeoutSeconds $ExitTimeoutSeconds
				if(Test-TopActivity -Top $lobbyTop -ActivityName 'LobbyActivity') {
					Add-Check $checks 'exit.lobbyReturn' 'PASS' $lobbyTop.Raw
					$afterExitScreenshot = Join-Path $script:ScreenshotRoot ('round-{0:D2}-after-exit.png' -f $Index)
					$shot = Save-Screenshot -Path $afterExitScreenshot
					$round.artifacts.afterExitScreenshot = $afterExitScreenshot
					if($shot.ExitCode -ne 0 -or -not $shot.ValidPng) {
						Add-Check $checks 'exit.screenshot' 'FAIL' ('screenshot failed: ' + $shot.StdErr.Trim())
					} else {
						Add-Check $checks 'exit.screenshot' 'PASS' (Get-RelativeArtifactPath $afterExitScreenshot)
					}
				} else {
					$raw = if($null -eq $lobbyTop) { 'no activity' } else { $lobbyTop.Raw }
					Add-Check $checks 'exit.lobbyReturn' 'FAIL' ('LobbyActivity not resumed: ' + $raw)
				}
			}
		}

		$forceStop = Invoke-Adb -AdbArguments @('shell', 'am', 'force-stop', $script:PackageName) -AllowFailure -TimeoutSeconds 20
		if($forceStop.ExitCode -ne 0) {
			Add-Check $checks 'exit.forceStop' 'FAIL' ('force-stop failed: ' + $forceStop.StdErr.Trim())
		} else {
			$clientGone = Test-ProcessGone -ProcessName $script:ClientProcessName
			$mainGone = Test-ProcessGone -ProcessName $script:PackageName
			if($clientGone -and $mainGone) {
				Add-Check $checks 'exit.forceStop' 'PASS' 'package processes are gone'
			} else {
				Add-Check $checks 'exit.forceStop' 'FAIL' ('processes still present: clientGone={0} mainGone={1}' -f $clientGone, $mainGone)
			}
		}

		if($ExitMode -ne 'Manual') {
			$afterExitScreenshot = Join-Path $script:ScreenshotRoot ('round-{0:D2}-after-exit.png' -f $Index)
			$shot = Save-Screenshot -Path $afterExitScreenshot
			$round.artifacts.afterExitScreenshot = $afterExitScreenshot
			if($shot.ExitCode -ne 0 -or -not $shot.ValidPng) {
				Add-Check $checks 'exit.screenshot' 'FAIL' ('screenshot failed: ' + $shot.StdErr.Trim())
			} else {
				Add-Check $checks 'exit.screenshot' 'PASS' (Get-RelativeArtifactPath $afterExitScreenshot)
			}
		}
	} catch {
		Add-Check $checks 'round.exception' 'FAIL' $_.Exception.Message
	} finally {
		if($script:DeviceUsable) {
			$cleanup = Invoke-Adb -AdbArguments @('shell', 'am', 'force-stop', $script:PackageName) -AllowFailure -Quiet
			Add-Check $checks 'cleanup.forceStop' $(if($cleanup.ExitCode -eq 0) { 'PASS' } else { 'FAIL' }) $(if($cleanup.ExitCode -eq 0) { 'package stopped' } else { $cleanup.StdErr.Trim() })
		}

		$logcat = Join-Path $roundDir 'logcat.txt'
		$crashBuffer = Join-Path $roundDir 'crash-buffer.txt'
		$logcatResult = Save-AdbText -AdbArguments @('logcat', '-d', '-v', 'threadtime', '-b', 'main,system,crash') -Path $logcat -TimeoutSeconds 60
		$crashResult = Save-AdbText -AdbArguments @('logcat', '-d', '-v', 'threadtime', '-b', 'crash') -Path $crashBuffer -TimeoutSeconds 30
		$round.artifacts.logcat = $logcat
		$round.artifacts.crashBuffer = $crashBuffer
		if($logcatResult.ExitCode -ne 0) {
			Add-Check $checks 'logcat.dump' 'FAIL' ('logcat dump failed: ' + $logcatResult.StdErr.Trim())
		} else {
			Add-Check $checks 'logcat.dump' 'PASS' (Get-RelativeArtifactPath $logcat)
		}
		if($crashResult.ExitCode -ne 0) {
			Add-Check $checks 'crashBuffer.dump' 'FAIL' ('crash buffer dump failed: ' + $crashResult.StdErr.Trim())
		} else {
			Add-Check $checks 'crashBuffer.dump' 'PASS' (Get-RelativeArtifactPath $crashBuffer)
		}

		$after = Save-AdbText -AdbArguments @('shell', 'dumpsys', 'activity', 'exit-info', $script:PackageName) -Path $exitInfoAfter -TimeoutSeconds 30
		if($after.ExitCode -eq 0) {
			$round.artifacts.exitInfoAfter = $exitInfoAfter
		}

		$crashEvidence = New-List
		$anrEvidence = New-List
		foreach($path in @($logcat, $crashBuffer)) {
			foreach($entry in Find-LogcatEvidence -Path $path -Kind 'crash') {
				$crashEvidence.Add($entry) | Out-Null
			}
			foreach($entry in Find-LogcatEvidence -Path $path -Kind 'anr') {
				$anrEvidence.Add($entry) | Out-Null
			}
		}

		if((Get-ExitInfoReasonCounts -Path $exitInfoBefore).Available -and (Get-ExitInfoReasonCounts -Path $exitInfoAfter).Available) {
			$beforeCounts = Get-ExitInfoReasonCounts -Path $exitInfoBefore
			$afterCounts = Get-ExitInfoReasonCounts -Path $exitInfoAfter
			if($afterCounts.Crash -gt $beforeCounts.Crash) {
				$crashEvidence.Add(('exit-info REASON_CRASH count increased: {0} -> {1}' -f $beforeCounts.Crash, $afterCounts.Crash)) | Out-Null
			}
			if($afterCounts.Anr -gt $beforeCounts.Anr) {
				$anrEvidence.Add(('exit-info REASON_ANR count increased: {0} -> {1}' -f $beforeCounts.Anr, $afterCounts.Anr)) | Out-Null
			}
		}

		$round.crashEvidence = $crashEvidence
		$round.anrEvidence = $anrEvidence
		if($crashEvidence.Count -gt 0) {
			Add-Check $checks 'crash.scan' 'FAIL' ('crash evidence: ' + $crashEvidence[0])
		} else {
			Add-Check $checks 'crash.scan' 'PASS' 'no app crash evidence in logcat'
		}
		if($anrEvidence.Count -gt 0) {
			Add-Check $checks 'anr.scan' 'FAIL' ('ANR evidence: ' + $anrEvidence[0])
		} else {
			Add-Check $checks 'anr.scan' 'PASS' 'no app ANR evidence in logcat'
		}

		$round.finishedAt = (Get-Date).ToString('o')
		$round.durationSeconds = [Math]::Round(((Get-Date) - $roundStart).TotalSeconds, 1)
		$round.status = Get-CheckWorstStatus -Checks $checks
		if(-not $entryDone -and $round.status -eq 'PASS') {
			$round.status = 'SKIPPED'
		}
	}
	return $round
}

function New-RunDirectory {
	$base = Resolve-WorkspacePath -Path $OutputRoot
	New-Item -ItemType Directory -Force -Path $base | Out-Null
	$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
	$candidate = Join-Path $base ('gate-' + $stamp)
	$suffix = 2
	while(Test-Path -LiteralPath $candidate) {
		$candidate = Join-Path $base ('gate-{0}-{1}' -f $stamp, $suffix)
		$suffix++
	}
	New-Item -ItemType Directory -Force -Path $candidate | Out-Null
	return $candidate
}

function Write-Summary {
	$script:Run.finishedAt = (Get-Date).ToString('o')
	$script:Run.artifacts.summaryJson = $script:JsonPath
	$script:Run.artifacts.summaryMarkdown = $script:MdPath
	$json = $script:Run | ConvertTo-Json -Depth 50
	Write-Utf8File -Path $script:JsonPath -Text ($json + "`r`n")

	$builder = New-Object System.Text.StringBuilder
	Add-MdLine $builder '# Android real-device gate'
	Add-MdLine $builder ''
	Add-MdLine $builder ('- Overall: **{0}**' -f $script:Run.status)
	Add-MdLine $builder ('- Evidence level: {0}' -f $script:Run.evidenceLevel)
	Add-MdLine $builder ('- Started: {0}' -f $script:Run.startedAt)
	Add-MdLine $builder ('- Finished: {0}' -f $script:Run.finishedAt)
	Add-MdLine $builder ('- Device: {0}' -f $script:Run.parameters.serial)
	Add-MdLine $builder ('- APK: {0}' -f $script:Run.parameters.apkPath)
	Add-MdLine $builder ('- Server: {0}' -f $script:Run.parameters.serverAddress)
	Add-MdLine $builder ('- Cycles: {0}' -f $script:Run.parameters.cycles)
	Add-MdLine $builder ('- Spectate seconds per round: {0}' -f $script:Run.parameters.spectateSeconds)
	Add-MdLine $builder ('- Background seconds per round: {0}' -f $script:Run.parameters.backgroundSeconds)
	Add-MdLine $builder ('- Entry mode: {0}' -f $script:Run.parameters.entryMode)
	Add-MdLine $builder ('- Exit mode: {0}' -f $script:Run.parameters.exitMode)
	Add-MdLine $builder ('- Dry run: {0}' -f $script:Run.dryRun)
	Add-MdLine $builder ''

	Add-MdLine $builder '## Preflight'
	Add-MdLine $builder ''
	Add-MdLine $builder '| Check | Status | Detail |'
	Add-MdLine $builder '|---|---|---|'
	foreach($check in $script:Run.preflight) {
		Add-MdLine $builder ('| {0} | {1} | {2} |' -f (Format-MdCell $check.name), $check.status, (Format-MdCell $check.detail))
	}
	Add-MdLine $builder ''

	Add-MdLine $builder '## Rounds'
	Add-MdLine $builder ''
	if($script:Run.rounds.Count -eq 0) {
		Add-MdLine $builder 'No round was executed.'
	} else {
		Add-MdLine $builder '| Round | Status | Entry | Background | Soak | Exit | Crash | ANR |'
		Add-MdLine $builder '|---|---|---|---|---|---|---|---|'
		foreach($round in $script:Run.rounds) {
			$entryStatus = Get-PrefixCheckStatus -Checks $round.checks -Prefix 'entry.'
			$backgroundStatus = Get-PrefixCheckStatus -Checks $round.checks -Prefix 'background.'
			$soakStatus = Get-PrefixCheckStatus -Checks $round.checks -Prefix 'soak.'
			$exitStatus = Get-PrefixCheckStatus -Checks $round.checks -Prefix 'exit.'
			$crashStatus = Get-FirstCheckStatus -Checks $round.checks -Name 'crash.scan'
			$anrStatus = Get-FirstCheckStatus -Checks $round.checks -Name 'anr.scan'
			Add-MdLine $builder ('| {0} | {1} | {2} | {3} | {4} | {5} | {6} | {7} |' -f $round.index, $round.status, $entryStatus, $backgroundStatus, $soakStatus, $exitStatus, $crashStatus, $anrStatus)
		}
		Add-MdLine $builder ''
		foreach($round in $script:Run.rounds) {
			Add-MdLine $builder ('### Round {0}' -f $round.index)
			Add-MdLine $builder ('- Status: **{0}**' -f $round.status)
			if($null -ne $round.durationSeconds) {
				Add-MdLine $builder ('- Duration: {0}s' -f $round.durationSeconds)
			} else {
				Add-MdLine $builder '- Duration: not measured'
			}
			if($round.artifacts.directory) {
				Add-MdLine $builder ('- Directory: `{0}`' -f (Get-RelativeArtifactPath $round.artifacts.directory))
			}
			foreach($check in $round.checks) {
				Add-MdLine $builder ('- {0}: **{1}** - {2}' -f $check.name, $check.status, (Format-MdCell $check.detail))
			}
			Add-MdLine $builder ''
		}
	}

	Add-MdLine $builder '## Scenario Coverage'
	Add-MdLine $builder ''
	Add-MdLine $builder '| Scenario | Status | Detail |'
	Add-MdLine $builder '|---|---|---|'
	foreach($scenario in $script:Run.scenarios) {
		Add-MdLine $builder ('| {0} | {1} | {2} |' -f (Format-MdCell $scenario.name), $scenario.status, (Format-MdCell $scenario.detail))
	}
	Add-MdLine $builder ''

	Add-MdLine $builder '## Artifacts'
	Add-MdLine $builder ''
	Add-MdLine $builder ('- Summary JSON: `{0}`' -f (Get-RelativeArtifactPath $script:JsonPath))
	Add-MdLine $builder ('- Summary Markdown: `{0}`' -f (Get-RelativeArtifactPath $script:MdPath))
	Add-MdLine $builder ('- Run log: `{0}`' -f (Get-RelativeArtifactPath $script:RunLogPath))
	Add-MdLine $builder ('- Screenshots: `{0}`' -f (Get-RelativeArtifactPath $script:ScreenshotRoot))
	Add-MdLine $builder ('- Rounds: `{0}`' -f (Get-RelativeArtifactPath $script:RoundsDir))
	Add-MdLine $builder ''

	Add-MdLine $builder '## Manual Steps'
	Add-MdLine $builder ''
	Add-MdLine $builder '### Lock screen recovery'
	Add-MdLine $builder ''
	Add-MdLine $builder 'This script never wakes or unlocks the device. It never calls `wm dismiss-keyguard` or `input keyevent 82`. If the display is off or the keyguard is showing, unlock the device manually and rerun. For a long soak, disable screen timeout or keep the device awake manually before starting.'
	Add-MdLine $builder ''
	if($IncludeWeakNetworkHint) {
		Add-MdLine $builder '### Weak network / offline empty state'
		Add-MdLine $builder ''
		Add-MdLine $builder 'This is a manual-only check and is reported as SKIPPED, not PASS.'
		Add-MdLine $builder ''
		Add-MdLine $builder '1. On the device, enable airplane mode or disable Wi-Fi/mobile data manually.'
		Add-MdLine $builder '2. Return to the lobby and wait at least 15 seconds.'
		Add-MdLine $builder '3. Capture the empty/error state and check that the app does not crash or hang.'
		Add-MdLine $builder '4. Restore the original network settings manually.'
		Add-MdLine $builder '5. Confirm the lobby can refresh and reconnect after network restoration.'
		Add-MdLine $builder ''
	}
	Add-MdLine $builder '### Normal in-app exit'
	Add-MdLine $builder ''
	Add-MdLine $builder 'Default `-ExitMode ForceStop` is an abrupt cleanup and does not prove the HUD quit path returns to the lobby. Use `-ExitMode Manual` when the release gate must verify a normal return to `LobbyActivity`.'
	Add-MdLine $builder ''

	Add-MdLine $builder '## Known Limits'
	Add-MdLine $builder ''
	Add-MdLine $builder '- Real physical device only. Emulators are rejected as SKIPPED.'
	Add-MdLine $builder '- Entry requires explicit coordinates or `-Manual`; there is no OCR or UI-text inference.'
	Add-MdLine $builder '- Default exit is force-stop. Normal HUD exit requires `-ExitMode Manual`.'
	Add-MdLine $builder '- gfxinfo output is evidence only; no frame-rate or jank threshold is enforced.'
	Add-MdLine $builder '- Crash/ANR detection scans logcat and exit-info for the app package; it cannot prove the absence of all native defects.'
	Add-MdLine $builder '- Screenshots are evidence, not automated visual acceptance.'
	Add-MdLine $builder '- Weak network and lock-screen recovery remain manual steps.'
	Add-MdLine $builder ''
	Add-MdLine $builder ('Generated by `scripts/mobile/Invoke-AndroidSpectatorGate.ps1` at {0}.' -f (Get-Date).ToString('o'))
	Write-Utf8File -Path $script:MdPath -Text $builder.ToString()
}

function Invoke-RealGate {
	$preflight = Invoke-Preflight
	if(-not $preflight.Ok) {
		$script:Run.status = $preflight.Status
		Add-Scenario 'continuous-enter-exit' $preflight.Status 'preflight did not allow rounds'
		Add-Scenario 'background-resume' $preflight.Status 'preflight did not allow rounds'
		Add-Scenario 'long-spectate' $preflight.Status 'preflight did not allow rounds'
		Add-Scenario 'weak-network-empty' 'SKIPPED' 'manual-only; not executed'
		if($preflight.Status -eq 'FAIL') {
			return 1
		}
		return 2
	}

	for($index = 1; $index -le $Cycles; $index++) {
		Add-RunLog ('Starting round {0}/{1}' -f $index, $Cycles)
		$round = Invoke-GateRound -Index $index
		$script:Run.rounds.Add($round) | Out-Null
		Add-RunLog ('Round {0} status: {1}' -f $index, $round.status)
	}

	$roundStatuses = New-List
	$backgroundStatuses = New-List
	$soakStatuses = New-List
	foreach($round in $script:Run.rounds) {
		$roundStatuses.Add($round.status) | Out-Null
		$background = Get-PrefixCheckStatus -Checks $round.checks -Prefix 'background.'
		$backgroundStatuses.Add($background) | Out-Null
		$soak = Get-PrefixCheckStatus -Checks $round.checks -Prefix 'soak.'
		$soakStatuses.Add($soak) | Out-Null
	}
	$cycleStatus = Get-WorstStatus -Statuses $roundStatuses.ToArray()
	$backgroundStatus = Get-WorstStatus -Statuses $backgroundStatuses.ToArray()
	$soakStatus = Get-WorstStatus -Statuses $soakStatuses.ToArray()
	Add-Scenario 'continuous-enter-exit' $cycleStatus ('{0} round(s)' -f $script:Run.rounds.Count)
	Add-Scenario 'background-resume' $backgroundStatus ('BackgroundSeconds={0}' -f $BackgroundSeconds)
	Add-Scenario 'long-spectate' $soakStatus ('SpectateSeconds={0}' -f $SpectateSeconds)
	if($IncludeWeakNetworkHint) {
		Add-Scenario 'weak-network-empty' 'SKIPPED' 'manual-only hint; not counted in automated result'
	} else {
		Add-Scenario 'weak-network-empty' 'SKIPPED' 'not requested'
	}

	$script:Run.status = $cycleStatus
	if($script:EntryMode -eq 'manual' -or $ExitMode -eq 'Manual') {
		$script:Run.evidenceLevel = 'manual-assisted'
	} else {
		$script:Run.evidenceLevel = 'automated'
	}
	if($cycleStatus -eq 'PASS') {
		return 0
	}
	if($cycleStatus -eq 'FAIL') {
		return 1
	}
	return 2
}

$script:RunDir = New-RunDirectory
$script:RunLogPath = Join-Path $script:RunDir 'run.log'
$script:JsonPath = Join-Path $script:RunDir 'summary.json'
$script:MdPath = Join-Path $script:RunDir 'summary.md'
$script:RoundsDir = Join-Path $script:RunDir 'rounds'
New-Item -ItemType Directory -Force -Path $script:RoundsDir | Out-Null
if([IO.Path]::IsPathRooted($ScreenshotDir)) {
	$script:ScreenshotRoot = [IO.Path]::GetFullPath($ScreenshotDir)
} else {
	$script:ScreenshotRoot = Join-Path $script:RunDir $ScreenshotDir
}
New-Item -ItemType Directory -Force -Path $script:ScreenshotRoot | Out-Null
$script:AdbPath = Resolve-AdbPath -Candidate $script:AdbParameter
$script:ApkPath = Resolve-WorkspacePath -Path $Apk

$script:Run = [ordered]@{
	schemaVersion = 1
	tool = 'scripts/mobile/Invoke-AndroidSpectatorGate.ps1'
	startedAt = (Get-Date).ToString('o')
	finishedAt = $null
	status = 'PENDING'
	dryRun = [bool]$DryRun
	manual = [bool]$Manual
	evidenceLevel = if($DryRun) { 'dry-run' } elseif($Manual -or $ExitMode -eq 'Manual') { 'manual-assisted' } else { 'automated' }
	parameters = [ordered]@{
		serial = $Serial
		adb = $script:AdbParameter
		apk = $Apk
		apkPath = $script:ApkPath
		serverAddress = $ServerAddress
		cycles = $Cycles
		spectateSeconds = $SpectateSeconds
		screenshotDir = $script:ScreenshotRoot
		enterX = $EnterX
		enterY = $EnterY
		backgroundSeconds = $BackgroundSeconds
		launchTimeoutSeconds = $LaunchTimeoutSeconds
		manualTimeoutSeconds = $ManualTimeoutSeconds
		lobbySettleSeconds = $LobbySettleSeconds
		exitTimeoutSeconds = $ExitTimeoutSeconds
		exitMode = $ExitMode
		skipInstall = [bool]$SkipInstall
		includeWeakNetworkHint = [bool]$IncludeWeakNetworkHint
		entryMode = $script:EntryMode
	}
	device = $null
	preflight = New-List
	rounds = New-List
	scenarios = New-List
	errors = New-List
	artifacts = [ordered]@{
		runDir = $script:RunDir
		summaryJson = $script:JsonPath
		summaryMarkdown = $script:MdPath
		runLog = $script:RunLogPath
		screenshots = $script:ScreenshotRoot
		rounds = $script:RoundsDir
	}
}

$script:Run.parameters.entryMode = $script:EntryMode
if([string]::IsNullOrWhiteSpace($script:AdbParameter)) {
	$script:AdbPath = $null
} elseif($null -eq $script:AdbPath) {
	$script:AdbPath = $script:AdbParameter
}

Add-RunLog ('Gate run directory: ' + $script:RunDir)
Add-RunLog ('Repository: ' + $script:RepoRoot)
$gitHead = Invoke-NativeText -FilePath 'git.exe' -Arguments @('rev-parse', 'HEAD') -TimeoutSeconds 10 -Quiet
if($gitHead.ExitCode -eq 0) {
	$script:Run.parameters.gitHead = $gitHead.StdOut.Trim()
}
$gitBranch = Invoke-NativeText -FilePath 'git.exe' -Arguments @('branch', '--show-current') -TimeoutSeconds 10 -Quiet
if($gitBranch.ExitCode -eq 0) {
	$script:Run.parameters.gitBranch = $gitBranch.StdOut.Trim()
}

$exitCode = 0
try {
	if($DryRun) {
		$script:EntryMode = if($EnterX -ge 0 -and $EnterY -ge 0) { 'coordinates' } elseif($Manual) { 'manual' } else { 'none' }
		$script:Run.parameters.entryMode = $script:EntryMode
		Invoke-DryRun
		$exitCode = 0
	} else {
		$exitCode = Invoke-RealGate
	}
} catch {
	$message = $_.Exception.Message
	$script:Run.errors.Add($message) | Out-Null
	Add-RunLog ('FATAL: ' + $message)
	if($script:Run.status -ne 'SKIPPED') {
		$script:Run.status = 'FAIL'
	}
	$exitCode = 1
} finally {
	if($script:Run.status -eq 'PENDING') {
		$script:Run.status = 'SKIPPED'
		$exitCode = 2
	}
	if($null -ne $script:DeviceInfo) {
		$script:Run.device = $script:DeviceInfo
	}
	try {
		Write-Summary
		Write-Host ''
		Write-Host ('Overall: ' + $script:Run.status) -ForegroundColor $(if($script:Run.status -eq 'PASS') { 'Green' } elseif($script:Run.status -eq 'FAIL') { 'Red' } else { 'Yellow' })
		Write-Host ('Summary JSON: ' + $script:JsonPath)
		Write-Host ('Summary Markdown: ' + $script:MdPath)
	} catch {
		Write-Host ('Failed to write summary: ' + $_.Exception.Message) -ForegroundColor Red
		$exitCode = 1
	}
}
exit $exitCode
