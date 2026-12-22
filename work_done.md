# Work Done Log

A running log of all files created and modified in this project, why each exists, and what has been verified.

---

## Repository Setup & Planning

| File / Directory | Purpose / Why Created | Status |
| :--- | :--- | :--- |
| `.gitignore` | Prevents committing Python virtualenvs/caches, Node modules, Terraform state/tfvars, kubeconfigs, `.env` secrets, and Alertmanager webhook secrets. | Created |
| `plan.md` | Full 5-stage execution roadmap covering the confirmed stack (Python 3.12 + FastAPI, Terraform `terraform-aws-modules`, `ap-southeast-2`, `3 × t3.large`, path-based HTTP ALB Ingress), verification gates, and teardown checklist. | Updated region to `ap-southeast-2` |
| `work_done.md` | Tracks every file created or changed in the workspace along with its rationale and verification status. | Created |
| Placeholder directories (`docs/`, `infra/`, `k8s/`, `load-testing/`, `monitoring/`, `scripts/`) | Established the target folder layout across Stages 2–5 with `.gitkeep` placeholders so git tracks the empty folders until each stage's files are added. | Created |

---

## Stage 1: Custom Microservice (`services/wishlist-service/`)

| File | Purpose / Why Created | Status |
| :--- | :--- | :--- |
| `services/wishlist-service/app/__init__.py` | Marks `app` as a Python package so `uvicorn app.main:app` and test imports resolve cleanly. | Created |
| `services/wishlist-service/app/main.py` | FastAPI REST service exposing `/health` and `/wishlist/health` (Kubernetes liveness/readiness & ALB checks), `/metrics` (via `prometheus-fastapi-instrumentator` + custom `wishlist_items_total` gauge), thread-safe `/wishlist` CRUD endpoints, and `/wishlist/chaos/error` (`500` error + `ERROR` log trigger for Stage 5 alerting). | Created & verified locally |
| `services/wishlist-service/requirements.txt` | Pinned runtime dependencies (`fastapi`, `uvicorn[standard]`, `prometheus-fastapi-instrumentator`, `prometheus-client`) kept separate from test tools so the production Docker image stays minimal. | Created |
| `services/wishlist-service/requirements-dev.txt` | Development/test dependencies (`pytest`, `httpx`) layered on top of `requirements.txt` for local testing only. | Created |
| `services/wishlist-service/pytest.ini` | Configures `pythonpath = .` and `testpaths = tests` so `pytest` resolves `from app.main import ...` consistently without manual `PYTHONPATH` overrides. | Created |
| `services/wishlist-service/tests/test_app.py` | Automated `pytest` suite covering `/health`, `/wishlist/health`, `/wishlist` CRUD lifecycle, `/wishlist/chaos/error` (`500`), and Prometheus `/metrics` output. | Created & passed (`4 passed`) |
| `services/wishlist-service/Dockerfile` | Multi-stage `python:3.12-slim` build: compiles wheels in the `builder` stage and copies only runtime wheels + `app/` into a slim final image running as non-root `appuser` (`uid 10001`) on port `8080`. | Built & verified (`wishlist-service:v1`) |
| `services/wishlist-service/.dockerignore` | Excludes `.venv/`, `__pycache__/`, `.pytest_cache/`, `tests/`, `.gitkeep`, and markdown files from the Docker build context for faster, cleaner builds. | Created |

### Verification Notes (Stage 1)
- `pytest` (`services/wishlist-service/.venv/Scripts/pytest.exe -v`): **4 passed** (`test_health_endpoints`, `test_wishlist_crud_lifecycle`, `test_chaos_error_endpoint`, `test_metrics_endpoint`).
- Live HTTP test (`uvicorn app.main:app --host 127.0.0.1 --port 8080`): Verified `/health` returns `{"status":"healthy","service":"wishlist-service"}` and `/metrics` includes `http_requests_total` and `wishlist_items_total`.
- Docker container test (`docker build -t wishlist-service:v1 services/wishlist-service` + `docker run -d -p 8080:8080`): Verified `id` runs as `uid=10001(appuser) gid=10001(appgroup)`, `http://localhost:8080/health` returns `{"status":"healthy","service":"wishlist-service"}`, and `http://localhost:8080/metrics` exposes `http_requests_total` and `wishlist_items_total`.

---

## Stage 2: Amazon ECR & Image Push (`infra/terraform/`, `scripts/`)

| File | Purpose / Why Created | Status |
| :--- | :--- | :--- |
| `infra/terraform/modules/ecr/main.tf` | Reusable Terraform module creating the private ECR repository (`scan_on_push = true`, `AES256` encryption, `force_delete = true`) and a lifecycle policy retaining the latest 10 images. | Created & applied |
| `infra/terraform/modules/ecr/variables.tf` | Input variables (`repository_name`, `force_delete`, `max_image_count`, `tags`) for the ECR module. | Created |
| `infra/terraform/modules/ecr/outputs.tf` | Outputs `repository_url`, `repository_arn`, and `registry_id`. | Created |
| `infra/terraform/envs/ecr/providers.tf` | Isolated Terraform root provider config for Stage 2 (`ap-southeast-2`, `hashicorp/aws ~> 5.0`) so ECR persists independently when Stage 3 EKS is torn down to save credits. | Created |
| `infra/terraform/envs/ecr/main.tf` | Instantiates `module "wishlist_ecr"` for the `wishlist-service` repository. | Created & applied |
| `infra/terraform/envs/ecr/variables.tf` | Configurable region (`ap-southeast-2`), project tag, and repository name. | Created |
| `infra/terraform/envs/ecr/outputs.tf` | Exposes `ecr_repository_url` and `ecr_registry_id`. | Created |
| `scripts/export-aws-env.ps1` | Exports active AWS CLI v2 `aws login` session credentials (`AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_SESSION_TOKEN`, `AWS_REGION`) into the current PowerShell session so Terraform can authenticate without writing secrets to disk. | Created & verified |
| `scripts/build-and-push.ps1` | Builds `wishlist-service:v1`, tags it for ECR, writes an isolated temporary Docker `config.json` (bypassing Windows Credential Manager's 2560-byte token limit on ECR passwords), pushes to ECR, cleans up the temp config, and runs `aws ecr describe-images`. | Created & verified |
| `plan.md` | Updated Stage 2 directory reference to include `infra/terraform/envs/ecr/`. | Updated |

### Verification Notes (Stage 2)
- `terraform apply` in `infra/terraform/envs/ecr/`: **2 resources created** (`aws_ecr_repository.this`, `aws_ecr_lifecycle_policy.this`), `ecr_repository_url = "225844969007.dkr.ecr.ap-southeast-2.amazonaws.com/wishlist-service"`.
- `scripts/build-and-push.ps1`: Successfully pushed `225844969007.dkr.ecr.ap-southeast-2.amazonaws.com/wishlist-service:v1` (`65938733` bytes compressed, `imageStatus = ACTIVE`).

---

## Stage 3: EKS Cluster IaC & Online Boutique (`infra/terraform/envs/dev/`, `k8s/base/online-boutique/`, `scripts/`)

| File | Purpose / Why Created | Status |
| :--- | :--- | :--- |
| `infra/terraform/envs/dev/providers.tf` | Terraform `>= 1.6.0` and `hashicorp/aws ~> 5.70` provider config for `ap-southeast-2` with project default tags. | Created & validated |
| `infra/terraform/envs/dev/main.tf` | Calls `terraform-aws-modules/vpc/aws` (`~> 5.13`, 3 AZs, `single_nat_gateway = true`, ALB/internal-ELB subnet tags), `terraform-aws-modules/eks/aws` (`~> 20.31`, EKS `1.31`, `3 × t3.large`, CoreDNS/kube-proxy/vpc-cni/EBS CSI add-ons), and `iam-role-for-service-accounts-eks` (`ebs_csi_irsa`, `aws_lb_controller_irsa`). | Created & validated (`terraform validate` + `plan`: 68 to add) |
| `infra/terraform/envs/dev/variables.tf` | Parameterized VPC CIDR, cluster name/version, `single_nat_gateway`, and `t3.large` node group sizing (`min=2, max=4, desired=3`). | Created & validated |
| `infra/terraform/envs/dev/outputs.tf` | Exposes `cluster_name`, `cluster_endpoint`, `vpc_id`, `aws_lb_controller_role_arn`, and `configure_kubectl_command`. | Created & validated |
| `k8s/base/online-boutique/kubernetes-manifests.yaml` | Pinned upstream `GoogleCloudPlatform/microservices-demo` `v0.10.7` manifest containing all 11 Online Boutique microservices + `loadgenerator` (35 Kubernetes resources). | Downloaded & YAML-validated |
| `scripts/bootstrap-cluster.ps1` | Configures `kubectl`, installs `metrics-server` and `aws-load-balancer-controller` (via Helm + IRSA), and applies Online Boutique manifests. | Created & PowerShell AST-validated |

### Verification Notes (Stage 3)
- `terraform init`, `terraform fmt -check -recursive`, `terraform validate`, and read-only `terraform plan` in `infra/terraform/envs/dev/`: **Success (`Plan: 68 to add, 0 to change, 0 to destroy`)**; zero AWS resources provisioned yet.
- `k8s/base/online-boutique/kubernetes-manifests.yaml`: Verified 35 valid Kubernetes resource documents via PyYAML.

---

## Stage 4: Custom Service Deployment, HPA & ALB Ingress (`k8s/apps/wishlist-service/`, `k8s/ingress/`)

| File | Purpose / Why Created | Status |
| :--- | :--- | :--- |
| `k8s/apps/wishlist-service/deployment.yaml` | Deploys `225844969007.dkr.ecr.ap-southeast-2.amazonaws.com/wishlist-service:v1` with non-root `securityContext` (`uid 10001`, `readOnlyRootFilesystem: true`), CPU/memory requests/limits (`100m/128Mi` – `250m/256Mi`), and `/health` liveness/readiness probes. | Created & validated |
| `k8s/apps/wishlist-service/service.yaml` | ClusterIP Service on port `80` (`http` → `8080`) with `alb.ingress.kubernetes.io/healthcheck-path: /health` so ALB Target Group health checks pass on `wishlist-service`. | Created & validated |
| `k8s/apps/wishlist-service/hpa.yaml` | `autoscaling/v2` HorizontalPodAutoscaler scaling `wishlist-service` from `1` to `5` replicas at `70%` average CPU utilization. | Created & validated |
| `k8s/ingress/alb-ingress.yaml` | Shared internet-facing AWS ALB Ingress (`ingressClassName: alb`, HTTP port `80`) routing `/wishlist` → `wishlist-service:80` and `/` → `frontend:80`. | Created & validated |

### Verification Notes (Stage 4)
- All 4 YAML manifests validated via PyYAML (`apiVersion`, `kind`, `metadata.name`).
- Verified `docker run --read-only` locally against `wishlist-service:v1` (`/health` returned `200 OK`), confirming compatibility with `readOnlyRootFilesystem: true` in `deployment.yaml`.

---

## Stage 5: Full-Stack Observability, Load Testing & Teardown (`monitoring/`, `load-testing/`, `scripts/`)

| File | Purpose / Why Created | Status |
| :--- | :--- | :--- |
| `monitoring/prometheus/values.yaml` | Helm values for `kube-prometheus-stack` enabling global `ServiceMonitor`/`PrometheusRule` discovery, 2d retention with 10Gi EBS storage, `AlertmanagerConfig` selection, Grafana dashboard sidecar, and preconfigured Loki data source (`uid: loki`). | Created & Helm-validated |
| `monitoring/prometheus/wishlist-servicemonitor.yaml` | `ServiceMonitor` scraping `wishlist-service` `/metrics` every `15s`. | Created & YAML-validated |
| `monitoring/loki/values.yaml` | Helm values for `grafana/loki-stack` enabling Loki (`10Gi` persistence) and Promtail log shipping to `http://loki.monitoring.svc.cluster.local:3100/loki/api/v1/push`. | Created & Helm-validated |
| `monitoring/alertmanager/prometheus-rules.yaml` | `PrometheusRule` defining `PodCrashLoopOrRestart` and `WishlistServiceHTTP500Errors` alerts. | Created & YAML-validated |
| `monitoring/alertmanager/alertmanager-config.example.yaml` | Template `Secret` + `AlertmanagerConfig` supporting Discord and Slack webhook receivers (user copies to gitignored `*secret*.yaml`). | Created & YAML-validated |
| `monitoring/grafana/dashboards/sre-unified-dashboard.json` | 6-panel Grafana dashboard covering `wishlist-service` RPS, p50/p95/p99 latency, replica count, HTTP 5xx rate, Online Boutique pod CPU, and Loki live logs. | Created & JSON-validated |
| `load-testing/k6/stress-wishlist.js` | k6 load test ramping up to 150 VUs across `/wishlist` CRUD endpoints to drive CPU > 70% and trigger HPA scaling. | Created & `k6 inspect`-validated |
| `load-testing/k6/chaos-errors.js` | k6 chaos script hitting `/wishlist/chaos/error` (`500`) to trigger Prometheus/Alertmanager notifications and Loki `ERROR` logs. | Created & `k6 inspect`-validated |
| `scripts/deploy-all.ps1` | Automated deployment script applying Stage 4 manifests, `kube-prometheus-stack`, `loki-stack`, `ServiceMonitor`, `PrometheusRule`, and Grafana dashboard ConfigMap. | Created & PowerShell AST-validated |
| `scripts/teardown.ps1` | Ordered cleanup script removing Ingresses, LoadBalancers, Helm releases, and PVCs before running `terraform destroy` to prevent orphaned AWS charges. | Created & PowerShell AST-validated |

### Verification Notes (Stage 5)
- `helm template` succeeded for `prometheus-community/kube-prometheus-stack` (`96.5.0`), `grafana-community/loki` (`22.2.0`), and `grafana/alloy` (`1.17.0`).
- `k6 inspect` validated both `stress-wishlist.js` and `chaos-errors.js`.
- PowerShell AST parser confirmed 0 syntax errors across all 5 scripts in `scripts/`.

---

## Pre-Deployment Hardening & Review Updates (`changes.md` Option 2)

| File | Purpose / Why Changed | Status |
| :--- | :--- | :--- |
| `infra/terraform/envs/dev/variables.tf` | Updated `cluster_version` default to `"1.36"` (supported in `ap-southeast-2`; `1.31` is retired) and added `my_ip_cidr` variable. | Updated & validated |
| `infra/terraform/envs/dev/main.tf` | Added `cluster_endpoint_public_access_cidrs = [var.my_ip_cidr]`, set `ami_type = "AL2023_x86_64_STANDARD"` on node group `general`, and added `grafana_cloudwatch_readonly` IAM policy + `grafana_cloudwatch_irsa` role for `monitoring:kube-prometheus-stack-grafana`. | Updated & validated (`Plan: 71 to add`) |
| `infra/terraform/envs/dev/outputs.tf` | Added `grafana_cloudwatch_role_arn` output. | Updated & validated |
| `infra/terraform/envs/dev/terraform.tfvars` | Gitignored vars file holding `my_ip_cidr = "<your-ip>/32"` (placeholder until user supplies their public IP). | Created (gitignored by `*.tfvars`) |
| `infra/terraform/envs/dev/terraform.tfvars.example` | Committed example showing required `my_ip_cidr` variable format. | Created |
| `k8s/base/storageclass-gp3.yaml` | Defines `gp3` (`ebs.csi.aws.com`, `WaitForFirstConsumer`) as the default StorageClass for Prometheus and Loki PVCs. | Created & YAML-validated |
| `k8s/ingress/alb-ingress.yaml` | Added `alb.ingress.kubernetes.io/inbound-cidrs: <your-ip>/32` template placeholder (substituted in memory at deploy time so real IP stays out of git). | Updated & YAML-validated |
| `monitoring/loki/values.yaml` | Switched from deprecated `loki-stack` to `grafana-community/loki` (`22.2.0`) in `SingleBinary` mode with `10Gi` filesystem persistence and caches/canary disabled. | Updated & Helm-validated |
| `monitoring/alloy/values.yaml` | Added `grafana/alloy` (`1.17.0`) DaemonSet shipping Kubernetes pod logs to `http://loki.monitoring.svc.cluster.local:3100/loki/api/v1/push`. | Created & Helm-validated |
| `monitoring/prometheus/values.yaml` | Added `alertmanagerConfigMatcherStrategy: { type: None }` (so alerts from `default` namespace match), disabled `kubeControllerManager`/`kubeScheduler`/`kubeEtcd` scraping, removed hardcoded `adminPassword`, wired `kube-prometheus-stack-grafana` ServiceAccount + `envFromSecrets` (`alertmanager-webhook-secret`), enabled `sidecar.alerts`, and added `CloudWatch` (`ap-southeast-2`) alongside `Loki`. | Updated & Helm-validated |
| `monitoring/alertmanager/alertmanager-config.example.yaml` | Standardized secret key to `WEBHOOK_URL` so both Alertmanager and Grafana Alerting share one Secret. | Updated & YAML-validated |
| `monitoring/alertmanager/alertmanager-config-secret.yaml` | Removed unconfigured `REPLACE_ME` placeholder so Alertmanager and Grafana UIs handle alerts cleanly without webhook errors (optional `alertmanager-config.example.yaml` remains). | Removed |
| `monitoring/alertmanager/grafana-alb-alert.yaml` | Grafana Unified Alerting `ConfigMap` (`grafana_alert: "1"`) evaluating CloudWatch `AWS/ApplicationELB` `HTTPCode_Target_5XX_Count` (`ALBHigh5xxErrors`) directly in the Grafana Alerting UI without requiring an external webhook. | Updated & YAML-validated |
| `monitoring/grafana/dashboards/sre-unified-dashboard.json` | Upgraded to 8 panels, adding CloudWatch ALB `RequestCount` and `HTTPCode_Target_5XX_Count` / `HTTPCode_ELB_5XX_Count` panels. | Updated & JSON-validated |
| `scripts/bootstrap-cluster.ps1` | Set `$Region = "ap-southeast-2"`, applied `storageclass-gp3.yaml` with `Assert-Ok`, and pinned `metrics-server` (`3.14.0`) + `aws-load-balancer-controller` (`3.8.0`). | Updated & AST-validated |
| `scripts/deploy-all.ps1` | Added `Assert-Ok` (`$LASTEXITCODE`) checks after every `kubectl`/`helm` command, automatic injection of `my_ip_cidr` from gitignored `terraform.tfvars` into `alb-ingress.yaml` at deploy time, pinned chart versions (`kube-prometheus-stack 96.5.0`, `loki 22.2.0`, `alloy 1.17.0`), Grafana IRSA annotation injection, and `grafana-alb-alert.yaml` apply. | Updated & AST-validated |
| `scripts/teardown.ps1` | Replaced pre-destroy cleanup with ordered `Assert-Ok` checks, `update-kubeconfig`, `--timeout=5m`, `60s` EBS wait + `kubectl get pv` verification, and removed `-auto-approve` from both `terraform destroy` calls. | Updated & AST-validated |
| `README.md` | Documented architecture, pinned versions, deployment/teardown commands, in-memory wishlist replica state caveat, and 5xx alert coverage boundaries. | Created |

### Verification Notes (Pre-Deployment Hardening)
- `aws eks describe-addon-versions --region ap-southeast-2 --kubernetes-version 1.36`: Verified addons (`coredns v1.14.7-eksbuild.44`, `kube-proxy v1.36.0-eksbuild.74`, `vpc-cni v1.23.4-eksbuild.1`, `aws-ebs-csi-driver v1.69.0-eksbuild.1`).
- `terraform fmt -check -recursive`, `terraform validate`, and `terraform plan -var="my_ip_cidr=203.0.113.1/32"`: **Success (`Plan: 71 to add, 0 to change, 0 to destroy`, `cluster_version = "1.36"`, `ami_type = "AL2023_x86_64_STANDARD"`)**.
- `helm template` succeeded for `kube-prometheus-stack` (`96.5.0`), `grafana-community/loki` (`22.2.0`), `grafana/alloy` (`1.17.0`), `metrics-server` (`3.14.0`), and `aws-load-balancer-controller` (`3.8.0`).
- PyYAML, JSON, and PowerShell AST checks passed across all manifests, dashboards, and scripts.
