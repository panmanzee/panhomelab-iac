output "guests" {
  description = "Managed guests"
  value = {
    workhub   = module.workhub.vm_id
    cloudhost = module.cloudhost.vm_id
  }
}
