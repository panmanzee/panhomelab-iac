# panhomelab-iac

Infrastructure as code for my Proxmox homelab (PanHomelab): Terraform with the
[bpg/proxmox](https://registry.terraform.io/providers/bpg/proxmox/latest) provider for the LXC guests,
Ansible for what runs inside them, GitHub Actions for lint/validate.

The homelab is one mini PC (i5-4570T, 8 GB RAM) running Proxmox VE 9:

- **LXC 101 workhub** - docker compose stacks (n8n, Postgres, my APIs)
- **LXC 102 cloudhost** - Coolify, hosts pandeploy.dev through a Cloudflare tunnel
- everything is reached over Tailscale

```mermaid
flowchart LR
  dev[laptop / CI] -->|terraform| api[Proxmox API :8006<br/>token terraform@pve!tf]
  dev -->|ansible over ssh| guests
  subgraph pve[Proxmox VE node panhomelab]
    api
    subgraph pool[pool iac-sandbox]
      t990[LXC 990 iac-test<br/>created + destroyed by terraform]
    end
    subgraph guests[existing guests - described, not yet imported]
      w101[LXC 101 workhub<br/>docker compose stacks]
      c102[LXC 102 cloudhost<br/>Coolify]
    end
  end
  c102 -->|cloudflared| cf[Cloudflare] --> web[pandeploy.dev]
  guests -.-> ts[Tailscale tailnet]
```

## Layout

```
terraform/
  modules/lxc/        reusable LXC module (proxmox_virtual_environment_container)
  envs/sandbox/       disposable LXC 990, used to test the module for real
  envs/homelab/       workhub + cloudhost as code (import plan in docs/import.md)
ansible/
  site.yml
  inventories/{homelab,sandbox}/
  roles/base          admin user, ssh hardening, ufw, unattended-upgrades
  roles/docker        docker.io + compose v2
  roles/tailscale     official apt repo, optional `tailscale up` with a vault key
  roles/homeserver    compose stacks: create dirs, `docker compose config -q`, up
.github/workflows/ci.yml   terraform fmt/validate, tflint, yamllint, ansible-lint
docs/                      proxmox user, import, state, evidence/
```

## What is real vs planned

| Item | Status | Evidence |
| --- | --- | --- |
| `lxc` module plan/apply on the real node (LXC 990) | done | [01](docs/evidence/01-sandbox-plan.txt), [02](docs/evidence/02-sandbox-apply.txt), [03](docs/evidence/03-sandbox-running.txt) |
| Re-plan after apply shows no drift | done | [04](docs/evidence/04-sandbox-replan.txt) |
| In-place update (memory 256 -> 512) | done | [06](docs/evidence/06-sandbox-update-inplace.txt) |
| Least-privilege token cannot read/delete 101/102 (HTTP 403) | done | [05](docs/evidence/05-token-scope.txt), [docs/proxmox-user.md](docs/proxmox-user.md) |
| First apply failed with 403 on `/vms/990`, fixed with one ACL | done | [02a](docs/evidence/02a-sandbox-apply-403.txt) |
| Ansible `--check --diff` then real run on LXC 990 | done | [07](docs/evidence/07-ansible-check.txt), [08](docs/evidence/08-ansible-apply.txt) |
| Second Ansible run `changed=0` (idempotent) | done | [09](docs/evidence/09-ansible-idempotent.txt) |
| ufw active, sshd hardened, docker + demo stack answering, tailscale installed | done | [10](docs/evidence/10-sandbox-verify.txt) |
| `terraform destroy`, 990 gone from `pct list` and LVM | done | [11](docs/evidence/11-sandbox-destroy.txt) |
| fmt / validate / tflint / yamllint / ansible-lint (production profile) clean | done | [00](docs/evidence/00-lint.txt), CI |
| Import workhub + cloudhost into state | planned | [docs/import.md](docs/import.md) |
| Ansible against workhub / cloudhost | planned (they were built by hand; run `--check --diff` first) | - |
| Remote state (R2 / MinIO) | planned | [docs/remote-state.md](docs/remote-state.md) |
| `tailscale up` in a guest | not tested here (test LXC has no /dev/net/tun) | - |

## Run it

Terraform (token stays outside the repo):

```bash
export PROXMOX_VE_ENDPOINT=https://<node>:8006/
export PROXMOX_VE_API_TOKEN='terraform@pve!tf=<secret>'
export PROXMOX_VE_INSECURE=true   # self-signed cert
cd terraform/envs/sandbox
terraform init && terraform plan -out=tfplan && terraform apply tfplan
terraform destroy
```

Ansible:

```bash
cd ansible
ansible-galaxy collection install -r requirements.yml -p .ansible/collections
export ANSIBLE_COLLECTIONS_PATH=.ansible/collections
ansible-playbook -i inventories/sandbox/hosts.yml site.yml --check --diff
ansible-playbook -i inventories/sandbox/hosts.yml site.yml
```

Secrets (`*.tfvars`, state, plan files, tokens, vault passwords) are gitignored. The Tailscale
auth key goes in ansible-vault as `tailscale_authkey`.

## Notes

- Creating a guest is checked against `/vms/<id>` before it joins the pool, so a pool-only ACL
  is not enough. The token gets the pool plus the single test VMID.
- In check mode the apt repo for tailscale is not really added, so the install step is skipped
  when the repo task reports a change.
- `ignore_changes` on `operating_system` and the root keys: they only matter at create time and
  imported guests do not have them.
