# LEARN: the ideas behind this repo

Plain words first, the file that implements it second. Read top to bottom once, then use it as a glossary.

## 1. Infrastructure as code (IaC)

**Idea:** the server setup lives in text files in git, not in your memory or in a web UI.
Same files in, same servers out. A change is a commit you can review and undo.

Packet Tracer analogy: a `.pkt` file is the whole network saved; IaC is that, but for real
machines, and readable as text so git can diff it.

Two kinds of tool, used for two different jobs:

| Job | Tool | Question it answers | Here |
| --- | --- | --- | --- |
| Create the box | Terraform | "does the LXC guest exist with 4 cores, 60 GB?" | `terraform/` |
| Configure inside the box | Ansible | "is ufw on, is sshd hardened, is docker installed?" | `ansible/` |

## 2. Terraform in six words: code, state, plan, apply, import, provider

- **Provider** = plugin that talks to one API. Here `bpg/proxmox` talks to the Proxmox REST API
  on port 8006. Pinned in `terraform/modules/lxc/versions.tf` and `.terraform.lock.hcl`
  (the lock file pins exact version + checksums so CI and my laptop run the same plugin).
- **Resource** = one thing to manage: `proxmox_virtual_environment_container` in
  `terraform/modules/lxc/main.tf`.
- **Module** = a reusable function made of resources. `modules/lxc` takes `vm_id`, `hostname`,
  `cores`... and makes one LXC. `envs/sandbox` and `envs/prod` both call it, so a fix is made once.
- **State** (`terraform.tfstate`) = Terraform's memory of "resource X in my code is VMID 990 in
  reality". Without it Terraform cannot know what it already made. It is gitignored because it
  can contain secrets. See `docs/remote-state.md` and `scripts/state-backup.sh`.
- **Plan** = dry run. Terraform reads reality (refresh), compares with code, prints what it
  would do: `+` create, `~` change in place, `-/+` replace (delete then create, dangerous),
  `-` destroy. Plan never changes anything.
- **Apply** = do the plan.
- **Import** = adopt something that already exists. `terraform import <address> <id>` writes it
  into state without touching it. Then you write code until `plan` says **No changes**.
  Done for workhub/cloudhost: `docs/import.md`, `evidence/13`, `evidence/14`.

**Why "zero diff" is the goal for existing servers:** if the plan is empty, the code is an accurate
description of the machine, so it is safe to use as documentation, and a later change shows up as
a clean diff. I found 5 differences on the first plan (keyctl, console, description,
timeout_start, vm_id) and fixed each in code, not by editing the server.

**`ignore_changes`** (in `modules/lxc/main.tf`): tells Terraform "don't compare this attribute".
Used for things that only matter at creation (template, root ssh keys), and for two provider
quirks of import. A way to be honest about what the code does not control, not a way to hide drift.

## 3. Least-privilege API tokens

An API token is a password for a script. If it leaks, the damage is whatever it can do. So give it
the least it needs, and give different jobs different tokens:

| Token | Role | Where | Can do |
| --- | --- | --- | --- |
| `terraform@pve!tf` | `TerraformLXC` | pool `iac-sandbox` + `/vms/990` | create/modify/destroy guests 990 only. 403 on 101/102 (`evidence/05`) |
| `terraform-ro@pve!ro` | `PVEAuditor` | `/` | read only. Used for `import` and `plan` on production (`evidence/12`) |

Lesson found by doing it: creating a guest checks permission on `/vms/<new id>` before the guest is
in the pool, so a pool ACL alone gives `403 VM.Config.Options` (`evidence/02a`). The fix is one more
ACL on the single test VMID, not a wider role. Setup commands: `docs/proxmox-user.md`.

Secrets live in `~/.config/panhomelab-iac/` (mode 600), are passed as `PROXMOX_VE_API_TOKEN`, and
are in `.gitignore`. Nothing secret is in git history.

## 4. Ansible

- **Inventory** (`ansible/inventories/*/hosts.yml`) = which machines and how to reach them.
- **Playbook** (`ansible/site.yml`) = which roles run on which groups.
- **Role** (`ansible/roles/base|docker|tailscale|homeserver`) = a folder of tasks, defaults,
  templates for one concern. Small roles are easy to reuse and test.
- **Module** = one step with a desired state: `apt: name=ufw state=present`. You declare the
  end state, not the commands.
- **Idempotence** = running twice gives the same result and the second run changes nothing.
  Proof: first run `changed=15`, second run `changed=0` (`evidence/08`, `evidence/09`).
  This is what makes it safe to run on a schedule or after every change.
- **Check mode** (`--check --diff`) = dry run: each module reports what it *would* change, with
  a diff of files. Terraform's `plan` for Ansible. Used on the real servers (`docs/prod-check.md`).
  Caveats learned: a task that depends on an earlier real change (installing a package after adding
  its repo) cannot be simulated, so the roles skip those in check mode; and `command` tasks are
  skipped in check mode unless marked `check_mode: false` (only a read-only
  `docker compose config -q` is).
- **Handlers** = tasks that run only when notified by a change (restart ssh when the sshd drop-in
  changed).
- **Connection plugin** = how Ansible reaches the host. `inventories/prod-pct` uses
  `community.proxmox.proxmox_pct_remote` (ssh to the Proxmox host + `pct exec`), so no key was
  added inside production guests and no Tailscale SSH browser login was needed.

**Prod vs fresh-box defaults:** the roles are written for a clean Ubuntu. The check on real
servers showed the traps: workhub runs docker-ce so the role's `docker.io` would conflict, ufw is
inactive and enabling default-deny next to docker could cut access, one stack dir doesn't exist.
They are handled with variables in `inventories/prod-pct/group_vars`, not by editing the roles.

## 5. CI for infrastructure

CI = a robot that runs checks on every push (`.github/workflows/ci.yml`). Checks that need no
real server:

| Job | Tool | Catches |
| --- | --- | --- |
| terraform | `fmt -check`, `validate`, `tflint` | style, wrong attribute names, unused variables |
| ansible | `yamllint`, `ansible-lint` (production profile), `--syntax-check` | bad YAML, bad practice, broken playbooks |
| trivy | `trivy config` | known misconfiguration patterns; fails on HIGH/CRITICAL |
| plan | `terraform plan` on sandbox, PRs only | real drift, but only when secrets exist |

**Why `plan` skips:** GitHub's runners cannot reach `192.168.x.x`/Proxmox on my home network, and I
will not open the API to the internet for a CI job. The job checks whether the secrets exist and,
if not, prints a notice and passes. With a self-hosted runner on the tailnet and the secrets added,
the same job becomes a real plan. Honest limit: trivy has no rules for Proxmox, so a green scan
means "nothing generic flagged", not "secure" (`evidence/18`).

## 6. Decisions and why

| Decision | Why | File |
| --- | --- | --- |
| Terraform for guests, Ansible for inside | each is good at one thing | `terraform/`, `ansible/` |
| bpg/proxmox provider | actively maintained, supports LXC, token auth | `versions.tf` |
| Sandbox env with disposable LXC 990 | prove the module on the real node without risk | `envs/sandbox` |
| Production is import + plan only, never apply | the guests hold real services; zero-diff plan is the deliverable | `envs/prod`, `docs/import.md` |
| Separate read-only token for prod | a leaked or buggy run cannot change anything | `evidence/12` |
| Local state + encrypted backup | single operator; pg backend would mean writing to the production database | `docs/remote-state.md` |
| Ansible via `pct exec` for prod | no new keys inside production | `inventories/prod-pct` |
| Check mode only on prod | see what would change, apply nothing | `docs/prod-check.md` |

## 7. Glossary

- **LXC**: Linux container managed by Proxmox; lighter than a VM. **VMID**: its number (101).
- **Drift**: real state differs from code (someone clicked in the UI).
- **Declarative**: you state the end result; the tool works out the steps.
- **Dry run**: look, don't touch (`plan`, `--check`).
- **Blast radius**: how much can break if this goes wrong. Tokens and sandbox shrink it.
- **PVEAuditor**: built-in Proxmox role with read-only rights.
- **Lock file**: records exact provider versions so runs are repeatable.
