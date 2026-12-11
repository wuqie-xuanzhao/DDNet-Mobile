function Resolve-HarmonySigning {
	[CmdletBinding()]
	param(
		[hashtable]$Values = @{},
		[switch]$SkipSigning
	)

	$requiredVars = 'HARMONY_STORE_FILE', 'HARMONY_STORE_PASSWORD', 'HARMONY_KEY_ALIAS', 'HARMONY_CERT_FILE', 'HARMONY_PROFILE_FILE'
	$signing = @{}
	foreach($name in $requiredVars) {
		$value = $Values[$name]
		if(-not [string]::IsNullOrWhiteSpace($value)) {
			$signing[$name] = $value
		}
	}

	$keyPassword = $Values['HARMONY_KEY_PASSWORD']
	$independentKeyPassword = -not [string]::IsNullOrWhiteSpace($keyPassword)
	if(-not $independentKeyPassword) {
		$keyPassword = $signing['HARMONY_STORE_PASSWORD']
	}
	if(-not [string]::IsNullOrWhiteSpace($keyPassword)) {
		$signing['HARMONY_KEY_PASSWORD'] = $keyPassword
	}

	$missingVars = @($requiredVars | Where-Object { -not $signing.ContainsKey($_) })
	$signRequested = -not $SkipSigning -and $missingVars.Count -eq 0

	[pscustomobject]@{
		Signing = $signing
		SignRequested = $signRequested
		MissingVars = $missingVars
		IndependentKeyPassword = $independentKeyPassword
	}
}
