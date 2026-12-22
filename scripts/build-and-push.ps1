<#
.SYNOPSIS
    Builds the wishlist-service Docker image, authenticates with Amazon ECR, and pushes the tagged image.
#>
[CmdletBinding()]
param(
    [string]$Region = "",
    [string]$RepositoryName = "wishlist-service",
    [string]$Tag = "v1"
)

$ErrorActionPreference = "Stop"

# Refresh PATH in case tools were installed recently
$env:Path = [System.Environment]::GetEnvironmentVariable("Path", "Machine") + ";" + [System.Environment]::GetEnvironmentVariable("Path", "User")

if ([string]::IsNullOrWhiteSpace($Region)) {
    $Region = (aws configure get region 2>$null)
    if ([string]::IsNullOrWhiteSpace($Region)) {
        $Region = "ap-southeast-2"
    }
}

$AccountId = (aws sts get-caller-identity --query Account --output text).Trim()
if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($AccountId)) {
    throw "Failed to resolve AWS account ID. Ensure AWS CLI credentials are configured."
}

$Registry = "$AccountId.dkr.ecr.$Region.amazonaws.com"
$RemoteImage = "${Registry}/${RepositoryName}:${Tag}"
$LocalImage = "${RepositoryName}:${Tag}"
$RepoRoot = Resolve-Path (Join-Path $PSScriptRoot "..")
$ServiceDir = Join-Path $RepoRoot "services\wishlist-service"

Write-Host "Building local image $LocalImage from $ServiceDir..."
docker build -t $LocalImage $ServiceDir
if ($LASTEXITCODE -ne 0) {
    throw "Docker build failed."
}

Write-Host "Tagging $LocalImage -> $RemoteImage..."
docker tag $LocalImage $RemoteImage
if ($LASTEXITCODE -ne 0) {
    throw "Docker tag failed."
}

# Preserve active Docker daemon endpoint while using an isolated temporary config.json
# so Windows Credential Manager's 2560-byte blob limit does not reject long ECR tokens.
$ActiveDockerHost = $env:DOCKER_HOST
if ([string]::IsNullOrWhiteSpace($ActiveDockerHost)) {
    $ActiveDockerHost = (docker context inspect --format '{{.Endpoints.docker.Host}}' 2>$null)
}

$TempDockerConfig = Join-Path ([System.IO.Path]::GetTempPath()) ("ecr-docker-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Force -Path $TempDockerConfig | Out-Null

$PrevDockerHost = $env:DOCKER_HOST
try {
    if (-not [string]::IsNullOrWhiteSpace($ActiveDockerHost)) {
        $env:DOCKER_HOST = $ActiveDockerHost.Trim()
    }

    Write-Host "Authenticating Docker with Amazon ECR ($Registry)..."
    $LoginPassword = (aws ecr get-login-password --region $Region).Trim()
    if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($LoginPassword)) {
        throw "Failed to retrieve ECR login password."
    }

    $BasicAuth = [Convert]::ToBase64String([System.Text.Encoding]::ASCII.GetBytes("AWS:$LoginPassword"))
    $ConfigPayload = @{
        auths = @{
            $Registry = @{
                auth = $BasicAuth
            }
        }
    } | ConvertTo-Json -Depth 4
    Set-Content -Path (Join-Path $TempDockerConfig "config.json") -Value $ConfigPayload -Encoding Ascii

    Write-Host "Pushing $RemoteImage..."
    docker --config $TempDockerConfig push $RemoteImage
    if ($LASTEXITCODE -ne 0) {
        throw "Docker push failed."
    }
}
finally {
    $env:DOCKER_HOST = $PrevDockerHost
    Remove-Item -Recurse -Force -ErrorAction SilentlyContinue $TempDockerConfig
}

Write-Host "Verifying image in ECR..."
aws ecr describe-images --region $Region --repository-name $RepositoryName --image-ids imageTag=$Tag --output table
if ($LASTEXITCODE -ne 0) {
    throw "ECR image verification failed."
}

Write-Host "Successfully pushed $RemoteImage"
