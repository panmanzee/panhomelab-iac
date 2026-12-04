# State

State is local and gitignored for now (single operator, single node).
Next step: an S3-compatible backend, e.g. MinIO on workhub or Cloudflare R2:

```hcl
terraform {
  backend "s3" {
    bucket                      = "tfstate"
    key                         = "panhomelab/sandbox.tfstate"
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
