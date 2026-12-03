TF ?= terraform
GCLOUD ?= gcloud

ZONE ?=
MACHINE_TYPE ?=
PLAN_SERVER_ENABLED ?= true

TF_VAR_ARGS :=
ifneq ($(strip $(ZONE)),)
TF_VAR_ARGS += -var zone=$(ZONE)
endif
ifneq ($(strip $(MACHINE_TYPE)),)
TF_VAR_ARGS += -var machine_type=$(MACHINE_TYPE)
endif

.PHONY: help init plan up down id logs ssh status

help:
	@echo "Core Keeper on a GCP Spot VM"
	@echo ""
	@echo "Usage: make <target>"
	@echo ""
	@echo "Targets:"
	@echo "  help     Show this help"
	@echo "  init     Initialize Terraform and download providers"
	@echo "  plan     Show the Terraform execution plan"
	@echo "  up       Create the Spot VM and start the server"
	@echo "  down     Stop the server gracefully and delete the VM"
	@echo "  id       Print the Core Keeper Game ID from GCS"
	@echo "  logs     Follow the server container logs over IAP SSH"
	@echo "  ssh      Open an IAP SSH session on the VM"
	@echo "  status   Print Terraform outputs"
	@echo ""
	@echo "Overrides:"
	@echo "  ZONE=asia-northeast3-b MACHINE_TYPE=e2-standard-2 make up"

init:
	$(TF) init

plan:
	$(TF) plan -var server_enabled=$(PLAN_SERVER_ENABLED) $(TF_VAR_ARGS)

up:
	$(TF) apply -var server_enabled=true -auto-approve $(TF_VAR_ARGS)

down:
	@if [ "$$($(TF) output -raw server_running 2>/dev/null || echo false)" = "true" ]; then \
		echo "Requesting graceful shutdown inside the VM..."; \
		$(GCLOUD) compute ssh "$$($(TF) output -raw instance_name)" \
			--project "$$($(TF) output -raw project_id)" \
			--zone "$$($(TF) output -raw zone)" \
			--tunnel-through-iap \
			--command "sudo google_metadata_script_runner shutdown" \
			|| echo "WARNING: in-VM graceful shutdown failed; relying on the GCE shutdown-script during deletion" >&2; \
	fi
	$(TF) apply -var server_enabled=false -auto-approve $(TF_VAR_ARGS)

id:
	@$(GCLOUD) storage cat "gs://$$($(TF) output -raw bucket_name)/GameID.txt"

logs:
	@$(GCLOUD) compute ssh "$$($(TF) output -raw instance_name)" \
		--project "$$($(TF) output -raw project_id)" \
		--zone "$$($(TF) output -raw zone)" \
		--tunnel-through-iap \
		--command "sudo docker logs -f core-keeper"

ssh:
	@$(GCLOUD) compute ssh "$$($(TF) output -raw instance_name)" \
		--project "$$($(TF) output -raw project_id)" \
		--zone "$$($(TF) output -raw zone)" \
		--tunnel-through-iap

status:
	@$(TF) output
