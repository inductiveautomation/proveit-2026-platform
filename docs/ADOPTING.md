# Adopting This Platform

This guide walks through setting up the platform from scratch for your own deployment. By the end you will have 4 EKS clusters (mgmt, dev, stg, prd) running Ignition gateways managed via GitOps with ArgoCD, Kargo, and Stoker.

This guide reflects the architecture deployed for the ProveIt 2026 conference. Many components have multiple valid alternatives — these are noted where relevant.

---

## What You'll End Up With

- **4 EKS clusters**: `mgmt` (platform tooling), `dev` / `stg` / `prd` (Ignition workloads)
- **ArgoCD** on mgmt managing all clusters via ApplicationSets
- **Kargo** automating app version promotion: dev (auto) → stg (manual) → prd (manual)
- **Stoker** syncing Ignition project files into running gateways without pod restarts
- **Up to 4 sites** per environment, each with 1 site gateway + 4 area gateways
- **Ignition Standard** license for site gateways, **Ignition Edge** for area gateways

> Ignition gateways start in trial mode (2-hour sessions) without a license. You can explore the platform without licenses, but production use requires Standard and Edge licenses from [Inductive Automation](https://inductiveautomation.com).

---

## Prerequisites

### Tools

- `kubectl`
- `helm` ≥ 3.x
- `helmfile`
- `aws` CLI v2
- `git`
- `direnv` (recommended)

### AWS

A **single AWS account** for all 4 clusters is sufficient. Separate accounts per environment are also valid — the platform is cluster-agnostic once deployed — but a single account keeps IAM and Secrets Manager access simpler.

At minimum you need:

- AWS account with permissions to create EKS, VPC, IAM, ACM, Route53, S3, Secrets Manager
- 4 EKS clusters provisioned (see [Cluster Provisioning](#step-4-cluster-provisioning) below)

### GitHub

- A GitHub account or organization to host your forked repos
- A domain for cluster ingress, managed via Route53

---

## Step 1: Fork the Repositories: Fork the Repositories

You need two repositories: this platform repo and the companion app repo.

1. Fork this repository to your GitHub org/account
2. Fork the app repository: `github.com/inductiveautomation/proveit-2026-app`
3. Update the app repo SSH URL in your platform repo — every `values/site*/common-values.yaml`
   contains:

   ```yaml
   stoker:
     git:
       repo: "org-<github-app-id>@github.com:<your-org>/<your-repo>.git"
   ```

   Replace with your forked app repo URL (format depends on your auth method — see [Step 3: Repository Access](#step-3-repository-access)).

---

## Step 2: Customize Values for Your Deployment

Before bootstrapping, update the values files to reflect your domain and infrastructure. Use find-and-replace across the repo for the following:

| Find | Replace with | Where |
|------|-------------|-------|
| `demo.ignitionproveit.com` | `<your-domain>` | All `values/` files |
| `proveit/platform/` | `<your-project>/platform/` | Secret paths in `values/` and charts (if you change the prefix) |
| `proveit-dev-ignition-modules` | `<your-project>-dev-ignition-modules` | `values/site-common/dev/values.yaml` |
| `proveit-stg-ignition-modules` | `<your-project>-stg-ignition-modules` | `values/site-common/stg/values.yaml` |
| `proveit-prd-ignition-modules` | `<your-project>-prd-ignition-modules` | `values/site-common/prd/values.yaml` |
| ACM certificate ARNs | Your ACM certificate ARNs | All `values/` files with `certificate-arn` annotations |

### Domain Structure

The reference deployment uses the following pattern:

```text
argocd.mgmt.<your-domain>
kargo.mgmt.<your-domain>
auth.mgmt.<your-domain>        # Keycloak
site1.dev.<your-domain>
area1.site1.dev.<your-domain>
```

You can use any structure you want — just be consistent across your values files.

### S3 Module Buckets

Create one S3 bucket per environment for Ignition module storage:

```bash
aws s3 mb s3://<your-project>-dev-ignition-modules
aws s3 mb s3://<your-project>-stg-ignition-modules
aws s3 mb s3://<your-project>-prd-ignition-modules
```

---

## Step 3: Repository Access

The platform requires SSH access to both repositories for several components:

| Component | Repo | Access |
|-----------|------|--------|
| ArgoCD | Platform repo | Read |
| Kargo | Platform repo | Read + Write (promotion commits) |
| Kargo Warehouse | App repo | Read |
| Stoker (git-sync) | App repo | Read |

### GitHub App

A GitHub App is the recommended approach. It provides scoped SSH URLs in the form `org-<app-installation-id>@github.com:...` and can be installed across multiple repositories with fine-grained permissions.

To create one:

1. Go to GitHub → Settings → Developer Settings → GitHub Apps → New GitHub App
2. Set permissions: **Contents: Read & Write**, **Metadata: Read**
3. Install the App on both your platform and app repos
4. Under the App installation, find the Installation ID (visible in the URL when viewing
   the installation)
5. Your SSH URL format will be: `org-<installation-id>@github.com:<your-org>/<your-repo>.git`

GitHub Apps are one approach. ArgoCD, Kargo, and Stoker (git-sync) each support other credential types:

- **Deploy keys** — simpler but read-only per key (Kargo write needs separate handling)
- **Personal access tokens** — straightforward but not recommended for production
- **GitHub Actions OIDC** — for CI workflows only

Whichever you choose, update the SSH URLs in `values/site*/common-values.yaml` and the secrets documented in [Step 5](#step-5-create-aws-secrets-manager-secrets) accordingly.

---

## Step 4: Cluster Provisioning

Provision 4 EKS clusters using any tool: Terraform, OpenTofu, `eksctl`, the AWS console, or others. The platform has no dependency on how clusters are provisioned — only the addons listed below are required.

### Cluster Sizing

**m5.2xlarge** nodes with 2–4 nodes per cluster is the recommended starting point. Memory is the primary constraint due to Ignition's JVM heap requirements (site gateways 4–16Gi, area gateways 2–8Gi).

| Cluster | Purpose | Reference sizing |
|---------|---------|-----------------|
| mgmt | ArgoCD, Kargo, Keycloak, PGO, Headlamp | 4× m5.2xlarge |
| dev / stg / prd | Ignition gateways, Stoker, PGO, n8n | 4× m5.2xlarge |

### Required Cluster Addons

Each cluster must have the following before bootstrapping:

| Addon | Clusters | Purpose |
|-------|----------|---------|
| `aws-ebs-csi-driver` | All | PVC storage for Ignition data (gp3 StorageClass) |
| `aws-load-balancer-controller` | All | ALB ingress for external access |
| `external-dns` | All | Automatic DNS record management |
| `cert-manager` | All | TLS certificate provisioning via ACM |
| `external-secrets` | All | Sync secrets from AWS Secrets Manager |
| `mountpoint-s3-csi-driver` | Workload only | S3 bucket mounts for Ignition module storage |

All addons should be installed and healthy before running `helmfile apply`.

The `external-secrets` addon requires a `ClusterSecretStore` named `aws-secrets-manager` configured with IRSA to read from AWS Secrets Manager. All other components depend on it.

---

## Step 5: Create AWS Secrets Manager Secrets

Create these secrets before bootstrapping. The full reference with all properties is in [BOOTSTRAPPING.md](./BOOTSTRAPPING.md#required-aws-secrets).

> Replace `proveit/platform/` with your own prefix if you changed it in Step 2.

### Quick reference

```bash
# Platform repo — ArgoCD read access
aws secretsmanager create-secret \
  --name "proveit/platform/platform-repo-readonly" \
  --secret-string '{"ssh_key": "<read-only-ssh-private-key>"}'

# Platform repo — Kargo write access (for promotion commits)
aws secretsmanager create-secret \
  --name "proveit/platform/platform-repo-readwrite" \
  --secret-string '{
    "sshPrivateKey": "<read-write-ssh-private-key>",
    "url": "git@github.com:<your-org>/<your-platform-repo>.git"
  }'

# App repo — Kargo warehouse read access
aws secretsmanager create-secret \
  --name "proveit/platform/proveit-2026-app-readonly" \
  --secret-string '{
    "sshPrivateKey": "<read-only-ssh-private-key>",
    "url": "org-<installation-id>@github.com:<your-org>/<your-app-repo>.git"
  }'

# Ignition site credentials — licenses, git-sync, API key
aws secretsmanager create-secret \
  --name "proveit/platform/ignition-site" \
  --secret-string '{
    "GIT_SYNC_SSH": "<ssh-private-key-for-app-repo>",
    "GIT_SYNC_KNOWN_HOSTS": "<github.com-known-hosts-line>",
    "IGNITION_API_KEY": "<ignition-rest-api-key>",
    "IGNITION_STANDARD_LICENSE_KEY": "<standard-license-key>",
    "IGNITION_STANDARD_ACTIVATION_TOKEN": "<standard-activation-token>",
    "IGNITION_EDGE_LICENSE_KEY": "<edge-license-key>",
    "IGNITION_EDGE_ACTIVATION_TOKEN": "<edge-activation-token>"
  }'
```

For the `GIT_SYNC_KNOWN_HOSTS` value:

```bash
ssh-keyscan github.com 2>/dev/null
```

For the `IGNITION_API_KEY`: this must be created through the Ignition gateway UI — it cannot be generated manually. Spin up the app repo locally using Docker, create an API key in the gateway, and store it here. Stoker uses this key to trigger gateway config scans after syncing files.

---

## Step 6: Configure GitHub Webhooks

Two webhooks enable near-instant pipeline triggers instead of polling:

### ArgoCD Webhook (platform repo → ArgoCD)

Triggers an immediate ArgoCD sync when changes are pushed to the platform repo.

1. Go to your platform repo → Settings → Webhooks → Add webhook
2. **Payload URL:** `https://argocd.<your-domain>/api/webhook`
3. **Content type:** `application/json`
4. **Secret:** the value you stored in `proveit/platform/argocd-webhook` → `secret`
5. **Events:** `Push`

### Kargo Webhook (app repo → Kargo)

Triggers a Kargo Warehouse refresh when a new tag is pushed to the app repo.

1. Go to your app repo → Settings → Webhooks → Add webhook
2. **Payload URL:** `https://kargo-webhooks.<your-domain>/github/kargo-proveit/releases`
3. **Content type:** `application/json`
4. **Secret:** the value you stored in `proveit/platform/github-webhook-secret` → `secret`
5. **Events:** `Branch or tag creation`

> The webhook secret values should be randomly generated strings. Create them before storing in Secrets Manager.

```bash
openssl rand -hex 32
```

---

## Step 7: Bootstrap the Management Cluster

Set your kubectl context to the mgmt cluster and run helmfile:

```bash
# Set context
kubectl config use-context <your-project>:mgmt

# From the bootstrapping/ directory
cd bootstrapping
helmfile apply
```

This installs ArgoCD, which then automatically syncs all ApplicationSets and deploys every component. See [BOOTSTRAPPING.md](./BOOTSTRAPPING.md) for the full bootstrap guide and verification steps.

---

## Step 8: Verify the Platform

Once bootstrapped:

```bash
# All applications should be Synced + Healthy
kubectl get applications -n argocd

# Check Kargo stages
kubectl get stages -n kargo-proveit

# Check Stoker operator
kubectl get pods -n stoker-system --context <your-project>:dev
```

Access the ArgoCD UI:

```bash
kubectl port-forward svc/argocd-server -n argocd 8080:443
# https://localhost:8080 — admin / $(kubectl get secret argocd-initial-admin-secret -n argocd -o jsonpath="{.data.password}" | base64 -d)
```

---

## Step 9: Commission Your First Site

Use the GitHub Actions workflow to provision a site:

1. Go to your platform repo → Actions → Commission Site
2. Fill in the workflow inputs (environment, site name, line/tank/vat counts)
3. The workflow generates values, creates and merges a PR
4. ArgoCD detects the new config and deploys the site (~3 min total)

Or run the script directly:

```bash
./scripts/commission-site/add-site.sh
```

---

## Optional: Headlamp (Kubernetes Dashboard)

Headlamp provides a read-only cluster dashboard across all 4 clusters. It is not required for the platform to function.

To enable it, populate the `proveit/platform/headlamp-kubeconfig` secret with service account tokens from each cluster:

```bash
# Run on each cluster to create a service account with cluster-admin
CLUSTER=dev  # repeat for mgmt, stg, prd
kubectl create serviceaccount headlamp --namespace headlamp --context <your-project>:${CLUSTER}
kubectl create clusterrolebinding headlamp-admin \
  --clusterrole=cluster-admin \
  --serviceaccount=headlamp:headlamp \
  --context <your-project>:${CLUSTER}
TOKEN=$(kubectl create token headlamp --namespace headlamp --duration=87600h \
  --context <your-project>:${CLUSTER})
CA=$(kubectl config view --raw --minify --flatten \
  --context <your-project>:${CLUSTER} \
  -o jsonpath='{.clusters[].cluster.certificate-authority-data}')
SERVER=$(kubectl config view --raw --minify --flatten \
  --context <your-project>:${CLUSTER} \
  -o jsonpath='{.clusters[].cluster.server}')
echo "${CLUSTER}_token=${TOKEN}"
echo "${CLUSTER}_ca=${CA}"
echo "${CLUSTER}_server=${SERVER}"
```

Repeat for all 4 clusters, then store all 12 values in the `proveit/platform/headlamp-kubeconfig` secret.

> Note: `cluster-admin` is used for simplicity. A more restrictive RBAC role (e.g., `view`) can be used if preferred.

---

## Optional: Keycloak SSO

Keycloak provides OIDC-based SSO for ArgoCD, Kargo, Headlamp, and n8n. It is deployed as part of the platform but not strictly required — ArgoCD and Kargo both support local auth as a fallback.

Configure the Keycloak realm to match the platform's expected settings ([Keycloak documentation](https://www.keycloak.org/docs/latest/server_admin/)):

**1. Create a realm** named `prove-it`.

**2. Create two OIDC clients:**

| Client ID | Settings |
|-----------|----------|
| `argocd` | Standard flow, PKCE enabled (`S256`), redirect URI: `https://argocd.<your-domain>/auth/callback` |
| `kargo` | Standard flow, redirect URI: `https://kargo.<your-domain>/login/callback` |

Both clients should request the `groups` scope (add as an optional or default client scope).

**3. Create groups:**

| Group | Access granted |
|-------|---------------|
| `argocd-admins` | ArgoCD admin |
| `argocd-readonly` | ArgoCD read-only |
| `kargo-admins` | Kargo admin |
| `kargo-viewers` | Kargo viewer |

**4. Create users** and assign them to the appropriate groups.

ArgoCD uses PKCE (`S256`) so no client secret is required. Kargo's OIDC is likewise configured without a client secret.

---

## Reference

| Document | Description |
|----------|-------------|
| [BOOTSTRAPPING.md](./BOOTSTRAPPING.md) | Complete secrets reference, bootstrap steps, component inventory |
| [SETUP.md](./SETUP.md) | Day-to-day developer setup (kubectl contexts, Makefile helpers) |
