# Changes to make before deploying

## Instructions for the agent

- Edit files only. Do **not** run `terraform apply`, `terraform destroy`, `helm install/upgrade` or `kubectl apply/delete`.
- Check current chart versions and values keys against official docs, then pin them.
- When done, run `terraform fmt`, `terraform validate`, `terraform plan`, `helm template` and script syntax checks.
- Show the diff and results, and log the changes in `work_done.md`.
- Replace `<your-ip>` with the public IP I give you.

## 1. Terraform (`infra/terraform/envs/dev/`)

- [ ] `variables.tf`: set `cluster_version` default to `"1.36"` and add:

```hcl
variable "my_ip_cidr" {
  description = "Public IP (CIDR) allowed to reach the cluster API"
  type        = string
}
```

- [ ] `terraform.tfvars` (gitignored): `my_ip_cidr = "<your-ip>/32"`
- [ ] `main.tf`, `module "eks"`: add `cluster_endpoint_public_access_cidrs = [var.my_ip_cidr]`
- [ ] `main.tf`, node group `general`: add `ami_type = "AL2023_x86_64_STANDARD"`
- [ ] Check that module, add-on and Helm chart versions support Kubernetes 1.36.

## 2. Kubernetes (`k8s/`)

- [ ] Create `k8s/base/storageclass-gp3.yaml`:

```yaml
apiVersion: storage.k8s.io/v1
kind: StorageClass
metadata:
  name: gp3
  annotations:
    storageclass.kubernetes.io/is-default-class: "true"
provisioner: ebs.csi.aws.com
volumeBindingMode: WaitForFirstConsumer
parameters:
  type: gp3
```

- [ ] `k8s/ingress/alb-ingress.yaml`: add annotation `alb.ingress.kubernetes.io/inbound-cidrs: <your-ip>/32`. Don't commit the real IP.

## 3. Scripts

- [ ] `bootstrap-cluster.ps1`: set `$Region = "ap-southeast-2"`, apply the StorageClass after `update-kubeconfig`, check its exit code, and pin chart versions.
- [ ] `deploy-all.ps1`: check `$LASTEXITCODE` after every `kubectl` and `helm` command, pin chart versions, and install Loki and Alloy instead of `loki-stack`.

## 4. Monitoring (`monitoring/`)

- [ ] Loki: use `grafana-community/loki` (repo `https://grafana-community.github.io/helm-charts`) as a single instance with 10Gi storage.
- [ ] Add Grafana Alloy (`grafana/alloy`) to ship pod logs to Loki. Remove Promtail.
- [ ] Check that the Grafana Loki data source URL and dashboard log queries still work.
- [ ] `prometheus/values.yaml`: merge in these keys, keeping the existing selectors:

```yaml
alertmanager:
  alertmanagerSpec:
    alertmanagerConfigMatcherStrategy:
      type: None
kubeControllerManager:
  enabled: false
kubeScheduler:
  enabled: false
kubeEtcd:
  enabled: false
```

- [ ] Same file: remove `adminPassword: admin`.
- [ ] Copy `alertmanager-config.example.yaml` to `alertmanager-config-secret.yaml`. I'll add the webhook myself. Confirm the file is gitignored.
- [ ] Add CloudWatch as a Grafana data source, with an IAM role (IRSA) limited to read access.
- [ ] Add dashboard panels for Online Boutique's load balancer request count and 5xx count.
- [ ] Add a Grafana alert on load balancer 5xx errors to the same webhook. This won't catch errors between internal services.

## 5. README

- [ ] Note that wishlists are stored in memory, so each replica holds different data.
- [ ] Note which 5xx errors are and aren't covered by alerts.

## 6. `scripts/teardown.ps1`

- [ ] Replace everything from step 1 up to the first `terraform destroy` line with:

```powershell
function Assert-Ok($step) { if ($LASTEXITCODE -ne 0) { throw "Failed: $step" } }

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
```

- [ ] Remove `-auto-approve` from both `terraform destroy` commands, and add `Assert-Ok "destroy"` after each.

## Manual steps (me)

- [ ] Set an AWS budget alert before the first apply.
- [ ] Review `terraform plan`, then apply.
- [ ] If access times out later, check whether my IP changed and update both places.
- [ ] If teardown is rerun after the cluster is already gone, run `terraform destroy` directly in `infra/terraform/envs/dev`.
- [ ] After teardown, check `ap-southeast-2` for leftover EC2 instances, load balancers, volumes and NAT gateways.
