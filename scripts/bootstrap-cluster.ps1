<#
.SYNOPSIS
    Configures kubectl for EKS, sets gp3 as the default StorageClass, installs metrics-server and AWS Load Balancer Controller via Helm, and deploys Online Boutique.
#>
[CmdletBinding()]
param(
    [switch]$SkipOnlineBoutique
)

$ErrorActionPreference = "Stop"
$env:Path = [System.Environment]::GetEnvironmentVariable("Path", "Machine") + ";" + [System.Environment]::GetEnvironmentVariable("Path", "User")

function Assert-Ok($step) {
    if ($LASTEXITCODE -ne 0) {
        throw "Failed: $step"
    }
}

$RepoRoot = Resolve-Path (Join-Path $PSScriptRoot "..")
$TfDir = Join-Path $RepoRoot "infra\terraform\envs\dev"
$StorageClassManifest = Join-Path $RepoRoot "k8s\base\storageclass-gp3.yaml"
$BoutiqueManifest = Join-Path $RepoRoot "k8s\base\online-boutique\kubernetes-manifests.yaml"

$Region = "ap-southeast-2"
$ClusterName = (terraform -chdir="$TfDir" output -raw cluster_name).Trim()
Assert-Ok "read cluster_name output"
$VpcId = (terraform -chdir="$TfDir" output -raw vpc_id).Trim()
Assert-Ok "read vpc_id output"
$LbRoleArn = (terraform -chdir="$TfDir" output -raw aws_lb_controller_role_arn).Trim()
Assert-Ok "read aws_lb_controller_role_arn output"

Write-Host "Updating kubeconfig for EKS cluster '$ClusterName' in '$Region'..."
aws eks update-kubeconfig --region $Region --name $ClusterName
Assert-Ok "update-kubeconfig"

Write-Host "Applying default gp3 StorageClass..."
kubectl apply -f $StorageClassManifest
Assert-Ok "apply gp3 StorageClass"

Write-Host "Adding Helm repositories..."
helm repo add metrics-server https://kubernetes-sigs.github.io/metrics-server/ --force-update
Assert-Ok "add metrics-server repo"
helm repo add eks https://aws.github.io/eks-charts --force-update
Assert-Ok "add eks repo"
helm repo update
Assert-Ok "helm repo update"

Write-Host "Installing metrics-server (3.14.0)..."
helm upgrade --install metrics-server metrics-server/metrics-server `
    --version 3.14.0 `
    --namespace kube-system `
    --wait
Assert-Ok "install metrics-server"

Write-Host "Installing AWS Load Balancer Controller (3.8.0)..."
helm upgrade --install aws-load-balancer-controller eks/aws-load-balancer-controller `
    --version 3.8.0 `
    --namespace kube-system `
    --set clusterName="$ClusterName" `
    --set region="$Region" `
    --set vpcId="$VpcId" `
    --set serviceAccount.create=true `
    --set serviceAccount.name=aws-load-balancer-controller `
    --set "serviceAccount.annotations.eks\.amazonaws\.com/role-arn=$LbRoleArn" `
    --wait
Assert-Ok "install aws-load-balancer-controller"

if (-not $SkipOnlineBoutique) {
    Write-Host "Deploying Online Boutique manifests..."
    kubectl apply -f $BoutiqueManifest
    Assert-Ok "apply Online Boutique manifests"
}

Write-Host "Cluster bootstrap complete. Verify nodes and pods with: kubectl get nodes; kubectl get pods"
