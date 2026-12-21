# 把本地 HarmonyOS 签名材料写入 GitHub 仓库 Secrets（需要本机 gh 已登录）。
# 只打印 secret 名称，不把密码 / 私钥回显到终端；未传 -KeyPassword 时 build 脚本回退用 store 密码。
[CmdletBinding()]
param(
	[Parameter(Mandatory = $true)][string]$StoreFile,
	[Parameter(Mandatory = $true)][string]$CertFile,
	[Parameter(Mandatory = $true)][string]$ProfileFile,
	[Parameter(Mandatory = $true)][string]$StorePassword,
	[Parameter(Mandatory = $true)][string]$KeyAlias,
	[string]$KeyPassword = '',
	[string]$Repo = '',
	[switch]$DryRun
)

$ErrorActionPreference = 'Stop'

foreach($file in $StoreFile, $CertFile, $ProfileFile) {
	if(-not (Test-Path -LiteralPath $file)) {
		throw "Signing material not found: $file"
	}
}

$repoArgs = if([string]::IsNullOrWhiteSpace($Repo)) { @() } else { @('--repo', $Repo) }

function Set-HarmonySecret([string]$Name, [string]$Value) {
	if($DryRun) {
		Write-Host "would set $Name (gh secret set $Name)"
		return
	}
	$Value | & gh secret set $Name @repoArgs
	if($LASTEXITCODE -ne 0) {
		throw "gh secret set $Name failed with exit code $LASTEXITCODE"
	}
	Write-Host "set $Name"
}

Set-HarmonySecret 'HARMONY_STORE_BASE64' ([Convert]::ToBase64String([IO.File]::ReadAllBytes($StoreFile)))
Set-HarmonySecret 'HARMONY_CERT_BASE64' ([Convert]::ToBase64String([IO.File]::ReadAllBytes($CertFile)))
Set-HarmonySecret 'HARMONY_PROFILE_BASE64' ([Convert]::ToBase64String([IO.File]::ReadAllBytes($ProfileFile)))
Set-HarmonySecret 'HARMONY_STORE_PASSWORD' $StorePassword
Set-HarmonySecret 'HARMONY_KEY_ALIAS' $KeyAlias
if(-not [string]::IsNullOrWhiteSpace($KeyPassword)) {
	Set-HarmonySecret 'HARMONY_KEY_PASSWORD' $KeyPassword
}

Write-Host 'HarmonyOS signing secrets prepared. Profile 类型决定可安装范围：调试 Profile 需列设备 UDID（证书 180 天，未实名 14 天）；指定设备发布 Profile 需列 UDID（版本 90 天有效）；设备列表为空的发布 Profile 只能走 AppGallery 分发，不能本地侧载。'
