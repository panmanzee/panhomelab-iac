terraform {
  required_version = ">= 1.6"
  required_providers {
    proxmox = {
      source  = "bpg/proxmox"
      version = "~> 0.84"
    }
  }
  # local state for now; see docs/remote-state.md
}

# endpoint + token from env:
#   PROXMOX_VE_ENDPOINT=https://127.0.0.1:8006/
#   PROXMOX_VE_API_TOKEN=terraform@pve!tf=<secret>
#   PROXMOX_VE_INSECURE=true
provider "proxmox" {}
