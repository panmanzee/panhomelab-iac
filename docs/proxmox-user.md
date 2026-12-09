# Proxmox API users for terraform

Least privilege: the write token only works inside pool `iac-sandbox` and on the test VMID.
Decision record: [adr/0002](adr/0002-readonly-token-for-prod.md).

## Privilege separation

A token created with `--privsep 0` has the full rights of its user. With `--privsep 1` the token has
only what is granted to the token itself (its effective rights are the intersection of the user's
ACLs and the token's ACLs), so a leaked token cannot do more than its own ACL entries say. This
costs one extra `pveum acl modify --tokens` per path. Tested with the bpg provider on 2026-12-06:
sandbox plan/apply/destroy and the production plan both work (`evidence/11`, `evidence/14`).

## Write token (sandbox only)

```
pveum pool add iac-sandbox
pveum role add TerraformLXC --privs "VM.Allocate VM.Audit VM.Config.Disk VM.Config.CPU \
  VM.Config.Memory VM.Config.Network VM.Config.Options VM.PowerMgmt \
  Datastore.AllocateSpace Datastore.Audit Pool.Audit SDN.Use Sys.Audit"
pveum user add terraform@pve
pveum user token add terraform@pve tf --privsep 1        # prints the secret once

# user ACLs (upper bound) ...
pveum acl modify /pool/iac-sandbox         --users terraform@pve --roles TerraformLXC
pveum acl modify /vms/990                  --users terraform@pve --roles TerraformLXC
pveum acl modify /storage/local-lvm        --users terraform@pve --roles TerraformLXC
pveum acl modify /storage/local            --users terraform@pve --roles TerraformLXC
pveum acl modify /sdn/zones/localnetwork   --users terraform@pve --roles TerraformLXC
pveum acl modify /nodes/panhomelab         --users terraform@pve --roles PVEAuditor
# ... and the same list again for the token itself
for p in /pool/iac-sandbox /vms/990 /storage/local-lvm /storage/local /sdn/zones/localnetwork; do
  pveum acl modify $p --tokens 'terraform@pve!tf' --roles TerraformLXC
done
pveum acl modify /nodes/panhomelab --tokens 'terraform@pve!tf' --roles PVEAuditor
```

Check the scope before using the token: `pveum user token permissions terraform@pve tf --path /vms/101`
must print an empty set, `--path /vms/990` the TerraformLXC privileges.

## Read-only token (production plan/import)

```
pveum user add terraform-ro@pve
pveum acl modify / --users terraform-ro@pve --roles PVEAuditor
pveum user token add terraform-ro@pve ro --privsep 1
pveum acl modify / --tokens 'terraform-ro@pve!ro' --roles PVEAuditor
```

## Metrics token (Prometheus, read-only)

Created 2026-12-09 for the `monitoring` role. Same recipe as the read-only token, with `privsep 1`:

```
pveum user add prometheus@pve --comment "read-only metrics exporter"
pveum acl modify / --users prometheus@pve --roles PVEAuditor
pveum user token add prometheus@pve exporter --privsep 1       # prints the secret once
pveum acl modify / --tokens 'prometheus@pve!exporter' --roles PVEAuditor
```

The secret goes into `~/.config/panhomelab-iac/monitoring/pve.yml` (0600); the role copies it to a 0400 file
next to the compose file on workhub. Check: `pveum user token permissions prometheus@pve exporter --path /`
lists only `*.Audit` privileges ([evidence/25](evidence/25-monitoring-rollout.txt)).

## State of the live tokens

`tf` and `ro` on the live node were created earlier with `--privsep 0`. Their users are least-privilege,
so the practical exposure is the same today; to move to privsep 1, create new tokens with the commands
above, switch the files in `~/.config/panhomelab-iac/`, then delete the old ones
(`pveum user token remove terraform@pve tf`).

## Gotchas

- Creating a guest checks `/vms/<new id>` before it is in the pool, so a pool ACL alone gives
  `403 Permission check failed (/vms/990, VM.Config.Options)` (`evidence/02a-sandbox-apply-403.txt`).
  Grant the single test VMID.
- Deleting a token leaves nothing behind in `user.cfg`, but remove ACLs for a VMID you stop using
  (`pveum acl delete /vms/990 --users terraform@pve --roles TerraformLXC`).

## TLS and the secret

The secret is kept outside the repo and exported as `PROXMOX_VE_API_TOKEN`. TLS is verified with the
Proxmox CA: `export SSL_CERT_FILE=/etc/pve/pve-root-ca.pem` ([adr/0004](adr/0004-proxmox-tls-verification.md)).
