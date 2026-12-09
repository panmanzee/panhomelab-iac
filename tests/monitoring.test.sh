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

for port in $(grep -oP '^      - "\K[0-9.]+(?=:\d+:\d+")' "$out/docker-compose.yml" | sort -u); do
  [ "$port" = "127.0.0.1" ] && ok "published port bound to loopback" || bad "published port on $port"
done
grep -q 'GF_AUTH_ANONYMOUS_ENABLED: "false"' "$out/docker-compose.yml" && ok "grafana anonymous access off" || bad "grafana anonymous access"
! grep -qiE 'password: |token_value' "$out/docker-compose.yml" && ok "no secret in compose file" || bad "secret in compose file"
exit $fail
