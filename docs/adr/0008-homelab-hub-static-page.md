# 0008. Homelab Hub as a static page fed by a host collector

Status: accepted (2026-12-10)

## Context

Prometheus and Grafana ([ADR 0007](0007-prometheus-grafana-tailscale-only.md)) cover historical CPU, memory,
temperature, disk I/O, and container resource graphs. They do not give a single daily operational overview
of the whole homelab in one glance: Proxmox storage pools and thin-LVM allocation, Docker containers across
both guests (`workhub` and `cloudhost`) together with public/tailnet URL reachability, backup freshness and
off-site status, Hermes cron jobs and skills, AI quota, and recent GitHub Actions runs. The page must run
inside the 8 GB memory budget alongside existing workloads, expose no control actions, and stay private to
the tailnet.

## Decision

Serve Homelab Hub as a static HTML/CSS/JS site (`ansible/roles/hub/files/site/`) inside a read-only,
digest-pinned `nginx-unprivileged` container on `workhub` (`127.0.0.1:8010`, 32 MB memory limit, `cap_drop: ALL`,
`no-new-privileges`, `limit_except GET`, strict CSP), published only to the tailnet on `:8448` via
`tailscale serve`. A `systemd` timer on the Proxmox host runs `hub_collect.py` every 5 minutes, writes a
single JSON snapshot, runs a recursive secret-redaction pass, and pushes `/home/pan/homeserver/hub/data/data.json`
into CT 101 with `pct push`.

| Option | Why not |
| --- | --- |
| Homepage | YAML-configured service bookmark grid; good for links and basic Docker widgets, but cannot combine Proxmox `pvesm`/`lvs` thin-LV status, Hermes cron/skills/quota, GitHub CI runs, and unified problem filtering without custom sidecars and still gives the container Docker socket access. |
| Grafana | Already deployed for time-series metrics; awkward fit for text-heavy operational tables (thin-LV trees, searchable skill lists, cron job tables, endpoint latency + CI run links), and requires login/DB overhead for what is just one periodic JSON snapshot. |
| FastAPI app | Would require running a Python web server and API process with either Proxmox/Docker credentials or host sockets inside CT 101, increasing attack surface, RAM usage, and maintenance compared to a static nginx container with zero server-side code. |
| Static site + host collector | Separates collection (host timer, already trusted) from serving (32 MB read-only nginx container with no sockets, tokens, or write access). The browser only ever fetches one static `data.json`. |

## Consequences

- **Small footprint and attack surface:** the web tier has no backend runtime, no database, no Docker socket,
  no Proxmox token, and only accepts `GET`/`HEAD` requests.
- **One `pct exec` per guest:** the collector pipes a small inline Python probe into CT 101 and CT 102 over stdin
  instead of spawning dozens of `pct exec` calls or granting SSH keys inside guests, keeping each 5-minute run
  to a few seconds.
- **Defense-in-depth redaction:** `reduce_cron()` strips prompts/errors/delivery targets and `redact()` replaces
  any secret-like token pattern (`ghp_`, `github_pat_`, `sk-`, `AKIA`, `Bearer `, `password`, `token=`, PEM headers)
  before writing `data.json`.
- **Eventual freshness, no live actions:** data can be up to 5 minutes old (the UI flags the snapshot as stale
  after 15 minutes), and the page is strictly read-only—fixing a stopped container or triggering a job happens
  over SSH/Tailscale, not from the browser.
- **Tailnet-only access:** `tailscale serve` on `:8448` keeps the status snapshot (which lists internal container
  names, storage layout, and endpoints) off the LAN and public internet.
- **GitHub token scope:** the collector reads the existing GitHub token from `/root/.git-credentials` read-only
  for the Actions API (rate limit); a fine-grained read-only token would be better (future).
