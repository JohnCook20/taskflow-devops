# Plan stage – TaskFlow

## Vision
A lightweight REST API for creating and tracking tasks, delivered through an automated, monitored CI/CD pipeline.

## User stories (MoSCoW)

| ID | Story | Priority | Acceptance criteria |
|----|-------|----------|---------------------|
| US-01 | As a user I can create a task with a title | Must | POST /tasks → 201; empty or >120-char title → 400 |
| US-02 | As a user I can list and filter tasks by done status | Must | GET /tasks, ?done=true/false |
| US-03 | As a user I can view, update and delete a task | Must | 200/204, unknown id → 404 |
| US-04 | As an operator I can check service health | Must | GET /health returns status + version + environment |
| US-05 | As a developer, every push is linted, tested and built automatically | Must | Pipeline fails on lint error, failing test or coverage < 90% |
| US-06 | As a developer, passing builds are released as versioned container images | Must | Image tagged 1.0.N in the registry (N = pipeline run number) |
| US-07 | As an operator, changes deploy to staging then production with an approval gate | Must | Smoke test passes before promotion |
| US-08 | As an operator I can see request rate, errors and latency | Should | Grafana dashboard + Prometheus alerts |
| US-09 | As an operator, a bad release can be rolled back | Should | kubectl rollout undo on failure |
| US-10 | As a user my tasks persist in a database | Could | Out of scope (future work) |

## Planned timeline

| Week | Tasks | Stage |
|------|-------|-------|
| 1 | Repository, branching strategy, user stories | Plan |
| 1 | Flask API (US-01–04), unit tests | Code / Test |
| 2 | Dockerfile, docker-compose, flake8, coverage gate | Build |
| 2 | CI pipeline in GitHub Actions (push and pull request triggers, nightly cron) | Build / Test |
| 3 | Image release to GHCR, Kubernetes manifests, staging + production deploy on AWS EC2 (k3s) | Release / Deploy |
| 3 | Prometheus, Grafana, alerts; record 2-minute pipeline video | Operate / Monitor |
| 4 | Write report, collect screenshots, final review | – |

## Actual delivery (from the Git history)

| Date | Work |
|------|------|
| 20 Nov 2026 | Initial project, CI pipeline, container release to GHCR, staging and production Kubernetes configuration (local cluster) |
| 4 Dec 2026 | First AWS deployment via Systems Manager using GitHub OIDC (PR #2) |
| 14 Dec 2026 | Kubernetes (k3s) on AWS EC2 in eu-north-1 (PR #3); IAM access-key authentication because OIDC is unavailable on the AWS Free plan (PR #4); Prometheus targets for AWS |

## Branching and workflow
`main` is always deployable. Changes arrive from `feature/<name>` or `fix/<name>` branches through a pull request. Commit messages follow the form `feat: ...` / `fix: ...`.

## Definition of done
Change merged through a pull request with passing checks, tests added, pipeline green, deployed to staging, documented.
