#!/usr/bin/env bash
# Usage (in a GitHub Actions step): resolve-aws-identities.sh <target>
#   target: nonprod | prod | prod-plan | cicd
#
# Builds the role ARNs and bucket names for one deploy target from the account
# IDs in the environment (CICD_ACCOUNT_ID, PROD_ACCOUNT_ID, NONPROD_ACCOUNT_ID,
# normally passed in from organization secrets) and appends them to
# $GITHUB_ENV for later steps:
#   HUB_ROLE_ARN      role in CICD that trusts this workflow's OIDC token
#   DEPLOY_ROLE_ARN   spoke role in the target account
#   ARTIFACT_BUCKET   artifact bucket in CICD
#   ARTIFACT_PREFIX   the only prefix the hub may write to
#   TF_STATE_BUCKET   Terraform state bucket (prod, prod-plan, nonprod only)
#
# The values contain secrets, so GitHub masks the account IDs in logs.
# Keep them inside one job: GitHub drops job outputs that contain secrets.
set -euo pipefail

target="${1:?usage: resolve-aws-identities.sh <nonprod|prod|prod-plan|cicd>}"
region="${AWS_REGION:-us-east-1}"

need() {  # need <VAR>: fail clearly if an account ID is missing or malformed
  local value="${!1:-}"
  if [[ ! "$value" =~ ^[0-9]{12}$ ]]; then
    echo "::error::$1 is missing or not a 12-digit account ID. Check the organization secret and its repository access." >&2
    exit 1
  fi
}

need CICD_ACCOUNT_ID
case "$target" in
  nonprod)   need NONPROD_ACCOUNT_ID; hub=gh-hub-nonprod;    acct=$NONPROD_ACCOUNT_ID; spoke=tkmworks-deploy-apply; state=nonprod ;;
  prod)      need PROD_ACCOUNT_ID;    hub=gh-hub-prod-apply; acct=$PROD_ACCOUNT_ID;    spoke=tkmworks-deploy-apply; state=prod ;;
  prod-plan) need PROD_ACCOUNT_ID;    hub=gh-hub-prod-plan;  acct=$PROD_ACCOUNT_ID;    spoke=tkmworks-deploy-plan;  state=prod ;;
  cicd)                               hub=gh-hub-cicd;       acct=$CICD_ACCOUNT_ID;    spoke=tkmworks-deploy-apply; state= ;;
  *) echo "::error::Unknown target '$target' (use nonprod, prod, prod-plan or cicd)" >&2; exit 1 ;;
esac

out="${GITHUB_ENV:-/dev/stdout}"
{
  echo "HUB_ROLE_ARN=arn:aws:iam::${CICD_ACCOUNT_ID}:role/${hub}"
  echo "DEPLOY_ROLE_ARN=arn:aws:iam::${acct}:role/${spoke}"
  echo "ARTIFACT_BUCKET=tkmworks-artifacts-${CICD_ACCOUNT_ID}-${region}"
  echo "ARTIFACT_PREFIX=${target}"
  if [[ -n "$state" ]]; then echo "TF_STATE_BUCKET=tkmworks-${state}-tfstate-${acct}"; fi
} >> "$out"
echo "Resolved AWS identities for target '$target'."
