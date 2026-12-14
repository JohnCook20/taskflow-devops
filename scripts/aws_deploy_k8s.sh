#!/usr/bin/env bash
# Usage: scripts/aws_deploy_k8s.sh <instance-id> <image:tag> <staging|production> <version>
# Deploys the Kustomize overlay for the environment to a single-node k3s cluster on EC2,
# via AWS Systems Manager (no SSH, no open Kubernetes API port). Rolls back on failure.
# Run from the repository root (needs the k8s/ directory).
set -euo pipefail
INSTANCE_ID="${1:?instance id}"; IMAGE="${2:?image:tag}"; ENVIRONMENT="${3:?staging|production}"; VERSION="${4:?version}"
NS="taskflow-${ENVIRONMENT}"
TAG="${IMAGE##*:}"

# Ship the manifests inside the SSM command (small, works with private repos).
MANIFESTS_B64=$(tar czf - k8s | base64 | tr -d '\n')

read -r -d '' REMOTE <<SCRIPT || true
set -e
DIR=\$(mktemp -d)
echo "${MANIFESTS_B64}" | base64 -d | tar xzf - -C "\$DIR"
cd "\$DIR/k8s/overlays/${ENVIRONMENT}"
# point the overlay's image tag at this release (no-op if the overlay has no images: block)
sed -i 's|newTag:.*|newTag: "${TAG}"|' kustomization.yaml
k3s kubectl apply -k .
k3s kubectl -n ${NS} set image deployment/taskflow taskflow=${IMAGE}
if ! k3s kubectl -n ${NS} rollout status deployment/taskflow --timeout=180s; then
  echo "rollout failed - rolling back"
  k3s kubectl -n ${NS} rollout undo deployment/taskflow
  exit 1
fi
k3s kubectl -n ${NS} get pods,svc,hpa -o wide
SCRIPT

CMD_ID=$(aws ssm send-command \
  --instance-ids "$INSTANCE_ID" \
  --document-name "AWS-RunShellScript" \
  --comment "k8s deploy taskflow $VERSION to $ENVIRONMENT" \
  --timeout-seconds 300 \
  --parameters "$(python3 -c 'import json,sys; print(json.dumps({"commands":[sys.argv[1]]}))' "$REMOTE")" \
  --query "Command.CommandId" --output text)
echo "SSM command: $CMD_ID"

if ! aws ssm wait command-executed --command-id "$CMD_ID" --instance-id "$INSTANCE_ID"; then
  aws ssm get-command-invocation --command-id "$CMD_ID" --instance-id "$INSTANCE_ID" \
    --query "[StandardOutputContent,StandardErrorContent]" --output text || true
  echo "Kubernetes deployment to $ENVIRONMENT failed"; exit 1
fi
aws ssm get-command-invocation --command-id "$CMD_ID" --instance-id "$INSTANCE_ID" \
  --query "StandardOutputContent" --output text
