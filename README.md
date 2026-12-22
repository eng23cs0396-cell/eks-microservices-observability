# AWS EKS Microservices & Full-Stack Observability

Production-style Cloud & SRE portfolio project extending Google's **Online Boutique** (11 microservices) with a custom **Python FastAPI Wishlist microservice** on **Amazon EKS** (`ap-southeast-2`), exposed via **AWS Load Balancer Controller**, monitored end-to-end with **Prometheus, Grafana, Loki, Alloy, CloudWatch, Alertmanager**, and stress-tested with **k6**.

---

## Architecture Highlights

- **Custom Microservice (`services/wishlist-service/`):**
  - Python 3.12 + FastAPI + `prometheus-fastapi-instrumentator` (`http_requests_total`, `http_request_duration_seconds`, `wishlist_items_total`).
  - Multi-stage `python:3.12-slim` Docker image running as non-root `appuser` (`uid 10001`) with `readOnlyRootFilesystem: true`.
  - Exposes `/health`, `/wishlist/health`, `/metrics`, `/wishlist` CRUD endpoints, and `/wishlist/chaos/error` (`500`) for alert verification.
- **Infrastructure as Code (`infra/terraform/`):**
  - **Stage 2 (`envs/ecr/`):** Isolated private Amazon ECR repository (`scan_on_push = true`, lifecycle retention policy).
  - **Stage 3 (`envs/dev/`):** `terraform-aws-modules/vpc/aws` (`single_nat_gateway = true`, 3 AZs in `ap-southeast-2`) + `terraform-aws-modules/eks/aws` (Kubernetes `1.36`, `3 × t3.large` `AL2023_x86_64_STANDARD` nodes, API restricted to `my_ip_cidr`, IRSA roles for EBS CSI, AWS Load Balancer Controller, and read-only Grafana CloudWatch).
- **Kubernetes & Ingress (`k8s/`):**
  - Default `gp3` StorageClass (`ebs.csi.aws.com`, `WaitForFirstConsumer`).
  - Google Online Boutique `v0.10.7` alongside `wishlist-service` Deployment, ClusterIP Service, and `autoscaling/v2` HPA (`1`–`5` replicas at `70%` CPU).
  - Single shared internet-facing ALB Ingress (`/` → `frontend`, `/wishlist` → `wishlist-service`, restricted by `inbound-cidrs`).
- **Observability & Chaos (`monitoring/`, `load-testing/k6/`):**
  - `kube-prometheus-stack` (`96.5.0`) with `ServiceMonitor` scraping `wishlist-service` every `15s`.
  - `grafana-community/loki` (`22.2.0`) + `grafana/alloy` (`1.17.0`) DaemonSet shipping pod logs to Loki.
  - Grafana CloudWatch data source (IRSA) graphing ALB `RequestCount` and `HTTPCode_*_5XX_Count`.
  - Alerting in Alertmanager UI (`PodCrashLoopOrRestart`, `WishlistServiceHTTP500Errors`) and Grafana Alerting UI (`ALBHigh5xxErrors`), with an optional Discord/Slack webhook template (`monitoring/alertmanager/alertmanager-config.example.yaml`).

---

## Important Design Notes & Caveats

- **In-Memory Wishlist Storage:** `wishlist-service` stores items in process memory (`WishlistStore`). When HPA scales from `1` to `5` replicas during load tests, **each pod holds independent wishlist data** (in production, state would be externalized to Redis or DynamoDB).
- **Alert Coverage Scope for 5xx Errors:**
  - `WishlistServiceHTTP500Errors` (Prometheus → Alertmanager) alerts on HTTP `5xx` responses emitted by `wishlist-service` pods.
  - `ALBHigh5xxErrors` (AWS CloudWatch → Grafana Alerting) alerts on HTTP `5xx` responses seen at the AWS Application Load Balancer / `frontend` target group.
  - **Internal service-to-service errors** (for example, gRPC failures between `checkoutservice` and `paymentservice` that do not return a `5xx` at the ALB or trigger pod restarts) are **not** caught by these two rules (`PodCrashLoopOrRestart` still catches container crashes).

---

## Quick Deployment & Teardown Flow

1. Set your public IPv4 CIDR in `infra/terraform/envs/dev/terraform.tfvars` (gitignored; `deploy-all.ps1` injects it into `k8s/ingress/alb-ingress.yaml` at deploy time so your IP is never committed). *(Optional: copy `monitoring/alertmanager/alertmanager-config.example.yaml` to `alertmanager-config-secret.yaml` if you want Discord/Slack notifications.)*
2. Provision EKS & deploy:
   ```powershell
   . .\scripts\export-aws-env.ps1
   terraform -chdir="infra\terraform\envs\dev" apply
   .\scripts\bootstrap-cluster.ps1
   .\scripts\deploy-all.ps1
   ```
3. Run load & chaos tests (`k6 run -e BASE_URL=http://<ALB-DNS> load-testing\k6\stress-wishlist.js`).
4. Tear down all hourly-billed AWS resources when finished:
   ```powershell
   .\scripts\teardown.ps1
   ```
