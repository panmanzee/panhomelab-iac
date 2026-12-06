# 0004. TLS to the Proxmox API is verified with the cluster CA

Status: accepted (2026-12-06). Replaces the earlier `PROXMOX_VE_INSECURE=true`.

## Context

Proxmox ships a certificate signed by its own CA (`/etc/pve/pve-root-ca.pem`). It is not trusted by
public CAs, so the first setup used `PROXMOX_VE_INSECURE=true`, which turns off verification and
accepts any certificate, including one from an attacker on the LAN.

The node certificate lists `127.0.0.1`, `192.168.0.101`, `panhomelab` and `panhomelab.lan` as
names, so the CA file is enough; no certificate had to be replaced. Checked 2026-12-06: with
`SSL_CERT_FILE=/etc/pve/pve-root-ca.pem`, the bpg provider connected to `https://127.0.0.1:8006/`
without the insecure flag (sandbox apply/destroy, prod plan).

## Decision

Verify TLS. Point Go at the CA with `SSL_CERT_FILE=/etc/pve/pve-root-ca.pem` (copy the file to any
other machine that runs Terraform). `PROXMOX_VE_INSECURE=true` stays only as a documented fallback
for a machine that does not have the CA yet. The CI `plan` job reads it from the repository variable
`PROXMOX_VE_INSECURE` and defaults to `false`.

## Consequences

- One extra file to distribute (the CA is public; it is not a secret).
- If the node name or IP changes, the certificate must be regenerated (`pvecm updatecerts`).
- A self-hosted runner needs the CA file too.
