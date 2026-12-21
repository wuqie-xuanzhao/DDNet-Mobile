function Resolve-MobileVersionName {
	param(
		[Parameter(Mandatory = $true)]
		[string]$VersionName
	)
	if([string]::IsNullOrWhiteSpace($VersionName)) {
		throw 'Version name must not be empty.'
	}
	$value = $VersionName.Trim()
	if($value -match '^[vV]') {
		$value = $value.Substring(1)
	}
	return $value
}

function Get-MobileVersionCode {
	param(
		[Parameter(Mandatory = $true)]
		[string]$VersionName
	)
	$value = Resolve-MobileVersionName $VersionName
	$match = [regex]::Match($value, '^(?<major>0|[1-9][0-9]*)\.(?<minor>0|[1-9][0-9]*)(?:\.(?<patch>0|[1-9][0-9]*))?(?:-(?<pre>[0-9A-Za-z.-]+))?(?:\+[0-9A-Za-z.-]+)?$')
	if(-not $match.Success) {
		throw "Invalid version name '$VersionName'. Expected semantic version such as 0.4.1, 0.4.2 or 0.4.2-preview.1."
	}

	[long]$major = $match.Groups['major'].Value
	[long]$minor = $match.Groups['minor'].Value
	[long]$patch = if($match.Groups['patch'].Success) { [long]$match.Groups['patch'].Value } else { 0L }
	if($minor -gt 99 -or $patch -gt 99) {
		throw "Unsupported version '$VersionName': minor and patch must be 0..99."
	}

	# Reserve the suffix range for prerelease ordering: prerelease <= 499, final = 500.
	# This keeps 0.4.1-preview.1 < 0.4.1 and lets patch releases (0.4.1, 0.4.2)
	# share one day without relying on the build date.
	[long]$suffix = 500L
	if($match.Groups['pre'].Success) {
		$pre = $match.Groups['pre'].Value
		$sequenceMatch = [regex]::Match($pre, '([0-9]+)$')
		$suffix = if($sequenceMatch.Success) { [long]$sequenceMatch.Groups[1].Value } else { 1L }
		if($suffix -lt 0 -or $suffix -gt 499) {
			throw "Unsupported prerelease '$pre': trailing sequence must be 0..499."
		}
	}

	# 1_000_000_000 is above the historical date-based codes (e.g. 202612211),
	# so changing to semantic codes does not break upgrades from v0.4.0/v0.4.1.
	[long]$code = 1000000000L + $major * 10000000L + $minor * 100000L + $patch * 1000L + $suffix
	if($code -gt 2100000000L) {
		throw "Version code $code for '$VersionName' exceeds Android's 2,100,000,000 limit."
	}
	return [int]$code
}

function Resolve-MobileVersionCode {
	param(
		[Parameter(Mandatory = $true)]
		[string]$VersionName
	)
	$override = [Environment]::GetEnvironmentVariable('DDNET_VERSION_CODE')
	if(-not [string]::IsNullOrWhiteSpace($override)) {
		$parsed = 0
		if(-not [int]::TryParse($override.Trim(), [ref]$parsed) -or $parsed -le 0 -or $parsed -gt 2100000000) {
			throw "DDNET_VERSION_CODE must be a positive integer <= 2100000000, got '$override'."
		}
		return $parsed
	}
	return Get-MobileVersionCode $VersionName
}
