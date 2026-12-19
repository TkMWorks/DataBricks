# tkmworks-databricks

A serverless Databricks workspace for learning, managed by Terraform from GitHub Actions.
State lives in the TkMWorks NonProd account. No Databricks secret or AWS key is stored:
both sign-ins use GitHub's OIDC token.

| Stack | Creates |
|---|---|
| `terraform/workspace` | Serverless workspace (us-east-1), admin assignments, USD 10 monthly budget alert |
| `terraform/sandbox` | One 2X-Small serverless SQL warehouse that stops after 5 idle minutes |

## One-time setup

### 1. AWS (organization repository, CICD admin session)

```bash
source scripts/env.sh tkmworks-cicd
deploy cicd/cicd-github-oidc.yaml tkmworks-cicd-github-oidc \
  GitHubOrgId=$(gh api orgs/TkMWorks --jq .id)
```

Parameters you don't pass keep their current values.

### 2. Databricks account

1. Start the free trial at databricks.com with email sign-up, not through AWS Marketplace.
   Add no payment method, so usage can't turn into a bill.
2. In the account console (accounts.cloud.databricks.com), copy the **account ID**.
3. Under *User management*, create a service principal `github-tkmworks-databricks` and give
   it the **Account admin** role (needed to create workspaces). Note its application (client)
   ID and its numeric ID.

### 3. GitHub repository

Create `TkMWorks/tkmworks-databricks` and push these files. Then:

- Create the environment **nonprod**, with yourself as required reviewer and deployments
  limited to `main`.
- Give the repository access to the organization secrets `CICD_ACCOUNT_ID` and
  `NONPROD_ACCOUNT_ID` (add `NONPROD_ACCOUNT_ID` if it doesn't exist yet).
- Add:

| Kind | Name | Value |
|---|---|---|
| Variable | `DATABRICKS_CLIENT_ID` | Service principal application ID |
| Secret | `DATABRICKS_ACCOUNT_ID` | Databricks account ID |
| Secret | `DATABRICKS_ADMIN_USER` | Your Databricks user name |
| Secret | `DATABRICKS_ALERT_EMAIL` | Where budget alerts go |

### 4. Let Databricks trust the repository

Get the exact subject GitHub will send:

```bash
gh api repos/TkMWorks/tkmworks-databricks \
  --jq '"repo:\(.owner.login)@\(.owner.id)/\(.name)@\(.id):environment:nonprod"'
```

Then add a federation policy to the service principal (in the console, or with the
Databricks CLI signed in to the account):

```bash
databricks account service-principal-federation-policy create <numeric-id> --json '{
  "oidc_policy": {
    "issuer": "https://token.actions.githubusercontent.com",
    "audiences": ["<databricks-account-id>"],
    "subject": "<subject from above>"
  }
}'
```

## Use

*Actions > databricks > Run workflow*, then approve.

1. `workspace` / `plan`, then `workspace` / `apply` (takes several minutes).
2. `sandbox` / `apply`.
3. Sign in to the workspace and practise on `learning-2xs`. A new workspace may also have a
   starter warehouse: delete it, or check its size and auto-stop.

## Keeping cost down

- The warehouse stops itself after 5 idle minutes. Close query tabs and dashboards, since
  anything that keeps querying keeps it running.
- Detach notebooks when finished, and don't schedule jobs you don't need.
- Done for a while: `sandbox` / `destroy`. To remove everything, destroy `sandbox` first,
  then `workspace`. Destroying the workspace removes what is in it, so keep notebooks in Git.
- The budget emails you; it does not stop usage.

## If something fails

| Symptom | Check |
|---|---|
| `Not authorized to perform sts:AssumeRoleWithWebIdentity` | Step 1 ran, and the job uses environment `nonprod` |
| Databricks rejects the token | The policy's subject and audience match step 4 exactly |
| Workspace creation is refused | The service principal is an account admin, and your trial allows another workspace |
