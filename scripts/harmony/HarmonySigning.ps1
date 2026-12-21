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

# 发布产物文件名直接承载签名状态，release 下载表据此区分已签名 / 未签名 HAP。
function Get-HarmonyHapFileName {
	[CmdletBinding()]
	param(
		[bool]$Signed = $false
	)

	if($Signed) {
		return 'DDNet-mobile-harmony.hap'
	}
	return 'DDNet-mobile-harmony-unsigned.hap'
}
