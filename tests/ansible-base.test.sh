#!/usr/bin/env bash
# Converge the base role inside a throwaway ubuntu:24.04 container and assert the result:
# admin user + key + sudoers drop-in (usable sudo), no user without keys, sshd drop-in valid,
# second run idempotent. ufw and the real sshd restart are out of scope (no kernel/init in a container).
# Needs docker and network. Usage: tests/ansible-base.test.sh   (python3 -m venv is used for ansible)
set -euo pipefail
cd "$(dirname "$0")/.."
IMAGE="${IAC_TEST_IMAGE:-ubuntu:24.04}"
docker run --rm -v "$PWD:/repo:ro" -w /repo "$IMAGE" bash -euo pipefail -c '
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq && apt-get install -y -qq python3 python3-venv sudo openssh-server >/dev/null
python3 -m venv /opt/v && /opt/v/bin/pip install -q -r requirements.txt
mkdir -p /run/sshd /w && cp -r ansible /w/ && cd /w/ansible
# the container has no init: in this throwaway copy the ssh restart handler only logs
printf -- "- name: Restart ssh\n  ansible.builtin.debug:\n    msg: restart ssh\n" > roles/base/handlers/main.yml
/opt/v/bin/ansible-galaxy collection install -r requirements.yml -p .ansible/collections >/dev/null
export ANSIBLE_COLLECTIONS_PATH=.ansible/collections ANSIBLE_ROLES_PATH=roles PATH=/opt/v/bin:$PATH
printf "all:\n  hosts:\n    localhost:\n      ansible_connection: local\n" > inv.yml
cat > pb.yml <<PB
- hosts: all
  become: false
  roles: [{role: base}]
PB
KEY="ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEXAMPLEEXAMPLEEXAMPLEEXAMPLEEXAMPLEEXAMPLEEXAMP test@example"
run() { ansible-playbook -i inv.yml pb.yml -e "{\"base_ufw_enabled\": false}" "$@" 2>&1 | grep -v -e Cryptography -e "from cryptography"; test ${PIPESTATUS[0]} = 0; }

echo "== 1. no keys: user must NOT be created, play still succeeds"
run | tee /tmp/r1.log | grep -B3 -A12 -E "fatal|RECAP"
grep -q "is NOT created" /tmp/r1.log
! id pan 2>/dev/null

echo "== 2. with a key: user, key, sudoers"
run -e "{\"base_admin_keys\": [\"$KEY\"]}" | tail -4
id pan | grep -q sudo
grep -q "EXAMPLE" /home/pan/.ssh/authorized_keys
test "$(stat -c %a /etc/sudoers.d/90-pan)" = 440
visudo -cf /etc/sudoers.d/90-pan
su -s /bin/bash pan -c "sudo -n true"          # NOPASSWD sudo really works
sshd -t -f /etc/ssh/sshd_config.d/10-hardening.conf

echo "== 3. idempotent"
run -e "{\"base_admin_keys\": [\"$KEY\"]}" | tee /tmp/r3.log | tail -3
grep -qE "changed=0 " /tmp/r3.log

echo "== 4. base_admin_sudo_nopasswd=false: no sudoers drop-in is written"
rm /etc/sudoers.d/90-pan
run -e "{\"base_admin_keys\": [\"$KEY\"], \"base_admin_sudo_nopasswd\": false}" | tail -2
test ! -e /etc/sudoers.d/90-pan
echo "ANSIBLE BASE TEST PASSED"
'
