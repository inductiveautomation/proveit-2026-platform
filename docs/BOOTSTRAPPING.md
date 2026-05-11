# Cluster Bootstrapping Guide

This guide covers bootstrapping the platform clusters after the EKS clusters, networking, and base infrastructure are already provisioned.

## Prerequisites

- [ ] EKS clusters provisioned (dev, stg, prd, mgmt)
- [ ] IRSA roles configured for each cluster
- [ ] VPCs and networking configured
- [ ] ACM certificates created
- [ ] External Secrets Operator installed on each cluster with `ClusterSecretStore` named `aws-secrets-manager` configured
- [ ] kubectl access to target cluster
- [ ] `helm` and `helmfile` installed locally

## Required AWS Secrets

The following secrets must exist in AWS Secrets Manager **before** bootstrapping.
External Secrets Operator syncs these into the cluster automatically.

> All paths use the prefix `proveit/platform/`. Adjust to match your project name.

### `proveit/platform/platform-repo-readonly`

Used by ArgoCD to read the platform (this) repository.

| Property | Description |
|----------|-------------|
| `ssh_key` | SSH private key (read-only deploy key on the platform repo) |

### `proveit/platform/platform-repo-readwrite`

Used by Kargo to push promotion commits to the platform repository.

| Property | Description |
|----------|-------------|
| `sshPrivateKey` | SSH private key (read/write deploy key on the platform repo) |
| `url` | SSH URL of the platform repo (e.g. `git@github.com:your-org/your-platform-repo.git`) |

### `proveit/platform/proveit-2026-app-readonly`

Used by the Kargo Warehouse to discover new SemVer tags from the app repository.

| Property | Description |
|----------|-------------|
| `sshPrivateKey` | SSH private key (read-only deploy key on the app repo) |
| `url` | SSH URL of the app repo (e.g. `org-<github-app-id>@github.com:your-org/your-app-repo.git`) |

### `proveit/platform/ignition-site`

The primary shared secret consumed by multiple components on every workload cluster.
All properties must be present before any site is deployed.

| Property | Description |
|----------|-------------|
| `GIT_SYNC_SSH` | SSH private key for git-sync (Stoker) to clone the app repo |
| `GIT_SYNC_KNOWN_HOSTS` | SSH known hosts entry for github.com |
| `IGNITION_API_KEY` | Ignition REST API key used by Stoker to trigger gateway restarts |
| `IGNITION_STANDARD_LICENSE_KEY` | Ignition Standard license key (used by site gateways) |
| `IGNITION_STANDARD_ACTIVATION_TOKEN` | Ignition Standard activation token (used by site gateways) |
| `IGNITION_EDGE_LICENSE_KEY` | Ignition Edge license key (used by area gateways) |
| `IGNITION_EDGE_ACTIVATION_TOKEN` | Ignition Edge activation token (used by area gateways) |

### `proveit/platform/argocd-webhook`

Used by ArgoCD to verify GitHub webhook signatures, enabling immediate syncs on push.

| Property | Description |
|----------|-------------|
| `secret` | HMAC webhook secret configured in the GitHub platform repo webhook |

### `proveit/platform/github-webhook-secret`

Used by the Kargo external webhooks server to verify GitHub webhook signatures from the app repo, triggering Warehouse refreshes on new tags.

| Property | Description |
|----------|-------------|
| `secret` | HMAC webhook secret configured in the GitHub app repo webhook |

### `proveit/platform/headlamp-kubeconfig`

Used by Headlamp (Kubernetes dashboard) on the mgmt cluster to display all clusters. Headlamp uses service account tokens with read-only access.

| Property | Description |
|----------|-------------|
| `mgmt_server` | API server URL for the mgmt cluster |
| `mgmt_ca` | Base64-encoded CA certificate for mgmt |
| `mgmt_token` | Service account token for mgmt |
| `dev_server` | API server URL for the dev cluster |
| `dev_ca` | Base64-encoded CA certificate for dev |
| `dev_token` | Service account token for dev |
| `stg_server` | API server URL for stg |
| `stg_ca` | Base64-encoded CA certificate for stg |
| `stg_token` | Service account token for stg |
| `prd_server` | API server URL for prd |
| `prd_ca` | Base64-encoded CA certificate for prd |
| `prd_token` | Service account token for prd |

### `proveit/platform/headlamp-oidc`

Used by Headlamp for OIDC authentication against Keycloak.

| Property | Description |
|----------|-------------|
| `clientSecret` | OIDC client secret configured in Keycloak for the Headlamp client |

### `proveit/platform/n8n-admin`

Used by n8n to configure the default admin user on first startup.

| Property | Description |
|----------|-------------|
| `N8N_DEFAULT_USER_EMAIL` | Email for the default n8n admin user |
| `N8N_DEFAULT_USER_PASSWORD` | Password for the default n8n admin user |

### `proveit/platform/n8n-dev` (per-environment)

n8n encryption key — one secret per environment (`n8n-dev`, `n8n-stg`, `n8n-prd`).

| Property | Description |
|----------|-------------|
| `N8N_ENCRYPTION_KEY` | Encryption key for n8n credential storage |

---

### Verifying Secrets

```bash
# List all secrets under the proveit/platform/ prefix
aws secretsmanager list-secrets --filter Key="name",Values="proveit/platform/" \
  --query 'SecretList[].Name' --output yaml

# Verify a specific secret has the expected keys
aws secretsmanager get-secret-value --secret-id proveit/platform/ignition-site \
  --query 'SecretString' | jq -r 'fromjson | keys'
```

### Creating Secrets

```bash
# Example: platform repo readonly key
aws secretsmanager create-secret \
  --name "proveit/platform/platform-repo-readonly" \
  --secret-string '{"ssh_key": "<private-key-content>"}'

# Example: ignition-site (replace all placeholder values)
aws secretsmanager create-secret \
  --name "proveit/platform/ignition-site" \
  --secret-string '{
    "GIT_SYNC_SSH": "<ssh-private-key>",
    "GIT_SYNC_KNOWN_HOSTS": "<github.com-known-hosts-entry>",
    "IGNITION_API_KEY": "<api-key>",
    "IGNITION_STANDARD_LICENSE_KEY": "<license-key>",
    "IGNITION_STANDARD_ACTIVATION_TOKEN": "<activation-token>",
    "IGNITION_EDGE_LICENSE_KEY": "<edge-license-key>",
    "IGNITION_EDGE_ACTIVATION_TOKEN": "<edge-activation-token>"
  }'
```

---

## Creating SSH Deploy Keys

For each repository access credential, generate a dedicated SSH key pair:

```bash
# Generate a key pair (no passphrase)
ssh-keygen -t ed25519 -C "argocd-platform-readonly" -f ~/.ssh/argocd-platform-readonly -N ""

# Print the public key to add as a GitHub deploy key
cat ~/.ssh/argocd-platform-readonly.pub

# Print the private key to store in AWS Secrets Manager
cat ~/.ssh/argocd-platform-readonly
```

Add the public key to the GitHub repository:

1. Go to the repo → Settings → Deploy keys → Add deploy key
2. Paste the public key
3. For read-only access: leave "Allow write access" unchecked
4. For Kargo's platform repo key: check "Allow write access" (needed for promotion commits)

Store the private key in the corresponding AWS Secrets Manager secret (see the table above).

---

## Bootstrapping Steps

### 1. Configure Cluster Context

Set your kubectl context to the target cluster. See [SETUP.md](./SETUP.md) for recommended context naming conventions.

```bash
kubectl config current-context
# Expected: proveit:proveit-mgmt (or dev/stg/prd)
```

### 2. Bootstrap with Helmfile

The helmfile installs ArgoCD, which includes a root Application that automatically deploys all ApplicationSets from the `appsets/` directory.

```bash
cd bootstrapping

# Preview what will be installed
helmfile diff

# Install ArgoCD
helmfile apply
```

This single command:

1. Installs ArgoCD with the configured values
2. Creates the `root-appsets` Application that watches `appsets/`
3. ArgoCD automatically syncs all ApplicationSets (mgmt, dev, stg, prd)
4. ApplicationSets generate Applications for each component

### 3. Verify Deployment

```bash
# Check ArgoCD pods are running
kubectl get pods -n argocd

# Check ApplicationSets are created
kubectl get applicationsets -n argocd

# Check Applications are syncing
kubectl get applications -n argocd
```

### 4. Access ArgoCD UI

```bash
# Get initial admin password
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath="{.data.password}" | base64 -d

# Port forward to access UI locally
kubectl port-forward svc/argocd-server -n argocd 8080:443
```

Then navigate to `https://localhost:8080` and login with username `admin`.

---

## Architecture Overview

```text
helmfile.yaml
    └── ArgoCD (Helm chart)
            └── root-appsets Application
                    └── appsets/*.yaml
                            ├── appset-mgmt.yaml → mgmt Applications
                            ├── appset-dev.yaml  → dev Applications
                            ├── appset-stg.yaml  → stg Applications
                            └── appset-prd.yaml  → prd Applications
```

The ApplicationSets use git file generators to discover components:

- `values/*/mgmt/config.yaml` → generates mgmt-cluster apps
- `values/*/dev/config.yaml` → generates dev-cluster apps
- etc.

## Cluster Components

### Management Cluster (mgmt)

| Component | Namespace | Description |
|-----------|-----------|-------------|
| ArgoCD | `argocd` | GitOps controller managing all clusters |
| Keycloak | `keycloak` | OIDC provider for SSO |
| Kargo | `kargo` | GitOps promotion operator |
| PostgreSQL Operator (PGO) | `pgo` | Manages Postgres instances for Keycloak and n8n |
| Headlamp | `headlamp` | Kubernetes dashboard (all clusters) |
| External Secrets Operator | `external-secrets` | Syncs secrets from AWS Secrets Manager |

### Workload Clusters (dev, stg, prd)

| Component | Namespace | Description |
|-----------|-----------|-------------|
| Stoker Operator | `stoker-system` | GitOps sync operator for Ignition gateways |
| Site deployments | `site1`–`site4` | Ignition site + area gateways (5 pods per site) |
| n8n | `n8n` | Workflow automation |
| PostgreSQL Operator (PGO) | `pgo` | Manages Postgres for Ignition and n8n |
| Headlamp | `headlamp` | Kubernetes dashboard (local cluster view) |
| External Secrets Operator | `external-secrets` | Syncs secrets from AWS Secrets Manager |
| S3 Mountpoint CSI | `mount-s3` | Mounts S3 buckets for Ignition module storage |

### ClusterSecretStore Configuration

Each cluster must have a `ClusterSecretStore` named `aws-secrets-manager` configured to read from AWS Secrets Manager using IRSA. Workload clusters additionally have PGO credentials stores:

- `aws-secrets-manager` — all clusters
- `pgo-ignition-credentials` — workload clusters (PGO-managed Ignition DB credentials)
- `pgo-n8n-credentials` — workload clusters (PGO-managed n8n DB credentials)
