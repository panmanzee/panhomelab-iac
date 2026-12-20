# Standard Operating Procedures (SOP): Infrastructure & Security Operations

| Field | Value |
| --- | --- |
| Document ID | SOP-PHI-001 |
| System | `panhomelab-iac` (Proxmox VE 9 Homelab Platform) |
| Review Cadence | Quarterly or before any production rollout |
| Audience | Platform Operator, Infrastructure Engineer, Security Reviewer |

---

## SOP-01: Safe Sandbox-First Infrastructure Change
**Trigger**: Any Terraform module edit or Ansible role update.

1. **Validate Offline**: Run `bash scripts/check-all.sh` (or open a PR and confirm green `terraform`, `ansible`, `tests`, and `trivy` CI jobs).
2. **Test on Disposable Sandbox (`LXC 990`)**:
   - Export `PROXMOX_VE_ENDPOINT`, `PROXMOX_VE_API_TOKEN` (`terraform@pve!tf`), and `SSL_CERT_FILE`.
   - Run `terraform plan -out=tfplan && terraform apply tfplan` in `terraform/envs/sandbox/`.
   - Run `ansible-playbook site.yml --check --diff` (defaults to sandbox inventory), then apply, then re-run to confirm `changed=0`.
   - Destroy sandbox (`terraform destroy`) after verification.
3. **Production Drift Check (Read-Only)**:
   - Switch to read-only token (`terraform-ro@pve!ro`) and run `terraform plan -detailed-exitcode` in `terraform/envs/prod/` — confirm exit code `0` (no drift). Never run `terraform apply` on `envs/prod/`.

---

## SOP-02: Proxmox API Token Rotation & Privilege Separation (`privsep=1`)
**Trigger**: Scheduled 90-day rotation, suspected token exposure, or migrating remaining `privsep=0` tokens to `privsep=1`.

1. Follow exact `pveum` commands in [docs/proxmox-user.md](../proxmox-user.md) to mint a new token with `--privsep 1` and minimum required ACLs (`/pool/iac-sandbox` + `/vms/990` for sandbox; `PVEAuditor` for prod).
2. Store the new token strictly outside Git (controller environment or `0400` local file).
3. Verify scope enforcement: confirm sandbox token receives `HTTP 403` when querying LXC 101/102, and read-only token receives `HTTP 403` on write calls.
4. Revoke the superseded token immediately in Proxmox VE.

---

## SOP-03: Encrypted State Backup & Disaster Recovery (`age`)
**Trigger**: After any legitimate state refresh/change, or during controller workstation recovery.

1. **Backup** (requires public recipient only — no private key needed on day-to-day backup):
   ```bash
   bash scripts/state-backup.sh backup
   ```
2. **Verify Backup Integrity**: Confirm `tests/state-backup.test.sh` passes (round-trip, tamper detection, wrong-key failure).
3. **Restore**: Retrieve the offline `age` identity key from secure vault storage and run `bash scripts/state-backup.sh restore <archive>`. Verify `terraform plan -detailed-exitcode` exits `0`.

---

## SOP-04: Scoped Production Rollout & Rollback (`monitoring` / `hub`)
**Trigger**: Updating dashboards, Prometheus config, or the Homelab Hub status page on `workhub` (LXC 101).

1. Run offline validation first: `bash tests/monitoring.test.sh && bash tests/hub.test.sh`.
2. Preview against production with `--check --diff`:
   ```bash
   ansible-playbook -i inventories/prod-pct/hosts.yml site.yml --tags monitoring --check --diff -e @private-vars.yml
   ```
3. Apply with `--forks 1` and verify Grafana (`:8451`) / Hub (`:8448`) over Tailscale only.
4. **Rollback**: Run `docker compose down` in the target stack directory on `workhub`, turn off the corresponding `tailscale serve` listener (`tailscale serve --https=<port> off`), and disable the host systemd timer/service if rolling back host exporters.

---

## SOP-05: Security Alert & Hygiene Failure Triage
**Trigger**: CI `trivy` (SARIF), `bandit`, or `tests/hygiene.test.sh` fails.

1. If `tests/hygiene.test.sh` fails: remove any real tailnet hostname or non-placeholder CGNAT address (`100.64.0.x` only) and move site values to untracked `private-vars.yml`.
2. If `trivy` flags a secret: rotate the credential immediately per **SOP-02**, scrub from the branch, and re-verify.
3. If `bandit` flags a Python issue in `scripts/` or `ansible/roles/hub/`: remediate the code pattern before merging.
