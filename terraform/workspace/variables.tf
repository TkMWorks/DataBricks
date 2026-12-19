variable "databricks_account_id" {
  type      = string
  sensitive = true
}

variable "pipeline_client_id" {
  description = "Application (client) ID of the service principal that runs Terraform."
  type        = string
}

variable "admin_user" {
  description = "Your Databricks user name (email)."
  type        = string
  sensitive   = true
}

variable "alert_email" {
  type      = string
  sensitive = true
}

variable "workspace_name" {
  type    = string
  default = "tkmworks-nonprod"
}

variable "monthly_budget_usd" {
  type    = number
  default = 10
}
