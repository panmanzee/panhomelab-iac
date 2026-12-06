output "guests" {
  description = "Managed guests (vm_id comes from the resource id, so it is real after import)"
  value = {
    workhub   = { vm_id = module.workhub.vm_id, hostname = module.workhub.hostname, node = var.node_name }
    cloudhost = { vm_id = module.cloudhost.vm_id, hostname = module.cloudhost.hostname, node = var.node_name }
  }
}
