# 0005. The default Ansible inventory is the sandbox; production needs `-i`

Status: accepted (2026-12-06)

## Context

`ansible.cfg` pointed at `inventories/homelab`, an early inventory that listed workhub and cloudhost
with the role defaults. It lacked every production override (`docker_install_packages: false`,
`base_ufw_enabled: false`, no `homepage` stack, stack mode 0775) and still had
`homeserver_stacks_up: true`. A plain `ansible-playbook site.yml` could have changed workhub. Two
inventories for the same hosts also meant two sources of truth.

## Decision

- `ansible.cfg` points at `inventories/sandbox/hosts.yml`, the disposable guest.
- `inventories/homelab` is deleted. `inventories/prod-pct` is the only description of production and
  is selected only with an explicit `-i inventories/prod-pct/hosts.yml`.
- SSH host keys are verified (`host_key_checking = true`) with a repo-local `known_hosts` that
  accepts a new key once (`accept-new`) and refuses a changed one.

## Consequences

- The command that runs when someone forgets `-i` affects only a throwaway guest.
- A recreated sandbox guest has a new host key; remove the old entry first
  (`ssh-keygen -R <ip> -f ansible/.ansible/known_hosts`).
- Production commands are longer to type, on purpose.
