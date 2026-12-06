output "vm_id" {
  description = "VMID. Read from the resource id because `terraform import` leaves the vm_id attribute null"
  value       = tonumber(local.container.id)
}

output "hostname" {
  description = "Hostname"
  value       = var.hostname
}

output "ipv4" {
  description = "IPv4 addresses reported by Proxmox"
  value       = try(local.container.ipv4, {})
}
