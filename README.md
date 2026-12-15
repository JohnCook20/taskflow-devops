# TaskFlow – DevOps case study (DAT6005 WRIT1)

A small task-tracking REST API (Python / Flask) built to demonstrate the **full DevOps lifecycle**:
Plan → Code → Build → Test → Release → Deploy → Operate → Monitor.

| Stage | Where it lives |
|---|---|
| Plan | `docs/PLAN.md` (user stories, tasks, timeline) |
| Code | `app/`, Git + GitHub, Docker config (`Dockerfile`, `docker-compose.yml`) |
| Build | `Dockerfile` (multi-stage), pipeline *Build Image* stage |
| Test | `tests/` – pytest unit + integration, flake8 lint, 90% coverage gate, smoke tests |
| Release | Versioned images (`1.0.<run number>`) pushed to GHCR by the pipeline |
| Deploy | `k8s/` Kustomize overlays on k3s (AWS EC2) via SSM, manual approval gate |
| Operate | k8s probes, rolling updates, HPA autoscaling, `rollout undo` on failure |
| Monitor | `/metrics` → Prometheus (`monitoring/`) → Grafana dashboard + alert rules |

The pipeline is defined in **`.github/workflows/ci-cd.yml`** (GitHub Actions).

## Run it locally (5 minutes)
```bash
python -m venv venv && source venv/bin/activate        # Windows: venv\Scripts\activate
pip install -r requirements-dev.txt
flake8 app tests && pytest tests/test_api.py           # lint + unit tests + coverage

APP_VERSION=1.0.0 docker compose up -d --build         # app + Prometheus + Grafana
scripts/smoke_test.sh http://localhost:5000 1.0.0
```
- API: http://localhost:5000/tasks · health: `/health` · metrics: `/metrics`
- Prometheus: http://localhost:9090 (Status → Targets) · Grafana: http://localhost:3000 (admin/admin) → *TaskFlow Overview*
- Generate traffic for the dashboard: `for i in $(seq 1 200); do curl -s -XPOST localhost:5000/tasks -H 'Content-Type: application/json' -d '{"title":"t"}' >/dev/null; done`

## Set up the pipeline

### GitHub Actions (no server needed)
1. Create a GitHub repo, push this project to `main`.
2. Edit `YOUR_GITHUB_USER` in `k8s/base/deployment.yaml`.
3. Push. **Test → Build → Integration test → Push image to GHCR** runs automatically (also nightly via cron).
4. **Deploy to AWS Kubernetes (k3s on EC2 via SSM, using an IAM user's access key in GitHub secrets):** follow `docs/AWS_SETUP.md` (region eu-north-1). The deploy jobs are skipped until you set the repo variable `DEPLOY_ENABLED=true`.
   (`k8s/` holds the manifests used by both the local cluster and AWS.)

### Staging / production targets
- **Kubernetes:** two clusters or two namespaces on one cluster (`taskflow-staging`, `taskflow-production`). Cheap options: k3s on a cloud VM, minikube, or a managed cluster.

## Notes
- Task data is held in memory (kept deliberately simple so the focus stays on DevOps); the container runs a single gunicorn worker for that reason.
- Replace every `YOUR_…` placeholder before running.
- Declare any AI assistance in line with Cardiff Met's academic-misconduct / AI guidance.
