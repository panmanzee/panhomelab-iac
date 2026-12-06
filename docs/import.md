# Adopting the existing guests (done)

`terraform/envs/prod` describes workhub (101) and cloudhost (102). They were built by hand
before this repo. They are adopted read-only: state only, nothing is ever applied.

## Token

A second, separate user `terraform-ro@pve` with role `PVEAuditor` on `/` and token `ro`
(created with privilege separation and its own ACL, see `docs/proxmox-user.md`).
Proof it cannot change anything: `evidence/12-ro-token-scope.txt`.
The write token `terraform@pve!tf` still gets 403 on 101/102 (`evidence/05-token-scope.txt`).

```
pveum user add terraform-ro@pve
pveum acl modify / --users terraform-ro@pve --roles PVEAuditor
pveum user token add terraform-ro@pve ro --privsep 1   # secret goes to ~/.config, never the repo
pveum acl modify / --tokens 'terraform-ro@pve!ro' --roles PVEAuditor
```

## Import

```
cd terraform/envs/prod
export PROXMOX_VE_ENDPOINT=https://127.0.0.1:8006/ SSL_CERT_FILE=/etc/pve/pve-root-ca.pem
export PROXMOX_VE_API_TOKEN='terraform-ro@pve!ro=<secret>'
terraform init
terraform import 'module.workhub.proxmox_virtual_environment_container.protected[0]'   panhomelab/101
terraform import 'module.cloudhost.proxmox_virtual_environment_container.protected[0]' panhomelab/102
terraform plan -detailed-exitcode     # exit 0 = No changes (after the state-only refresh below)
```

`terraform import` only reads the Proxmox API and writes the local state file.

## Drift found and how the code was fixed (evidence/13, 14)

First plan after import: 2 to change. Real guests differ from the module defaults:

| diff | cause | fix |
| --- | --- | --- |
| `keyctl true -> false` | docker in LXC needs keyctl | module variable `keyctl`, `true` in prod |
| `console` block removed | provider default not in code | explicit `console {}` block in module |
| `description` added | notes field is empty on the guests | `description = null` in prod |
| `timeout_start` added | client-side wait, not a Proxmox setting; the provider deprecates it (validate warns) but still plans `+ timeout_start = 300`, checked again 2026-12-07 | `ignore_changes` stays |
| `vm_id` added | import leaves it null in state | `ignore_changes` |

Final plan: no resource changes. The `guests` output returns the real VMIDs (`vm_id` is read from the
resource id, the attribute itself stays null after import), so right after that change
`plan -detailed-exitcode` returned 2 with only `Changes to Outputs`. On 2026-12-07 the state was refreshed once
with `terraform apply -refresh-only` (writes outputs and the current DHCP addresses to the local state, no
infrastructure change; state backed up first). Since then the plan exits 0 (`evidence/14`). If a guest's DHCP
address moves again, the next plan shows it as an outside change and exits 0 as long as no attribute in code
differs; refresh again if you want the state to follow.

## Addresses after the prevent_destroy change

The module has two copies of the container resource (`this[0]`, `protected[0]`), see
`docs/adr/0006`. State imported before 2026-12-06 was moved locally, no API call:

```
terraform state mv 'module.workhub.proxmox_virtual_environment_container.this'   'module.workhub.proxmox_virtual_environment_container.protected[0]'
terraform state mv 'module.cloudhost.proxmox_virtual_environment_container.this' 'module.cloudhost.proxmox_virtual_environment_container.protected[0]'
```

Back up first: `scripts/state-backup.sh backup prod`.

## Rules

- Never `terraform apply` in `envs/prod`. The token cannot, `prevent_destroy` blocks destroy/replace, and the code should not be trusted
  to until a reviewed plan on a snapshot says so. `pct snapshot <id> pre-terraform` first.
- The raw LXC lines (TUN passthrough for tailscale: `lxc.cgroup2.devices.allow`,
  `lxc.mount.entry`) are not managed by the provider; they stay in `/etc/pve/lxc/<id>.conf`.
- `parent:` snapshot pointers and `hwaddr` are not modelled; the plan ignores them.
