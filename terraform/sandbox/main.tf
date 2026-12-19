# Workspace-level resources, kept in their own state so they can be destroyed
# and recreated without touching the workspace. Apply the workspace stack first.
terraform {
  required_version = ">= 1.10"

  required_providers {
    databricks = {
      source  = "databricks/databricks"
      version = "~> 1.148"
    }
  }

  backend "s3" {
    key          = "databricks/sandbox.tfstate"
    region       = "us-east-1"
    encrypt      = true
    use_lockfile = true
  }
}

variable "state_bucket" {
  description = "Bucket that holds the workspace stack's state."
  type        = string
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

# Smallest serverless warehouse, one cluster, stops after 5 idle minutes.
resource "databricks_sql_endpoint" "learning" {
  name                      = "learning-2xs"
  cluster_size              = "2X-Small"
  min_num_clusters          = 1
  max_num_clusters          = 1
  auto_stop_mins            = 5
  enable_serverless_compute = true
  warehouse_type            = "PRO"
}
