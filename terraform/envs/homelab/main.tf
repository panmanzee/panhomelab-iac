# existing guests described as code. adopt them with `terraform import`
# (docs/import.md) and only apply once plan shows no changes.

module "workhub" {
  source = "../../modules/lxc"

  node_name        = var.node_name
  vm_id            = 101
  hostname         = "workhub"
  description      = "docker compose stacks (n8n, postgres, apis)"
  tags             = []
  template_file_id = var.template_file_id
  cores            = 4
  memory_mb        = 4608
  swap_mb          = 1024
  disk_size_gb     = 60
  start_on_boot    = true
}

module "cloudhost" {
  source = "../../modules/lxc"

  node_name        = var.node_name
  vm_id            = 102
  hostname         = "cloudhost"
  description      = "coolify paas for pandeploy.dev"
  tags             = []
  template_file_id = var.template_file_id
  cores            = 2
  memory_mb        = 3072
  swap_mb          = 1024
  disk_size_gb     = 50
  dns_servers      = ["1.1.1.1"]
  start_on_boot    = true
}
