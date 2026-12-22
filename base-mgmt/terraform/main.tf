# ==========================================================
# 🛡️ DPI Center - Consolidated Cloud Foundation Module
# ==========================================================
# This module manages 100% of the permanent, static GCP cloud
# assets for base-mgmt:
# - Cloud DNS Zone (dpi.ait.ac.th) & Core Records
# - Project IAM Governance & CI/CD Service Account
# - GCP Secret Manager Keys
#
# INVARIANT: This module is applied ONCE and never destroyed.
# All sensitive and critical resources use prevent_destroy = true.
# ==========================================================

terraform {
  required_version = ">= 1.5.0"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 5.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.5"
    }
  }

  backend "gcs" {
    bucket      = "base-dpi-ait-ac-th-tfstate"
    prefix      = "foundation"
    credentials = "../../.credentials/adc.json"
  }
}

provider "google" {
  project     = var.project_id
  region      = var.region
  credentials = "../../.credentials/adc.json"
}

# Double guardrail: verify the repo-local credential explicitly targets this management project
data "google_client_config" "current" {
  lifecycle {
    precondition {
      condition     = try(jsondecode(file("../../.credentials/adc.json")).quota_project_id, "") == var.project_id
      error_message = "Credential guardrail failed: .credentials/adc.json must explicitly set quota_project_id = \"${var.project_id}\". Run: ./scripts/setup_credentials.sh --quota-project ${var.project_id}"
    }
  }
}

# ==========================================================
# 🛑 Project Protection Lien
# ==========================================================
# Enforces an absolute deletion lock on the foundation project.
# Prevents accidental deletion via GCP Console or CLI.
# ==========================================================
resource "google_resource_manager_lien" "mgmt_project_lien" {
  parent       = "projects/${var.project_id}"
  restrictions = ["resourcemanager.projects.delete"]
  origin       = "terraform"
  reason       = "Permanent anchor for DPI Center foundation infrastructure (state, secrets, DNS)"
}

