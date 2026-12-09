# 0003. Ansible runs on production only in check mode

Status: accepted

## Context

The roles are written for a fresh Ubuntu guest. The first check run on the real guests showed they
would not be safe as they are: `docker.io` conflicts with docker-ce on workhub, enabling ufw
default-deny next to docker could cut access, and one stack directory does not exist
(`docs/prod-check.md`).

## Decision

Production is reached only through `inventories/prod-pct` with `--check --diff --forks 1`
(connection plugin `proxmox_pct_remote`: SSH to the Proxmox host, then `pct exec`; no keys inside
the guests). Differences between a fresh guest and production are variables in
`inventories/prod-pct/group_vars`, not edits to the roles. A real run needs a snapshot
(`pct snapshot <id> pre-ansible`), one host at a time, and an explicit decision.

## Consequences

- The check output is evidence of intent, not of the result of a run: tasks that depend on earlier
  changes cannot be simulated.
- Some roles need variables that only exist for this case (`docker_install_packages`,
  `tailscale_manage_repo`, `base_ufw_enabled`).
- No Ansible-managed change is applied to workhub or cloudhost by this repo.

## Update 2026-12-09: one scoped exception

The `monitoring` role ([ADR 0007](0007-prometheus-grafana-tailscale-only.md)) was applied for real on workhub and
the Proxmox host. The rules for that apply: `--tags monitoring` only, `--check --diff` first, `docker ps` before and
after must match for every other container, host free RAM stays above 2 GB. All other roles stay check-only.

