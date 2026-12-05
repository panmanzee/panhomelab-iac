# Adopting the existing guests (done)

`terraform/envs/prod` describes workhub (101) and cloudhost (102). They were built by hand
before this repo. They are adopted read-only: state only, nothing is ever applied.

## Token

A second, separate user `terraform-ro@pve` with role `PVEAuditor` on `/` and token `ro`
(no privilege separation needed, the user itself has no write rights).
Proof it cannot change anything: `evidence/12-ro-token-scope.txt`.
The write token `terraform@pve!tf` still gets 403 on 101/102 (`evidence/05-token-scope.txt`).

```
pveum user add terraform-ro@pve
pveum acl modify / --users terraform-ro@pve --roles PVEAuditor
pveum user token add terraform-ro@pve ro --privsep 0   # secret goes to ~/.config, never the repo
```

## Import

```
cd terraform/envs/prod
export PROXMOX_VE_ENDPOINT=https://127.0.0.1:8006/ PROXMOX_VE_INSECURE=true
export PROXMOX_VE_API_TOKEN='terraform-ro@pve!ro=<secret>'
terraform init
terraform import module.workhub.proxmox_virtual_environment_container.this   panhomelab/101
terraform import module.cloudhost.proxmox_virtual_environment_container.this panhomelab/102
terraform plan -detailed-exitcode     # exit 0 = No changes
```

`terraform import` only reads the Proxmox API and writes the local state file.

## Drift found and how the code was fixed (evidence/13, 14)

First plan after import: 2 to change. Real guests differ from the module defaults:

| diff | cause | fix |
| --- | --- | --- |
| `keyctl true -> false` | docker in LXC needs keyctl | module variable `keyctl`, `true` in prod |
| `console` block removed | provider default not in code | explicit `console {}` block in module |
| `description` added | notes field is empty on the guests | `description = null` in prod |
| `timeout_start` added | client-side wait, not a Proxmox setting | `ignore_changes` |
| `vm_id` added | import leaves it null in state | `ignore_changes` |

Final plan: `No changes` (exit code 0).

## Rules

- Never `terraform apply` in `envs/prod`. The token cannot, and the code should not be trusted
  to until a reviewed plan on a snapshot says so. `pct snapshot <id> pre-terraform` first.
- The raw LXC lines (TUN passthrough for tailscale: `lxc.cgroup2.devices.allow`,
  `lxc.mount.entry`) are not managed by the provider; they stay in `/etc/pve/lxc/<id>.conf`.
- `parent:` snapshot pointers and `hwaddr` are not modelled; the plan ignores them.
