mock_provider "google" {
  override_data {
    target = data.google_project.current
    values = { number = "123456789012" }
  }
  mock_resource "google_service_account" {
    defaults = { email = "core-keeper-server@p.iam.gserviceaccount.com" }
  }
}

variables {
  project_id      = "p"
  billing_account = "000000-000000-000000"
}

run "off" {
  command = plan
  assert {
    condition     = length(google_compute_instance.server) == 0
    error_message = "vm must not exist"
  }
  assert {
    condition     = google_storage_bucket.saves.name == "p-core-keeper-saves" && google_storage_bucket.saves.versioning[0].enabled
    error_message = "bucket"
  }
  assert {
    condition     = google_compute_firewall.iap_ssh.source_ranges == toset(["35.235.240.0/20"])
    error_message = "fw"
  }
  assert {
    condition     = length(google_billing_budget.monthly) == 1 && google_billing_budget.monthly[0].budget_filter[0].projects == toset(["projects/123456789012"])
    error_message = "budget"
  }
}

run "on" {
  command = plan
  variables {
    server_enabled = true
  }
  assert {
    condition     = length(google_compute_instance.server) == 1
    error_message = "vm"
  }
  assert {
    condition = (
      google_compute_instance.server[0].scheduling[0].provisioning_model == "SPOT" &&
      google_compute_instance.server[0].scheduling[0].instance_termination_action == "DELETE" &&
      google_compute_instance.server[0].scheduling[0].max_run_duration[0].seconds == 28800 &&
      google_compute_instance.server[0].boot_disk[0].auto_delete &&
      google_compute_instance.server[0].machine_type == "n2d-standard-2"
    )
    error_message = "scheduling/disk/machine"
  }
  assert {
    condition     = strcontains(google_compute_instance.server[0].metadata["shutdown-script"], "docker stop -t \"$${STOP_TIMEOUT_SECONDS}\"")
    error_message = "shutdown script"
  }
  assert {
    condition     = google_compute_instance.server[0].boot_disk[0].initialize_params[0].image == "debian-cloud/debian-13"
    error_message = "debian 13 image"
  }
  assert {
    condition = (
      length(google_secret_manager_secret_iam_member.server_discord_webhook_accessor) == 1 &&
      google_secret_manager_secret_iam_member.server_discord_webhook_accessor[0].secret_id == "core-keeper-discord-webhook" &&
      google_secret_manager_secret_iam_member.server_discord_webhook_accessor[0].role == "roles/secretmanager.secretAccessor"
    )
    error_message = "webhook secret iam"
  }
}

run "notifications_disabled" {
  command = plan
  variables {
    server_enabled            = true
    discord_webhook_secret_id = ""
  }
  assert {
    condition     = length(google_secret_manager_secret_iam_member.server_discord_webhook_accessor) == 0
    error_message = "webhook secret iam must be skipped when disabled"
  }
  assert {
    condition     = google_compute_instance.server[0].boot_disk[0].initialize_params[0].image == "debian-cloud/debian-13"
    error_message = "debian 13 image"
  }
}

run "bad_webhook_secret_id" {
  command = plan
  variables {
    discord_webhook_secret_id = "bad secret id"
  }
  expect_failures = [var.discord_webhook_secret_id]
}

run "arm_rejected" {
  command = plan
  variables {
    machine_type = "t2a-standard-2"
  }
  expect_failures = [var.machine_type]
}

run "bad_world_name" {
  command = plan
  variables {
    world_name = "a\"b"
  }
  expect_failures = [var.world_name]
}

run "bad_game_id" {
  command = plan
  variables {
    game_id = "short"
  }
  expect_failures = [var.game_id]
}

run "bad_image" {
  command = plan
  variables {
    container_image = "-v"
  }
  expect_failures = [var.container_image]
}

run "fractional_budget" {
  command = plan
  variables {
    budget_amount = 10.5
  }
  expect_failures = [var.budget_amount]
}
