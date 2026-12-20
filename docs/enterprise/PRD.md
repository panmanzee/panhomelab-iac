# Product Requirements Document (PRD): Homelab Infrastructure as Code (PanHomelab)

| Field | Value |
| --- | --- |
| Document Owner | Infrastructure & DevSecOps Engineering |
| Repository | [panmanzee/panhomelab-iac](https://github.com/panmanzee/panhomelab-iac) |
| Status | Operational (Production Read-Only + Scoped Monitoring/Hub) |
| Last Updated | 2026-12-17 |
| Target Audience | Infrastructure Engineers, Security Reviewers, Operations / Platform Leads |

## 1. Executive Summary & Business Problem
Self-hosted servers running live workloads (`pandeploy.dev` on Coolify and internal automation stacks) often become fragile "snowflake" hosts configured manually over SSH, making changes risky and disaster recovery unpredictable. **PanHomelab IaC** codifies a Proxmox VE 9 server (`workhub` LXC 101 and `cloudhost` LXC 102) using Terraform (`bpg/proxmox`) and Ansible while enforcing strict blast-radius guardrails: every change is tested on a disposable sandbox LXC (`990`) first, production Terraform state is read-only by construction (`PVEAuditor` + `prevent_destroy`), local state is protected via authenticated `age` encryption, and observability/status services are reachable exclusively over Tailscale.

## 2. Stakeholders & Personas
- **Platform Operator**: Manages LXC provisioning, host hardening, monitoring, and status hub via version-controlled code with zero accidental production impact.
- **Security / DevSecOps Reviewer**: Verifies least-privilege Proxmox API tokens, TLS certificate verification, encrypted state backups, container hardening, secret redaction, and automated CI security gates.
- **End Users (`pandeploy.dev`)**: Depend on uninterrupted uptime of `cloudhost` (LXC 102) while infrastructure automation evolves safely.

## 3. Functional Requirements
| ID | Requirement | Priority | Verification Method |
| --- | --- | --- | --- |
| FR-01 | Provision and destroy disposable sandbox LXC guests (`990`) via a reusable Terraform `lxc` module validated with mocked unit tests (`terraform test`) and `tflint`. | Must Have | `terraform test`, `docs/evidence/02-sandbox-apply.txt` |
| FR-02 | Import production guests (`workhub` 101, `cloudhost` 102) into read-only Terraform config (`envs/prod`) with zero plan drift and `prevent_destroy` protection. | Must Have | `docs/evidence/14-prod-plan-zero-diff.txt`, `22-prod-prevent-destroy.txt` |
| FR-03 | Harden guests idempotently via Ansible (`base`, `docker`, `tailscale`, `homeserver` roles) defaulting to the sandbox inventory so production requires explicit `-i`. | Must Have | `tests/ansible-base.test.sh`, `ansible-lint` |
| FR-04 | Deploy Tailscale-only Prometheus + Grafana monitoring (`--tags monitoring`) and a read-only static Homelab Hub (`--tags hub`) with automated secret redaction. | Must Have | `tests/monitoring.test.sh`, `tests/hub.test.sh` |
| FR-05 | Provide authenticated `age`-encrypted state backup and restore tooling tested for tampering and wrong-key rejection. | Must Have | `tests/state-backup.test.sh` |

## 4. Security & Non-Functional Requirements
| ID | Requirement | Standard / Control | Verification Method |
| --- | --- | --- | --- |
| SEC-01 | Enforce least-privilege Proxmox API tokens (`terraform@pve!tf` scoped to sandbox pool + VMID 990; `terraform-ro@pve!ro` with `PVEAuditor` only) and verify Proxmox TLS CA certificates. | Least Privilege & TLS | `docs/evidence/05-token-scope.txt`, `12-ro-token-scope.txt` |
| SEC-02 | Expose zero monitoring or Hub ports on LAN or public internet; bind containers to `127.0.0.1` behind `tailscale serve`, with `cap_drop: ALL`, `no-new-privileges`, memory/CPU/PIDs limits, and digest-pinned images. | Zero-Exposure & Container Hardening | `tests/monitoring.test.sh`, `tests/hub.test.sh` |
| SEC-03 | Ensure zero real tailnet names, Tailscale CGNAT IPs, or credentials are committed to Git; run Bandit SAST, Trivy misconfig/secret scanning, and SARIF Code Scanning upload in CI. | Secret Hygiene & DevSecOps | `tests/hygiene.test.sh`, `.github/workflows/ci.yml` |

## 5. Scope Boundaries
- **In Scope**: Proxmox LXC Terraform module, sandbox & read-only prod environments, Ansible roles, encrypted state backup, Tailscale-only monitoring and Hub, CI security/hygiene gates, ADRs, and SOPs.
- **Out of Scope (Current Phase)**: Remote S3/R2 state backend with self-hosted runner (documented as planned in `docs/remote-state.md`), destructive Terraform applies against production LXC 101/102.
