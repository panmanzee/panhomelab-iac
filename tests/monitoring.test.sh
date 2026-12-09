#!/usr/bin/env bash
# monitoring role: dashboards are valid JSON, the rendered compose/prometheus files pass the real tools,
# every image is pinned by digest and has a memory limit. Needs ansible and docker.
set -euo pipefail
cd "$(dirname "$0")/.."
role=ansible/roles/monitoring
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
fail=0
ok()  { echo "ok   $*"; }
bad() { echo "FAIL $*"; fail=1; }

for f in $role/files/dashboards/*.json; do
  if python3 - "$f" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
assert d["uid"] and d["title"] and d["panels"]
for p in d["panels"]:
    if p["type"] != "row":
        assert p["datasource"]["uid"] == "prom", p["title"]
        assert all(t["expr"] for t in p["targets"]), p["title"]
PY
  then ok "dashboard $f"; else bad "dashboard $f"; fi
done

export ANSIBLE_COLLECTIONS_PATH=${ANSIBLE_COLLECTIONS_PATH:-ansible/.ansible/collections}
for t in docker-compose.yml prometheus.yml; do
  ansible localhost -i localhost, -c local -m ansible.builtin.template \
    -a "src=$PWD/$role/templates/$t.j2 dest=$out/$t" -e "@$role/defaults/main.yml" >/dev/null
done
mkdir -p "$out/secrets"
touch "$out/secrets/pve.yml" "$out/secrets/pve-root-ca.pem" "$out/secrets/grafana_admin_password"
mkdir -p "$out/prometheus" "$out/grafana" "$out/backup-age" && touch "$out/backup-age/backup-age.sh"

docker compose -f "$out/docker-compose.yml" config -q && ok "docker compose config" || bad "docker compose config"

prom_image=$(grep -oP '^monitoring_image_prometheus: \K\S+' $role/defaults/main.yml)
docker run --rm --entrypoint promtool -v "$out/prometheus.yml:/p.yml:ro" "$prom_image" check config /p.yml \
  && ok "promtool check config" || bad "promtool check config"

imgs=$(grep -c '^    image: ' "$out/docker-compose.yml")
pinned=$(grep -cP '^    image: \S+@sha256:[0-9a-f]{64}$' "$out/docker-compose.yml")
limits=$(grep -c '^    mem_limit: ' "$out/docker-compose.yml")
[ "$imgs" = "$pinned" ] && ok "$imgs/$imgs images pinned by digest" || bad "images without digest ($pinned of $imgs)"
[ "$imgs" = "$limits" ] && ok "$limits/$imgs services have mem_limit" || bad "mem_limit missing ($limits of $imgs)"

# normalised form from compose itself, so quoted/unquoted, short/long syntax, bare ports and [::] all show up
docker compose -f "$out/docker-compose.yml" config --format json > "$out/config.json"
if python3 - "$out/config.json" <<'PY'
import json, sys
bad = []
for name, svc in json.load(open(sys.argv[1]))["services"].items():
    for p in svc.get("ports", []):
        if p.get("host_ip") != "127.0.0.1":
            bad.append(f'{name}: {p.get("host_ip") or "0.0.0.0 (all interfaces)"}:{p.get("published")}')
    if svc.get("network_mode") == "host":
        bad.append(f"{name}: network_mode host")
print("\n".join(bad))
sys.exit(1 if bad else 0)
PY
then ok "every published port is bound to 127.0.0.1"; else bad "published port not on loopback"; fi

# the checker must itself catch the cases a regex missed: unquoted, bare, IPv6, 0.0.0.0
for p in '3000:3000' '"3000:3000"' '"[::]:3000:3000"' '"0.0.0.0:3000:3000"' '3000' '"::1:3000:3000"'; do
  printf 'services:\n  x:\n    image: busybox\n    ports:\n      - %s\n' "$p" > "$out/neg.yml"
  docker compose -f "$out/neg.yml" config --format json > "$out/neg.json"
  if python3 -c 'import json,sys; sys.exit(0 if all(q.get("host_ip")=="127.0.0.1" for s in json.load(open(sys.argv[1]))["services"].values() for q in s.get("ports",[])) else 1)' "$out/neg.json"
  then bad "port checker accepts $p"; else ok "port checker rejects $p"; fi
done

# least privilege and bounds on every container
if python3 - "$out/config.json" <<'PY'
import json, sys
bad = []
for name, svc in json.load(open(sys.argv[1]))["services"].items():
    if svc.get("cap_drop") != ["ALL"]: bad.append(f"{name}: cap_drop")
    if "no-new-privileges:true" not in svc.get("security_opt", []): bad.append(f"{name}: no-new-privileges")
    for k in ("pids_limit", "cpus", "mem_limit"):
        if not svc.get(k): bad.append(f"{name}: {k}")
    if svc.get("logging", {}).get("options", {}).get("max-size") is None: bad.append(f"{name}: log rotation")
    for v in svc.get("volumes", []):
        if v["type"] == "bind" and v["source"] == "/var/run/docker.sock" and name != "docker-proxy": bad.append(f"{name}: docker.sock")
print("\n".join(bad))
sys.exit(1 if bad else 0)
PY
then ok "cap_drop ALL, no-new-privileges, pids/cpus/mem limit, log rotation on every service; docker.sock only in the proxy"; else bad "container hardening"; fi
grep -q 'GF_AUTH_ANONYMOUS_ENABLED: "false"' "$out/docker-compose.yml" && ok "grafana anonymous access off" || bad "grafana anonymous access"
! grep -qiE 'password: |token_value' "$out/docker-compose.yml" && ok "no secret in compose file" || bad "secret in compose file"
exit $fail
