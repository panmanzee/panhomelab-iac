output "iac_test" {
  description = "Test guest"
  value = {
    vm_id    = module.iac_test.vm_id
    hostname = module.iac_test.hostname
  }
}
