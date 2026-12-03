locals {
  bucket_name = var.bucket_name != null ? var.bucket_name : "${var.project_id}-core-keeper-saves"

  container_name       = "core-keeper"
  save_dir             = "/data/core-keeper"
  files_dir            = "/data/core-keeper-files"
  stop_timeout_seconds = 15

  project_services = toset([
    "compute.googleapis.com",
    "storage.googleapis.com",
    "iap.googleapis.com",
    "iam.googleapis.com",
    "secretmanager.googleapis.com",
    "billingbudgets.googleapis.com",
    "cloudresourcemanager.googleapis.com",
    "serviceusage.googleapis.com",
  ])
}

data "google_project" "current" {
  project_id = var.project_id
}

resource "google_project_service" "enabled" {
  for_each = local.project_services

  project            = var.project_id
  service            = each.value
  disable_on_destroy = false
}

resource "google_storage_bucket" "saves" {
  name                        = local.bucket_name
  location                    = var.region
  storage_class               = "STANDARD"
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  force_destroy               = false

  versioning {
    enabled = true
  }

  lifecycle_rule {
    condition {
      days_since_noncurrent_time = var.noncurrent_version_retention_days
    }

    action {
      type = "Delete"
    }
  }

  depends_on = [google_project_service.enabled]
}

resource "google_service_account" "server" {
  account_id   = "core-keeper-server"
  display_name = "Core Keeper dedicated server"

  depends_on = [google_project_service.enabled]
}

resource "google_storage_bucket_iam_member" "server_object_admin" {
  bucket = google_storage_bucket.saves.name
  role   = "roles/storage.objectAdmin"
  member = "serviceAccount:${google_service_account.server.email}"
}

resource "google_secret_manager_secret_iam_member" "server_discord_webhook_accessor" {
  count = var.discord_webhook_secret_id != "" ? 1 : 0

  project   = var.project_id
  secret_id = var.discord_webhook_secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.server.email}"

  depends_on = [google_project_service.enabled]
}

resource "google_compute_firewall" "iap_ssh" {
  name    = "core-keeper-iap-ssh"
  network = var.network

  allow {
    protocol = "tcp"
    ports    = ["22"]
  }

  source_ranges = ["35.235.240.0/20"]
  target_tags   = ["core-keeper"]

  depends_on = [google_project_service.enabled]
}

resource "google_billing_budget" "monthly" {
  count = var.enable_budget ? 1 : 0

  billing_account = var.billing_account
  display_name    = "Core Keeper monthly budget"

  budget_filter {
    projects = ["projects/${data.google_project.current.number}"]
  }

  amount {
    specified_amount {
      currency_code = var.budget_currency_code
      units         = tostring(var.budget_amount)
    }
  }

  threshold_rules {
    threshold_percent = 0.5
  }

  threshold_rules {
    threshold_percent = 0.9
  }

  threshold_rules {
    threshold_percent = 1.0
  }

  depends_on = [google_project_service.enabled]
}

resource "google_compute_instance" "server" {
  count = var.server_enabled ? 1 : 0

  name         = var.instance_name
  machine_type = var.machine_type
  zone         = var.zone
  tags         = ["core-keeper"]

  boot_disk {
    initialize_params {
      image = "debian-cloud/debian-13"
      size  = var.boot_disk_size_gb
      type  = "pd-balanced"
    }

    auto_delete = true
  }

  network_interface {
    network = var.network

    access_config {}
  }

  scheduling {
    provisioning_model          = "SPOT"
    preemptible                 = true
    automatic_restart           = false
    on_host_maintenance         = "TERMINATE"
    instance_termination_action = "DELETE"

    max_run_duration {
      seconds = var.max_run_duration_seconds
    }
  }

  service_account {
    email  = google_service_account.server.email
    scopes = ["cloud-platform"]
  }

  metadata_startup_script = templatefile("${path.module}/scripts/startup.sh.tftpl", {
    bucket_name               = local.bucket_name
    container_name            = local.container_name
    container_image           = var.container_image
    world_name                = var.world_name
    world_index               = var.world_index
    max_players               = var.max_players
    game_id                   = var.game_id
    backup_interval_minutes   = var.backup_interval_minutes
    save_dir                  = local.save_dir
    files_dir                 = local.files_dir
    stop_timeout_seconds      = local.stop_timeout_seconds
    project_id                = var.project_id
    discord_webhook_secret_id = var.discord_webhook_secret_id
    max_run_duration_seconds  = var.max_run_duration_seconds
  })

  metadata = {
    "shutdown-script" = templatefile("${path.module}/scripts/shutdown.sh.tftpl", {
      bucket_name              = local.bucket_name
      container_name           = local.container_name
      save_dir                 = local.save_dir
      stop_timeout_seconds     = local.stop_timeout_seconds
      max_run_duration_seconds = var.max_run_duration_seconds
    })
  }

  depends_on = [
    google_project_service.enabled,
    google_storage_bucket_iam_member.server_object_admin,
    google_secret_manager_secret_iam_member.server_discord_webhook_accessor,
  ]
}
