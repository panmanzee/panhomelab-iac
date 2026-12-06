variable "node_name" {
  description = "Proxmox node"
  type        = string
}

variable "vm_id" {
  description = "VMID of the container"
  type        = number
}

variable "hostname" {
  description = "Container hostname"
  type        = string
}

variable "description" {
  description = "Notes shown in the Proxmox UI"
  type        = string
  default     = "managed by terraform"
}

variable "tags" {
  description = "Proxmox tags"
  type        = list(string)
  default     = ["terraform"]
}

variable "pool_id" {
  description = "Resource pool (scopes the API token)"
  type        = string
  default     = null
}

variable "template_file_id" {
  description = "OS template, e.g. local:vztmpl/ubuntu-24.04-standard_24.04-2_amd64.tar.zst"
  type        = string
}

variable "os_type" {
  description = "OS type for the container"
  type        = string
  default     = "ubuntu"
}

variable "cores" {
  description = "CPU cores"
  type        = number
  default     = 1
}

variable "memory_mb" {
  description = "RAM in MB"
  type        = number
  default     = 512
}

variable "swap_mb" {
  description = "Swap in MB"
  type        = number
  default     = 512
}

variable "disk_datastore" {
  description = "Datastore for rootfs"
  type        = string
  default     = "local-lvm"
}

variable "disk_size_gb" {
  description = "Rootfs size in GB"
  type        = number
  default     = 4
}

variable "bridge" {
  description = "Linux bridge"
  type        = string
  default     = "vmbr0"
}

variable "ipv4_address" {
  description = "dhcp or CIDR"
  type        = string
  default     = "dhcp"
}

variable "ipv4_gateway" {
  description = "Gateway when ipv4_address is static"
  type        = string
  default     = null
}

variable "dns_servers" {
  description = "Nameservers"
  type        = list(string)
  default     = ["1.1.1.1", "8.8.8.8"]
}

variable "ssh_public_keys" {
  description = "Keys for root inside the container"
  type        = list(string)
  default     = []
}

variable "unprivileged" {
  description = "Unprivileged container"
  type        = bool
  default     = true
}

variable "nesting" {
  description = "Enable nesting (needed for docker)"
  type        = bool
  default     = true
}

variable "start_on_boot" {
  description = "onboot flag"
  type        = bool
  default     = false
}

variable "started" {
  description = "Keep the container running"
  type        = bool
  default     = true
}

variable "keyctl" {
  description = "Enable keyctl (docker inside LXC)"
  type        = bool
  default     = false
}

variable "prevent_destroy" {
  description = "Use the copy of the container resource that terraform refuses to destroy or replace (production)"
  type        = bool
  default     = false
}
