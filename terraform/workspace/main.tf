# Account-level resources: the serverless workspace, who administers it, and a
# spend alert. Nothing is created in AWS; the S3 backend only holds state.
terraform {
  required_version = ">= 1.10" # S3 native state locking

  required_providers {
    databricks = {
      source  = "databricks/databricks"
      version = "~> 1.148"
    }
  }

  backend "s3" {
    key          = "databricks/workspace.tfstate"
    region       = "us-east-1"
    encrypt      = true
    use_lockfile = true
    # bucket comes from -backend-config in the workflow
  }
}

# Client ID, auth type and token audience come from DATABRICKS_* variables.
provider "databricks" {
  host       = "https://accounts.cloud.databricks.com"
  account_id = var.databricks_account_id
}

resource "databricks_mws_workspaces" "this" {
  account_id     = var.databricks_account_id
  workspace_name = var.workspace_name
  aws_region     = "us-east-1"
  compute_mode   = "SERVERLESS" # no VPC, bucket or cross-account role
}

data "databricks_user" "admin" {
  user_name = var.admin_user
}

data "databricks_service_principal" "pipeline" {
  application_id = var.pipeline_client_id
}

# You, and the pipeline's service principal (the sandbox stack runs as it).
resource "databricks_mws_permission_assignment" "admin" {
  for_each = {
    me       = data.databricks_user.admin.id
    pipeline = data.databricks_service_principal.pipeline.id
  }

  workspace_id = databricks_mws_workspaces.this.workspace_id
  principal_id = each.value
  permissions  = ["ADMIN"]
}

# Emails at the threshold. It warns; it does not stop anything.
# Budgets are in Public Preview.
resource "databricks_budget" "monthly" {
  display_name = "${var.workspace_name}-monthly"

  alert_configurations {
    time_period        = "MONTH"
    trigger_type       = "CUMULATIVE_SPENDING_EXCEEDED"
    quantity_type      = "LIST_PRICE_DOLLARS_USD"
    quantity_threshold = tostring(var.monthly_budget_usd)

    action_configurations {
      action_type = "EMAIL_NOTIFICATION"
      target      = var.alert_email
    }
  }

  filter {
    workspace_id {
      operator = "IN"
      values   = [tonumber(databricks_mws_workspaces.this.workspace_id)]
    }
  }
}
