output "vm_id" {
  description = "VMID"
  value       = proxmox_virtual_environment_container.this.vm_id
}

output "hostname" {
  description = "Hostname"
  value       = var.hostname
}

output "ipv4" {
  description = "IPv4 addresses reported by Proxmox"
  value       = try(proxmox_virtual_environment_container.this.ipv4, {})
}
