variable "node_name" {
  description = "Proxmox node"
  type        = string
}

variable "vm_id" {
  description = "VMID of the container"
  type        = number

  validation {
    condition     = var.vm_id >= 100 && var.vm_id <= 999999999 && floor(var.vm_id) == var.vm_id
    error_message = "vm_id must be an integer between 100 and 999999999 (Proxmox VMIDs start at 100)."
  }
}

variable "hostname" {
  description = "Container hostname"
  type        = string

  validation {
    condition     = can(regex("^[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$", var.hostname))
    error_message = "hostname must be a valid DNS label (letters, digits, hyphens; max 63 characters)."
  }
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

  validation {
    condition     = var.cores >= 1 && floor(var.cores) == var.cores
    error_message = "cores must be a whole number of at least 1."
  }
}

variable "memory_mb" {
  description = "RAM in MB"
  type        = number
  default     = 512

  validation {
    condition     = var.memory_mb >= 16
    error_message = "memory_mb must be at least 16 (Proxmox minimum)."
  }
}

variable "swap_mb" {
  description = "Swap in MB"
  type        = number
  default     = 512

  validation {
    condition     = var.swap_mb >= 0
    error_message = "swap_mb must not be negative."
  }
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

  validation {
    condition     = var.disk_size_gb >= 1
    error_message = "disk_size_gb must be at least 1."
  }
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

  validation {
    condition     = var.ipv4_address == "dhcp" || var.ipv4_address == "manual" || can(cidrhost(var.ipv4_address, 0))
    error_message = "ipv4_address must be \"dhcp\", \"manual\" or an IPv4 CIDR such as 192.168.0.50/24."
  }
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
