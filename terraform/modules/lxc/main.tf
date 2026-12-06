# Two identical resources, one switch. `lifecycle.prevent_destroy` must be a literal, so a
# variable cannot turn it on; instead `prevent_destroy = true` (envs/prod) selects the
# protected copy and the default (sandbox) selects the plain one. Keep both bodies in sync.
# Moving an existing state between them: terraform state mv (docs/import.md).

resource "proxmox_virtual_environment_container" "this" {
  count         = var.prevent_destroy ? 0 : 1
  node_name     = var.node_name
  vm_id         = var.vm_id
  description   = var.description
  tags          = var.tags
  pool_id       = var.pool_id
  unprivileged  = var.unprivileged
  start_on_boot = var.start_on_boot
  started       = var.started

  operating_system {
    template_file_id = var.template_file_id
    type             = var.os_type
  }

  cpu {
    cores = var.cores
  }

  memory {
    dedicated = var.memory_mb
    swap      = var.swap_mb
  }

  disk {
    datastore_id = var.disk_datastore
    size         = var.disk_size_gb
  }

  network_interface {
    name   = "eth0"
    bridge = var.bridge
  }

  features {
    nesting = var.nesting
    keyctl  = var.keyctl
  }

  console {
    enabled   = true
    tty_count = 2
    type      = "tty"
  }

  initialization {
    hostname = var.hostname

    dns {
      servers = var.dns_servers
    }

    ip_config {
      ipv4 {
        address = var.ipv4_address
        gateway = var.ipv4_gateway
      }
    }

    user_account {
      keys = var.ssh_public_keys
    }
  }

  lifecycle {
    # template + keys only matter at create time; imported guests have none.
    # timeout_start is a client-side wait, not a Proxmox setting. The provider deprecated it
    # (validate warns) but still plans `+ timeout_start = 300` on imported guests, so it
    # must stay ignored until the provider drops it. vm_id is left null in state by
    # `terraform import` (the id is the real identity).
    ignore_changes = [operating_system, initialization[0].user_account, timeout_start, vm_id]
  }
}

resource "proxmox_virtual_environment_container" "protected" {
  count         = var.prevent_destroy ? 1 : 0
  node_name     = var.node_name
  vm_id         = var.vm_id
  description   = var.description
  tags          = var.tags
  pool_id       = var.pool_id
  unprivileged  = var.unprivileged
  start_on_boot = var.start_on_boot
  started       = var.started

  operating_system {
    template_file_id = var.template_file_id
    type             = var.os_type
  }

  cpu {
    cores = var.cores
  }

  memory {
    dedicated = var.memory_mb
    swap      = var.swap_mb
  }

  disk {
    datastore_id = var.disk_datastore
    size         = var.disk_size_gb
  }

  network_interface {
    name   = "eth0"
    bridge = var.bridge
  }

  features {
    nesting = var.nesting
    keyctl  = var.keyctl
  }

  console {
    enabled   = true
    tty_count = 2
    type      = "tty"
  }

  initialization {
    hostname = var.hostname

    dns {
      servers = var.dns_servers
    }

    ip_config {
      ipv4 {
        address = var.ipv4_address
        gateway = var.ipv4_gateway
      }
    }

    user_account {
      keys = var.ssh_public_keys
    }
  }

  lifecycle {
    # production guests: terraform refuses any plan that destroys or replaces them
    prevent_destroy = true
    # template + keys only matter at create time; imported guests have none.
    # timeout_start is a client-side wait, not a Proxmox setting. The provider deprecated it
    # (validate warns) but still plans `+ timeout_start = 300` on imported guests, so it
    # must stay ignored until the provider drops it. vm_id is left null in state by
    # `terraform import` (the id is the real identity).
    ignore_changes = [operating_system, initialization[0].user_account, timeout_start, vm_id]
  }
}

locals {
  container = var.prevent_destroy ? proxmox_virtual_environment_container.protected[0] : proxmox_virtual_environment_container.this[0]
}
