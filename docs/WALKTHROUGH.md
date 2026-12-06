# WALKTHROUGH: do it yourself

Everything below was run for real; the "expect" blocks are copied from `docs/evidence/`.
Part A is safe anywhere. Part B needs a Proxmox node and touches only VMID 990.
Part C only reads production.

Needs: Proxmox VE 8/9, Terraform >= 1.6, Python venv (`pip install -r requirements.txt`), docker for the
trivy step, git. Heavy installs belong on a bigger machine than a small Proxmox host.

## Part A. Check the repo without any server

```bash
git clone https://github.com/panmanzee/panhomelab-iac && cd panhomelab-iac
scripts/check-all.sh        # everything below in one go (venv, tflint, trivy are fetched for you)

# or step by step:
terraform fmt -check -recursive terraform
terraform -chdir=terraform/envs/sandbox init -backend=false && terraform -chdir=terraform/envs/sandbox validate
tflint --init --config=.tflint.hcl && tflint --chdir=terraform/modules/lxc --config=$PWD/.tflint.hcl
yamllint -s .
cd ansible && ansible-galaxy collection install -r requirements.yml -p .ansible/collections
ANSIBLE_COLLECTIONS_PATH=.ansible/collections ansible-lint
```

Expect (evidence/00 and evidence/18):

```
Success! The configuration is valid, but there were some validation warnings   # timeout_start is deprecated
Passed: 0 failure(s), 0 warning(s) in 27 files processed of 29 encountered. Profile 'production' was required, and it passed.
ALL CHECKS PASSED
```

## Part B. Sandbox: create, change, configure, destroy (VMID 990)

### B1. Make a least-privilege user (docs/proxmox-user.md)

```bash
pveum pool add iac-sandbox
pveum role add TerraformLXC --privs "VM.Allocate VM.Audit VM.Config.Disk VM.Config.CPU VM.Config.Memory VM.Config.Network VM.Config.Options VM.PowerMgmt Datastore.AllocateSpace Datastore.Audit Pool.Audit SDN.Use Sys.Audit"
pveum user add terraform@pve
pveum acl modify /pool/iac-sandbox --users terraform@pve --roles TerraformLXC
pveum acl modify /vms/990          --users terraform@pve --roles TerraformLXC
# plus storage, sdn and node ACLs from the doc
pveum user token add terraform@pve tf --privsep 1     # copy the secret once, store it outside the repo
# privsep 1: the token needs its own ACL entries, same paths with --tokens 'terraform@pve!tf'
```

Prove the scope (evidence/05). All three must be 403:

```
GET /nodes/panhomelab/lxc/101/config   HTTP 403
GET /nodes/panhomelab/lxc/102/config   HTTP 403
DELETE /nodes/panhomelab/lxc/101       HTTP 403
```

If you skip the `/vms/990` ACL, apply fails with `403 ... (/vms/990, VM.Config.Options)`
(evidence/02a). That is the lesson, not a mistake.

### B2. Plan, apply, re-plan

```bash
export PROXMOX_VE_ENDPOINT=https://<node>:8006/
export SSL_CERT_FILE=/etc/pve/pve-root-ca.pem        # copy the Proxmox CA from the node, no INSECURE flag
export PROXMOX_VE_API_TOKEN='terraform@pve!tf=<secret>'
cd terraform/envs/sandbox
terraform init
terraform plan -out=tfplan        # "+ create", 1 resource
terraform apply tfplan
```

Expect (evidence/02):

```
Creation complete after 1m5s [id=990]
Apply complete! Resources: 1 added, 0 changed, 0 destroyed.

Outputs:
iac_test = {
  "hostname" = "iac-test"
  "vm_id" = 990
}
```

```bash
terraform plan -detailed-exitcode ; echo exit=$?
```

```
No changes. Your infrastructure matches the configuration.
exit=0
```

### B3. In-place change

`envs/sandbox/main.tf` already has `memory_mb = 512`. Change it (for example to 768) and `terraform apply`;
the shape of the output below is the original 256 -> 512 run:

```
~ memory { ~ dedicated = 256 -> 512 }
Plan: 0 to add, 1 to change, 0 to destroy.
Apply complete! Resources: 0 added, 1 changed, 0 destroyed.
```

Note "change", not "replace": the container was not rebuilt (evidence/06).

### B4. Ansible: check, apply, apply again

The guest needs an SSH server, python3 and your key:
`pct push 990 ~/.ssh/id_rsa.pub /root/.ssh/authorized_keys`, then `pct exec 990 -- sh -c 'apt-get update && apt-get install -y openssh-server python3'`.
The guest gets its address by DHCP: set it in `ansible/inventories/sandbox/hosts.yml` or pass
`-e ansible_host=<ip>`. SSH host keys are verified. The first connection stores the key in
`ansible/.ansible/known_hosts` (`accept-new`); after destroying and recreating the guest, delete the old
entry or Ansible refuses the changed key: `ssh-keygen -R <ip> -f ansible/.ansible/known_hosts`.

```bash
cd ansible && export ANSIBLE_COLLECTIONS_PATH=.ansible/collections && mkdir -p .ansible
# no -i needed: the default inventory is the sandbox
ansible-playbook site.yml --check --diff   # changed=14, nothing written (evidence/07)
ansible-playbook site.yml                  # real run (evidence/08)
ansible-playbook site.yml                  # run it again
```

Expect on the last run (evidence/09): `ok=25 changed=0 failed=0`. That is idempotence.

Verify inside (evidence/10): `ufw status verbose` shows `Status: active`, default deny incoming;
`sshd -T` shows `passwordauthentication no`, `maxauthtries 3`; `docker ps` lists the demo container.
UFW lists `22/tcp ALLOW 192.168.0.0/24` and `22/tcp on tailscale0`, not `22/tcp ALLOW Anywhere`. (The captured
evidence/10 predates the tailscale0 restriction and still shows `Anywhere on tailscale0`; the role now limits it to
`base_ufw_tailscale_ports`.)

Optional state backup round trip (evidence/20): `scripts/state-backup.sh backup sandbox`, delete
`terraform.tfstate`, `scripts/state-backup.sh restore sandbox`, then `terraform plan` shows `No changes`.

### B5. Destroy and prove it is gone

```bash
terraform destroy -auto-approve
pct list ; lvs | grep vm-990 || echo 'no vm-990 volume'
```

```
100  stopped  hermes-agent
101  running  workhub
102  running  cloudhost
no vm-990 volume
```

## Part C. Production, read-only

### C1. Read-only token

```bash
pveum user add terraform-ro@pve
pveum acl modify / --users terraform-ro@pve --roles PVEAuditor
pveum user token add terraform-ro@pve ro --privsep 1
pveum acl modify / --tokens 'terraform-ro@pve!ro' --roles PVEAuditor
pveum user token permissions terraform-ro@pve ro --path /vms/101
```

Expect only audit rights: `VM.Audit`, `Sys.Audit`, `Pool.Audit`, `Datastore.Audit`, ... and
none of `VM.Config*`, `VM.PowerMgmt`, `VM.Allocate` (count = 0, evidence/12).

### C2. Import and get a zero diff

```bash
cd terraform/envs/prod
export PROXMOX_VE_API_TOKEN='terraform-ro@pve!ro=<secret>' PROXMOX_VE_ENDPOINT=https://127.0.0.1:8006/
export SSL_CERT_FILE=/etc/pve/pve-root-ca.pem
terraform init
# prod uses the copy of the resource that has prevent_destroy (docs/adr/0006)
terraform import 'module.workhub.proxmox_virtual_environment_container.protected[0]'   panhomelab/101
terraform import 'module.cloudhost.proxmox_virtual_environment_container.protected[0]' panhomelab/102
terraform plan -detailed-exitcode
```

With the code as shipped (evidence/14): no resource is changed. The plan lists `Changes to Outputs`
(the `guests` output now returns real ids) and exits with 2 until the outputs are stored in state once;
that is a state-only write and is not done here.

```
module.cloudhost.proxmox_virtual_environment_container.protected[0]: Refreshing state... [id=102]
module.workhub.proxmox_virtual_environment_container.protected[0]: Refreshing state... [id=101]
Changes to Outputs:
  ~ guests = { ~ workhub = null -> { + vm_id = 101 ... } ... }
```

Exercise: in `modules/lxc/variables.tf` set `keyctl` default and in `envs/prod/main.tf` remove
`keyctl = true`. Plan again; you will see `~ keyctl = true -> false` on both guests. That is what
drift looks like. Put it back. Never run `apply` here. Also try `prevent_destroy`: in `envs/prod` run
`terraform plan -destroy`; it fails with `Instance cannot be destroyed`.

### C3. Ansible check on the real guests

```bash
cd ansible
ansible-galaxy collection install -r requirements.yml -p .ansible/collections
pip install paramiko                 # needed by the pct connection plugin
ssh-keyscan 127.0.0.1 >> ~/.ssh/known_hosts   # verify the fingerprint; host key checking is on
ssh root@127.0.0.1 true              # the Proxmox host must accept your key
ANSIBLE_COLLECTIONS_PATH=.ansible/collections \
  ansible-playbook -i inventories/prod-pct/hosts.yml site.yml --check --diff --forks 1
```

Expect (evidence/16): exit code 0 and a recap like

```
cloudhost : ok=11  changed=5 unreachable=0 failed=0 skipped=14
workhub   : ok=18  changed=4 unreachable=0 failed=0 skipped=17
```

Then read `docs/prod-check.md` for why each remaining change is left unapplied. Compare with
evidence/15 (role defaults), which fails on workhub with
`containerd.io : Conflicts: containerd`. That failure is the reason prod has its own variables.

### C4. State backup round trip

```bash
sha1sum terraform/envs/prod/terraform.tfstate
scripts/state-backup.sh backup prod                # age file in ~/backups/panhomelab-iac, mode 600
cp terraform/envs/prod/terraform.tfstate /tmp/prod.bak    # keep a copy: a failed restore must not cost you the state
rm terraform/envs/prod/terraform.tfstate
scripts/state-backup.sh restore prod
sha1sum terraform/envs/prod/terraform.tfstate     # same hash as before the delete
```

## Part D. CI

```bash
git switch -c try-ci && git commit --allow-empty -m "try ci" && git push -u origin try-ci
```

Open a pull request. Five checks run: `ansible`, `terraform (sandbox)`, `terraform (prod)`,
`trivy` (misconfig + secrets), `plan`. `plan` ends green with the notice
`plan skipped, no PROXMOX_VE_* secrets` because the runner cannot reach your node.
