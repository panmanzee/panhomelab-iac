#!/usr/bin/env bash
# state-backup.sh backup|restore <env> [file]    (env = sandbox|prod)
#
# Local terraform state is encrypted with age (authenticated: a tampered or
# truncated file fails to decrypt) into ~/backups/panhomelab-iac/<env>-<ts>.tfstate.tgz.age
#
#   identity  (secret): ~/.config/panhomelab-iac/state.age.key       (age-keygen, mode 600)
#   recipient (public): ~/.config/panhomelab-iac/state.age.key.pub   (written next to it)
# A backup only reads the .pub, so the secret identity can live offline; only restore needs it.
# If the .pub is missing it is derived once from the identity (or both are created).
#
# Old backups (<env>-*.tfstate.tgz.enc, openssl aes-256-cbc, no integrity check) can
# still be restored: `restore` detects the .enc suffix and uses the legacy key
# ~/.config/panhomelab-iac/state.key. New backups are only written as .age.
#
# Overrides (tests): IAC_AGE_KEY, IAC_AGE_PUB, IAC_STATE_KEY, IAC_BACKUP_DIR, IAC_STATE_DIR.
set -euo pipefail
umask 077   # everything this script creates is private, not only the key

export PATH="$HOME/.local/bin:$PATH"
AGE_KEY="${IAC_AGE_KEY:-$HOME/.config/panhomelab-iac/state.age.key}"
AGE_PUB="${IAC_AGE_PUB:-$AGE_KEY.pub}"
OLD_KEY="${IAC_STATE_KEY:-$HOME/.config/panhomelab-iac/state.key}"
OUT="${IAC_BACKUP_DIR:-$HOME/backups/panhomelab-iac}"
cmd="${1:-}"; env="${2:-}"
[ -n "$cmd" ] && [ -n "$env" ] || { echo "usage: $0 backup|restore <env> [file]" >&2; exit 2; }
dir="${IAC_STATE_DIR:-$(cd "$(dirname "$0")/.." && pwd)/terraform/envs/$env}"
need() { command -v "$1" >/dev/null || { echo "$1 not found $2" >&2; exit 1; }; }

case "$cmd" in
  backup)
    need age "(https://github.com/FiloSottile/age/releases)"
    [ -f "$dir/terraform.tfstate" ] || { echo "no state at $dir/terraform.tfstate" >&2; exit 1; }
    if [ ! -f "$AGE_PUB" ]; then
      need age-keygen "(ships with age)"
      mkdir -p "$(dirname "$AGE_KEY")" "$(dirname "$AGE_PUB")"
      if [ ! -f "$AGE_KEY" ]; then
        age-keygen -o "$AGE_KEY" 2>/dev/null
        echo "new age identity written to $AGE_KEY - keep a copy outside this machine, backups are useless without it" >&2
      fi
      age-keygen -y "$AGE_KEY" > "$AGE_PUB"
    fi
    mkdir -p "$OUT"
    f="$OUT/$env-$(date +%Y%m%d-%H%M%S).tfstate.tgz.age"
    tar -C "$dir" -czf - terraform.tfstate | age -R "$AGE_PUB" -o "$f"
    ls -l "$f"
    # keep the last 10 new-format backups; legacy .enc files are never deleted here
    mapfile -d '' -t old < <(find "$OUT" -maxdepth 1 -name "$env-*.tfstate.tgz.age" -printf '%T@ %p\0' | sort -z -rn)
    for ((i = 10; i < ${#old[@]}; i++)); do rm -f -- "${old[i]#* }"; done
    ;;
  restore)
    f="${3:-}"
    if [ -z "$f" ]; then   # newest backup of either format
      f="$(find "$OUT" -maxdepth 1 \( -name "$env-*.tfstate.tgz.age" -o -name "$env-*.tfstate.tgz.enc" \) -printf '%T@ %p\0' 2>/dev/null \
        | sort -z -rn | tr '\0' '\n' | head -1 | cut -d' ' -f2-)"
    fi
    [ -n "$f" ] && [ -f "$f" ] || { echo "no backup found for $env in $OUT" >&2; exit 1; }
    mkdir -p "$dir"
    # check the tools and the key BEFORE touching anything on disk
    case "$f" in
      *.age) need age "(https://github.com/FiloSottile/age/releases)"
             [ -f "$AGE_KEY" ] || { echo "age identity $AGE_KEY missing: cannot restore (not creating a new one)" >&2; exit 1; } ;;
      *.enc) need openssl ""
             [ -f "$OLD_KEY" ] || { echo "legacy key $OLD_KEY missing: cannot restore (not creating a new one)" >&2; exit 1; } ;;
      *) echo "unknown backup type: $f" >&2; exit 1 ;;
    esac
    # keep what is on disk, a restore must not silently destroy newer state
    if [ -f "$dir/terraform.tfstate" ]; then cp -p "$dir/terraform.tfstate" "$dir/terraform.tfstate.pre-restore"; fi
    # decrypt fully first, extract only if that succeeded
    tmp="$(mktemp)"; trap 'rm -f "$tmp"' EXIT
    case "$f" in
      *.age)
        age -d -i "$AGE_KEY" -o "$tmp" "$f"
        ;;
      *.enc)
        openssl enc -d -aes-256-cbc -pbkdf2 -pass "file:$OLD_KEY" -in "$f" -out "$tmp"
        ;;
    esac
    tar -C "$dir" -xzf "$tmp"
    echo "restored $f into $dir"
    ;;
  *) echo "usage: $0 backup|restore <env> [file]" >&2; exit 2 ;;
esac
