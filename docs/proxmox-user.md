# Proxmox API user for terraform

Least privilege: the token only works inside pool `iac-sandbox` and on the test VMID.

```
pveum pool add iac-sandbox
pveum role add TerraformLXC --privs "VM.Allocate VM.Audit VM.Config.Disk VM.Config.CPU \
  VM.Config.Memory VM.Config.Network VM.Config.Options VM.PowerMgmt \
  Datastore.AllocateSpace Datastore.Audit Pool.Audit SDN.Use Sys.Audit"
pveum user add terraform@pve
pveum acl modify /pool/iac-sandbox         --users terraform@pve --roles TerraformLXC
pveum acl modify /vms/990                  --users terraform@pve --roles TerraformLXC
pveum acl modify /storage/local-lvm        --users terraform@pve --roles TerraformLXC
pveum acl modify /storage/local            --users terraform@pve --roles TerraformLXC
pveum acl modify /sdn/zones/localnetwork   --users terraform@pve --roles TerraformLXC
pveum acl modify /nodes/panhomelab         --users terraform@pve --roles PVEAuditor
pveum user token add terraform@pve tf --privsep 0
```

Gotcha: creating a guest checks `/vms/<new id>` before it is in the pool, so pool ACL alone
gives `403 Permission check failed (/vms/990, VM.Config.Options)`
(evidence/02a-sandbox-apply-403.txt). Grant the single test VMID.

The secret is kept outside the repo and exported as `PROXMOX_VE_API_TOKEN`.
