#!/usr/bin/env bash
# check-all.sh: the same checks CI runs, for a workstation (run it on a machine with
# docker + terraform + python3 + age, not on the Proxmox host). Tools are cached in $TOOLS.
set -euo pipefail
cd "$(dirname "$0")/.."
TOOLS="${IAC_TOOLS:-/tmp/iac-tools}"; mkdir -p "$TOOLS"
TFLINT_VERSION=v0.55.1
TRIVY_IMAGE='aquasec/trivy:0.77.0@sha256:6c905f47039ccead7e05e9c452b9a880e02d5a410d7eb6b70fa71fd9f7f54a36'
run() { echo; echo "\$ $*"; "$@"; }

WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT

# python tools: (re)install whenever requirements.txt changes, not only on first run
[ -x "$TOOLS/venv/bin/pip" ] || python3 -m venv "$TOOLS/venv"
req_hash="$(sha256sum requirements.txt | cut -d' ' -f1)"
if [ "$(cat "$TOOLS/venv/.requirements.sha256" 2>/dev/null)" != "$req_hash" ]; then
  "$TOOLS/venv/bin/pip" install -q -r requirements.txt
  echo "$req_hash" > "$TOOLS/venv/.requirements.sha256"
fi
export PATH="$TOOLS/venv/bin:$TOOLS/bin:$PATH"

# tflint: pinned version, sha256 checked, arch detected (no silent wrong binary)
if ! command -v tflint >/dev/null; then
  case "$(uname -s)-$(uname -m)" in
    Linux-x86_64)  asset=tflint_linux_amd64.zip;  sum=53379f38bc1e86c18885bfc85dc5fe2cd1f59729ae9a2afa16905189c1d67aa9 ;;
    Linux-aarch64|Linux-arm64) asset=tflint_linux_arm64.zip; sum=3d5d6e1e749ae1d46c153dd6fac358cdfa76df475de8f2660a91ff531021f93b ;;
    Darwin-x86_64) asset=tflint_darwin_amd64.zip; sum=98b1c04030f24b98398413a3a82a9646cd607a958d07576f0151773a6ded30fc ;;
    Darwin-arm64)  asset=tflint_darwin_arm64.zip; sum=e1f9f843a7bc4cf9631b30e7d65beda6fd5e8013daa91d3a35e23c606a360e50 ;;
    *) echo "unsupported platform $(uname -s)-$(uname -m): install tflint $TFLINT_VERSION yourself" >&2; exit 1 ;;
  esac
  mkdir -p "$TOOLS/bin"
  curl -fsSL "https://github.com/terraform-linters/tflint/releases/download/$TFLINT_VERSION/$asset" -o "$WORK/tflint.zip"
  echo "$sum  $WORK/tflint.zip" | sha256sum -c - >/dev/null 2>&1 || { echo "tflint download checksum mismatch ($asset)" >&2; exit 1; }
  python3 -c "import zipfile,sys;zipfile.ZipFile(sys.argv[1]).extract('tflint',sys.argv[2])" "$WORK/tflint.zip" "$TOOLS/bin"
  chmod +x "$TOOLS/bin/tflint"
fi

run terraform fmt -check -recursive terraform
for d in sandbox prod; do
  run terraform -chdir=terraform/envs/$d init -backend=false -input=false -no-color >/dev/null
  run terraform -chdir=terraform/envs/$d validate
done
run tflint --init --config="$PWD/.tflint.hcl"
run terraform -chdir=terraform/modules/lxc init -backend=false -input=false -no-color >/dev/null
run terraform -chdir=terraform/modules/lxc test
run bash tests/hygiene.test.sh
run bash tests/state-backup.test.sh
run bash tests/ansible-base.test.sh
for d in terraform/modules/lxc terraform/envs/sandbox terraform/envs/prod; do run tflint --chdir=$d --config="$PWD/.tflint.hcl" -f compact; done
run yamllint -s .
cd ansible
run ansible-galaxy collection install -r requirements.yml -p .ansible/collections
export ANSIBLE_COLLECTIONS_PATH=.ansible/collections
run ansible-lint
for inv in sandbox prod-pct workhub-local host-local; do run ansible-playbook -i inventories/$inv/hosts.yml site.yml --syntax-check; done
cd ..
run env ANSIBLE_COLLECTIONS_PATH=ansible/.ansible/collections bash tests/monitoring.test.sh
run env ANSIBLE_COLLECTIONS_PATH=ansible/.ansible/collections bash tests/hub.test.sh
DOCKER_CONFIG="${DOCKER_CONFIG:-$WORK/docker}"; mkdir -p "$DOCKER_CONFIG"; export DOCKER_CONFIG; [ -f "$DOCKER_CONFIG/config.json" ] || echo '{}' > "$DOCKER_CONFIG/config.json"
run docker run --rm -v "$PWD:/src" -w /src "$TRIVY_IMAGE" fs --scanners misconfig,secret --severity HIGH,CRITICAL --exit-code 1 \
  --skip-dirs terraform/envs/prod/.terraform --skip-dirs terraform/envs/sandbox/.terraform --skip-dirs ansible/.ansible .
echo; echo "ALL CHECKS PASSED"
