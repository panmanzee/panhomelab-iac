# LEARN: the ideas behind this repo

Plain words first, the file that implements it second. Read top to bottom once, then use it as a glossary.
Decisions with a real trade-off have their own short record in `docs/adr/`.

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
  (the lock file pins exact version + checksums so CI and every workstation run the same plugin).
- **Resource** = one thing to manage: `proxmox_virtual_environment_container` in
  `terraform/modules/lxc/main.tf`.
- **Module** = a reusable function made of resources. `modules/lxc` takes `vm_id`, `hostname`,
  `cores`... and makes one LXC. `envs/sandbox` and `envs/prod` both call it, so a fix is made once.
- **State** (`terraform.tfstate`) = Terraform's memory of "resource X in my code is VMID 990 in
  reality". Without it Terraform cannot know what it already made. It is gitignored because it
  can contain secrets. See `docs/remote-state.md` and `scripts/state-backup.sh` (encrypted backups with `age`).
- **Plan** = dry run. Terraform reads reality (refresh), compares with code, prints what it
  would do: `+` create, `~` change in place, `-/+` replace (delete then create, dangerous),
  `-` destroy. Plan never changes anything.
- **Apply** = do the plan.
- **Import** = adopt something that already exists. `terraform import <address> <id>` writes it
  into state without touching it. Then you write code until `plan` says **No changes**.
  Done for workhub/cloudhost: `docs/import.md`, `evidence/13`, `evidence/14`.

**Why "zero diff" is the goal for existing servers:** if the plan is empty, the code is an accurate
description of the machine, so it is safe to use as documentation, and a later change shows up as
a clean diff. The first plan showed 5 differences (keyctl, console, description,
timeout_start, vm_id); each was fixed in code, not by editing the server.

**`ignore_changes`** (in `modules/lxc/main.tf`): tells Terraform "don't compare this attribute".
Used for things that only matter at creation (template, root ssh keys), and for two provider
quirks of import. A way to be honest about what the code does not control, not a way to hide drift.

**`prevent_destroy`** (`lifecycle` block, `envs/prod`): Terraform refuses any plan that would destroy or
replace the resource. It is a seatbelt inside Terraform; the read-only token (section 3) is the real
barrier. It has to be a literal in the resource, so `modules/lxc` holds two identical copies of the
container resource and a variable picks one (`docs/adr/0006`).

**Outputs after import:** `vm_id` is null in the resource after `terraform import`, so the module
reads the id from `resource.id` instead (`tonumber(...id)`). A new output shows up in `plan` as
`Changes to Outputs` until it is written to state once; resources stay unchanged.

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

**Privilege separation (`--privsep 1`):** a token created with `--privsep 0` can do everything its user
can. With `1` the token needs its own ACL entries, so a leaked token is limited to those. It needs one
more command per path, and it was tested with this provider (`docs/proxmox-user.md`).

Secrets live in `~/.config/panhomelab-iac/` (mode 600), are passed as `PROXMOX_VE_API_TOKEN`, and
are in `.gitignore`. Nothing secret is in git history.

**TLS to the API:** Proxmox signs its certificate with its own CA. Instead of switching verification off
(`PROXMOX_VE_INSECURE=true`, which accepts any certificate), point Go at that CA:
`SSL_CERT_FILE=/etc/pve/pve-root-ca.pem` (`docs/adr/0004`).

## 4. Ansible

- **Inventory** (`ansible/inventories/*/hosts.yml`) = which machines and how to reach them. The default
  (`ansible.cfg`) is the sandbox; production needs an explicit `-i inventories/prod-pct/hosts.yml`, so a
  forgotten flag cannot reach the real guests (`docs/adr/0005`).
- **Playbook** (`ansible/site.yml`) = which roles run on which groups.
- **Role** (`ansible/roles/base|docker|tailscale|homeserver`) = a folder of tasks, defaults,
  templates for one concern. Small roles are easy to reuse and test.
- **Module** = one step with a desired state: `apt: name=ufw state=present`. You declare the
  end state, not the commands.
- **Idempotence** = running twice gives the same result and the second run changes nothing.
  Proof: a run that changes things, then a second run with `changed=0` (`evidence/08`, `evidence/09`).
  This is what makes it safe to run on a schedule or after every change.
- **Check mode** (`--check --diff`) = dry run: each module reports what it *would* change, with
  a diff of files. Terraform's `plan` for Ansible. Used on the real servers (`docs/prod-check.md`).
  Caveats learned: a task that depends on an earlier real change (installing a package after adding
  its repo) cannot be simulated, so the roles skip those in check mode; and `command` tasks are
  skipped in check mode unless marked `check_mode: false`. Only read-only probes get that flag
  (`docker compose config -q`, `tailscale status --json`), and each one is guarded so it does not run
  against something check mode did not create (a missing directory, a missing binary).
- **Handlers** = tasks that run only when notified by a change (restart ssh when the sshd drop-in
  changed).
- **Connection plugin** = how Ansible reaches the host. `inventories/prod-pct` uses
  `community.proxmox.proxmox_pct_remote` (ssh to the Proxmox host + `pct exec`), so no key was
  added inside production guests and no Tailscale SSH browser login was needed.

**Prod vs fresh-box defaults:** the roles are written for a clean Ubuntu. The check on real
servers showed the traps: workhub runs docker-ce so the role's `docker.io` would conflict, ufw is
inactive and enabling default-deny next to docker could cut access, one stack dir doesn't exist.
They are handled with variables in `inventories/prod-pct/group_vars`, not by editing the roles.
Each switch controls one thing: `docker_install_packages` only the apt install, `docker_manage_service`
and `docker_manage_users` the service and group, `tailscale_manage_repo` the apt source.

**Connections and firewall:** SSH host keys are verified (`host_key_checking = true`; the sandbox accepts
a new key once and then refuses a changed one, `docs/adr/0005`). UFW allows ssh only from
`base_ufw_ssh_sources` (default: the /24 of the LAN) and, on the `tailscale0` interface, only the ports in
`base_ufw_tailscale_ports` (default: 22), not from everywhere. Docker-published ports bypass UFW, so the demo
compose binds `127.0.0.1:8080:80`. The admin user is created only when `base_admin_keys` is set (password login is off, so
a user without keys could not log in) and gets a validated NOPASSWD sudoers drop-in; a container test checks it.
**Secrets on the command line:** `tailscale up --authkey KEY` would show KEY in `ps`; the role writes
it to a 0600 file on tmpfs and passes `--auth-key=file:...`, then deletes the file.

## 5. CI for infrastructure

CI = a robot that runs checks on every push (`.github/workflows/ci.yml`). Checks that need no
real server:

| Job | Tool | Catches |
| --- | --- | --- |
| terraform | `fmt -check`, `validate`, `tflint` | style, wrong attribute names, unused variables |
| ansible | `yamllint`, `ansible-lint` (production profile), `--syntax-check` | bad YAML, bad practice, broken playbooks |
| trivy | `trivy fs --scanners misconfig,secret` | known misconfiguration patterns and committed secrets; fails on HIGH/CRITICAL |
| tests | `terraform test` (mocked provider), `tests/state-backup.test.sh`, `tests/ansible-base.test.sh` | regressions in the module switch, the backup script and the base role |
| plan | `terraform plan` on sandbox, PRs only | skipped by default; see below for what it can and cannot prove |

**Why `plan` skips:** GitHub's runners cannot reach `192.168.x.x`/Proxmox on my home network, and I
will not open the API to the internet for a CI job. The job checks whether the secrets exist and,
if not, prints a notice and passes. A real drift check needs three things together: a self-hosted runner that can reach the API (set the repo
variable `PLAN_RUNNER`), the `PROXMOX_VE_*` secrets, and the state. State is local and gitignored on purpose
(`docs/adr/0001`), so a fresh checkout has none and `plan` would propose a create, not report drift. Until the
state lives in a backend the runner can read (`docs/remote-state.md`), this job is a skip notice, not a drift
detector; the plan evidence in `docs/evidence` comes from runs on the minipc. Honest limits: trivy has no rules for Proxmox, so a green scan
means "nothing generic flagged", not "secure"; the secret scan reads the working tree, not git history
(`evidence/18`).

**A gate that cannot fail is worth nothing.** The first version ran trivy with `--skip-check-update`,
which in a fresh container loads zero rules, so it always passed. Now the rules are downloaded and
`evidence/18` includes a negative control: an open security group and fake AWS keys in a temp folder
make the same command exit 1.

**Supply chain:** third-party code runs in CI, so versions are fixed. GitHub Actions are pinned to a commit
SHA (a tag can be moved by its owner), pip tools to exact versions (`requirements.txt`), Ansible collections
to exact versions (`ansible/requirements.yml`) and container images to a digest. Updating is a deliberate
commit, not a surprise.

`scripts/check-all.sh` runs the same checks on a workstation.

## 6. Decisions and why

| Decision | Why | File |
| --- | --- | --- |
| Terraform for guests, Ansible for inside | each is good at one thing | `terraform/`, `ansible/` |
| bpg/proxmox provider | actively maintained, supports LXC, token auth | `versions.tf` |
| Sandbox env with disposable LXC 990 | prove the module on the real node without risk | `envs/sandbox` |
| Production is import + plan only, never apply | the guests hold real services; zero-diff plan is the deliverable | `envs/prod`, `docs/import.md` |
| Separate read-only token for prod | a leaked or buggy run cannot change anything | `evidence/12` |
| Local state + age-encrypted backup (backup needs only the public recipient) | single operator; pg backend would mean writing to the production database; age detects tampering, plain CBC does not | `docs/remote-state.md`, `docs/adr/0001` |
| Ansible via `pct exec` for prod | no new keys inside production | `inventories/prod-pct` |
| Check mode on prod (one scoped exception: `monitoring`) | see what would change; only a role with its own rollback gets applied | `docs/prod-check.md`, `docs/adr/0003` |
| Default inventory = sandbox | the command you type without thinking must be the harmless one | `ansible/ansible.cfg`, `docs/adr/0005` |
| Verified TLS to Proxmox | `INSECURE=true` accepts any certificate; the CA file is enough | `docs/adr/0004` |
| `prevent_destroy` on prod guests | a second layer behind the read-only token | `modules/lxc/main.tf`, `docs/adr/0006` |
| Prometheus + Grafana as a role, Tailscale-only | history and per-LXC numbers for about 500 MB, no new public port | `roles/monitoring`, `docs/adr/0007` |
| Pinned actions, pip, collections, images | a moved tag or a new release cannot change CI or the roles silently | `ci.yml`, `requirements.txt` |

## 7. Monitoring: Prometheus, exporters, Grafana

Logs tell you what happened; metrics tell you how the machine feels over time: CPU, memory, disk, temperature.
A metric is a number with a name and labels, sampled on a schedule (`node_memory_MemAvailable_bytes{job="node-host"}`).

- **Exporter**: a small program that reads the numbers a system already has and shows them as plain text on a
  web port (`/metrics`). Nothing is pushed anywhere. Here: **node-exporter** reads `/proc` and `/sys` of the
  Proxmox host (CPU, RAM, disks, temperature), **pve-exporter** asks the Proxmox API about every LXC,
  **cAdvisor** reads the cgroups of the docker containers, and a ten-line shell loop turns the age of the
  newest backup file into a number.
- **Prometheus**: the collector. Every 30 seconds it *pulls* each exporter, stores the samples in a
  time-series database on disk (15 days here) and answers queries written in PromQL
  (`100 * (1 - avg(rate(node_cpu_seconds_total{mode="idle"}[2m])))` is "CPU busy percent").
  Pull has one nice property: a target that disappears shows up as `up == 0`.
- **Grafana**: the picture. It holds no data, only queries. Dashboards are JSON files in the repo
  (`ansible/roles/monitoring/files/dashboards/`) and Grafana loads them from disk at start-up, so a dashboard
  is reviewed and versioned like any other code. The UI is read-only (`allowUiUpdates: false`).
- **Counter vs gauge**: a gauge goes up and down (memory used). A counter only grows (bytes sent since boot),
  so you always draw its `rate()`.
- **Why the exporter for Proxmox is separate**: the hypervisor's own numbers (the whole box, each LXC's share)
  come from its API and a read-only token, not from inside the guests.
- **Why only over Tailscale**: a metrics port tells an attacker what runs where. `tailscale serve` publishes
  Grafana to my own devices only; there is no tunnel and no open port on the router.

Try it: open the overview dashboard, start a `stress`-style load on a guest and watch the CPU panel and the
LXC panel agree. Decision record: [adr/0007](adr/0007-prometheus-grafana-tailscale-only.md).

## 8. Homelab Hub: a status page with no backend

Homelab Hub complements Grafana by answering operational questions ("which containers are healthy, are backups
recent and off-site, did CI or cron jobs fail, how full are thin volumes?") without running another application
server.

- **Why static + collector:** instead of a backend web app holding Proxmox tokens and Docker sockets, a `systemd`
  timer on the Proxmox host writes one `data.json` every 5 minutes and pushes it into CT 101 (`pct push`).
  The web tier is a 32 MB read-only `nginx-unprivileged` container that only serves static files and `data.json`
  over `GET`/`HEAD`.
- **Why one `pct exec` per CT:** running `docker ps`, backup checks, and `tailscale serve status` via a single
  inline Python script piped to `pct exec <ct> -- python3 -` avoids spawning dozens of commands per poll and
  needs no SSH keys inside the guests.
- **Why the redact pass:** collector inputs include cron metadata, skill descriptions, and container fields that
  could accidentally hold a token or credential. `reduce_cron()` drops prompts/errors upfront and `redact()`
  scrubs secret-like patterns across the entire JSON tree before `data.json` is written.
- **Why tailnet only:** a status page reveals internal hostnames, container versions, storage layout, and cron
  schedules. Binding nginx to `127.0.0.1:8010` and publishing it only via `tailscale serve --https=8448`
  keeps it limited to devices on the tailnet. Decision record: [adr/0008](adr/0008-homelab-hub-static-page.md).

## 9. Glossary

- **LXC**: Linux container managed by Proxmox; lighter than a VM. **VMID**: its number (101).
- **Drift**: real state differs from code (someone clicked in the UI).
- **Declarative**: you state the end result; the tool works out the steps.
- **Dry run**: look, don't touch (`plan`, `--check`).
- **Blast radius**: how much can break if this goes wrong. Tokens and sandbox shrink it.
- **PVEAuditor**: built-in Proxmox role with read-only rights.
- **Lock file**: records exact provider versions so runs are repeatable.
- **Authenticated encryption**: encryption that also detects modification (age, AES-GCM). Plain AES-CBC hides
  the content but accepts a changed file.
- **Privilege separation**: a token has its own ACLs instead of inheriting its user's.
- **TOFU** (trust on first use): accept an SSH host key once, refuse it if it changes later.
- **Pinning**: fixing a dependency to an exact version or hash.
- **Exporter**, **scrape**, **PromQL**, **TSDB**: see section 7. **cAdvisor**: Google's per-container resource reader.
