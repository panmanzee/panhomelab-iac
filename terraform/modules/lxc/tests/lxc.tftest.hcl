# terraform test (no credentials, no API): provider is mocked, so this runs in CI.
# Covers the prevent_destroy switch (ADR 0006) and the input validation.

mock_provider "proxmox" {
  mock_resource "proxmox_virtual_environment_container" {
    defaults = {
      id = "990"
    }
  }
}

variables {
  node_name        = "pve"
  vm_id            = 990
  hostname         = "iac-test"
  template_file_id = "local:vztmpl/ubuntu-24.04-standard_24.04-2_amd64.tar.zst"
}

run "default_uses_plain_copy" {
  command = plan

  assert {
    condition     = length(proxmox_virtual_environment_container.this) == 1 && length(proxmox_virtual_environment_container.protected) == 0
    error_message = "without prevent_destroy only the plain resource may exist"
  }
}

run "prevent_destroy_uses_protected_copy" {
  command = plan

  variables {
    prevent_destroy = true
  }

  assert {
    condition     = length(proxmox_virtual_environment_container.protected) == 1 && length(proxmox_virtual_environment_container.this) == 0
    error_message = "prevent_destroy = true must select the protected resource only"
  }
}

run "inputs_reach_the_resource" {
  command = plan

  variables {
    cores     = 2
    memory_mb = 1024
  }

  assert {
    condition     = proxmox_virtual_environment_container.this[0].cpu[0].cores == 2 && proxmox_virtual_environment_container.this[0].memory[0].dedicated == 1024
    error_message = "cores and memory_mb must be passed through"
  }
}

run "vm_id_output_reads_resource_id" {
  command = apply

  assert {
    condition     = output.vm_id == 990
    error_message = "vm_id output must come from the resource id"
  }
}

run "rejects_low_vm_id" {
  command = plan
  variables {
    vm_id = 5
  }
  expect_failures = [var.vm_id]
}

run "rejects_zero_cores" {
  command = plan
  variables {
    cores = 0
  }
  expect_failures = [var.cores]
}

run "rejects_bad_ipv4" {
  command = plan
  variables {
    ipv4_address = "192.168.0.50"
  }
  expect_failures = [var.ipv4_address]
}

run "accepts_static_cidr" {
  command = plan
  variables {
    ipv4_address = "192.168.0.50/24"
    ipv4_gateway = "192.168.0.1"
  }
}

run "rejects_bad_hostname" {
  command = plan
  variables {
    hostname = "bad_host name"
  }
  expect_failures = [var.hostname]
}
