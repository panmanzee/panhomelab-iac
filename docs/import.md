# Adopting the existing guests

`terraform/envs/homelab` describes workhub (101) and cloudhost (102). They were built by hand
before this repo. Not imported yet: the `terraform@pve` token is scoped to pool `iac-sandbox`
and cannot even read 101/102 (see evidence/05-token-scope.txt). That is on purpose.

To adopt them later:

1. Use a separate token with `PVEAuditor` + `TerraformLXC` on `/vms/101` and `/vms/102`.
2. Import (read-only on the Proxmox side):

   ```
   cd terraform/envs/homelab
   terraform init
   terraform import module.workhub.proxmox_virtual_environment_container.this panhomelab/101
   terraform import module.cloudhost.proxmox_virtual_environment_container.this panhomelab/102
   ```

3. `terraform plan` must say `No changes`. Fix the code until it does. Never apply a plan that
   replaces (`-/+`) either guest; `pct snapshot <id> pre-terraform` first anyway.
4. Raw LXC lines (TUN passthrough for tailscale) live in `/etc/pve/lxc/<id>.conf` and are not
   handled by the provider; they stay documented in the homelab notes.
