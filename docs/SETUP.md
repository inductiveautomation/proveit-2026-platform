# Developer Setup Guide

This guide covers setting up your local environment to work with the platform day-to-day.
If you are setting up the platform from scratch, start with [ADOPTING.md](./ADOPTING.md).

## Prerequisites

- `kubectl`
- `helm`
- `helmfile`
- AWS CLI v2
- `direnv` (recommended)

## AWS Configuration

Add your project's AWS SSO profile to `~/.aws/config`:

```ini
[sso-session <your-sso-session>]
sso_start_url = https://<your-sso-id>.awsapps.com/start/#
sso_region = <your-region>
sso_registration_scopes = sso:account:access

[profile <your-project>]
region = <your-region>
output = json
sso_session = <your-sso-session>
sso_account_id = <your-account-id>
sso_role_name = <your-role>
```

### Logging In

```bash
aws sso login --profile <your-project>
aws sts get-caller-identity --profile <your-project>
```

## Cluster Context Configuration

The recommended naming convention for kubectl contexts is `{project}:{cluster}`.

| Cluster | Context Name |
|---------|--------------|
| Development | `<your-project>:<your-project>-dev` |
| Staging | `<your-project>:<your-project>-stg` |
| Production | `<your-project>:<your-project>-prd` |
| Management | `<your-project>:<your-project>-mgmt` |

### Setting Up Contexts

```bash
# Fetch credentials for each cluster
aws eks update-kubeconfig --region <your-region> --name <your-project>-mgmt
aws eks update-kubeconfig --region <your-region> --name <your-project>-dev
aws eks update-kubeconfig --region <your-region> --name <your-project>-stg
aws eks update-kubeconfig --region <your-region> --name <your-project>-prd

# Rename to the project:cluster convention
kubectl config rename-context \
  arn:aws:eks:<your-region>:<your-account-id>:cluster/<your-project>-mgmt \
  <your-project>:<your-project>-mgmt
kubectl config rename-context \
  arn:aws:eks:<your-region>:<your-account-id>:cluster/<your-project>-dev \
  <your-project>:<your-project>-dev
kubectl config rename-context \
  arn:aws:eks:<your-region>:<your-account-id>:cluster/<your-project>-stg \
  <your-project>:<your-project>-stg
kubectl config rename-context \
  arn:aws:eks:<your-region>:<your-account-id>:cluster/<your-project>-prd \
  <your-project>:<your-project>-prd
```

### Switching Contexts

```bash
kubectl config use-context <your-project>:<your-project>-mgmt
kubectl config current-context
```

## Environment Variables with direnv

Create a `.envrc` file in the repository root (it is gitignored):

```bash
export AWS_REGION="<your-region>"
export AWS_PROFILE="<your-project>"
```

Then allow it:

```bash
direnv allow
```

### Installing direnv

```bash
# macOS
brew install direnv

# Add to shell (zsh)
echo 'eval "$(direnv hook zsh)"' >> ~/.zshrc
```

## Makefile Helpers

Common operations are available via `make`. Run `make help` to see all commands.

```bash
# AWS
make login              # SSO login
make whoami             # Check current identity

# Applications
make apps               # List all ArgoCD applications
make apps-dev           # List dev applications only

# Site operations
make status ENV=stg SITE=site1      # Show app and pod status
make decommission ENV=stg SITE=site2  # Cleanup after config removal
```

### Decommissioning a Site

1. Remove or revert the site config files (e.g., `values/site2/stg/`)
2. Run `make decommission ENV=stg SITE=site2` to clean up remaining cluster resources
