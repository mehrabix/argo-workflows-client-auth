# Argo Workflows smoke test for Airflow TOTP

Standalone Argo Workflows manifests for the
[`airflow-totp-k8s`](https://github.com/mehrabix/airflow-totp-k8s) deployment.

This repository verifies two things independently of the Airflow Helm release:

1. Argo Workflows can schedule and execute a workflow in the `argo` namespace.
2. The custom Airflow image contains the pinned TOTP/DagSmith dependencies and auth modules.

The Airflow deployment itself remains in
[`airflow-totp-k8s`](https://github.com/mehrabix/airflow-totp-k8s); this repository contains only
the Argo Workflows RBAC and smoke-test manifests.

## Contents

| File | Purpose |
| --- | --- |
| `rbac.yaml` | Executor `Role`/`RoleBinding` for `workflowtaskresults` in namespace `argo` |
| `smoke-test.yaml` | Two-step `Workflow`: `hello` and `verify-airflow-image` |

No credentials or cluster-specific values are stored here.

## Prerequisites

- A Kubernetes cluster and `kubectl`.
- Argo Workflows `v4.1.7` installed in namespace `argo`.
- Access to `ghcr.io/mehrabix/airflow-totp:3.4.1-dagsmith` (or a local copy of the image).

For a local cluster where images are preloaded instead of pulled, load these images into the
node's container runtime before running the workflow:

- `quay.io/argoproj/workflow-controller:v4.1.7`
- `quay.io/argoproj/argocli:v4.1.7`
- `quay.io/argoproj/argoexec:v4.1.7`
- `busybox:1.36`
- `ghcr.io/mehrabix/airflow-totp:3.4.1-dagsmith`

## Install Argo Workflows

Install the official `v4.1.7` manifest. Server-side apply avoids the CRD annotation size limit:

```bash
kubectl create namespace argo --dry-run=client -o yaml | kubectl apply -f -
kubectl apply --server-side --force-conflicts -f \
  https://github.com/argoproj/argo-workflows/releases/download/v4.1.7/install.yaml
kubectl -n argo rollout status deploy/workflow-controller --timeout=180s
kubectl -n argo rollout status deploy/argo-server --timeout=180s
```

The official `install.yaml` creates the controller/server RBAC but does not bind the executor
permission to the `default` ServiceAccount. Apply the minimal executor RBAC once:

```bash
kubectl apply -f rbac.yaml
```

The smoke workflow intentionally does **not** set `serviceAccountName: argo`; using the `argo`
ServiceAccount for workflow pods fails with a forbidden error because it lacks the executor
permission. Workflow pods use the `default` ServiceAccount, which `rbac.yaml` grants the required
`workflowtaskresults` access.

## Run the smoke test

```bash
kubectl -n argo create -f smoke-test.yaml
kubectl -n argo get workflows
```

Wait for completion and inspect the result:

```bash
WF=$(kubectl -n argo get workflows \
  --sort-by=.metadata.creationTimestamp \
  -o jsonpath='{.items[-1].metadata.name}')

kubectl -n argo wait \
  --for=jsonpath='{.status.phase}'=Succeeded \
  workflow/"$WF" --timeout=180s

kubectl -n argo get workflow "$WF" -o wide
kubectl -n argo get pods -l workflows.argoproj.io/workflow="$WF"
kubectl -n argo logs -l workflows.argoproj.io/workflow="$WF" -c main --tail=-1
```

A successful run shows:

- Workflow phase: `Succeeded`
- `hello` node: `Succeeded`
- `verify-airflow-image` node: `Succeeded`

The verification log should contain:

```text
apache-airflow==3.4.1
airflow-dagsmith==0.2.0
pyotp==2.12.5
segno==1.6.6
TOTP auth manager modules present
```

## Cleanup

Delete the completed test workflow:

```bash
kubectl -n argo delete workflow "$WF"
```

To remove Argo Workflows itself, delete the namespace and the cluster-scoped resources created by
the install manifest. Review the manifest before deleting CRDs if other workflows use the cluster.
