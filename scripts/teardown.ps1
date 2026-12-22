<#
.SYNOPSIS
    Safely tears down Kubernetes Ingresses, LoadBalancers, PVCs, and EKS Terraform infrastructure to stop hourly AWS billing.
#>
[CmdletBinding()]
param(
    [switch]$DestroyEcr
)

$ErrorActionPreference = "Stop"
$env:Path = [System.Environment]::GetEnvironmentVariable("Path", "Machine") + ";" + [System.Environment]::GetEnvironmentVariable("Path", "User")

function Assert-Ok($step) {
    if ($LASTEXITCODE -ne 0) {
        throw "Failed: $step"
    }
}

$RepoRoot = Resolve-Path (Join-Path $PSScriptRoot "..")
$EksTfDir = Join-Path $RepoRoot "infra\terraform\envs\dev"
$EcrTfDir = Join-Path $RepoRoot "infra\terraform\envs\ecr"

. (Join-Path $PSScriptRoot "export-aws-env.ps1")
aws eks update-kubeconfig --region ap-southeast-2 --name online-boutique-eks
Assert-Ok "select cluster"

kubectl delete ingress --all -A --timeout=5m
Assert-Ok "delete ingress"
kubectl delete svc frontend-external -n default --ignore-not-found=true --timeout=5m
Assert-Ok "delete frontend-external"

helm uninstall alloy -n monitoring --ignore-not-found
Assert-Ok "uninstall alloy"
helm uninstall kube-prometheus-stack -n monitoring --ignore-not-found
Assert-Ok "uninstall monitoring"
helm uninstall loki -n monitoring --ignore-not-found
Assert-Ok "uninstall loki"
kubectl delete pvc --all -n monitoring --timeout=5m
Assert-Ok "delete PVCs"

Start-Sleep -Seconds 60
$volumes = kubectl get pv -o name
Assert-Ok "list volumes"
if ($volumes) { throw "Volumes still exist: $volumes" }

helm uninstall aws-load-balancer-controller -n kube-system --ignore-not-found
Assert-Ok "uninstall load balancer controller"
kubectl delete namespace monitoring --ignore-not-found=true --timeout=5m
Assert-Ok "delete namespace"

Write-Host "Destroying EKS + VPC infrastructure via Terraform..."
terraform -chdir="$EksTfDir" destroy
Assert-Ok "destroy EKS stack"

if ($DestroyEcr) {
    Write-Host "Destroying ECR repository via Terraform..."
    terraform -chdir="$EcrTfDir" destroy
    Assert-Ok "destroy ECR stack"
}

Write-Host "Teardown finished. Check ap-southeast-2 for any leftover EC2 instances, load balancers, EBS volumes, or NAT gateways."
