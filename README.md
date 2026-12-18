# Argo Workflows on Kubernetes (official Helm chart) with client authentication

Standalone deployment project for Argo Workflows **v4.1.7** using the official
[`argoproj/argo-helm`](https://github.com/argoproj/argo-helm) chart
(`argo-workflows` **2.0.22**), with **client authentication** and a Kubernetes
ServiceAccount access token created per the official
[Access Token guide](https://argo-workflows.readthedocs.io/en/latest/access-token/#token-creation).

Argo Workflows' built-in `client` auth mode accepts a Kubernetes ServiceAccount
bearer token in the `Authorization` header. Argo Server validates the token
with `SelfSubjectReview` (Kubernetes 1.28+) and authorizes each request using the
ServiceAccount's RBAC. No external identity provider or custom auth proxy is
needed.

This repository deploys **Argo Workflows only**; Airflow is a separate system
and is not installed or required here. It is kept alongside the TOTP project
family as a companion deployment, and its optional smoke test uses the
[`airflow-totp`](https://github.com/mehrabix/airflow-totp) container image to
validate container execution and pinned packages. VMware Horizon
`WorkflowTemplate`s are maintained separately in
[`argo-horizon-workflows`](https://github.com/mehrabix/argo-horizon-workflows);
this repository remains a client-auth deployment example. No secrets or
generated token values are stored in this repository.

## Repository layout

```text
.
├── helm/
│   └── values.yaml                  # Official argo/argo-workflows chart values
├── k8s/
│   └── access-token/
│       ├── serviceaccount.yaml      # argo-client ServiceAccount
│       ├── rbac.yaml                # Full Argo + argo-namespace admin RBAC
│       └── token-secret.yaml        # ServiceAccount token Secret (populated by K8s)
├── scripts/
│   ├── deploy.sh                    # Deploys chart + creates access token
│   ├── create-token.sh              # Applies token manifests and waits for token
│   └── cleanup.sh                   # Removes release, token resources, namespace
├── workflows/
│   └── smoke-test.yaml              # Two-step workflow using the argo-workflow SA
└── README.md
```

## What gets deployed

- **Argo Workflows** from the official `argo/argo-workflows` chart version
  `2.0.22` (app `v4.1.7`) in namespace `argo`, release name `argo-workflows`.
  - `singleNamespace: true` (namespaced installation in `argo`).
  - `server.authModes: [client]` with HTTP on port `2746`.
  - `crds.install: true`, `crds.full: true` (CRDs installed via the chart's
    full-CRD install job and kept on uninstall).
  - `workflow.serviceAccount.create: true` creates `argo-workflow` and
    `workflow.rbac.create: true` grants it executor `workflowtaskresults`
    permissions.
  - `server.rbac.create: true` and `controller.rbac.create: true` keep the
    chart's namespaced server and controller RBAC.
- **Client access token resources** in `k8s/access-token/`:
  - ServiceAccount `argo-client`.
  - ClusterRole/ClusterRoleBinding `argo-client-full` granting full access to
    all `argoproj.io` resources cluster-wide (workflows, workflow templates,
    cron workflows, event bindings, sensors, event sources, task sets, etc.).
  - RoleBinding `argo-client-admin` granting namespace `admin` in `argo` for
    pods, pod logs, secrets, config maps, events, and other namespaced resources
    used by the Argo UI/API.
  - Secret `argo-client.service-account-token` annotated with
    `kubernetes.io/service-account.name: argo-client`; Kubernetes populates the
    token.
- **Smoke workflow** in `workflows/smoke-test.yaml`, running with
  `serviceAccountName: argo-workflow`. It validates pod execution and, as an
  optional sample workload, the Airflow TOTP image with pinned DagSmith/TOTP
  dependencies. Airflow is not deployed by this repository.

## Prerequisites

- Kubernetes **1.28+** (for `SelfSubjectReview` used by client auth) and
  `kubectl`.
- Helm 3 or Helm 4.
- The following container images available to the cluster (pre-pulled or
  pullable):
  - `quay.io/argoproj/workflow-controller:v4.1.7`
  - `quay.io/argoproj/argocli:v4.1.7`
  - `quay.io/argoproj/argoexec:v4.1.7`
  - `quay.io/argoproj/argo-workflows-crdinstaller:v4.1.7` (full CRD install job)
  - `busybox:1.36`
  - `ghcr.io/mehrabix/airflow-totp:3.4.1-dagsmith` (for the smoke test)
- Local port `2746` free for the Argo Server port-forward.

## Deploy

From the repository root:

```bash
./scripts/deploy.sh
```

The script performs these steps:

1. Adds the `argo` Helm repository and installs/upgrades the official
   `argo/argo-workflows` chart pinned to version `2.0.22` with
   `helm/values.yaml`.
2. Waits for the `argo-workflows-server` and
   `argo-workflows-workflow-controller` Deployments.
3. Runs `scripts/create-token.sh`, which applies `k8s/access-token/` and waits
   for Kubernetes to populate the token Secret.

## Access token creation

The token flow follows the official
[Access Token guide](https://argo-workflows.readthedocs.io/en/latest/access-token/#token-creation):

1. Create a dedicated ServiceAccount (`argo-client`) and grant it the required
   RBAC through cluster and namespace bindings.
2. Create a `kubernetes.io/service-account-token` Secret annotated with the
   ServiceAccount name.
3. Read the generated token from the Secret.

Run the token step on its own at any time:

```bash
./scripts/create-token.sh
```

Manually:

```bash
kubectl apply -f k8s/access-token

# Wait a few seconds for Kubernetes to populate the token, then read it:
kubectl -n argo get secret argo-client.service-account-token \
  -o jsonpath='{.data.token}' | base64 --decode; echo
```

The token value exists only in the Kubernetes Secret. `PRINT_TOKEN=1
./scripts/create-token.sh` prints a ready-to-use `Bearer ...` header if needed,
but do not save it in the repository.

### Use the token

Start the Argo Server port-forward and keep it running:

```bash
kubectl -n argo port-forward svc/argo-workflows-server 2746:2746
```

In another terminal:

```bash
export ARGO_TOKEN="Bearer $(kubectl -n argo get secret argo-client.service-account-token \
  -o jsonpath='{.data.token}' | base64 --decode)"

# List workflows in the argo namespace (200 OK)
curl -i http://localhost:2746/api/v1/workflows/argo \
  -H "Authorization: $ARGO_TOKEN"

# Argo resources cluster-wide are granted to argo-client (200 OK)
curl -i http://localhost:2746/api/v1/workflow-templates/argo \
  -H "Authorization: $ARGO_TOKEN"
```

To use the web UI at <http://localhost:2746>, open the built-in login page
and paste the **entire `Bearer <token>` value** (including `Bearer ` and the
space) into the client authentication box, then click **Login**. The raw token
without the `Bearer ` prefix is rejected and returns to the login page. The
page's single sign-on button is part of Argo's upstream UI; SSO is disabled in
this deployment, so ignore it.

Without a token (or with an invalid token) the API responds with `401
Unauthorized`.

The `argo-client` token has full `argoproj.io` RBAC and namespace admin in
`argo`, so Argo UI/API requests do not fail with permission errors. Optional
Argo Events endpoints (`sensors`, `eventsources`) require the separate Argo
Events CRDs/controllers; without them those endpoints return `404`/`501` even
though permissions are granted.

For the Argo CLI, point it at the local port-forward and pass the token:

```bash
export ARGO_SERVER=localhost:2746
export ARGO_SECURE=false
export ARGO_HTTP1=true
export ARGO_NAMESPACE=argo
export ARGO_TOKEN="Bearer $(kubectl -n argo get secret argo-client.service-account-token \
  -o jsonpath='{.data.token}' | base64 --decode)"

argo list
```

### Revoke or rotate the token

Delete and re-apply the token Secret; Kubernetes generates a new token for the
same ServiceAccount:

```bash
kubectl -n argo delete secret argo-client.service-account-token
kubectl apply -f k8s/access-token/token-secret.yaml
```

To revoke the identity entirely, delete the ServiceAccount, bindings, and Secret
(`kubectl delete -f k8s/access-token`). The `argo-client` token is high-privilege:
it has full access to `argoproj.io` resources cluster-wide and namespace admin
in `argo`, so keep it private and rotate it if exposed. Keep one ServiceAccount
per client so tokens can be revoked independently.

## Run the smoke workflow

```bash
kubectl -n argo create -f workflows/smoke-test.yaml
kubectl -n argo get workflows
```

Wait for completion and inspect logs:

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

A successful run shows workflow phase `Succeeded`, both nodes `Succeeded`, and
the verification log contains:

```text
apache-airflow==3.4.1
airflow-dagsmith==0.2.0
pyotp==2.12.5
segno==1.6.6
TOTP auth manager modules present
```

Delete the completed workflow:

```bash
kubectl -n argo delete workflow "$WF"
```

The workflow pod runs as `argo-workflow`, the ServiceAccount and executor
Role/RoleBinding created by the official Helm chart. The `argo-client` access
token is independent of the workflow executor SA.

## Manual Helm deployment (alternative to deploy.sh)

```bash
helm repo add argo https://argoproj.github.io/argo-helm --force-update
helm repo update argo

helm upgrade --install argo-workflows argo/argo-workflows \
  --namespace argo \
  --create-namespace \
  --version 2.0.22 \
  -f helm/values.yaml \
  --wait --timeout 10m

kubectl -n argo rollout status deployment/argo-workflows-server
kubectl -n argo rollout status deployment/argo-workflows-workflow-controller

./scripts/create-token.sh
```

## Security notes

This is a local development setup: Argo Server is served over HTTP on
`localhost:2746` (`server.secure: false`). For production, terminate TLS at an
ingress/reverse proxy and enable `server.secure: true` or appropriate TLS
settings, review RBAC, and store tokens/Secrets with your cluster's secret
management and rotation policy.

No secret values are stored in this repository. The access token is generated by
Kubernetes into `argo/argo-client.service-account-token`, and the ServiceAccount
token Secret manifest contains only metadata and the ServiceAccount annotation.

## Cleanup

```bash
./scripts/cleanup.sh
```

This uninstalls the `argo-workflows` Helm release, deletes the `k8s/access-token`
resources, and deletes namespace `argo`. The chart keeps Argo CRDs on uninstall
by default; set `DELETE_CRDS=1 ./scripts/cleanup.sh` to delete them as well
(this deletes all Workflow resources in the cluster).

## Related projects

- [`airflow-totp`](https://github.com/mehrabix/airflow-totp) — Docker Compose
  Airflow with TOTP + DagSmith.
- [`airflow-totp-k8s`](https://github.com/mehrabix/airflow-totp-k8s) —
  Kubernetes Airflow with official Helm chart, TOTP, DagSmith, and git-synced
  Horizon DAGs. Its `argo/` directory contains Argo CD manifests only; Argo
  Workflows itself lives in this repository.
- [`airflow-horizon`](https://github.com/mehrabix/airflow-horizon) — 141 VMware
  Horizon Airflow/DagSmith workflow DAGs with generated parameter forms.
- [`argo-workflows-keycloak-totp`](https://github.com/mehrabix/argo-workflows-keycloak-totp) —
  Argo Workflows with Keycloak OIDC SSO and mandatory Google Authenticator TOTP.
- [`argo-horizon-workflows`](https://github.com/mehrabix/argo-horizon-workflows) —
  141 VMware Horizon Argo `WorkflowTemplate`s with generated parameter forms.
