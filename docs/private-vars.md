# Private site values

The `prod-pct`, `host-local` and `workhub-local` inventories hold placeholders (`example.ts.net`,
`100.64.0.x`) so no real tailnet name or address is published. Real values are supplied at run
time with an untracked vars file; `-e` beats group_vars:

```bash
ansible-playbook -i inventories/prod-pct/hosts.yml site.yml --tags monitoring --check --diff \
  -e @private-vars.yml
```

`private-vars*.yml` is in `.gitignore`; keep the file outside the repo or untracked. Keys it
overrides (placeholders only, use your own values):

```yaml
# private-vars.yml (never commit)
hub_tailnet_host: workhub.example.ts.net
hub_pc_host: 100.64.0.20
monitoring_node_exporter_listen: 100.64.0.10:9100       # proxmox_hosts
monitoring_host_exporter_target: 100.64.0.10:9100       # monitoring_hosts
monitoring_grafana_url: https://workhub.example.ts.net:8451/
hub_links:
  - name: Grafana
    url: https://workhub.example.ts.net:8451
```

`tests/hygiene.test.sh` fails if a real tailnet name or a Tailscale address other than
`100.64.0.x` is tracked.
