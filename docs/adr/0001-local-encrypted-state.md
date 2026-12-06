# 0001. Local state with encrypted backups instead of a remote backend

Status: accepted (2026-12-05), backup format changed 2026-12-06

## Context

Terraform needs a state file. Two environments, one operator, one Proxmox node. State can contain
ids and attributes that should not be public, so it is gitignored. Remote options were evaluated
(`docs/remote-state.md`): Postgres in workhub, MinIO, Cloudflare R2, Terraform Cloud.

- Postgres in workhub: the only superuser belongs to another application, and prod state would live inside a guest
  that the same state describes. If workhub breaks, the state needed to repair it breaks with it.
- MinIO: one more service to run and patch on an 8 GB host.
- R2 / Terraform Cloud: need an account and keys that do not exist yet.

## Decision

Keep state local. `scripts/state-backup.sh` writes encrypted copies to `~/backups/panhomelab-iac/`.
Encryption is `age` (authenticated: a modified or truncated backup fails to decrypt). The identity
key lives in `~/.config/panhomelab-iac/state.age.key`, the public recipient in `state.age.key.pub`; a backup
needs only the recipient, restore needs the identity, and a copy of it must be kept off the machine.
The script aborts when the key is missing; it never generates a new key during `restore`.
Behaviour is covered by `tests/state-backup.test.sh`, which CI runs.

Backups made before 2026-12-06 use `openssl aes-256-cbc` (no integrity check). `restore` still reads
them, using the old `state.key`.

## Consequences

- No locking and no shared access. Fine for one operator, wrong for a team or for CI `apply`.
- Losing both the machine and the key copy loses the backups.
- Switching later is one `terraform init -migrate-state` (config is in `docs/remote-state.md`).
