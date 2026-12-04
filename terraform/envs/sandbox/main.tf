# throwaway guest to prove the module works end to end (apply -> destroy)
module "iac_test" {
  source = "../../modules/lxc"

  node_name        = var.node_name
  vm_id            = var.vm_id
  hostname         = "iac-test"
  description      = "disposable terraform test guest"
  tags             = ["terraform", "sandbox"]
  pool_id          = "iac-sandbox"
  template_file_id = var.template_file_id
  cores            = 1
  memory_mb        = 512
  swap_mb          = 256
  disk_size_gb     = 2
  ssh_public_keys  = var.ssh_public_keys
}
