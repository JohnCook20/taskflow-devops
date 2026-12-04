# Connecting GitHub Actions to AWS

Design: GitHub Actions proves its identity to AWS with **OpenID Connect (OIDC)** and assumes an IAM role, so there are **no long-lived AWS keys stored in GitHub**. It then runs the deployment on two EC2 instances via **AWS Systems Manager (SSM)**, so there is no SSH key or open port 22 either. Both are good security points to evaluate in the report.

> **Cost:** two `t3.micro` instances are free-tier eligible on many accounts, otherwise a few pence per day. Create an AWS Budget alert first, and terminate/stop everything after you are marked.

## 1. Launch two EC2 instances
- AMI: **Amazon Linux 2023**, type `t3.micro` (or `t2.micro`). Names: `taskflow-staging`, `taskflow-production`.
- Security group: inbound **HTTP 80** from anywhere (0.0.0.0/0). Do **not** open port 22.
- IAM role for the instance (EC2 → IAM instance profile): create a role with the managed policy **AmazonSSMManagedInstanceCore** and attach it to both instances.
- Advanced details → **User data**:
  ```bash
  #!/bin/bash
  dnf install -y docker
  systemctl enable --now docker
  ```
- Note each **Instance ID** (`i-0abc...`) and **public IP**. Check Systems Manager → Fleet Manager shows both as *Online* after a couple of minutes.

## 2. Create the GitHub OIDC trust in AWS
1. IAM → Identity providers → **Add provider** → OpenID Connect
   - Provider URL: `https://token.actions.githubusercontent.com`
   - Audience: `sts.amazonaws.com`
2. IAM → Roles → **Create role** → Web identity → that provider → audience `sts.amazonaws.com`. Name it `github-actions-taskflow`.
3. Edit the **trust policy** so only your repo can assume it:
   ```json
   {
     "Version": "2012-10-17",
     "Statement": [{
       "Effect": "Allow",
       "Principal": {"Federated": "arn:aws:iam::<ACCOUNT_ID>:oidc-provider/token.actions.githubusercontent.com"},
       "Action": "sts:AssumeRoleWithWebIdentity",
       "Condition": {
         "StringEquals": {"token.actions.githubusercontent.com:aud": "sts.amazonaws.com"},
         "StringLike": {"token.actions.githubusercontent.com:sub": "repo:<GITHUB_USER>/<REPO>:*"}
       }
     }]
   }
   ```
4. Attach this **permissions policy** (least privilege):
   ```json
   {
     "Version": "2012-10-17",
     "Statement": [
       {
         "Effect": "Allow",
         "Action": "ssm:SendCommand",
         "Resource": [
           "arn:aws:ssm:<REGION>::document/AWS-RunShellScript",
           "arn:aws:ec2:<REGION>:<ACCOUNT_ID>:instance/<STAGING_INSTANCE_ID>",
           "arn:aws:ec2:<REGION>:<ACCOUNT_ID>:instance/<PROD_INSTANCE_ID>"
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
5. Copy the role ARN.

## 3. Configure the GitHub repo
Settings → Secrets and variables → Actions → **Variables** (not secrets; none are sensitive):

| Variable | Example |
|---|---|
| `DEPLOY_ENABLED` | `true` |
| `AWS_ROLE_ARN` | `arn:aws:iam::123456789012:role/github-actions-taskflow` |
| `AWS_REGION` | `eu-west-2` |
| `STAGING_INSTANCE_ID` / `PROD_INSTANCE_ID` | `i-0abc...` |
| `STAGING_URL` / `PROD_URL` | `http://<public-ip>` |

Settings → Environments → create **staging** and **production**. On production add **Required reviewers** (yourself) = the manual approval gate.

## 4. Let EC2 pull the image
Easiest: after the first successful run, GitHub → your profile → Packages → `taskflow` → Package settings → **Change visibility → Public**. (Private alternative: `docker login ghcr.io` on each instance with a read-only PAT.)

## 5. Run it
Push to `main`. The run goes Test → Build → Release → Deploy staging → smoke test → *waiting for approval* → Deploy production → smoke test. Then open `http://<public-ip>/health` for each environment: same version, different `environment`.

Rollback demo: break `/health` in a commit; the deploy script restores the previous image and the job fails.

## 6. Monitoring AWS
Edit `monitoring/prometheus.aws.yml` with the two public IPs, then on your PC (or a third instance):
`docker compose -f docker-compose.monitoring.yml up -d` → Prometheus :9090, Grafana :3000.
If you run it on EC2, restrict ports 9090/3000 to your own IP in its security group.

## Troubleshooting
- *Not authorized to perform sts:AssumeRoleWithWebIdentity* → the `sub` condition does not match `repo:USER/REPO:*`, or the job lacks `permissions: id-token: write`.
- Instance not in SSM → missing instance role, no outbound internet, or wait a few minutes after launch.
- `docker pull` denied → package is still private.
- `bash: docker: command not found` → user data did not finish; check `/var/log/cloud-init-output.log` via SSM Session Manager.
