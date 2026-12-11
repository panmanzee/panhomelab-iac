#!/usr/bin/env bash
# Hygiene test for a public repo: no real tailnet name and no Tailscale CGNAT address
# (100.64.0.0/10) in any tracked text file, except the documentation placeholders 100.64.0.x.
# Needs: bash, git, grep. Read-only.
set -uo pipefail
cd "$(dirname "$0")/.."
pass=0; fail=0
ok()  { pass=$((pass + 1)); echo "ok   $1"; }
bad() { fail=$((fail + 1)); echo "FAIL $1"; }

# -I skips binary files; --null keeps odd file names intact
tracked() { git ls-files -z | xargs -0 grep -InoE "$1" -- 2>/dev/null; }

hits="$(tracked 'tail[0-9a-f]{6}\.ts\.net')"
if [ -z "$hits" ]; then ok "no real tailnet name (tail<hex>.ts.net)"; else bad "real tailnet name tracked:"; echo "$hits"; fi

# Tailscale CGNAT range is 100.64.0.0/10; only the 100.64.0.x placeholders are allowed
cgnat='\b100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\.[0-9]{1,3}\.[0-9]{1,3}\b'
hits="$(tracked "$cgnat" | grep -vE ':100\.64\.0\.[0-9]{1,3}$')"
if [ -z "$hits" ]; then ok "no Tailscale address other than the 100.64.0.x placeholders"; else bad "real Tailscale address tracked:"; echo "$hits"; fi

echo; echo "passed $pass, failed $fail"
[ "$fail" -eq 0 ] && echo "HYGIENE TEST PASSED"
[ "$fail" -eq 0 ]
