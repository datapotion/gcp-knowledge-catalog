#!/usr/bin/env bash
# bash bootstrap.sh check    read-only checks, creates nothing
# bash bootstrap.sh create   enables base APIs, creates the Terraform state bucket
set -euo pipefail
cd "$(dirname "$0")"
[[ -f config.env ]] || { echo "Run: cp config.env.example config.env, then edit it" >&2; exit 1; }
source ./config.env

fail() { echo "ERROR: $*" >&2; exit 1; }
MODE="${1:-check}"
[[ "$MODE" == check || "$MODE" == create ]] || fail "use 'check' or 'create'"
[[ -n "$PROJECT_ID" ]] || fail "set PROJECT_ID in config.env"
[[ "$BUDGET_AMOUNT" =~ ^[1-9][0-9]*$ ]] || fail "BUDGET_AMOUNT must be a whole number"
[[ "$CREATE_BUDGET" == true || "$CREATE_BUDGET" == false ]] || fail "CREATE_BUDGET must be true or false"

echo "== Tools"
for tool in gcloud bq terraform python3 git; do
  command -v "$tool" >/dev/null || fail "$tool is not installed"
done
terraform version | head -n 1
python3 --version

echo "== Project"
ACCOUNT="$(gcloud config get-value account 2>/dev/null)"
gcloud projects describe "$PROJECT_ID" --format="value(projectId)" >/dev/null \
  || fail "cannot read project $PROJECT_ID as $ACCOUNT"
BILLING_NAME="$(gcloud billing projects describe "$PROJECT_ID" \
  --format="value(billingAccountName)")" || fail "cannot read billing for $PROJECT_ID"
[[ -n "$BILLING_NAME" ]] || fail "billing is not enabled on $PROJECT_ID"
BILLING_ACCOUNT="${BILLING_NAME#billingAccounts/}"
STATE_BUCKET="${PROJECT_ID}-kc-poc-tfstate"

echo "Signed in as:  $ACCOUNT"
echo "Project:       $PROJECT_ID"
echo "Region:        $REGION"
echo "Budget alert:  $BUDGET_AMOUNT (billing account currency), create=$CREATE_BUDGET"
echo "State bucket:  gs://$STATE_BUCKET"

if [[ "$MODE" == check ]]; then
  echo "Checks passed. Nothing was created."
  exit 0
fi

read -r -p "Enable base APIs and create the state bucket in $PROJECT_ID? Type yes: " REPLY
[[ "$REPLY" == yes ]] || fail "cancelled"

gcloud services enable cloudresourcemanager.googleapis.com serviceusage.googleapis.com \
  storage.googleapis.com billingbudgets.googleapis.com --project="$PROJECT_ID"

if ! gcloud storage buckets describe "gs://$STATE_BUCKET" >/dev/null 2>&1; then
  gcloud storage buckets create "gs://$STATE_BUCKET" --project="$PROJECT_ID" \
    --location="$REGION" --uniform-bucket-level-access --public-access-prevention
fi
gcloud storage buckets update "gs://$STATE_BUCKET" --versioning

cat > terraform/backend.hcl <<HCL
bucket = "$STATE_BUCKET"
prefix = "kc-poc"
HCL
cat > terraform/terraform.tfvars <<HCL
project_id      = "$PROJECT_ID"
region          = "$REGION"
billing_account = "$BILLING_ACCOUNT"
budget_amount   = $BUDGET_AMOUNT
create_budget   = $CREATE_BUDGET
HCL
echo "Done. Next: terraform init and plan."
