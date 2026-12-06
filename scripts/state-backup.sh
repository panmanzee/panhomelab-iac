#!/usr/bin/env bash
# state-backup.sh backup|restore <env> [file]    (env = sandbox|prod)
#
# Local terraform state is encrypted with age (authenticated: a tampered or
# truncated file fails to decrypt) into ~/backups/panhomelab-iac/<env>-<ts>.tfstate.tgz.age
#
#   identity (secret): ~/.config/panhomelab-iac/state.age.key   (age-keygen, mode 600)
#   recipient (public) is derived from the identity, so a backup never needs the secret.
#
# Old backups (<env>-*.tfstate.tgz.enc, openssl aes-256-cbc, no integrity check) can
# still be restored: `restore` detects the .enc suffix and uses the legacy key
# ~/.config/panhomelab-iac/state.key. New backups are only written as .age.
#
# Overrides (tests): IAC_AGE_KEY, IAC_STATE_KEY, IAC_BACKUP_DIR, IAC_STATE_DIR.
set -euo pipefail
umask 077   # everything this script creates is private, not only the key

export PATH="$HOME/.local/bin:$PATH"
AGE_KEY="${IAC_AGE_KEY:-$HOME/.config/panhomelab-iac/state.age.key}"
OLD_KEY="${IAC_STATE_KEY:-$HOME/.config/panhomelab-iac/state.key}"
OUT="${IAC_BACKUP_DIR:-$HOME/backups/panhomelab-iac}"
cmd="${1:-}"; env="${2:-}"
[ -n "$cmd" ] && [ -n "$env" ] || { echo "usage: $0 backup|restore <env> [file]" >&2; exit 2; }
dir="${IAC_STATE_DIR:-$(cd "$(dirname "$0")/.." && pwd)/terraform/envs/$env}"
command -v age >/dev/null || { echo "age not found (https://github.com/FiloSottile/age/releases)" >&2; exit 1; }

case "$cmd" in
  backup)
    [ -f "$dir/terraform.tfstate" ] || { echo "no state at $dir/terraform.tfstate" >&2; exit 1; }
    if [ ! -f "$AGE_KEY" ]; then
      mkdir -p "$(dirname "$AGE_KEY")"
      age-keygen -o "$AGE_KEY" 2>/dev/null
      echo "new age identity written to $AGE_KEY - keep a copy outside this machine, backups are useless without it" >&2
    fi
    mkdir -p "$OUT"
    f="$OUT/$env-$(date +%Y%m%d-%H%M%S).tfstate.tgz.age"
    tar -C "$dir" -czf - terraform.tfstate | age -r "$(age-keygen -y "$AGE_KEY")" -o "$f"
    ls -l "$f"
    # keep the last 10 new-format backups; legacy .enc files are never deleted here
    ls -1t "$OUT/$env"-*.tfstate.tgz.age | tail -n +11 | xargs -r rm -f
    ;;
  restore)
    f="${3:-$(ls -1t "$OUT/$env"-*.tfstate.tgz.age "$OUT/$env"-*.tfstate.tgz.enc 2>/dev/null | head -1 || true)}"
    [ -n "$f" ] && [ -f "$f" ] || { echo "no backup found for $env in $OUT" >&2; exit 1; }
    mkdir -p "$dir"
    # keep what is on disk, a restore must not silently destroy newer state
    [ -f "$dir/terraform.tfstate" ] && cp -p "$dir/terraform.tfstate" "$dir/terraform.tfstate.pre-restore"
    # decrypt fully first, extract only if that succeeded
    tmp="$(mktemp)"; trap 'rm -f "$tmp"' EXIT
    case "$f" in
      *.age)
        [ -f "$AGE_KEY" ] || { echo "age identity $AGE_KEY missing: cannot restore (not creating a new one)" >&2; exit 1; }
        age -d -i "$AGE_KEY" -o "$tmp" "$f"
        ;;
      *.enc)
        [ -f "$OLD_KEY" ] || { echo "legacy key $OLD_KEY missing: cannot restore (not creating a new one)" >&2; exit 1; }
        openssl enc -d -aes-256-cbc -pbkdf2 -pass "file:$OLD_KEY" -in "$f" -out "$tmp"
        ;;
      *) echo "unknown backup type: $f" >&2; exit 1 ;;
    esac
    tar -C "$dir" -xzf "$tmp"
    echo "restored $f into $dir"
    ;;
  *) echo "usage: $0 backup|restore <env> [file]" >&2; exit 2 ;;
esac
