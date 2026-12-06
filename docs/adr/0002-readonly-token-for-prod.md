# 0002. Production is adopted with a separate read-only token

Status: accepted

## Context

workhub (101) and cloudhost (102) run real services and were built by hand. The goal was to describe
them as code and detect drift, not to change them. A token that can write can also destroy.

## Decision

Two Proxmox API users:

- `terraform@pve`, role `TerraformLXC`, only on pool `iac-sandbox` and the test VMID 990. It gets
  HTTP 403 on 101/102 (`docs/evidence/05-token-scope.txt`).
- `terraform-ro@pve`, built-in `PVEAuditor` on `/`. Used for `import` and `plan` in `envs/prod`
  (`docs/evidence/12-ro-token-scope.txt`).

Tokens are created with privilege separation on (`--privsep 1`) and get their own ACL entries, so a
leaked token is limited to what was granted to the token and not to everything the user can do.
Tested with the bpg provider on 2026-12-06 (sandbox apply/destroy and prod plan).
`envs/prod` also has `lifecycle { prevent_destroy = true }` as a second layer inside Terraform.

## Consequences

- A bug or a wrong command in `envs/prod` cannot change production: the API refuses.
- Every new path needs an explicit ACL for the token (more setup, see `docs/proxmox-user.md`).
- **Open item:** the two live tokens (`terraform@pve!tf`, `terraform-ro@pve!ro`) are still `--privsep 0`.
  The decision and the docs describe privsep 1, which was tested with temporary tokens, but the live ones were
  not rotated. Their users are least-privilege, so the exposure is limited, but a leaked token currently carries
  everything its user can do. Rotation steps: `docs/proxmox-user.md` (State of the live tokens).
