#!/usr/bin/env bash
# =============================================================================
# Remove the Argo Workflows Helm release, access token resources, and namespace.
#
# Set DELETE_CRDS=1 to also delete the Argo Workflows CRDs (destroys all
# Workflow resources in the cluster).
# =============================================================================
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

helm uninstall argo-workflows --namespace argo 2>/dev/null || true
kubectl delete -f "$ROOT_DIR/k8s/access-token" --ignore-not-found 2>/dev/null || true
kubectl delete namespace argo --ignore-not-found --wait=false >/dev/null 2>&1 || true

if [[ "${DELETE_CRDS:-0}" == "1" ]]; then
  kubectl delete crd \
    clusterworkflowtemplates.argoproj.io \
    cronworkflows.argoproj.io \
    workflowartifactgctasks.argoproj.io \
    workfloweventbindings.argoproj.io \
    workflows.argoproj.io \
    workflowtaskresults.argoproj.io \
    workflowtasksets.argoproj.io \
    workflowtemplates.argoproj.io \
    --ignore-not-found >/dev/null 2>&1 || true
fi

echo "Cleanup requested. Remaining namespaced resources may take a moment to terminate."
