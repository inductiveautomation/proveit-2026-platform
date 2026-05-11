# Ignition GitOps Platform

A GitOps platform for deploying and managing [Ignition](https://inductiveautomation.com/ignition)
gateways across dev, staging, and production environments using ArgoCD, Kargo, and Stoker.

Originally built for the **ProveIt 2026** conference demo — this repository documents the
exact architecture and tooling used in that deployment.

## Getting Started

| I want to... | Start here |
|---|---|
| Set this up from scratch | [Adopting This Platform](docs/ADOPTING.md) |
| Set up my local dev environment | [Developer Setup](docs/SETUP.md) |
| Bootstrap a cluster | [Bootstrapping Guide](docs/BOOTSTRAPPING.md) |

## Architecture

```text
                    ┌─────────────────────────────────────┐
                    │          mgmt cluster               │
                    │  ArgoCD · Kargo · Keycloak · PGO    │
                    └──────────────┬──────────────────────┘
                                   │ manages
          ┌────────────────────────┼────────────────────────┐
          │                        │                        │
   ┌──────▼──────┐          ┌──────▼──────┐         ┌──────▼──────┐
   │     dev     │          │     stg     │         │     prd     │
   │  4 sites ×  │          │  4 sites ×  │         │  4 sites ×  │
   │  5 gateways │          │  5 gateways │         │  5 gateways │
   └─────────────┘          └─────────────┘         └─────────────┘
```

Each site has 1 site gateway (Ignition Standard) + 4 area gateways (Ignition Edge).
App code is promoted dev → stg → prd via Kargo and synced into running gateways by Stoker
without pod restarts.

## Repository Structure

```text
├── appsets/          # ArgoCD ApplicationSets per environment (mgmt/dev/stg/prd)
├── bootstrapping/    # Helmfile for initial cluster bootstrap
├── charts/           # Helm charts (argocd, keycloak, kargo, pgo, site, stoker-operator, ...)
├── values/           # Helm values by component and environment
│   ├── site-common/  # Shared site config per environment (image tag, Stoker ref, PVC size)
│   └── site1–site4/  # Per-site values and app repo reference
├── scripts/
│   └── commission-site/  # Site provisioning script
├── .github/
│   └── workflows/    # commission-site.yml, repo-lint.yml
└── docs/             # Documentation
```

## Reference

| Document | Description |
|----------|-------------|
| [ADOPTING.md](docs/ADOPTING.md) | End-to-end setup guide for new adopters |
| [BOOTSTRAPPING.md](docs/BOOTSTRAPPING.md) | Cluster bootstrap steps and full secrets reference |
| [SETUP.md](docs/SETUP.md) | Local dev environment setup |
