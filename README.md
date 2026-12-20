# tkmworks-databricks

A serverless Databricks workspace for learning, managed by Terraform from GitHub Actions.
State lives in the TkMWorks NonProd account. No Databricks secret or AWS key is stored:
both sign-ins use GitHub's OIDC token.

| Stack | Creates |
|---|---|
| `terraform/workspace` | Serverless workspace (us-east-1), admin assignments, USD 10 monthly budget alert |
| `terraform/sandbox` | One 2X-Small serverless SQL warehouse that stops after 5 idle minutes |
| `terraform/storage` | NonProd S3 bucket, an IAM role for Unity Catalog, a storage credential and an external location, so serverless SQL can read your parquet files |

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
3. Optional, for data in your own account: `storage` / `plan`, then `apply` (after `workspace`).
   Upload parquet files to the bucket, then query them (see "Reading parquet from NonProd").
4. Sign in to the workspace and practise on `learning-2xs`. A new workspace may also have a
   starter warehouse: delete it, or check its size and auto-stop.

## Reading parquet from NonProd

The `storage` stack puts one bucket, `tkmworks-nonprod-databricks-data-<account-id>`, and one
role, `tkmworks-databricks-uc-access`, in NonProd. Serverless compute stays in Databricks'
account and reaches the bucket by assuming that role, so nothing else in NonProd is opened.
Upload files with `aws s3 cp` using a NonProd session, then in a SQL editor on `learning-2xs`:

```sql
SELECT * FROM parquet.`s3://tkmworks-nonprod-databricks-data-<account-id>/sales/` LIMIT 10;
```

- The bucket is kept unless you set `expiry_date` (YYYY-MM-DD) in the stack: then it is
  tagged `Temporary` and the NonProd cleanup job deletes it after that date.
- `destroy` refuses to delete a bucket that holds files. Empty it first, or set
  `force_destroy`.
- Cost in NonProd: S3 storage and requests only.

## Keeping cost down

- The warehouse stops itself after 5 idle minutes. Close query tabs and dashboards, since
  anything that keeps querying keeps it running.
- Detach notebooks when finished, and don't schedule jobs you don't need.
- Done for a while: `sandbox` / `destroy`. To remove everything, destroy `sandbox` and `storage`
  first, then `workspace`. Destroying the workspace removes what is in it, so keep notebooks in Git.
- The budget emails you; it does not stop usage.

## If something fails

| Symptom | Check |
|---|---|
| `Not authorized to perform sts:AssumeRoleWithWebIdentity` | Step 1 ran, and the job uses environment `nonprod` |
| Databricks rejects the token | The policy's subject and audience match step 4 exactly |
| `storage` fails creating the credential: "not metastore admin" or missing `CREATE STORAGE CREDENTIAL` | In the account console (Catalog > metastore), make the pipeline's service principal the metastore owner, or grant it that privilege, then re-run |
| `storage` fails with a validation or "access denied" error on the external location | Wait a minute and re-run; the role's trust policy must hold the credential's external ID (apply recreates it) |
| Workspace creation is refused | The service principal is an account admin, and your trial allows another workspace |
