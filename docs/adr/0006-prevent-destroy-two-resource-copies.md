# 0006. `prevent_destroy` through two resource copies in the module

Status: accepted (2026-12-06)

## Context

"Never apply in envs/prod" was a comment and a habit. Terraform can enforce part of it with
`lifecycle { prevent_destroy = true }`, which makes any plan that destroys or replaces the resource
fail. The argument must be a literal, so a module variable cannot switch it. The sandbox must stay
destroyable, and Proxmox's own `protection` flag cannot be used because the live guests have it off
and changing it would show up as a diff.

## Decision

`modules/lxc` contains two identical `proxmox_virtual_environment_container` blocks, `this` (no
protection) and `protected` (`prevent_destroy = true`), selected by `count` from the variable
`prevent_destroy`. `envs/prod` sets it to `true`. Outputs read through `local.container`. The existing
prod state was moved with `terraform state mv ...this ...protected[0]` (local state only, no API call).

## Consequences

- Both blocks must be edited together; the file header says so.
- Resource addresses carry an index (`this[0]`, `protected[0]`). Import commands use it.
- `prevent_destroy` does not stop `terraform state rm` or a deleted module block; it is a guard,
  not a replacement for the read-only token (0002).
