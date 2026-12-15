# Deploying TaskFlow to Kubernetes on AWS (GitHub Actions → IAM user → SSM → k3s)

**Design:** GitHub Actions authenticates to AWS with the access key of a tightly scoped **IAM user**,
held in encrypted GitHub secrets. (OpenID Connect with short-lived credentials was the intended design,
but the AWS Free plan does not offer identity providers, so it could not be used; see section 6.)
It deploys through **AWS Systems Manager (SSM)**,
so there is **no SSH key and no open port 22**. Each of the two EC2 servers (staging, production)
runs a single-node **k3s** Kubernetes cluster, and the pipeline applies the Kustomize overlay in
`k8s/overlays/<environment>`: Deployment (rolling updates, probes), Service (NodePort) and HPA.

**Why k3s and not Amazon EKS?** k3s is a CNCF-certified, lightweight Kubernetes distribution that runs
the same manifests. EKS is the managed, production-grade option but bills its control plane hourly
(roughly $70+ per month before worker nodes, so check current pricing), which is out of proportion for
coursework. k3s also bundles metrics-server, so the HPA works without the `--kubelet-insecure-tls`
workaround needed on Docker Desktop. Discuss this trade-off in the report.

**Region:** this guide uses **eu-north-1 (Stockholm)**. Use ONE region for everything and keep the
console region menu on it, because resources in other regions will not appear. IAM and billing
are global.

> **Cost:** new AWS accounts get free-plan credits and `t3.small` is marked free-tier eligible. Still
> create the budget alert first, stop instances when not working (a stopped instance gets a **new public
> IP** on restart, so update the URL variables or attach an Elastic IP), and delete everything after
> marking.

## 1. Spending alarm
Billing and Cost Management → Budgets → Create budget → *Zero spend budget* → your email.

## 2. Instance role (lets the servers register with Systems Manager)
IAM → Roles → Create role → AWS service → EC2 → attach **AmazonSSMManagedInstanceCore** → name
`taskflow-ec2-ssm-role`.

## 3. Security group
EC2 → Security Groups → Create: name `taskflow-web-sg`, default VPC.
Inbound: **Custom TCP 30080-30081** from Anywhere-IPv4 (the Kubernetes NodePorts: staging 30080,
production 30081). **No port 22 rule.**

## 4. Launch two instances
EC2 → Launch instance, twice (`taskflow-staging`, `taskflow-production`):
- AMI **Amazon Linux 2023**, type **t3.small** (2 GB; k3s is tight on 1 GB)
- Key pair: **Proceed without a key pair**
- Network: auto-assign public IP **Enable**; security group `taskflow-web-sg`
- Advanced → IAM instance profile `taskflow-ec2-ssm-role`
- Advanced → **User data**:
  ```bash
  #!/bin/bash
  curl -sfL https://get.k3s.io | sh -s - --write-kubeconfig-mode 644
  ```
Note both **Instance IDs** (`i-...`) and **public IPs**.

## 5. Check the servers
- Systems Manager → Fleet Manager: both **Online** (2-5 minutes).
- Systems Manager → Session Manager → Start session → `sudo k3s kubectl get nodes` → one node `Ready`.
  Screenshot: `taskflow-aws-k3s-node-ready.png`.
- Launched with different user data? Run in a session:
  `curl -sfL https://get.k3s.io | sudo sh -s - --write-kubeconfig-mode 644`

## 6. Let GitHub log in to AWS (IAM user)
OIDC (a short-lived role) is the better design, but the AWS Free plan does not offer identity providers,
so the pipeline uses an IAM user with the smallest permissions that work. A production system should
use OIDC and rotate keys.
1. IAM → Users → Create user `github-actions-taskflow`. No console access.
2. Add this **inline permissions policy** (replace the placeholders; region is `eu-north-1`):
   ```json
   {
     "Version": "2012-10-17",
     "Statement": [
       {
         "Effect": "Allow",
         "Action": "ssm:SendCommand",
         "Resource": [
           "arn:aws:ssm:eu-north-1::document/AWS-RunShellScript",
           "arn:aws:ec2:eu-north-1:<ACCOUNT_ID>:instance/<STAGING_INSTANCE_ID>",
           "arn:aws:ec2:eu-north-1:<ACCOUNT_ID>:instance/<PROD_INSTANCE_ID>"
         ]
       },
       {
         "Effect": "Allow",
         "Action": ["ssm:GetCommandInvocation", "ssm:ListCommandInvocations"],
         "Resource": "*"
       }
     ]
   }
   ```
3. Security credentials → Create access key (use case: third-party service). Copy both values once.
   Never commit them, paste them into chat, or show them in screenshots.

## 7. Configure GitHub
Settings → Secrets and variables → Actions.

**Secrets** (encrypted): `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY` from section 6.

**Variables** (none are secret):

| Variable | Value |
|---|---|
| `DEPLOY_ENABLED` | `true` |
| `AWS_REGION` | `eu-north-1` |
| `STAGING_INSTANCE_ID` | `i-...` |
| `PROD_INSTANCE_ID` | `i-...` |
| `STAGING_URL` | `http://<staging-public-ip>:30080` |
| `PROD_URL` | `http://<production-public-ip>:30081` |

Settings → Environments: create `staging`, and `production` with **Required reviewers** (yourself) =
manual approval gate.
Make the image pullable: GitHub profile → Packages → `taskflow` → Package settings → visibility **Public**.

## 8. Run it
Push to `main` (or `git commit --allow-empty -m "ci: deploy" && git push`). The run goes
Test → Build → Release → Deploy staging (k3s) → smoke test → *waiting for approval* → Deploy
production → smoke test. Then:
```bash
curl http://<staging-ip>:30080/health
curl http://<production-ip>:30081/health
```
Same version, different `environment`.

`scripts/aws_deploy_k8s.sh` ships the `k8s/` folder to the instance inside the SSM command, sets the
overlay's image tag to the new version, runs `kubectl apply -k`, waits for `rollout status`, and runs
`kubectl rollout undo` if the rollout fails. Rolling updates (`maxUnavailable: 0`) give zero-downtime
releases.

## 9. Monitoring
Edit `monitoring/prometheus.aws.yml` with the two public IPs (ports 30080 and 30081 are already set),
then on your PC: `docker compose -f docker-compose.monitoring.yml up -d` → Prometheus :9090,
Grafana :3000. Generate traffic:
`for i in $(seq 1 200); do curl -s -XPOST http://<staging-ip>:30080/tasks -H 'Content-Type: application/json' -d '{"title":"t"}' >/dev/null; done`

## 10. Evidence (Deploy + Operate)
- `taskflow-aws-ec2-instances-running.png`, `taskflow-aws-fleet-manager-online.png`, `taskflow-aws-security-group-nodeports.png`
- `taskflow-aws-k3s-node-ready.png`: `k3s kubectl get nodes`
- `taskflow-aws-k8s-pods-staging.png` / `-production.png`: `sudo k3s kubectl get pods,svc,hpa -n taskflow-<env>`
- `taskflow-aws-k8s-rollout-history.png`: `sudo k3s kubectl -n taskflow-production rollout history deployment/taskflow`
- `taskflow-aws-health-staging.png` / `-production.png`: `/health`
- Pipeline run showing staging → approval → production; the IAM user's policy
- Rollback demo: push a commit that breaks `/health`; show the failed job and the old version still serving
- Alert demo: `sudo k3s kubectl -n taskflow-staging scale deployment taskflow --replicas=0`, screenshot the firing alert, scale back to 1

## Troubleshooting
- *AccessDenied on ssm:SendCommand*: the IAM user's policy has the wrong instance IDs or region.
- Instance not in Fleet Manager: instance role not attached, no public IP, or wait a few minutes.
- `k3s: command not found`: user data still running. Check `/var/log/cloud-init-output.log`.
- `ImagePullBackOff`: the GHCR package is still private.
- HPA shows `<unknown>`: metrics-server needs about a minute after the pods start.
- Smoke test times out: security group missing 30080-30081, or the URL variable has the wrong IP/port.
- Region mismatch: console region menu or `AWS_REGION` differs from where the instances are.

## 11. Clean up after marking
Terminate both EC2 instances, delete the security group, the IAM user (and its access key), the IAM role, and
check Billing shows no running resources.
