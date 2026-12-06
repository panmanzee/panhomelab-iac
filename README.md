# panhomelab-iac

[![ci](https://github.com/panmanzee/panhomelab-iac/actions/workflows/ci.yml/badge.svg)](https://github.com/panmanzee/panhomelab-iac/actions/workflows/ci.yml)

Infrastructure as code for my Proxmox homelab (PanHomelab): Terraform with the
[bpg/proxmox](https://registry.terraform.io/providers/bpg/proxmox/latest) provider for the LXC guests,
Ansible for what runs inside them, GitHub Actions for lint, validate and security scans.

The homelab is one mini PC (i5-4570T, 8 GB RAM) running Proxmox VE 9:

- **LXC 101 workhub** - docker compose stacks (n8n, Postgres, my APIs)
- **LXC 102 cloudhost** - Coolify, hosts pandeploy.dev through a Cloudflare tunnel
- guests are administered over Tailscale or `pct exec` from the Proxmox host; the disposable sandbox guest sits on the LAN

```mermaid
flowchart LR
  dev[laptop / PC] -->|terraform apply sandbox only, token terraform@pve!tf, TLS verified| api[Proxmox API :8006]
  dev -->|terraform plan prod, read-only token terraform-ro@pve!ro| api
  dev -->|ansible --check --diff via pct exec| host
  ci[GitHub Actions<br/>fmt validate tflint<br/>ansible-lint trivy misconfig + secrets] -.->|PR plan job skips<br/>without secrets| api
  subgraph host[Proxmox VE node panhomelab]
    api
    subgraph pool[pool iac-sandbox]
      t990[LXC 990 iac-test<br/>created + destroyed by terraform]
    end
    subgraph prod[prod: imported, plan only, never applied]
      w101[LXC 101 workhub<br/>docker compose stacks]
      c102[LXC 102 cloudhost<br/>Coolify]
    end
  end
  state[(local state<br/>+ age-encrypted backup)] --- dev
  c102 -->|cloudflared| cf[Cloudflare] --> web[pandeploy.dev]
  prod -.-> ts[Tailscale tailnet]
```

## Layout

```
terraform/
  modules/lxc/        reusable LXC module (proxmox_virtual_environment_container)
  envs/sandbox/       disposable LXC 990, used to test the module for real
  envs/prod/          workhub + cloudhost imported read-only, zero-diff plan, never applied
ansible/
  site.yml
  inventories/sandbox/   default inventory, disposable guest
  inventories/prod-pct/  real guests via pct exec, only with an explicit -i, check mode
  roles/base          admin user, ssh hardening, ufw, unattended-upgrades
  roles/docker        docker.io + compose v2 (install, service and group are separate switches)
  roles/tailscale     official apt repo (deb822), optional `tailscale up` with a vault key read from a 0600 file
  roles/homeserver    compose stacks: create dirs, `docker compose config -q`, up
.github/workflows/ci.yml   fmt/validate/tflint, yamllint/ansible-lint, trivy (misconfig + secrets), PR plan (skips without secrets)
requirements.txt           pinned pip tools; ansible/requirements.yml pins the collections
scripts/state-backup.sh    age-encrypted backup/restore of local state
scripts/check-all.sh       the CI checks, runnable on a workstation
docs/                      LEARN, WALKTHROUGH, adr/, import, remote-state, prod-check, proxmox-user, evidence/
```

## What is real vs planned

| Item | Status | Evidence |
| --- | --- | --- |
| `lxc` module plan/apply on the real node (LXC 990) | done | [01](docs/evidence/01-sandbox-plan.txt), [02](docs/evidence/02-sandbox-apply.txt), [03](docs/evidence/03-sandbox-running.txt) |
| Re-plan after apply shows no drift | done | [04](docs/evidence/04-sandbox-replan.txt) |
| In-place update (memory 256 -> 512) | done | [06](docs/evidence/06-sandbox-update-inplace.txt) |
| Least-privilege token cannot read/delete 101/102 (HTTP 403) | done | [05](docs/evidence/05-token-scope.txt), [docs/proxmox-user.md](docs/proxmox-user.md) |
| First apply failed with 403 on `/vms/990`, fixed with one ACL | done | [02a](docs/evidence/02a-sandbox-apply-403.txt) |
| Ansible `--check --diff` then real run on LXC 990, re-run 2026-12-06 after the role fixes | done | [07](docs/evidence/07-ansible-check.txt), [08](docs/evidence/08-ansible-apply.txt) |
| Second Ansible run `changed=0` (idempotent) | done | [09](docs/evidence/09-ansible-idempotent.txt) |
| ufw active (ssh only from the LAN range and tailscale0), sshd hardened, docker + demo stack answering, tailscale installed | done | [10](docs/evidence/10-sandbox-verify.txt) |
| `terraform destroy`, 990 gone from `pct list` and LVM | done, with a privsep=1 token | [11](docs/evidence/11-sandbox-destroy.txt) |
| fmt / validate / tflint / yamllint / ansible-lint (production profile) / trivy clean, re-run 2026-12-06 | done | [00](docs/evidence/00-lint.txt), CI |
| Read-only token (`PVEAuditor`) scope proven | done | [12](docs/evidence/12-ro-token-scope.txt) |
| Import workhub + cloudhost, first plan shows 5 diffs, fixed in code | done | [13](docs/evidence/13-prod-import.txt), [docs/import.md](docs/import.md) |
| Plan on production: no resource changes (only the new `guests` output differs until state is refreshed), TLS verified, privsep=1 token | done | [14](docs/evidence/14-prod-plan-zero-diff.txt) |
| Ansible `--check --diff` on workhub + cloudhost (never applied), re-run 2026-12-06 | done, findings in [docs/prod-check.md](docs/prod-check.md) | [15](docs/evidence/15-prod-ansible-check.txt), [16](docs/evidence/16-prod-ansible-check-tuned.txt) |
| `prevent_destroy` on prod guests: `plan -destroy` is refused | done | [22](docs/evidence/22-prod-prevent-destroy.txt) |
| Real Ansible run on workhub / cloudhost | not done on purpose | - |
| State: local + age-encrypted backup (authenticated), restore tested incl. wrong/missing key and the old openssl format; pg/S3 backend decision | done | [docs/remote-state.md](docs/remote-state.md), [17](docs/evidence/17-state-backend-check.txt), [20](docs/evidence/20-state-backup-roundtrip.txt), [21](docs/evidence/21-state-backup-tests.txt) |
| trivy misconfig + secret scan in CI (checks really loaded; negative control fails as it should) | done (no Proxmox rules; working tree only, not git history) | [18](docs/evidence/18-trivy.txt) |
| PR `plan` job skips cleanly without secrets | done | [19](docs/evidence/19-pr-plan-skip.txt) |
| Remote state backend (R2 / MinIO), self-hosted runner for a real CI plan | planned | [docs/remote-state.md](docs/remote-state.md) |
| `tailscale up` in a guest | not tested here (test LXC has no /dev/net/tun) | - |

## Learn from it

- [docs/LEARN.md](docs/LEARN.md) concepts in plain words and why each choice
- [docs/WALKTHROUGH.md](docs/WALKTHROUGH.md) run everything yourself, with real expected output
- [docs/adr/](docs/adr/) decision records: state, tokens, check mode, TLS, inventory, prevent_destroy

Evidence files 01-06 are from the first sandbox run (2026-12-04/05); the module resource has been
indexed since (`this[0]`, see ADR 0006), the behaviour they show is unchanged.

## Run it

Terraform (token stays outside the repo):

```bash
export PROXMOX_VE_ENDPOINT=https://<node>:8006/
export PROXMOX_VE_API_TOKEN='terraform@pve!tf=<secret>'
export SSL_CERT_FILE=/etc/pve/pve-root-ca.pem   # Proxmox CA, copy it to this machine (docs/adr/0004)
cd terraform/envs/sandbox
terraform init && terraform plan -out=tfplan && terraform apply tfplan
terraform destroy
```

Production is read-only: `terraform import` + `plan` with `terraform-ro@pve!ro`, Ansible only with `--check --diff` through `-i inventories/prod-pct/hosts.yml`. Never `apply` in `envs/prod`; the module also sets `prevent_destroy` there.
The default Ansible inventory is the sandbox, so a command without `-i` cannot touch production.

Ansible:

```bash
cd ansible
ansible-galaxy collection install -r requirements.yml -p .ansible/collections
export ANSIBLE_COLLECTIONS_PATH=.ansible/collections
mkdir -p .ansible
ansible-playbook site.yml --check --diff      # default inventory = sandbox
ansible-playbook site.yml
```

Secrets (`*.tfvars`, state, plan files, tokens, vault passwords) are gitignored. The Tailscale
auth key goes in ansible-vault as `tailscale_authkey`; the role hands it to `tailscale up` through a
0600 file, so it does not appear in the process list.

All CI checks locally (needs docker, terraform, python3): `scripts/check-all.sh`.

## Notes

- Creating a guest is checked against `/vms/<id>` before it joins the pool, so a pool-only ACL
  is not enough. The token gets the pool plus the single test VMID.
- In check mode the apt repo for tailscale is not really added, so the install step is skipped
  when the repo task reports a change or was skipped; `tailscale status` is read-only and runs
  in check mode too, guarded by a check that the binary exists.
- `ignore_changes` on `operating_system` and the root keys: they only matter at create time and
  imported guests do not have them.
