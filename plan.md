# Project Execution Plan: AWS EKS Microservices & Full-Stack Observability

> **Goal:** Build a production-style, resume-ready Cloud & SRE portfolio project by containerizing a custom microservice (`wishlist-service`), deploying it alongside Google's 11-microservice **Online Boutique** on **Amazon EKS**, exposing both via **AWS Load Balancer Controller**, and implementing end-to-end **Prometheus, Grafana, Loki, Alertmanager, and k6 load/chaos testing**.

---

## Repository Structure

```text
.
├── .gitignore
├── plan.md                             # This execution roadmap
├── README.md                           # Final portfolio README (with diagrams & screenshots)
├── services/
│   └── wishlist-service/               # Stage 1: Custom REST microservice + multi-stage Dockerfile
│       ├── app/                        # Application code (/health, /metrics, /wishlist CRUD)
│       └── tests/                      # Automated unit/endpoint tests
├── infra/
│   ├── terraform/                      # Stage 2 & 3: Modular IaC (VPC, EKS, ECR, IAM/IRSA)
│   │   ├── modules/
│   │   │   ├── ecr/                    # Private ECR repository + lifecycle policy
│   │   │   ├── vpc/                    # Multi-AZ VPC, public/private subnets, NAT GW, EKS tags
│   │   │   └── eks/                    # EKS control plane, managed node group, OIDC/IRSA
│   │   └── envs/dev/                   # Root module & environment variables
│   └── eksctl/                         # Optional alternative: eksctl cluster config
├── k8s/
│   ├── base/online-boutique/           # Stage 3: Google Online Boutique manifests (11 services)
│   ├── apps/wishlist-service/          # Stage 4: Deployment, ClusterIP Service, HPA (1–5 pods)
│   └── ingress/                        # Stage 4: AWS ALB Ingress routing rules
├── monitoring/
│   ├── prometheus/                     # Stage 5: kube-prometheus-stack Helm values + ServiceMonitor
│   ├── loki/                           # Stage 5: Grafana Loki & Promtail Helm values
│   ├── alertmanager/                   # Stage 5: Alertmanager webhook config + PrometheusRules
│   └── grafana/dashboards/             # Stage 5: Unified SRE dashboard JSON export
├── load-testing/
│   └── k6/                             # Stage 5: k6 stress & error-injection scripts
├── scripts/                            # Helper scripts (build/push to ECR, bootstrap, teardown)
└── docs/
    ├── architecture/                   # System architecture diagrams (Mermaid / PNG)
    └── screenshots/                    # Grafana, HPA scaling, Slack/Discord alert screenshots
```

---

## Confirmed Architecture Decisions

| Decision | Choice | Rationale |
| :--- | :--- | :--- |
| **Stack** | **Python 3.12 + FastAPI** | Concise codebase; `prometheus-fastapi-instrumentator` automatically exposes HTTP request count, latency histograms, and status metrics. |
| **Provisioning** | **Terraform (`terraform-aws-modules`)** | Strong resume signal; uses battle-tested `terraform-aws-modules/vpc/aws` and `terraform-aws-modules/eks/aws` modules. |
| **Nodes** | **3 × `t3.large`** | Sufficient RAM/CPU/ENI headroom for 11 Online Boutique pods, `wishlist-service`, monitoring stack, and HPA scale-up. |
| **AWS Region** | **`ap-southeast-2` (Sydney)** | Configured in AWS CLI (`ap-southeast-2`). |
| **Routing** | **Path-based, single host** | `/` → `frontend` (Online Boutique), `/wishlist` → `wishlist-service` behind a single ALB and DNS name. |
| **Protocol** | **HTTP on ALB DNS first** | Zero domain/cert prerequisite; Route 53 + ACM HTTPS can be layered on later. |

---

## Stage-by-Stage Execution Plan

### Stage 1: Build & Containerize Custom Service (`wishlist-service`)
**Target directory:** `services/wishlist-service/`

- **What will be built:**
  - `app/main.py` (Python 3.12 + FastAPI + `prometheus-fastapi-instrumentator`):
    - `GET /health` (and `GET /wishlist/health`) → returns `200 OK` (`{"status": "healthy"}`) for Kubernetes liveness/readiness probes and external ALB smoke tests.
    - `GET /metrics` → automatically exposes Prometheus metrics (`http_requests_total`, `http_request_duration_seconds`, status codes) via `prometheus-fastapi-instrumentator`, plus a custom `wishlist_items_total` gauge.
    - Wishlist CRUD endpoints under `/wishlist` (`GET /wishlist`, `POST /wishlist`, `DELETE /wishlist/{item_id}`) backed by thread-safe in-memory storage so path-based ALB routing (`/wishlist`) works without rewrite rules.
    - Controlled chaos/test hook (`GET /wishlist/chaos/error`) to deliberately trigger HTTP `500` responses during Stage 5 alert testing.
  - `tests/test_app.py`: Automated `pytest` suite verifying `/health`, `/metrics`, `/wishlist` CRUD, and `/wishlist/chaos/error`.
  - `Dockerfile`: Multi-stage build (`builder` stage builds wheels on `python:3.12-slim`; runtime stage copies wheels and app code into a clean `python:3.12-slim`, creates non-root user `appuser`, exposes port `8080`, runs `uvicorn app.main:app --host 0.0.0.0 --port 8080`).
- **Verification Gate:**
  1. Run unit tests locally (`pytest`).
  2. `docker build -t wishlist-service:v1 services/wishlist-service`
  3. `docker run -d -p 8080:8080 --name wishlist-test wishlist-service:v1`
  4. Verify `http://localhost:8080/health` returns `200`, `http://localhost:8080/metrics` outputs Prometheus metrics, and `docker exec wishlist-test id` confirms non-root user.

---

### Stage 2: Push Image to Amazon ECR
**Target directories:** `infra/terraform/modules/ecr/`, `infra/terraform/envs/ecr/`, `scripts/`

- **Prerequisites:** AWS CLI v2 configured (`aws sts get-caller-identity` succeeds) with IAM permissions for ECR.
- **What will be built:**
  - Private ECR repository `wishlist-service` (via Terraform or AWS CLI) with image tag mutability/scan-on-push and a lifecycle policy keeping recent images to control storage costs.
  - Helper script `scripts/build-and-push.ps1` (and/or `.sh`) automating:
    1. `aws ecr get-login-password --region <region> | docker login --username AWS --password-stdin <aws-account-id>.dkr.ecr.<region>.amazonaws.com`
    2. `docker tag wishlist-service:v1 <aws-account-id>.dkr.ecr.<region>.amazonaws.com/wishlist-service:v1`
    3. `docker push <aws-account-id>.dkr.ecr.<region>.amazonaws.com/wishlist-service:v1`
- **Verification Gate:**
  - `aws ecr describe-images --repository-name wishlist-service` shows image tag `v1` pushed and scanned.

---

### Stage 3: Provision AWS EKS & Deploy Online Boutique
**Target directories:** `infra/terraform/envs/dev/`, `k8s/base/online-boutique/`

- **What will be built:**
  - **VPC & EKS Cluster (`terraform-aws-modules` in `ap-southeast-2`):**
    - `terraform-aws-modules/vpc/aws`: Multi-AZ VPC across `ap-southeast-2a`, `ap-southeast-2b`, `ap-southeast-2c` with public subnets (tagged `kubernetes.io/role/elb = 1`), private subnets (tagged `kubernetes.io/role/internal-elb = 1`), and NAT Gateway.
    - `terraform-aws-modules/eks/aws`: EKS cluster (v1.31) with OIDC/IRSA enabled, EBS CSI driver add-on (for Prometheus/Loki persistent volumes), and a managed node group of **3 × `t3.large`** instances.
    - `metrics-server` installed so `kubectl top` and Stage 4 HPA work out of the box.
  - **Online Boutique Deployment:**
    - Fetch/store `release/kubernetes-manifests.yaml` from `GoogleCloudPlatform/microservices-demo` inside `k8s/base/online-boutique/` (optionally disabling the built-in `loadgenerator` initially until Stage 5 so idle load doesn't skew baseline metrics).
    - Apply manifests: `kubectl apply -f k8s/base/online-boutique/kubernetes-manifests.yaml`.
- **Verification Gate:**
  - `kubectl get nodes` shows 3 `Ready` `t3.large` nodes.
  - `kubectl get pods` shows all 11 Online Boutique pods in `Running` (`1/1` or `2/2` Ready).
  - `kubectl get svc frontend-external` returns an active Load Balancer URL that opens the Online Boutique storefront in a browser.

---

### Stage 4: Deploy `wishlist-service` & Configure ALB Ingress
**Target directories:** `k8s/apps/wishlist-service/`, `k8s/ingress/`

- **What will be built:**
  - `k8s/apps/wishlist-service/deployment.yaml`:
    - Image pointing to `<aws-account-id>.dkr.ecr.<region>.amazonaws.com/wishlist-service:v1`.
    - Explicit CPU/memory `requests` (e.g., `100m` / `128Mi`) and `limits` (e.g., `250m` / `256Mi`) — required for HPA percentage calculation.
    - `livenessProbe` and `readinessProbe` targeting `GET /health` on port `8080`.
  - `k8s/apps/wishlist-service/service.yaml`:
    - `ClusterIP` Service exposing port `80` → `targetPort: 8080`, labeled cleanly (e.g., `app: wishlist-service`) for `ServiceMonitor` discovery.
  - `k8s/apps/wishlist-service/hpa.yaml`:
    - `HorizontalPodAutoscaler` (`autoscaling/v2`) targeting `wishlist-service`, `minReplicas: 1`, `maxReplicas: 5`, scaling at `averageUtilization: 70` CPU.
  - **AWS Load Balancer Controller + HTTP Path-Based Ingress:**
    - Install AWS Load Balancer Controller in `kube-system` via Helm + IRSA IAM policy.
    - Create `k8s/ingress/alb-ingress.yaml` (`ingressClassName: alb`, HTTP port `80` on ALB DNS first) routing:
      - `/wishlist` (`Prefix`) → `wishlist-service:80`
      - `/` (`Prefix`) → `frontend:80` (Online Boutique)
      *(Note: `/wishlist` is ordered before `/` so ALB routes wishlist requests first and sends all other store traffic to `frontend`. Route 53 + ACM HTTPS can be added later.)*
    - Switch `frontend-external` from `LoadBalancer` to `ClusterIP` (optional cleanup) once ALB Ingress handles external traffic so you don't pay for two separate AWS Load Balancers.
- **Verification Gate:**
  - `kubectl get pods -l app=wishlist-service` is `Running` and `READY 1/1`.
  - `kubectl get hpa wishlist-hpa` reports current CPU % (not `<unknown>`).
  - `kubectl get ingress` shows an ALB address; curling `<ALB-URL>/` loads Online Boutique and `<ALB-URL>/wishlist/health` returns `200 OK` from `wishlist-service`.

---

### Stage 5: Full-Stack Observability, Chaos/Load Testing & Teardown
**Target directories:** `monitoring/`, `load-testing/k6/`, `docs/`

1. **Install Monitoring Stack (Helm):**
   - `monitoring/prometheus/values.yaml` + `kube-prometheus-stack` in namespace `monitoring` (Prometheus, Grafana, Alertmanager).
   - `monitoring/loki/values.yaml` + Grafana `loki` / `promtail` (or `loki-stack`) in namespace `monitoring` for centralized container logs.
2. **Scrape Custom Metrics (`ServiceMonitor`):**
   - `monitoring/prometheus/wishlist-servicemonitor.yaml` scraping `wishlist-service` port `http` on `/metrics` every `15s`, labeled to match Prometheus `serviceMonitorSelector`.
3. **Unified Grafana Dashboard:**
   - Add Loki data source in Grafana alongside Prometheus.
   - Build and export `monitoring/grafana/dashboards/sre-unified-dashboard.json` displaying:
     - Online Boutique `frontend` request rate & pod health.
     - `wishlist-service` RPS, p95/p99 latency, HTTP 5xx error rate, active pod/replica count, and live container logs.
4. **Alerting (`Alertmanager` + `PrometheusRule`):**
   - `monitoring/alertmanager/prometheus-rules.yaml`:
     - Alert 1: `PodCrashLooping` / `PodRestarting` (any pod in `default` restarts or enters `CrashLoopBackOff`).
     - Alert 2: `WishlistHigh5xxRate` (`wishlist-service` throwing HTTP `500` errors).
   - `monitoring/alertmanager/alertmanager-config.yaml`: Route alerts to a **Slack** or **Discord** incoming webhook (stored via Kubernetes Secret / untracked values file, never committed to git).
5. **Load & Chaos Testing (`k6`):**
   - `load-testing/k6/stress-wishlist.js`: Ramp virtual users to drive CPU > 70% on `wishlist-service` and trigger HPA scaling from `1` → `5` replicas.
   - `load-testing/k6/chaos-errors.js` (plus optional `kubectl delete pod` / faulty image test): Trigger HTTP 500s / pod crash and confirm real-time Slack/Discord alert delivery.
6. **Portfolio Documentation & Clean Teardown:**
   - Save screenshots (`docs/screenshots/`: Online Boutique UI, HPA scale-up `kubectl get hpa -w`, Grafana unified dashboard, Loki logs, Slack/Discord alert notification).
   - Create architecture diagram (`docs/architecture/`) and polish root `README.md` with setup, metrics, and lessons learned.
   - **Teardown Checklist (Cost Protection):**
     1. Delete Kubernetes Ingresses & PVCs first (`kubectl delete ingress --all` & Helm uninstall monitoring stack so AWS deletes ALBs and EBS volumes cleanly).
     2. Run `terraform destroy` (or `eksctl delete cluster`).
     3. Verify in AWS Console / CLI that zero NAT Gateways, EC2 instances, ALBs, or unattached EBS volumes remain.

---

## Prerequisites (Local CLI Tools)

To execute all stages from this machine, ensure the following tools are installed and on `PATH`:
- **Stage 1:** Docker Desktop (or Docker Engine in WSL2)
- **Stage 2:** AWS CLI v2 (`aws configure`)
- **Stage 3–5:** Terraform (`>= 1.6`), `kubectl`, `helm`, and `k6` (for Stage 5 load tests)

---

## Execution Progression

1. **Step 1 (Active):** Implement **Stage 1** (`services/wishlist-service/`), run unit tests, and verify Docker build + `/health` & `/metrics`.
2. **Step 2:** Set up **Stage 2** (ECR Terraform + `scripts/build-and-push.ps1`) and push `v1` to `ap-southeast-2` ECR.
3. **Step 3:** Provision **Stage 3** (Terraform `terraform-aws-modules` VPC + EKS `3 × t3.large` in `ap-southeast-2`) and deploy Online Boutique.
4. **Step 4:** Deploy **Stage 4** (`wishlist-service` manifests, HPA, AWS LB Controller, path-based HTTP ALB Ingress).
5. **Step 5:** Deploy **Stage 5** (Prometheus, Grafana, Loki, Alertmanager, k6 tests), capture portfolio screenshots, write `README.md`, and destroy AWS resources.
