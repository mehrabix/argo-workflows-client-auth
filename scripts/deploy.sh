#!/usr/bin/env bash
# =============================================================================
# Deploy Argo Workflows with the official Helm chart using client authentication,
# then create the client ServiceAccount access token per the official docs.
#
# Prerequisites:
#   - kubectl configured against the target cluster
#   - helm 3/4
# =============================================================================
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

RELEASE_NAME="argo-workflows"
ARGO_NAMESPACE="argo"
CHART_REPO_NAME="argo"
CHART_REPO_URL="https://argoproj.github.io/argo-helm"
CHART_NAME="argo-workflows"
CHART_VERSION="2.0.22"

for cmd in kubectl helm; do
  command -v "$cmd" >/dev/null 2>&1 || {
    echo "$cmd is required" >&2
    exit 1
  }
done

echo "1/3 Installing official Argo Workflows chart ${CHART_VERSION} with client auth..."
helm repo add "$CHART_REPO_NAME" "$CHART_REPO_URL" --force-update >/dev/null
helm repo update "$CHART_REPO_NAME" >/dev/null
helm upgrade --install "$RELEASE_NAME" "$CHART_REPO_NAME/$CHART_NAME" \
  --namespace "$ARGO_NAMESPACE" \
  --create-namespace \
  --version "$CHART_VERSION" \
  -f "$ROOT_DIR/helm/values.yaml" \
  --wait \
  --timeout 10m

echo "2/3 Waiting for Argo Workflows server and controller..."
kubectl -n "$ARGO_NAMESPACE" rollout status deployment/argo-workflows-server --timeout=180s
kubectl -n "$ARGO_NAMESPACE" rollout status deployment/argo-workflows-workflow-controller --timeout=180s

echo "3/3 Creating the argo-client access token..."
"$ROOT_DIR/scripts/create-token.sh"

cat <<'EOF'

Argo Workflows with client authentication is ready.

Start the port-forward:
  kubectl -n argo port-forward svc/argo-workflows-server 2746:2746

Get the access token:
  kubectl -n argo get secret argo-client.service-account-token \
    -o jsonpath='{.data.token}' | base64 --decode; echo

Run the smoke workflow:
  kubectl -n argo create -f workflows/smoke-test.yaml
  kubectl -n argo get workflows
EOF
