# ==========================================================
# 📡 DPI Center — Network Fabric Tier (NetBird Mesh VPN)
# ==========================================================
# This module manages the permanent cloud infrastructure for
# the 24/7 WireGuard Mesh VPN tier in project base-vpn:
# - Regional Static External IP (base-vpn-static-ip)
# - Zero-trust firewall rules (Web, WireGuard, NetBird, IAP SSH)
# - Compute Engine VM host (e2-micro on Ubuntu 24.04 LTS)
# - Decoupled Cloud DNS record (netbird.base.dpi.ait.ac.th)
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
    prefix      = "base-vpn"
    credentials = "../../.credentials/adc.json"
  }
}

provider "google" {
  project     = var.project_id
  region      = var.region
  credentials = "../../.credentials/adc.json"
}

# Double guardrail: verify the repo-local credential explicitly targets this domain's management project
data "google_client_config" "current" {
  lifecycle {
    precondition {
      condition     = try(jsondecode(file("../../.credentials/adc.json")).quota_project_id, "") == var.mgmt_project_id
      error_message = "Credential guardrail failed: .credentials/adc.json must explicitly set quota_project_id = \"${var.mgmt_project_id}\". Run: ./scripts/setup_credentials.sh --quota-project ${var.mgmt_project_id}"
    }
  }
}
