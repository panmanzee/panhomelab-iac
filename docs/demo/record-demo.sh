#!/usr/bin/env bash
# Record offline repo checks with VHS, capture live Homelab Hub over Tailscale, and build docs/demo/homelab.gif.
set -euo pipefail
: "${HUB_URL:?set HUB_URL to the tailnet URL of your Homelab Hub, e.g. https://<hub-host>:8448/}"
cd "$(dirname "$0")/../.."

export IAC_TOOLS="${IAC_TOOLS:-$HOME/.cache/iac-tools}"
mkdir -p "$IAC_TOOLS/bin"
if [ ! -x "$IAC_TOOLS/venv/bin/ansible-lint" ]; then
  [ -x "$IAC_TOOLS/venv/bin/pip" ] || python3 -m venv "$IAC_TOOLS/venv"
  "$IAC_TOOLS/venv/bin/pip" install -q -r requirements.txt
fi
if [ ! -x "$IAC_TOOLS/bin/tflint" ]; then
  TFLINT_VERSION=v0.55.1
  sum=53379f38bc1e86c18885bfc85dc5fe2cd1f59729ae9a2afa16905189c1d67aa9
  tmp=$(mktemp -d)
  curl -fsSL "https://github.com/terraform-linters/tflint/releases/download/$TFLINT_VERSION/tflint_linux_amd64.zip" -o "$tmp/tflint.zip"
  echo "$sum  $tmp/tflint.zip" | sha256sum -c - >/dev/null
  python3 -c "import zipfile,sys;zipfile.ZipFile(sys.argv[1]).extract('tflint',sys.argv[2])" "$tmp/tflint.zip" "$IAC_TOOLS/bin"
  chmod +x "$IAC_TOOLS/bin/tflint"
  rm -rf "$tmp"
fi

export PATH="$HOME/.local/node/bin:$HOME/.local/bin:$IAC_TOOLS/bin:$IAC_TOOLS/venv/bin:$PATH"
tflint --init --config="$PWD/.tflint.hcl" >/dev/null
FRAMES=".demo-cache/frames"
mkdir -p "$FRAMES"

echo "=== START $(date -u +%FT%TZ)"

# Ensure terraform modules/envs are initialized offline (-backend=false) so validate/test run cleanly
for d in terraform/modules/lxc terraform/envs/sandbox terraform/envs/prod; do
  terraform -chdir="$d" init -backend=false -input=false -no-color >/dev/null
done

# 1. Terminal recordings of offline checks (VHS)
VHS_NO_SANDBOX=1 vhs docs/demo/scene-01-terraform.tape
VHS_NO_SANDBOX=1 vhs docs/demo/scene-02-ansible.tape
VHS_NO_SANDBOX=1 vhs docs/demo/scene-03-tests.tape

# 2. Live Homelab Hub screenshots over Tailscale (headless Chromium via Playwright)
node docs/demo/capture-hub.mjs "$FRAMES"

# 3. Stitch terminal MP4s + Hub PNGs + Grafana overview still into docs/demo/homelab.gif
bash docs/demo/build-gif.sh "$FRAMES" docs/demo/homelab.gif docs/img/homelab-dashboard.png

echo "=== DONE $(date -u +%FT%TZ)"
