# Executive Brief & Delivery Plan (Plain-English Overview)

> **Who this page is for:** Hiring managers, HR recruiters, IT managers, and non-technical reviewers who want to understand **how this live home-server platform is managed safely like a real company** — without needing Linux or Terraform jargon. Full technical details live in [PRD.md](PRD.md), [SECURITY-CONTROLS.md](SECURITY-CONTROLS.md), and [SOP-INFRASTRUCTURE-OPERATIONS.md](SOP-INFRASTRUCTURE-OPERATIONS.md).

---

## 1. The Problem (In Plain English)
Running a live server that hosts real public websites (`pandeploy.dev`) is risky when changes are made by hand:
1. **Accidental deletion**: One wrong command can wipe a live server and take down running applications.
2. **Exposed admin tools**: Publishing monitoring dashboards or server controls directly to the internet creates an easy target for attackers.
3. **Unrepeatable setup**: If the server crashes, nobody remembers every manual step needed to rebuild it.

## 2. What This Project Delivers
**Homelab Infrastructure as Code** turns a real, live server into repeatable, safety-locked code:
- **Test-first safety locks**: Every infrastructure change is tested on a disposable "practice copy" server first. The live production server is protected by **read-only keys** and **code-level delete locks** so automation cannot accidentally wipe or overwrite live workloads.
- **Private-only dashboards (Zero Internet Exposure)**: Server health dashboards (Grafana) and the live status page (Homelab Hub) are invisible to the public internet and even the local Wi-Fi — reachable only through a private, encrypted network (Tailscale) with automatic password/secret redaction.
- **Encrypted backups & automated checks**: Server state backups are encrypted and tested against tampering, and every code change runs through automated validation and security scans in GitHub Actions.

## 3. Real-Company Delivery Plan & Team Ownership
| Phase | Plain-English Goal | Owner | Deliverable / Proof |
| --- | --- | --- | --- |
| **1. Requirements** | Define safe change rules, zero-downtime guardrails for live apps, and privacy rules. | Infrastructure Lead | [PRD.md](PRD.md) |
| **2. Safety Architecture & ADRs** | Document why production is read-only, why backups are encrypted, and why dashboards stay private. | Cloud / Infra Engineer | [docs/adr/](../adr/), [SECURITY-CONTROLS.md](SECURITY-CONTROLS.md) |
| **3. Sandbox-First Automation** | Build Terraform & Ansible automation that defaults to the disposable test server. | Infrastructure Engineer | `terraform/`, `ansible/` |
| **4. Automated Testing & Security Scans** | Run unit tests, container hardening checks, secret/hygiene checks, and SAST/Trivy scans in CI. | DevSecOps / QA | `tests/`, `.github/workflows/ci.yml` |
| **5. Operations & Disaster Recovery SOPs** | Document step-by-step procedures for safe rollouts, key rotation, backup restore, and rollback. | Operations / SRE | [SOP-INFRASTRUCTURE-OPERATIONS.md](SOP-INFRASTRUCTURE-OPERATIONS.md) |

## 4. Honest Status At-a-Glance
- **Proven & Running Today**: Live Proxmox server hosting `pandeploy.dev`, live Grafana & Homelab Hub over private Tailscale, sandbox create/update/destroy proven, production delete-lock proven, encrypted backup tamper tests passing, and green CI security scans.
- **Planned Future Step**: Moving backups to a remote cloud bucket with a self-hosted runner (documented in [docs/remote-state.md](../remote-state.md)).
