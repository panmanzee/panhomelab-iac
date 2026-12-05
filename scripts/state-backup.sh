#!/usr/bin/env bash
# state-backup.sh backup|restore <env>   (env = sandbox|prod)
# local state is encrypted (AES-256, key file outside the repo) into ~/backups/panhomelab-iac/
set -euo pipefail
KEY="${IAC_STATE_KEY:-$HOME/.config/panhomelab-iac/state.key}"
OUT="${IAC_BACKUP_DIR:-$HOME/backups/panhomelab-iac}"
cmd="${1:?backup|restore}"; env="${2:?env}"
dir="$(cd "$(dirname "$0")/.." && pwd)/terraform/envs/$env"
[ -f "$KEY" ] || { umask 077; mkdir -p "$(dirname "$KEY")"; openssl rand -base64 32 > "$KEY"; echo "new key written to $KEY (keep a copy elsewhere)"; }
mkdir -p "$OUT"
case "$cmd" in
  backup)
    ts="$(date +%Y%m%d-%H%M%S)"
    tar -C "$dir" -czf - terraform.tfstate | openssl enc -aes-256-cbc -pbkdf2 -salt -pass "file:$KEY" -out "$OUT/$env-$ts.tfstate.tgz.enc"
    ls -l "$OUT/$env-$ts.tfstate.tgz.enc"
    ls -1t "$OUT"/"$env"-*.enc | tail -n +11 | xargs -r rm -f   # keep the last 10
    ;;
  restore)
    f="${3:-$(ls -1t "$OUT"/"$env"-*.enc | head -1)}"
    openssl enc -d -aes-256-cbc -pbkdf2 -pass "file:$KEY" -in "$f" | tar -C "$dir" -xzf -
    echo "restored $f into $dir"
    ;;
  *) echo "usage: $0 backup|restore <env> [file]"; exit 2 ;;
esac
