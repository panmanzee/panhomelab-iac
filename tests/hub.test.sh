#!/usr/bin/env bash
# hub role: collector unit tests, rendered compose/nginx/systemd checks, pinned image,
# loopback port, CSP, no funnel, static site lint, and sample secret scan.
set -euo pipefail
cd "$(dirname "$0")/.."
role=ansible/roles/hub
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
fail=0
ok()  { echo "ok   $*"; }
bad() { echo "FAIL $*"; fail=1; }

if python3 -m unittest discover -s tests/hub; then
  ok "collector unit tests"
else
  bad "collector unit tests"
fi

export ANSIBLE_COLLECTIONS_PATH=${ANSIBLE_COLLECTIONS_PATH:-ansible/.ansible/collections}
for t in docker-compose.yml nginx.conf hub-collector.service hub-collector.timer hub-config.json; do
  ansible localhost -i localhost, -c local -m ansible.builtin.template \
    -a "src=$PWD/$role/templates/$t.j2 dest=$out/$t" -e "@$role/defaults/main.yml" >/dev/null
done

if python3 - "$out/hub-config.json" <<'PY'
import json, sys
cfg = json.load(open(sys.argv[1]))
assert isinstance(cfg, dict) and "tailnet_host" in cfg
PY
then ok "hub-config.json valid JSON"; else bad "hub-config.json valid JSON"; fi

mkdir -p "$out/site" "$out/data"
if command -v docker >/dev/null 2>&1; then
  docker compose -f "$out/docker-compose.yml" config -q && ok "docker compose config" || bad "docker compose config"
  docker compose -f "$out/docker-compose.yml" config --format json > "$out/config.json"
  if python3 - "$out/config.json" <<'PY'
import json, sys
bad = []
cfg = json.load(open(sys.argv[1]))
for name, svc in cfg["services"].items():
    for p in svc.get("ports", []):
        if p.get("host_ip") != "127.0.0.1":
            bad.append(f'{name}: {p.get("host_ip") or "0.0.0.0"}:{p.get("published")}')
    if svc.get("network_mode") == "host":
        bad.append(f"{name}: network_mode host")
    if svc.get("read_only") is not True:
        bad.append(f"{name}: read_only")
    if svc.get("cap_drop") != ["ALL"]:
        bad.append(f"{name}: cap_drop")
    if "no-new-privileges:true" not in svc.get("security_opt", []):
        bad.append(f"{name}: no-new-privileges")
    for k in ("pids_limit", "cpus", "mem_limit"):
        if not svc.get(k):
            bad.append(f"{name}: {k}")
print("\n".join(bad))
sys.exit(1 if bad else 0)
PY
  then ok "compose hardening and loopback port"; else bad "compose hardening and loopback port"; fi
else
  ok "docker compose checks skipped (docker not installed)"
fi

grep -qE '^    image: \S+@sha256:[0-9a-f]{64}$' "$out/docker-compose.yml" && ok "image pinned by digest" || bad "image pinned by digest"
grep -q '^    read_only: true$' "$out/docker-compose.yml" && ok "read_only true" || bad "read_only true"
grep -qE '^    mem_limit: \S+' "$out/docker-compose.yml" && ok "mem_limit present" || bad "mem_limit present"
grep -q '127\.0\.0\.1:8010:8080' "$out/docker-compose.yml" && ok "port bound to 127.0.0.1" || bad "port bound to 127.0.0.1"

csp_count=$(grep -c 'Content-Security-Policy' "$out/nginx.conf" || true)
[ "$csp_count" -ge 2 ] && ok "CSP header present ($csp_count locations)" || bad "CSP header missing ($csp_count)"
grep -q 'X-Content-Type-Options nosniff always;' "$out/nginx.conf" && ok "nosniff header present" || bad "nosniff header missing"
grep -q 'Referrer-Policy no-referrer always;' "$out/nginx.conf" && ok "Referrer-Policy header present" || bad "Referrer-Policy header missing"
grep -q 'server_tokens off;' "$out/nginx.conf" && ok "server_tokens off" || bad "server_tokens off"
grep -q 'limit_except GET' "$out/nginx.conf" && ok "limit_except GET present" || bad "limit_except GET missing"

grep -q 'NoNewPrivileges=true' "$out/hub-collector.service" && ok "collector service sandboxing" || bad "collector service sandboxing"
grep -q 'OnUnitActiveSec=5min' "$out/hub-collector.timer" && ok "collector timer interval" || bad "collector timer interval"

if ! grep -riqE 'tailscale.*funnel|--funnel' "$role"; then
  ok "no funnel in $role"
else
  bad "funnel found in $role"
fi

if command -v node >/dev/null 2>&1; then
  node --check "$role/files/site/app.js" && ok "node --check app.js" || bad "node --check app.js"
else
  ok "node --check skipped (node not installed)"
fi

if python3 - "$role/files/site" "tests/hub/data.sample.json" <<'PY'
import pathlib, re, sys

site_dir = pathlib.Path(sys.argv[1])
sample_path = pathlib.Path(sys.argv[2])
bad = []

for p in sorted(site_dir.iterdir()):
    if not p.is_file():
        continue
    text = p.read_text(encoding="utf-8")
    if "innerHTML" in text:
        bad.append(f"{p}: contains innerHTML")
    for m in re.finditer(r"https?://[^\s\"'<>`]+", text):
        url = m.group(0)
        if url != "http://www.w3.org/2000/svg":
            bad.append(f"{p}: external URL {url}")

html = (site_dir / "index.html").read_text(encoding="utf-8")
if re.search(r"\bstyle\s*=", html, re.I):
    bad.append("index.html: contains style= attribute")
for attrs, body in re.findall(r"<script\b([^>]*)>(.*?)</script>", html, re.I | re.S):
    if body.strip():
        bad.append("index.html: inline <script> body not allowed")
    if not re.search(r"\bsrc\s*=", attrs, re.I):
        bad.append("index.html: <script> missing src=")

secret_re = re.compile(
    r"(?:ghp_|github_pat_|gh[opsur]_[A-Za-z0-9]{20,}|(?<![A-Za-z0-9])sk-|xox[bp]-|AKIA|tskey-|PVEAPIToken=|-----BEGIN|password|token=|secret=|api_key=|Bearer |://[^/\s:@]+:[^/\s@]+@)",
    re.IGNORECASE,
)
sample_text = sample_path.read_text(encoding="utf-8")
m = secret_re.search(sample_text)
if m:
    bad.append(f"{sample_path}: secret pattern matched ({m.group(0)!r})")

if bad:
    print("\n".join(bad))
    sys.exit(1)
PY
then
  ok "static site lint and sample secret scan"
else
  bad "static site lint or sample secret scan"
fi

exit $fail
