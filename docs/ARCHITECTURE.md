# Architecture

TaskFlow is delivered through a single GitHub Actions workflow (`.github/workflows/ci-cd.yml`) that tests, builds and releases a container image, then deploys it to two AWS environments running Kubernetes (k3s). Prometheus and Grafana monitor both environments.

```mermaid
flowchart TB
  Dev[Developer] -- "push / pull request" --> GH[(GitHub repository)]
  Cron[Nightly schedule] --> CI
  GH --> CI["GitHub Actions CI<br/>flake8, pytest with 90% gate,<br/>Docker build, integration test"]
  CI --> R[("GitHub Container Registry<br/>image 1.0.N")]
  R --> S["Deploy to staging<br/>and smoke test"]
  S --> A{"Manual approval<br/>production environment"}
  A --> P["Deploy to production,<br/>smoke test, rollback on failure"]
  subgraph AWS["AWS eu-north-1, deployed through Systems Manager"]
    SE["Staging EC2 t3.small<br/>k3s, NodePort 30080"]
    PE["Production EC2 t3.small<br/>k3s, NodePort 30081"]
  end
  S --> SE
  P --> PE
  SE -. "/metrics" .-> PR[Prometheus]
  PE -. "/metrics" .-> PR
  PR --> G[Grafana dashboards]
  PR --> AL[Alert rules]
```

## Pipeline stages

| Stage | What happens | Where |
|---|---|---|
| Lint and unit tests | flake8, then pytest with a 90% coverage gate; JUnit and coverage reports uploaded as the `test-reports` artefact | GitHub-hosted runner |
| Build and integration test | Multi-stage Docker build, started with docker compose; integration and smoke tests run against it | GitHub-hosted runner |
| Release | Image pushed to GitHub Container Registry as `1.0.<run number>` and `latest`, using the built-in `GITHUB_TOKEN` | GHCR |
| Deploy to staging | Manifests sent to the staging instance with AWS Systems Manager `send-command`; Kustomize staging overlay applied; `kubectl rollout status`; smoke test of the public URL | AWS EC2 (k3s) |
| Approval | A required reviewer must approve the `production` GitHub Environment | GitHub |
| Deploy to production | Same script with the production overlay; `kubectl rollout undo` if the rollout fails; smoke test | AWS EC2 (k3s) |

Deploy jobs run only on a push to `main` and only when the repository variable `DEPLOY_ENABLED` is `true`. Pull requests and the nightly schedule run the test and build jobs only.

## Environments

| Environment | Runtime | Replicas | Purpose |
|---|---|---|---|
| CI | docker compose on the runner | 1 | Integration and smoke tests |
| Staging | AWS EC2 `t3.small` running k3s, namespace `taskflow-staging`, NodePort 30080 | 1 (autoscaler 1 to 2) | Pre-production verification |
| Production | AWS EC2 `t3.small` running k3s, namespace `taskflow-production`, NodePort 30081 | 2 (autoscaler 2 to 5, 70% CPU target) | Live service |

## Kubernetes

Manifests use Kustomize: `k8s/base` holds the Deployment, Service and Horizontal Pod Autoscaler, and `k8s/overlays/staging` and `k8s/overlays/production` set the namespace, replica count and environment variable. The Deployment has readiness and liveness probes on `/health`, resource requests and limits, and a rolling update strategy with `maxUnavailable: 0`. k3s bundles metrics-server, which the autoscaler uses.

## Security

- No SSH: the security group `taskflow-web-sg` opens only TCP 30080 to 30081. Shell access and deployment use AWS Systems Manager.
- The EC2 instances use the IAM role `taskflow-ec2-ssm-role` with the `AmazonSSMManagedInstanceCore` policy.
- The pipeline authenticates to AWS with the IAM user `github-actions-taskflow-deploy`, limited to Systems Manager commands on the two instances. Its access key is stored in GitHub encrypted secrets. GitHub OIDC was the intended design, but AWS does not offer identity providers on the Free plan; a production system would use OIDC with short-lived credentials.
- Registry authentication uses the workflow's short-lived `GITHUB_TOKEN`.

## Monitoring

TaskFlow exposes `/metrics` (Prometheus format) and `/health`. Prometheus scrapes both environments every 10 seconds (`monitoring/prometheus.aws.yml`). Alert rules in `monitoring/alerts.yml`: `TaskFlowDown`, `HighErrorRate` (over 5% of requests failing) and `HighLatencyP95` (over 500 ms). A provisioned Grafana dashboard shows service status, running version, request rate, error rate, p95 latency and status codes.

## Known limitations

Tasks are stored in memory, so the API runs one Gunicorn worker per pod and data is lost on restart. Each environment is a single-node cluster. There is no automated vulnerability scanning and no infrastructure-as-code for the servers.
