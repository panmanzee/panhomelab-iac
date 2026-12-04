variable "node_name" {
  description = "Proxmox node"
  type        = string
  default     = "panhomelab"
}

variable "vm_id" {
  description = "High VMID kept free for tests"
  type        = number
  default     = 990
}

variable "template_file_id" {
  description = "OS template"
  type        = string
  default     = "local:vztmpl/ubuntu-24.04-standard_24.04-2_amd64.tar.zst"
}

variable "ssh_public_keys" {
  description = "Root keys"
  type        = list(string)
  default     = []
}
