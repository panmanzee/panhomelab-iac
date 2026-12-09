# Ansible check mode on the real guests

Transport: `inventories/prod-pct/hosts.yml` uses `community.proxmox.proxmox_pct_remote`
(SSH to the Proxmox host, then `pct exec 101|102`). No key is added inside the guests and
Tailscale SSH (which needs a browser check) is not involved.

Command, always read-only. The `-i` is mandatory: the default inventory is the sandbox ([adr/0005](adr/0005-default-inventory-is-sandbox.md)).

```
cd ansible
ansible-playbook -i inventories/prod-pct/hosts.yml site.yml --check --diff --forks 1
```

The Proxmox host key must be known (`ssh-keyscan 127.0.0.1 >> ~/.ssh/known_hosts`, compare the
fingerprint with `ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub`); host key checking is on.

Evidence: `evidence/15-prod-ansible-check.txt` (role defaults, fails on docker) and
`evidence/16-prod-ansible-check-tuned.txt` (prod vars, re-run 2026-12-06, exit 0, `pct list` unchanged).
After both runs the apt lists on workhub still have their old mtime, so nothing was refreshed.

## What the first run (defaults) showed

| finding | why it matters |
| --- | --- |
| docker role fails: `containerd.io : Conflicts: containerd` | workhub runs docker-ce from Docker's repo; the role's `docker.io` would break it. Now `docker_install_packages: false` in prod; the service and group tasks have their own switches (`docker_manage_service`, `docker_manage_users`) and still run, as the 2026-12-06 check shows. |
| UFW would be enabled on workhub (`Status: inactive` today) | docker publishes ports around ufw and a default-deny could cut LAN access to the stacks. Now `base_ufw_enabled: false` in prod. |
| `homepage/` stack dir would be created | it does not exist on workhub; the real stacks are n8n-stack, discord-bot, trading-bot, jev-decision-server. Prod vars list only `n8n-stack`. |
| stack dirs would go 0775 -> 0755 | new `homeserver_stack_mode` variable, `0775` in prod. |

## What is still left in the tuned run (5 changed on cloudhost, 4 on workhub)

| change | host | reason it is not applied |
| --- | --- | --- |
| install `unattended-upgrades` | both | would start unattended apt runs on hosts that run docker/Coolify; wants a deliberate decision |
| `/etc/ssh/sshd_config.d/10-hardening.conf` + restart ssh | both | the guests are reached over Tailscale SSH and pct; password login must be checked before turning it off |
| `/etc/apt/apt.conf.d/20auto-upgrades` | both | same as unattended-upgrades |
| tailscale apt key/source | both | no longer touched: prod sets `tailscale_manage_repo: false`, the repo was configured by hand |
| create user `pan` | cloudhost | user does not exist there; not needed for Coolify |
| `Restart ssh` handler | both | follows the hardening drop-in |

Policy: `--check --diff` is evidence only (exception since 2026-12-09: the `monitoring` role, [ADR 0003](adr/0003-check-mode-only-on-prod.md)). A real run on 101/102 needs a snapshot
(`pct snapshot <id> pre-ansible`), one host at a time, and Pan's explicit go.
