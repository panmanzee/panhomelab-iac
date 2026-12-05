variable "node_name" {
  description = "Proxmox node"
  type        = string
  default     = "panhomelab"
}

variable "template_file_id" {
  description = "Template the guests were built from"
  type        = string
  default     = "local:vztmpl/ubuntu-24.04-standard_24.04-2_amd64.tar.zst"
}
