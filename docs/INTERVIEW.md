# INTERVIEW: questions this repo lets me answer

Short answers in my own words, each pointing at the file or evidence that backs it.

**1. What did you build?**
Terraform + Ansible for my Proxmox homelab: a reusable LXC module, a sandbox env that creates and
destroys a real guest, a prod env that adopts my two real guests read-only with a zero-diff plan,
four Ansible roles, and CI. `README.md`, `terraform/`, `ansible/`.

**2. Why Terraform and Ansible, not just one?**
Terraform owns the lifecycle of the thing (create/resize/destroy, has state and plan). Ansible
configures what is inside (packages, files, services, no state, agentless over SSH). `docs/LEARN.md` section 1.

**3. What is Terraform state and why not commit it?**
The mapping from code to real ids. It can contain secrets and changes on every apply, so it is
gitignored; I back it up encrypted. `scripts/state-backup.sh`, `docs/remote-state.md`.

**4. How did you bring existing servers under Terraform without breaking them?**
`terraform import` with a read-only token (state only), then edited the code until `plan` said
"No changes". First plan had 5 diffs (keyctl, console, description, timeout_start, vm_id); each
was fixed in code. `docs/import.md`, `evidence/13`, `evidence/14`, `terraform/envs/prod/main.tf`.

**5. What is `ignore_changes` and when is it OK?**
It tells Terraform to skip an attribute. OK for create-time-only values (template, root keys)
and for provider quirks I can name (`vm_id` is null after import, `timeout_start` is client-side).
Not OK to hide real drift. `terraform/modules/lxc/main.tf`.

**6. How did you limit blast radius?**
Two tokens: a write token scoped to one pool and one test VMID (403 on 101/102, `evidence/05`), and a
`PVEAuditor` read-only token for production (`evidence/12`). Prod env is plan-only by policy.
`docs/proxmox-user.md`.

**7. You got a 403 on the first apply. What happened?**
Creating a guest checks permission on `/vms/<newid>` before it is in the pool, so a pool ACL is
not enough. I granted the single test VMID, not a broader role. `evidence/02a`.

**8. What does a plan symbol like `-/+` mean and why does it matter on prod?**
Replace: destroy then create. On a database host that is data loss, so a prod plan must show 0
add/0 destroy before anything is considered. `evidence/14`.

**9. What is idempotence? Show it.**
Running again changes nothing. Ansible first run `changed=15`, second `changed=0`. `evidence/08`, `evidence/09`.

**10. What does check mode not tell you?**
Tasks that depend on earlier real changes can't be simulated (install from a repo that wasn't added
yet), and `command`/`shell` tasks are skipped unless marked. I guard those in the roles
(`when: not (ansible_check_mode and ...)`) and mark only the read-only `docker compose config -q`
as `check_mode: false`. `ansible/roles/*/tasks/main.yml`.

**11. What did check mode on the real servers find?**
That the roles written for a fresh box would hurt: `docker.io` conflicts with workhub's docker-ce
(`containerd.io : Conflicts: containerd`), ufw default-deny would be enabled next to docker, a stack
directory didn't exist. I set prod variables instead of applying. `evidence/15`, `evidence/16`, `docs/prod-check.md`.

**12. How did you reach production guests without adding SSH keys to them?**
Ansible connection plugin `community.proxmox.proxmox_pct_remote`: SSH to the Proxmox host and
`pct exec`. Tailscale SSH needed a browser login, which a script can't do. `ansible/inventories/prod-pct/hosts.yml`.

**13. Why local state instead of a remote backend?**
Single operator, no concurrent runs. The only Postgres available is the production one, whose only
login is a shared superuser; creating a DB there would change production, and prod state would live
inside a guest it describes. Encrypted backup covers loss; the S3/R2 config is ready for when CI or a
second person needs to apply. `docs/remote-state.md`.

**14. What would you change to let CI run `terraform plan`?**
A self-hosted runner on the tailnet (the API is private), the endpoint and read-only token as repo
secrets, and the existing `plan` job runs for real. Today it checks for the secrets and skips cleanly.
`.github/workflows/ci.yml`.

**15. What does CI check and what does it not?**
fmt, validate, tflint, yamllint, ansible-lint (production profile), syntax-check, trivy config scan.
It does not talk to Proxmox, so it can't catch drift or permission problems. Trivy has no Proxmox
rules, so a green scan is weak evidence. `evidence/18`.

**16. How do you keep secrets out of the repo?**
Tokens in `~/.config` mode 600, passed via env; `.gitignore` covers state, tfvars, plan files, keys;
I grep the staged diff before commits. The Tailscale auth key is meant for ansible-vault.

**17. How did you prove the sandbox cleanup worked?**
`pct list` shows only 100/101/102 and `lvs | grep vm-990` finds nothing. `evidence/11`.

**18. What is not done or not proven?**
`tailscale up` in a guest (the test LXC has no TUN device), remote state, a real `apply` on
production (deliberately), a self-hosted CI runner. Listed in `README.md`.

**19. If your plan on prod showed a replace, what would you do?**
Stop. Don't apply. Snapshot, find the attribute forcing replacement, fix the code or add a justified
`ignore_changes`, plan again until zero.

**20. How would you roll back a bad Ansible run?**
Snapshot the guest first (`pct snapshot <id> pre-ansible`), run one host at a time, roll back with
`pct rollback`. Roles are small and idempotent so fixing and re-running is the normal path.
