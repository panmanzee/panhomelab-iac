# State: decision

**Decision: local state + encrypted backup. No remote backend yet.**

The `terraform.tfstate` files are gitignored (state can hold secrets and ids). They are
saved with `scripts/state-backup.sh`, which encrypts them with AES-256 (`openssl enc`,
key file `~/.config/panhomelab-iac/state.key`, mode 600) into `~/backups/panhomelab-iac/`
and keeps the last 10. Restore was tested: sha1 of the restored file equals the original.

```
scripts/state-backup.sh backup prod
scripts/state-backup.sh restore prod          # latest backup, or pass a file as 3rd arg
```

## Why not the options I looked at

| option | verdict |
| --- | --- |
| `pg` backend on the Postgres in workhub | The only roles are `n8n` (superuser, shared by every app in the stack) and `astravel_app` (evidence/17). Creating a database and role would mean logging in as the production superuser and changing production. The prod state would also live inside a guest that the same state describes: if workhub breaks, so does the way to repair it. Postgres is also published on 5432 and guarded by `lan-guard`. |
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
