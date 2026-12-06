#!/usr/bin/env bash
# check-all.sh: the same checks CI runs, for a workstation (run it on a machine with
# docker + terraform + python3, not on the Proxmox host). Tools are cached in $TOOLS.
set -euo pipefail
cd "$(dirname "$0")/.."
TOOLS="${IAC_TOOLS:-/tmp/iac-tools}"; mkdir -p "$TOOLS"
TFLINT_VERSION=v0.55.1
TRIVY_IMAGE='aquasec/trivy:0.58.1@sha256:ab70a02200597efa04748f210f793936eb647cbcdb0ea69cc30b226d6f5a22c7'
run() { echo; echo "\$ $*"; "$@"; }

[ -x "$TOOLS/venv/bin/ansible-lint" ] || { python3 -m venv "$TOOLS/venv"; "$TOOLS/venv/bin/pip" install -q -r requirements.txt; }
export PATH="$TOOLS/venv/bin:$TOOLS/bin:$PATH"
if ! command -v tflint >/dev/null; then
  mkdir -p "$TOOLS/bin"
  curl -sL "https://github.com/terraform-linters/tflint/releases/download/$TFLINT_VERSION/tflint_linux_amd64.zip" -o "$TOOLS/tflint.zip"
  python3 -c "import zipfile,sys;zipfile.ZipFile(sys.argv[1]).extract('tflint',sys.argv[2])" "$TOOLS/tflint.zip" "$TOOLS/bin"
  chmod +x "$TOOLS/bin/tflint"
fi

run terraform fmt -check -recursive terraform
for d in sandbox prod; do
  run terraform -chdir=terraform/envs/$d init -backend=false -input=false -no-color >/dev/null
  run terraform -chdir=terraform/envs/$d validate
done
run tflint --init --config="$PWD/.tflint.hcl"
for d in terraform/modules/lxc terraform/envs/sandbox terraform/envs/prod; do run tflint --chdir=$d --config="$PWD/.tflint.hcl" -f compact; done
run yamllint -s .
cd ansible
run ansible-galaxy collection install -r requirements.yml -p .ansible/collections
export ANSIBLE_COLLECTIONS_PATH=.ansible/collections
run ansible-lint
for inv in sandbox prod-pct; do run ansible-playbook -i inventories/$inv/hosts.yml site.yml --syntax-check; done
cd ..
DOCKER_CONFIG="${DOCKER_CONFIG:-$(mktemp -d)}"; export DOCKER_CONFIG; [ -f "$DOCKER_CONFIG/config.json" ] || echo '{}' > "$DOCKER_CONFIG/config.json"
run docker run --rm -v "$PWD:/src" -w /src "$TRIVY_IMAGE" fs --scanners misconfig,secret --severity HIGH,CRITICAL --exit-code 1 \
  --skip-dirs terraform/envs/prod/.terraform --skip-dirs terraform/envs/sandbox/.terraform --skip-dirs ansible/.ansible .
echo; echo "ALL CHECKS PASSED"
