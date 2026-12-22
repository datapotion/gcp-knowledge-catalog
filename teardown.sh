#!/usr/bin/env bash
# Deletes only what the PoC created. Never deletes the project. APIs stay enabled.
set -euo pipefail
cd "$(dirname "$0")"
[[ -f config.env ]] || { echo "Run: cp config.env.example config.env, then edit it" >&2; exit 1; }
source ./config.env
[[ -n "$PROJECT_ID" ]] || { echo "Set PROJECT_ID in config.env" >&2; exit 1; }

echo "This permanently deletes the PoC datasets, budget and state bucket in $PROJECT_ID."
echo "The project itself and anything else in it are kept."
read -r -p "Type the project ID to continue: " REPLY
[[ "$REPLY" == "$PROJECT_ID" ]] || { echo "Cancelled."; exit 1; }

terraform -chdir=terraform init -backend-config=backend.hcl
terraform -chdir=terraform destroy
# Reached only if destroy succeeded, so the state is no longer needed.
gcloud storage rm --recursive "gs://${PROJECT_ID}-kc-poc-tfstate"
echo "Teardown complete."
