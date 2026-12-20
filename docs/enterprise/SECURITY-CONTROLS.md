# Infrastructure Security & Least-Privilege Control Matrix

| Field | Value |
| --- | --- |
| System | `panhomelab-iac` |
| Assessment Date | 2026-12-17 |
| Scope | Proxmox API RBAC, Terraform State, Ansible Host Hardening, Monitoring & Hub Containers, CI/CD Supply Chain |

## Security Controls Matrix

| Control Domain | Risk Mitigated | Implemented Control | Verification |
| --- | --- | --- | --- |
| **Production Blast-Radius Protection** | Accidental destruction or mutation of live `workhub`/`cloudhost` guests | Read-only `PVEAuditor` token for `envs/prod`, `lifecycle { prevent_destroy = true }` in module, default Ansible inventory set to `sandbox` (prod requires explicit `-i` and `--check --diff`). | `docs/evidence/12-ro-token-scope.txt`, `22-prod-prevent-destroy.txt`, `terraform test` |
| **API Transport Security** | MITM against Proxmox VE API (`:8006`) | TLS certificate verification enabled by default against cluster CA (`SSL_CERT_FILE`, `verify_ssl` validated on exporter credentials file). | [ADR 0004](../adr/0004-proxmox-tls-verification.md), `tests/monitoring.test.sh` |
| **Encrypted State Storage** | Exposure or tampering of Terraform state | Local state gitignored; backups use authenticated `age` encryption (`scripts/state-backup.sh`) with tamper detection and public-key-only backup flow. | `tests/state-backup.test.sh` |
| **Zero-Exposure Management Plane** | Unauthorized LAN/internet access to Grafana, Prometheus, or Hub | All web/metrics containers bind strictly to `127.0.0.1` and are exposed exclusively over Tailscale (`tailscale serve`); Grafana anonymous access disabled; Hub serves static files only (`GET`/`HEAD`) with strict CSP and zero backend sockets. | `tests/monitoring.test.sh`, `tests/hub.test.sh`, [ADR 0007](../adr/0007-prometheus-grafana-tailscale-only.md), [ADR 0008](../adr/0008-homelab-hub-static-page.md) |
| **Container Runtime Hardening** | Container escape / resource exhaustion / supply-chain drift | Digest-pinned images (`@sha256:`), `cap_drop: ALL`, `no-new-privileges`, explicit CPU/memory/PIDs limits, `docker-socket-proxy` (read-only GET endpoints only for cAdvisor), `nginx-unprivileged` read-only rootfs. | `tests/monitoring.test.sh`, `tests/hub.test.sh` |
| **Secret Redaction & Repo Hygiene** | Leaked tokens, tailnet hostnames, or host IPs in Git or Hub payload | Recursive secret-redaction filter in `hub_collect.py`; `0400`/`0600` credential files outside Git; `tests/hygiene.test.sh` blocks real tailnet names/IPs; CI runs Bandit SAST + Trivy `misconfig,secret` + SARIF upload to GitHub Code Scanning. | `tests/hygiene.test.sh`, `tests/hub.test.sh`, `.github/workflows/ci.yml` |
