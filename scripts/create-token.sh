#!/usr/bin/env bash
# =============================================================================
# Create the Argo Workflows client ServiceAccount, RBAC, and access token Secret.
#
# Follows the official access token guide:
# https://argo-workflows.readthedocs.io/en/latest/access-token/#token-creation
#
# The token value is generated and stored by Kubernetes in the
# argo/argo-client.service-account-token Secret. It is never written to this
# repository. Set PRINT_TOKEN=1 to print the ready-to-use Authorization header.
# =============================================================================
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

command -v kubectl >/dev/null 2>&1 || {
  echo "kubectl is required" >&2
  exit 1
}

if ! kubectl get namespace argo >/dev/null 2>&1; then
  kubectl create namespace argo >/dev/null
fi

echo "Applying access token ServiceAccount, Role, RoleBinding, and Secret..."
kubectl apply -f "$ROOT_DIR/k8s/access-token"

TOKEN_B64=""
for _ in $(seq 1 60); do
  TOKEN_B64="$(kubectl -n argo get secret argo-client.service-account-token \
    -o jsonpath='{.data.token}' 2>/dev/null || true)"
  if [[ -n "$TOKEN_B64" ]]; then
    break
  fi
  sleep 1
done

if [[ -z "$TOKEN_B64" ]]; then
  echo "Timed out waiting for Kubernetes to populate argo-client.service-account-token" >&2
  exit 1
fi

TOKEN="$(printf '%s' "$TOKEN_B64" | base64 --decode)"

if [[ "${PRINT_TOKEN:-0}" == "1" ]]; then
  printf 'Bearer %s\n' "$TOKEN"
fi

cat <<'EOF'

Access token Secret is ready: argo/argo-client.service-account-token

Export the token for CLI/API use (never commit it):

  export ARGO_TOKEN="Bearer $(kubectl -n argo get secret argo-client.service-account-token -o jsonpath='{.data.token}' | base64 --decode)"
  echo "$ARGO_TOKEN"

Start the Argo Server port-forward:

  kubectl -n argo port-forward svc/argo-workflows-server 2746:2746

Test the token against the API:

  curl -i http://localhost:2746/api/v1/workflows/argo -H "Authorization: $ARGO_TOKEN"

The token is intentionally scoped to workflows in the argo namespace. Requests
for other resources (for example workflow-templates) are rejected with 403.
Revoke or rotate it by deleting and re-applying the token Secret:

  kubectl -n argo delete secret argo-client.service-account-token
  kubectl apply -f k8s/access-token/token-secret.yaml
EOF
