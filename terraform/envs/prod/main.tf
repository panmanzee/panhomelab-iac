# existing guests described as code, adopted with `terraform import` using a
# read-only token (docs/import.md). NEVER apply this env: plan only.
# prevent_destroy = true makes terraform refuse plans that destroy or replace a guest.
# The Proxmox notes field is empty on both guests, so description stays null.
#   workhub   = docker compose stacks (n8n, postgres, apis)
#   cloudhost = coolify paas for pandeploy.dev

module "workhub" {
  source = "../../modules/lxc"

  node_name        = var.node_name
  vm_id            = 101
  hostname         = "workhub"
  description      = null
  tags             = []
  template_file_id = var.template_file_id
  cores            = 4
  memory_mb        = 4608
  swap_mb          = 1024
  disk_size_gb     = 60
  start_on_boot    = true
  keyctl           = true
  prevent_destroy  = true
}

module "cloudhost" {
  source = "../../modules/lxc"

  node_name        = var.node_name
  vm_id            = 102
  hostname         = "cloudhost"
  description      = null
  tags             = []
  template_file_id = var.template_file_id
  cores            = 2
  memory_mb        = 3072
  swap_mb          = 1024
  disk_size_gb     = 50
  dns_servers      = ["1.1.1.1"]
  start_on_boot    = true
  keyctl           = true
  prevent_destroy  = true
}
