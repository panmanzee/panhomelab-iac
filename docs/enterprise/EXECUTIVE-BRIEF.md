# Executive Summary: Homelab Infrastructure as Code

| Field | Value |
| --- | --- |
| Summary | Declarative Terraform and Ansible management for a live Proxmox VE 9 server hosting `pandeploy.dev`, featuring sandbox-first validation, read-only production guardrails, `age`-encrypted state backups, and Tailscale-only observability. |
| Created | 2026-12-17 |
| Status | Operational (Production Read-Only + Scoped Monitoring/Hub) |
| Owner | Pongpanot Sribenjaluk |
| Repository | [panmanzee/panhomelab-iac](https://github.com/panmanzee/panhomelab-iac) |

## Overview
Ad-hoc server administration creates unrepeatable configurations, accidental downtime risk, and unnecessary network exposure. Homelab Infrastructure as Code codifies a Proxmox VE 9 host (`workhub` LXC 101 and `cloudhost` LXC 102) using Terraform (`bpg/proxmox`) and Ansible while isolating production workloads through least-privilege API tokens, code-level destroy locks, encrypted state backups, and private Tailscale access.

## Business & Operational Outcomes
- **Production Blast-Radius Isolation:** All Terraform and Ansible changes target a disposable sandbox guest (`LXC 990`) by default. Production Terraform state uses a read-only `PVEAuditor` token and `prevent_destroy` lifecycle locks, while production Ansible runs require explicit inventory selection and `--check --diff`.
- **Zero Public Exposure for Management Plane:** Prometheus, Grafana, and the static Homelab Hub bind strictly to `127.0.0.1` and are accessible exclusively over Tailscale (`tailscale serve`). All monitoring containers enforce `cap_drop: ALL`, `no-new-privileges`, digest-pinned images, resource limits, and read-only `docker-socket-proxy` access.
- **Authenticated State Protection & CI Security:** Local Terraform state is backed up with authenticated `age` encryption (tested against tampering and invalid keys). CI validates Terraform modules (`terraform test`, `tflint`), Ansible roles (`ansible-lint`, container converge), secret hygiene, Bandit SAST, and Trivy SARIF scanning.

## Delivery Lifecycle & Ownership
| Phase | Objective | Owner | Primary Artifact |
| --- | --- | --- | --- |
| 1. Requirements | Define production safety boundaries, backup requirements, and access controls. | Infrastructure Engineering | [PRD.md](PRD.md) |
| 2. Architecture | Record state, RBAC, TLS, and network isolation trade-offs. | Platform / Security | [docs/adr/](../adr/), [SECURITY-CONTROLS.md](SECURITY-CONTROLS.md) |
| 3. Implementation | Build reusable LXC Terraform module, hardened Ansible roles, and status hub. | Infrastructure Engineering | `terraform/`, `ansible/` |
| 4. Verification | Run mocked Terraform tests, backup tamper tests, hygiene checks, and SAST/Trivy scans. | DevSecOps & QA | `tests/`, `.github/workflows/ci.yml`, `docs/evidence/` |
| 5. Operations | Standardize sandbox-to-prod workflows, token rotation, backup restore, and rollback. | Operations | [SOP-INFRASTRUCTURE-OPERATIONS.md](SOP-INFRASTRUCTURE-OPERATIONS.md) |

## Environment & Scope Status
- **Operational on Live Hardware:** Proxmox VE 9 node hosting `pandeploy.dev`, Tailscale-only Grafana and Homelab Hub, verified sandbox lifecycle (`apply`/`update`/`destroy`), zero-diff production plan, `age` backup/restore tests, and green CI gates.
- **Planned Enhancement:** Migration from local encrypted state to a remote S3/R2 backend with a self-hosted CI runner (documented in [docs/remote-state.md](../remote-state.md)).
