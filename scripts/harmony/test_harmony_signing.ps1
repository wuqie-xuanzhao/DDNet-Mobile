$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'HarmonySigning.ps1')

$failures = 0
function Assert-Equal($Expected, $Actual, [string]$Message) {
	if($Expected -ne $Actual) {
		Write-Host "FAIL: $Message (expected '$Expected', got '$Actual')"
		$script:failures++
	}
}

$complete = @{
	HARMONY_STORE_FILE = 'store.p12'
	HARMONY_STORE_PASSWORD = 'store-password'
	HARMONY_KEY_ALIAS = 'ddnet'
	HARMONY_CERT_FILE = 'cert.cer'
	HARMONY_PROFILE_FILE = 'profile.p7b'
	HARMONY_KEY_PASSWORD = 'key-password'
}
$state = Resolve-HarmonySigning -Values $complete
Assert-Equal $true $state.SignRequested 'complete signing variables request signing'
Assert-Equal $true $state.IndependentKeyPassword 'independent key password is detected'
Assert-Equal 'key-password' $state.Signing['HARMONY_KEY_PASSWORD'] 'independent key password is preserved'
Assert-Equal 0 $state.MissingVars.Count 'no signing variables are missing'

$fallback = $complete.Clone()
$fallback.Remove('HARMONY_KEY_PASSWORD')
$state = Resolve-HarmonySigning -Values $fallback
Assert-Equal $false $state.IndependentKeyPassword 'missing key password falls back to store password'
Assert-Equal 'store-password' $state.Signing['HARMONY_KEY_PASSWORD'] 'fallback key password uses store password'
Assert-Equal $true $state.SignRequested 'store password fallback still requests signing'

$missing = $complete.Clone()
$missing.Remove('HARMONY_CERT_FILE')
$state = Resolve-HarmonySigning -Values $missing
Assert-Equal $false $state.SignRequested 'missing required variable disables signing'
Assert-Equal 1 $state.MissingVars.Count 'missing required variable is reported'
Assert-Equal 'HARMONY_CERT_FILE' $state.MissingVars[0] 'missing variable name is reported'

$state = Resolve-HarmonySigning -Values $complete -SkipSigning
Assert-Equal $false $state.SignRequested '-SkipSigning disables signing'

Assert-Equal 'DDNet-mobile-harmony.hap' (Get-HarmonyHapFileName -Signed $true) 'signed HAP keeps the plain release name'
Assert-Equal 'DDNet-mobile-harmony-unsigned.hap' (Get-HarmonyHapFileName -Signed $false) 'unsigned HAP is named with the -unsigned suffix'
Assert-Equal 'DDNet-mobile-harmony-unsigned.hap' (Get-HarmonyHapFileName) 'default HAP name is unsigned'

if($failures -ne 0) {
	throw "$failures HarmonyOS signing test(s) failed"
}
Write-Host 'HarmonyOS signing tests passed.'
