<#
.SYNOPSIS
    Deploys Stage 4 (wishlist-service + ALB Ingress) and Stage 5 (Prometheus, Grafana, Loki, Alloy, Alertmanager) to EKS.
#>
[CmdletBinding()]
param(
    [string]$MyIpCidr = ""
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
$TfVarsFile = Join-Path $TfDir "terraform.tfvars"
$IngressFile = Join-Path $RepoRoot "k8s\ingress\alb-ingress.yaml"

if ([string]::IsNullOrWhiteSpace($MyIpCidr)) {
    if (-not (Test-Path $TfVarsFile)) {
        throw "Missing $TfVarsFile. Set my_ip_cidr in terraform.tfvars or pass -MyIpCidr."
    }
    $tfVarsContent = Get-Content $TfVarsFile -Raw
    if ($tfVarsContent -match 'my_ip_cidr\s*=\s*"([^"]+)"') {
        $MyIpCidr = $Matches[1].Trim()
    }
}

if ([string]::IsNullOrWhiteSpace($MyIpCidr) -or $MyIpCidr -match "<your-ip>") {
    throw "Set a valid public IPv4 CIDR in $TfVarsFile (my_ip_cidr) before deploying."
}
if ($MyIpCidr -match '^\d{1,3}(\.\d{1,3}){3}$') {
    $MyIpCidr = "$MyIpCidr/32"
}
if ($MyIpCidr -notmatch '^\d{1,3}(\.\d{1,3}){3}/\d{1,2}$') {
    throw "Invalid IPv4 CIDR '$MyIpCidr'. Expected format like 203.0.113.10/32."
}

$GrafanaRoleArn = (terraform -chdir="$TfDir" output -raw grafana_cloudwatch_role_arn).Trim()
Assert-Ok "read grafana_cloudwatch_role_arn output"

Write-Host "=== Stage 4: Deploying wishlist-service and ALB Ingress ==="
kubectl apply -f (Join-Path $RepoRoot "k8s\apps\wishlist-service\")
Assert-Ok "apply wishlist-service manifests"

$IngressManifest = (Get-Content $IngressFile -Raw) -replace "<your-ip>/32", $MyIpCidr
$IngressManifest | kubectl apply -f -
Assert-Ok "apply ALB Ingress"

# Remove standalone LoadBalancer on frontend-external so only the shared ALB exists
kubectl delete svc frontend-external -n default --ignore-not-found=true
Assert-Ok "delete frontend-external service"

Write-Host "=== Stage 5: Installing Monitoring Stack (Prometheus, Grafana, Alertmanager, Loki, Alloy) ==="
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts --force-update
Assert-Ok "add prometheus-community repo"
helm repo add grafana-community https://grafana-community.github.io/helm-charts --force-update
Assert-Ok "add grafana-community repo"
helm repo add grafana https://grafana.github.io/helm-charts --force-update
Assert-Ok "add grafana repo"
helm repo update
Assert-Ok "helm repo update"

kubectl create namespace monitoring --dry-run=client -o yaml | kubectl apply -f -
Assert-Ok "ensure monitoring namespace"

$SecretConfig = Join-Path $RepoRoot "monitoring\alertmanager\alertmanager-config-secret.yaml"
if (Test-Path $SecretConfig) {
    if ((Get-Content $SecretConfig -Raw) -match "REPLACE_ME") {
        Write-Host "Skipping alertmanager-config-secret.yaml (still contains REPLACE_ME). Alerts will display in Alertmanager and Grafana UIs."
    } else {
        kubectl apply -f $SecretConfig
        Assert-Ok "apply alertmanager-config-secret"
    }
} else {
    Write-Host "No alertmanager-config-secret.yaml found; alerts will display in the Alertmanager and Grafana UIs without external webhook notifications."
}

helm upgrade --install kube-prometheus-stack prometheus-community/kube-prometheus-stack `
    --version 96.5.0 `
    --namespace monitoring `
    -f (Join-Path $RepoRoot "monitoring\prometheus\values.yaml") `
    --set "grafana.serviceAccount.annotations.eks\.amazonaws\.com/role-arn=$GrafanaRoleArn" `
    --wait
Assert-Ok "install kube-prometheus-stack"

helm upgrade --install loki grafana-community/loki `
    --version 22.2.0 `
    --namespace monitoring `
    -f (Join-Path $RepoRoot "monitoring\loki\values.yaml") `
    --wait
Assert-Ok "install loki"

helm upgrade --install alloy grafana/alloy `
    --version 1.17.0 `
    --namespace monitoring `
    -f (Join-Path $RepoRoot "monitoring\alloy\values.yaml") `
    --wait
Assert-Ok "install alloy"

kubectl apply -f (Join-Path $RepoRoot "monitoring\prometheus\wishlist-servicemonitor.yaml")
Assert-Ok "apply wishlist ServiceMonitor"

kubectl apply -f (Join-Path $RepoRoot "monitoring\alertmanager\prometheus-rules.yaml")
Assert-Ok "apply PrometheusRule"

kubectl apply -f (Join-Path $RepoRoot "monitoring\alertmanager\grafana-alb-alert.yaml")
Assert-Ok "apply Grafana ALB 5xx alert"

# Provision unified Grafana dashboard via sidecar ConfigMap
kubectl create configmap sre-unified-dashboard `
    --namespace monitoring `
    --from-file="sre-unified-dashboard.json=$(Join-Path $RepoRoot 'monitoring\grafana\dashboards\sre-unified-dashboard.json')" `
    --dry-run=client -o yaml | kubectl apply -f -
Assert-Ok "create sre-unified-dashboard ConfigMap"

kubectl label configmap sre-unified-dashboard -n monitoring grafana_dashboard=1 --overwrite
Assert-Ok "label sre-unified-dashboard ConfigMap"

Write-Host "Deployment complete. Check ALB URL with: kubectl get ingress online-boutique-alb-ingress"
