terraform {
  required_version = ">= 1.5"
  backend "gcs" {}
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 7.0"
    }
  }
}

# The Billing Budgets API needs a quota project when signed in as a user.
provider "google" {
  project               = var.project_id
  region                = var.region
  billing_project       = var.project_id
  user_project_override = true
}

data "google_project" "this" {
  project_id = var.project_id
}

resource "google_project_service" "apis" {
  for_each = toset([
    "aiplatform.googleapis.com",
    "bigquery.googleapis.com",
    "dataplex.googleapis.com",
  ])
  service            = each.value
  disable_on_destroy = false
}

# No description here on purpose: BigQuery descriptions sync into the catalog,
# and the baseline agent must not receive business context.
resource "google_bigquery_dataset" "retail_raw" {
  dataset_id                 = "retail_raw"
  location                   = var.region
  delete_contents_on_destroy = true
  depends_on                 = [google_project_service.apis]
}

resource "google_bigquery_dataset" "eval" {
  dataset_id                 = "kc_poc_eval"
  location                   = var.region
  delete_contents_on_destroy = true
  depends_on                 = [google_project_service.apis]
}

# Sends alerts only. It does not stop spending.
resource "google_billing_budget" "poc" {
  count           = var.create_budget ? 1 : 0
  billing_account = var.billing_account
  display_name    = "kc-poc-${var.project_id}"

  budget_filter {
    projects = ["projects/${data.google_project.this.number}"]
    # Count usage before credits, so free-trial credits don't hide spending.
    credit_types_treatment = "EXCLUDE_ALL_CREDITS"
  }

  # No currency_code: it would have to match the billing account's currency.
  amount {
    specified_amount {
      units = tostring(var.budget_amount)
    }
  }

  dynamic "threshold_rules" {
    for_each = [0.25, 0.5, 0.9, 1.0]
    content {
      threshold_percent = threshold_rules.value
    }
  }
}
