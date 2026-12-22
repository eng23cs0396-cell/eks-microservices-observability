<#
.SYNOPSIS
    Exports active AWS CLI credentials (including `aws login` sessions) into the current PowerShell session for Terraform.
.EXAMPLE
    . .\scripts\export-aws-env.ps1
#>
$ErrorActionPreference = "Stop"

$credsJson = aws configure export-credentials --format process 2>&1
if ($LASTEXITCODE -ne 0) {
    throw "Failed to export AWS credentials: $credsJson"
}

$creds = $credsJson | ConvertFrom-Json
$env:AWS_ACCESS_KEY_ID = $creds.AccessKeyId
$env:AWS_SECRET_ACCESS_KEY = $creds.SecretAccessKey
if ($creds.SessionToken) {
    $env:AWS_SESSION_TOKEN = $creds.SessionToken
}

$region = (aws configure get region 2>$null)
if (-not [string]::IsNullOrWhiteSpace($region)) {
    $env:AWS_REGION = $region.Trim()
}

Write-Host "Exported AWS credentials into current session (region: $env:AWS_REGION)."
