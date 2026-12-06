# State: decision

**Decision: local state + encrypted backup. No remote backend yet.**

The `terraform.tfstate` files are gitignored (state can hold secrets and ids). They are
saved with `scripts/state-backup.sh`, which encrypts them with [age](https://github.com/FiloSottile/age)
(authenticated encryption: a changed or truncated file does not decrypt) into
`~/backups/panhomelab-iac/` and keeps the last 10. The identity is
`~/.config/panhomelab-iac/state.age.key` (mode 600) with its public recipient next to it (`state.age.key.pub`);
a backup only reads the `.pub`, so the secret can live offline and is needed only to restore. Keep a copy of the
secret off the machine. Restore is tested in CI (`tests/state-backup.test.sh`): the restored file equals the original, `restore` aborts when the key is missing and never creates
a new one (`evidence/20`, `evidence/21`). Decision record: [adr/0001](adr/0001-local-encrypted-state.md).

```
scripts/state-backup.sh backup prod
scripts/state-backup.sh restore prod          # latest backup, or pass a file as 3rd arg
```

`age` is one static binary (`~/.local/bin/age`, `age-keygen`; release tarball from GitHub).

### Old backups (openssl, until 2026-12-05)

Files named `<env>-<timestamp>.tfstate.tgz.enc` were written with `openssl enc -aes-256-cbc -pbkdf2` and
the key `~/.config/panhomelab-iac/state.key`. They are not deleted. `restore` detects the `.enc` suffix
and decrypts them with that key (also tested, `evidence/21`). Manual equivalent:

```
openssl enc -d -aes-256-cbc -pbkdf2 -pass file:$HOME/.config/panhomelab-iac/state.key \
  -in prod-20261205-153301.tfstate.tgz.enc | tar -xzf -
```

CBC has no integrity check, which is why new backups use age. Keep `state.key` until the last `.enc` file is retired.

## Why not the options I looked at

| option | verdict |
| --- | --- |
| `pg` backend on the Postgres in workhub | The only superuser role belongs to another application (evidence/17). Creating a database and role for state would mean logging in as that production superuser and changing production. The prod state would also live inside a guest that the same state describes: if workhub breaks, so does the way to repair it. |
| MinIO (S3) | One more container to run, patch and back up for one operator; too heavy for the 8 GB host. |
| Cloudflare R2 / S3 | Real and cheap, needs an account and keys the repo does not have yet. Config is below, ready to enable. |
| Terraform Cloud | Free, but adds a SaaS dependency for a repo meant to run offline on the homelab. |

Single operator + single node + 2 small envs: no concurrent runs to lock against, so the
main risk is losing the file, and an encrypted copy covers that.

## When to switch

Switch when a second person or CI needs to run apply, then use an S3-compatible bucket with
a native lock file (Terraform >= 1.10):

```hcl
terraform {
  backend "s3" {
    bucket                      = "tfstate"
    key                         = "panhomelab/prod.tfstate"
    region                      = "auto"
    endpoints                   = { s3 = "https://<account>.r2.cloudflarestorage.com" }
    skip_credentials_validation = true
    skip_region_validation      = true
    skip_requesting_account_id  = true
    use_path_style              = true
    use_lockfile                = true
  }
}
```

Migrate with `terraform init -migrate-state`. CI keeps using `init -backend=false`.
