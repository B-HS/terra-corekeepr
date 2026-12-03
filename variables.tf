variable "project_id" {
  description = "GCP project ID that owns every resource."
  type        = string
}

variable "billing_account" {
  description = "Billing account ID used by the monthly budget, formatted as XXXXXX-XXXXXX-XXXXXX."
  type        = string
}

variable "region" {
  description = "GCP region for the bucket and the Spot VM."
  type        = string
  default     = "asia-northeast3"

  validation {
    condition     = can(regex("^[a-z]+-[a-z]+[0-9]+$", var.region))
    error_message = "region must be a valid GCP region name such as asia-northeast3."
  }
}

variable "zone" {
  description = "GCP zone for the Spot VM; must belong to the selected region."
  type        = string
  default     = "asia-northeast3-a"

  validation {
    condition     = startswith(var.zone, "${var.region}-")
    error_message = "zone must start with the selected region, for example asia-northeast3-a."
  }
}

variable "server_enabled" {
  description = "Create the Spot VM when true. Permanent resources are kept either way."
  type        = bool
  default     = false
}

variable "instance_name" {
  description = "Compute Engine instance name for the dedicated server."
  type        = string
  default     = "core-keeper-server"
}

variable "machine_type" {
  description = "x86_64 machine type for the Spot VM. ARM families are rejected."
  type        = string
  default     = "n2d-standard-2"

  validation {
    condition     = !can(regex("^(t2a|t2d|c4a|n4a)-", var.machine_type))
    error_message = "machine_type must be x86_64; ARM families (t2a, t2d, c4a, n4a) are not supported."
  }
}

variable "boot_disk_size_gb" {
  description = "Boot disk size in GB for the dedicated server."
  type        = number
  default     = 20
}

variable "max_run_duration_seconds" {
  description = "Maximum VM run time in seconds before Compute Engine deletes it."
  type        = number
  default     = 43200

  validation {
    condition     = var.max_run_duration_seconds >= 30 && var.max_run_duration_seconds <= 10368000
    error_message = "max_run_duration_seconds must be between 30 and 10368000 (120 days)."
  }
}

variable "network" {
  description = "VPC network name used by the firewall rule and the VM."
  type        = string
  default     = "default"
}

variable "bucket_name" {
  description = "GCS bucket for saves and GameID. Defaults to <project_id>-core-keeper-saves when null."
  type        = string
  default     = null
}

variable "container_image" {
  description = "Core Keeper dedicated server container image."
  type        = string
  default     = "escaping/core-keeper-dedicated:latest"

  validation {
    condition     = can(regex("^[A-Za-z0-9][A-Za-z0-9._/:@-]*$", var.container_image))
    error_message = "container_image must be a plain image reference such as repo/name:tag."
  }
}

variable "world_name" {
  description = "World name passed to the dedicated server container."
  type        = string
  default     = "Core Keeper Server"

  validation {
    condition     = can(regex("^[^\"$`\\\\]{1,64}$", var.world_name))
    error_message = "world_name must be 1-64 characters without double quotes, dollar signs, backticks or backslashes."
  }
}

variable "world_index" {
  description = "World slot index passed to the dedicated server container."
  type        = number
  default     = 0
}

variable "max_players" {
  description = "Maximum number of players allowed on the server."
  type        = number
  default     = 5
}

variable "game_id" {
  description = "Optional fixed Core Keeper game ID (15-28 alphanumeric). Empty lets the server generate one."
  type        = string
  default     = ""
  sensitive   = true

  validation {
    condition     = var.game_id == "" || can(regex("^[A-Za-z0-9]{15,28}$", var.game_id))
    error_message = "game_id must be empty or 15-28 alphanumeric characters."
  }
}

variable "discord_webhook_secret_id" {
  description = "Secret Manager secret ID holding the Discord webhook URL. Empty disables notifications."
  type        = string
  default     = "core-keeper-discord-webhook"

  validation {
    condition     = var.discord_webhook_secret_id == "" || can(regex("^[A-Za-z0-9_-]{1,255}$", var.discord_webhook_secret_id))
    error_message = "discord_webhook_secret_id must be empty or 1-255 characters of letters, digits, hyphens and underscores."
  }
}

variable "backup_interval_minutes" {
  description = "Interval in minutes between incremental save backups to GCS."
  type        = number
  default     = 5

  validation {
    condition     = var.backup_interval_minutes >= 1 && var.backup_interval_minutes <= 59
    error_message = "backup_interval_minutes must be between 1 and 59."
  }
}

variable "budget_amount" {
  description = "Monthly budget amount in whole currency units."
  type        = number
  default     = 10

  validation {
    condition     = var.budget_amount >= 1 && floor(var.budget_amount) == var.budget_amount
    error_message = "budget_amount must be a positive whole number."
  }
}

variable "budget_currency_code" {
  description = "Currency code of the monthly budget; must match the billing account currency."
  type        = string
  default     = "USD"
}

variable "enable_budget" {
  description = "Create the Cloud Billing budget and its threshold alerts when true."
  type        = bool
  default     = true
}

variable "noncurrent_version_retention_days" {
  description = "Days after which noncurrent object versions are deleted from the bucket."
  type        = number
  default     = 30
}
