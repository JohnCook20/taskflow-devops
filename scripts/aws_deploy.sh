#!/usr/bin/env bash
# Usage: scripts/aws_deploy.sh <instance-id> <image:tag> <environment> <version>
# Runs the new container on an EC2 instance through AWS Systems Manager (no SSH needed).
# If the new container fails its health check, the previous image is restored (rollback).
set -euo pipefail
INSTANCE_ID="${1:?instance id}"; IMAGE="${2:?image}"; ENVIRONMENT="${3:?environment}"; VERSION="${4:?version}"

read -r -d '' REMOTE <<SCRIPT || true
set -e
PREV=\$(docker inspect --format '{{.Config.Image}}' taskflow 2>/dev/null || true)
docker pull ${IMAGE}
docker rm -f taskflow 2>/dev/null || true
run_app() { docker run -d --name taskflow --restart unless-stopped -p 80:5000 -e APP_ENV=\$2 -e APP_VERSION=\$3 \$1; }
run_app ${IMAGE} ${ENVIRONMENT} ${VERSION}
for i in \$(seq 1 20); do
  if curl -fsS http://localhost:80/health >/dev/null; then echo "healthy: ${IMAGE}"; exit 0; fi
  sleep 2
done
echo "new version unhealthy - rolling back to \$PREV"
docker rm -f taskflow || true
if [ -n "\$PREV" ]; then run_app \$PREV ${ENVIRONMENT} previous; fi
exit 1
SCRIPT

CMD_ID=$(aws ssm send-command \
  --instance-ids "$INSTANCE_ID" \
  --document-name "AWS-RunShellScript" \
  --comment "Deploy taskflow $VERSION to $ENVIRONMENT" \
  --parameters "$(python3 -c 'import json,sys; print(json.dumps({"commands":[sys.argv[1]]}))' "$REMOTE")" \
  --query "Command.CommandId" --output text)
echo "SSM command: $CMD_ID"

if ! aws ssm wait command-executed --command-id "$CMD_ID" --instance-id "$INSTANCE_ID"; then
  aws ssm get-command-invocation --command-id "$CMD_ID" --instance-id "$INSTANCE_ID" \
    --query "[StandardOutputContent,StandardErrorContent]" --output text || true
  echo "Deployment to $ENVIRONMENT failed"; exit 1
fi
aws ssm get-command-invocation --command-id "$CMD_ID" --instance-id "$INSTANCE_ID" \
  --query "StandardOutputContent" --output text
