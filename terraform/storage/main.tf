# Data in NonProd, readable from serverless Databricks through Unity Catalog.
#
#   S3 bucket (NonProd) <- IAM role (NonProd) <- storage credential <- external location
#
# Serverless compute stays in Databricks' own AWS account. It reaches the bucket
# by assuming the IAM role below, so the role is the only door into your data.
# Apply the workspace stack first: this stack uses its workspace URL.
terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    databricks = {
      source  = "databricks/databricks"
      version = "~> 1.148"
    }
    time = {
      source  = "hashicorp/time"
      version = "~> 0.12"
    }
  }

  backend "s3" {
    key          = "databricks/storage.tfstate"
    region       = "us-east-1"
    encrypt      = true
    use_lockfile = true
  }
}

variable "state_bucket" {
  description = "Bucket that holds the workspace stack's state."
  type        = string
}

variable "admin_user" {
  description = "Databricks user name (email) that gets read and write on the external location."
  type        = string
  sensitive   = true
}

variable "expiry_date" {
  description = "YYYY-MM-DD. When set, the bucket is tagged Temporary and the NonProd nuke job deletes it after this date. Leave empty to keep it."
  type        = string
  default     = ""

  validation {
    condition     = var.expiry_date == "" || can(regex("^[0-9]{4}-[0-9]{2}-[0-9]{2}$", var.expiry_date))
    error_message = "Use YYYY-MM-DD or leave empty."
  }
}

variable "force_destroy" {
  description = "Let destroy delete the bucket even when it holds files. Leave false to protect your data."
  type        = bool
  default     = false
}

provider "aws" {
  region = "us-east-1"
}

data "terraform_remote_state" "workspace" {
  backend = "s3"
  config = {
    bucket = var.state_bucket
    key    = "databricks/workspace.tfstate"
    region = "us-east-1"
  }
}

provider "databricks" {
  host = data.terraform_remote_state.workspace.outputs.workspace_url
}

data "aws_caller_identity" "current" {}

locals {
  account_id  = data.aws_caller_identity.current.account_id
  bucket_name = "tkmworks-nonprod-databricks-data-${local.account_id}"
  role_name   = "tkmworks-databricks-uc-access"
  role_arn    = "arn:aws:iam::${local.account_id}:role/${local.role_name}"

  tags = merge(
    {
      Project   = "TkMWorksDatabricks"
      CreatedBy = "TkM"
    },
    var.expiry_date == "" ? {} : {
      ResourceType        = "Temporary"
      EstimatedExpiryDate = var.expiry_date
    },
  )
}

# ---------------------------------------------------------------- S3 bucket

resource "aws_s3_bucket" "data" {
  bucket        = local.bucket_name
  force_destroy = var.force_destroy
  tags          = local.tags
}

resource "aws_s3_bucket_public_access_block" "data" {
  bucket                  = aws_s3_bucket.data.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "data" {
  bucket = aws_s3_bucket.data.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_ownership_controls" "data" {
  bucket = aws_s3_bucket.data.id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

# Refuse plain HTTP.
data "aws_iam_policy_document" "bucket" {
  statement {
    sid       = "DenyInsecureTransport"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.data.arn, "${aws_s3_bucket.data.arn}/*"]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "data" {
  bucket     = aws_s3_bucket.data.id
  policy     = data.aws_iam_policy_document.bucket.json
  depends_on = [aws_s3_bucket_public_access_block.data]
}

# ----------------------------------------------- storage credential and IAM role
#
# Ordering: the storage credential generates the external ID that the role's
# trust policy needs, and it points at the role by ARN. The ARN is built from
# the account ID and role name rather than from the role resource, which breaks
# the cycle. The credential is saved without validation because the role does
# not exist yet; the external location validates access later.

resource "databricks_storage_credential" "data" {
  name = local.role_name
  aws_iam_role {
    role_arn = local.role_arn
  }
  skip_validation = true
  comment         = "Managed by Terraform (tkmworks-databricks)"
}

data "databricks_aws_unity_catalog_assume_role_policy" "data" {
  aws_account_id = local.account_id
  role_name      = local.role_name
  external_id    = databricks_storage_credential.data.aws_iam_role[0].external_id
}

data "databricks_aws_unity_catalog_policy" "data" {
  aws_account_id = local.account_id
  bucket_name    = aws_s3_bucket.data.id
  role_name      = local.role_name
}

resource "aws_iam_role" "uc_access" {
  name               = local.role_name
  assume_role_policy = data.databricks_aws_unity_catalog_assume_role_policy.data.json
  tags               = local.tags
}

resource "aws_iam_policy" "uc_access" {
  name   = "${local.role_name}-s3"
  policy = data.databricks_aws_unity_catalog_policy.data.json
  tags   = local.tags
}

resource "aws_iam_role_policy_attachment" "uc_access" {
  role       = aws_iam_role.uc_access.name
  policy_arn = aws_iam_policy.uc_access.arn
}

# IAM changes take a few seconds to spread; without a pause the external
# location's access check can fail on a first run.
resource "time_sleep" "iam_propagation" {
  create_duration = "30s"
  depends_on      = [aws_iam_role_policy_attachment.uc_access, aws_s3_bucket_policy.data]
}

# ---------------------------------------------------------- external location

resource "databricks_external_location" "data" {
  name               = "tkmworks-nonprod-data"
  url                = "s3://${aws_s3_bucket.data.id}"
  credential_name    = databricks_storage_credential.data.id
  enable_file_events = false # managed file events would need extra SQS/SNS permissions
  comment            = "Parquet and other learning data. Managed by Terraform (tkmworks-databricks)"

  depends_on = [time_sleep.iam_propagation]
}

# Additive grant: leaves any other grants alone. The pipeline's service principal
# owns the location, so it keeps full rights without being listed.
resource "databricks_grant" "admin" {
  external_location = databricks_external_location.data.id
  principal         = var.admin_user
  privileges        = ["READ_FILES", "WRITE_FILES", "CREATE_EXTERNAL_TABLE", "CREATE_EXTERNAL_VOLUME"]
}

output "bucket_name" {
  value = aws_s3_bucket.data.id
}

output "external_location_url" {
  value = databricks_external_location.data.url
}
