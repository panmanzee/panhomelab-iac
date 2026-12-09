# 0007. Prometheus + Grafana, reachable only over Tailscale

Status: accepted (2026-12-09)

## Context

The homelab had Uptime Kuma (is it up?) and a Zabbix stack, but no history of CPU, memory, disk, temperature
or per-container usage, and nothing a reviewer can look at. Requirements: runs on one 8 GB mini PC next to
other services (budget about 500 MB), configured as code, read-only access to Proxmox, no new public port.

## Decision

Prometheus + Grafana as a compose stack on workhub, provisioned by the Ansible role `monitoring`.

| Option | Why not |
| --- | --- |
| Netdata | Good out of the box, but one agent per node with its own UI, dashboards are not code, cloud sign-up pushes you towards their hosted view. |
| Zabbix | Already runs here (workhub). Heavier (server + DB + web, about 600 MB), its own data model; dashboards and hosts live in a database, not in files. Kept for what it does today. |
| Beszel | Very light and nice, but hub + agent only: no Proxmox API data and no custom PromQL panels, so it would not show per-LXC numbers or the backup age. |
| Prometheus + Grafana | Pull model, config in files, dashboards as JSON, same stack used in most jobs. Costs more RAM than Beszel and needs a few exporters. |

Exporters: node-exporter on the Proxmox host, prometheus-pve-exporter (Proxmox API) for per-LXC numbers,
cAdvisor for the docker containers on workhub, and a small sidecar that turns the newest backup file's mtime
into a metric.

**node-exporter runs on the host as a systemd service, not in a container.** The host has no docker (and
should not get it). A container inside workhub would see the LXC's view, not the hypervisor. A static binary,
pinned by version and sha256, with a dedicated user, `MemoryMax=64M` and systemd sandboxing is smaller and
needs no `--path.rootfs` tricks. It listens on the host's Tailscale address, not on the LAN or `vmbr0`.

**Access: Tailscale only.** Grafana binds to `127.0.0.1:3000` inside the container network of workhub; `tailscale serve`
(not `funnel`) publishes it as `https://workhub.<tailnet>.ts.net:8451`, tailnet members only. No published
public port, no Cloudflare tunnel, anonymous access off, sign-up off, admin password from a file generated on
the controller. Prometheus listens on loopback only. Binding straight to the Tailscale IP was considered
and rejected: docker starts before tailscaled after a reboot and the bind would fail.

**Proxmox access:** a new user `prometheus@pve` with role `PVEAuditor` on `/`, and a token with
`privsep 1` plus an explicit ACL (docs/proxmox-user.md). The exporter verifies the Proxmox certificate
against the cluster CA.

## Consequences

- Memory limits add up to 776 MB (prometheus 192, grafana 448, cAdvisor 64, pve-exporter 56, backup sidecar 16)
  plus node-exporter on the host (`MemoryMax` 64 MB, about 20 MB in use). Steady use is about 430 MB:
  Grafana 13 needs far more than the 160 MB first tried (its binary and 14 bundled datasource plugins thrash
  the page cache inside a small cgroup limit and the disk I/O pressure hit 90 %), so the bundled plugins
  that are not used are disabled and the limit is 448 MB.
- 15 days of retention, plus a 3 GB size cap, 30 s scrapes.
- cAdvisor needs the docker and containerd sockets (read-only mounts) to name containers. A read-only mount
  of the docker socket still allows API calls, so cAdvisor is the most privileged piece here; it has no
  published port.
- The Tailscale ACL is the only access control in front of Grafana's own login. Anyone on the tailnet can reach
  the login page.
- The pve token secret and the Grafana password live in `~/.config/panhomelab-iac/monitoring/` on the controller
  (0600) and are copied to a 0400 file on workhub; they are not in git.
- No alerting yet. Dashboards only; alert rules are a next step.
