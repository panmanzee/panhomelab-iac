#!/usr/bin/env bash
# Tests for scripts/state-backup.sh: round trip, recipient-only backup, wrong/missing key,
# tampered file, legacy .enc restore without age, paths with spaces, retention.
# Needs: bash, age, age-keygen, openssl, tar. Everything runs in a temp dir; no real state or key is touched.
set -uo pipefail
SCRIPT="$(cd "$(dirname "$0")/.." && pwd)/scripts/state-backup.sh"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
pass=0; fail=0
ok()  { pass=$((pass + 1)); echo "ok   $1"; }
bad() { fail=$((fail + 1)); echo "FAIL $1"; }
check() { local name="$1"; shift; if "$@"; then ok "$name"; else bad "$name"; fi; }

export IAC_STATE_DIR="$T/state dir"            # space on purpose
export IAC_BACKUP_DIR="$T/backups dir"
export IAC_AGE_KEY="$T/cfg/state.age.key"
export IAC_STATE_KEY="$T/cfg/state.key"
mkdir -p "$IAC_STATE_DIR" "$T/cfg"
printf '{"serial":1,"resources":[]}\n' > "$IAC_STATE_DIR/terraform.tfstate"
want="$(sha256sum < "$IAC_STATE_DIR/terraform.tfstate")"
run() { bash "$SCRIPT" "$@"; }
newest() { find "$IAC_BACKUP_DIR" -maxdepth 1 -name "$1" -printf '%T@ %p\n' | sort -rn | head -1 | cut -d' ' -f2-; }

# 1. first backup creates identity + public recipient, file is mode 600
run backup test >/dev/null 2>&1
b="$(newest 'test-*.age')"
check "backup creates .age file"        test -s "$b"
check "identity is mode 600"            test "$(stat -c %a "$IAC_AGE_KEY")" = 600
check "recipient .pub written"          test -s "$IAC_AGE_KEY.pub"
check "backup file is mode 600"         test "$(stat -c %a "$b")" = 600

# 2. round trip
rm "$IAC_STATE_DIR/terraform.tfstate"
run restore test >/dev/null 2>&1
check "round trip restores identical state" test "$(sha256sum < "$IAC_STATE_DIR/terraform.tfstate")" = "$want"

# 3. backup needs only the public recipient: hide the secret identity
mv "$IAC_AGE_KEY" "$IAC_AGE_KEY.hidden"
sleep 1; run backup test >/dev/null 2>&1
check "backup works without the secret identity" test "$(find "$IAC_BACKUP_DIR" -name 'test-*.age' | wc -l)" = 2
b2="$(newest 'test-*.age')"
check "restore without identity fails"  bash -c "! bash '$SCRIPT' restore test '$b2' >/dev/null 2>&1"
mv "$IAC_AGE_KEY.hidden" "$IAC_AGE_KEY"
check "no identity was created behind our back" test -f "$IAC_AGE_KEY"

# 4. wrong key
good="$IAC_AGE_KEY"; export IAC_AGE_KEY="$T/cfg/other.key"; age-keygen -o "$IAC_AGE_KEY" >/dev/null 2>&1
cp "$IAC_STATE_DIR/terraform.tfstate" "$T/before"
check "wrong identity fails"            bash -c "! bash '$SCRIPT' restore test '$b2' >/dev/null 2>&1"
check "state untouched after failed restore" cmp -s "$T/before" "$IAC_STATE_DIR/terraform.tfstate"
export IAC_AGE_KEY="$good"

# 5. tampered and truncated files are rejected, state untouched
cp "$b2" "$T/tampered.tfstate.tgz.age"
printf 'X' | dd of="$T/tampered.tfstate.tgz.age" bs=1 seek=60 conv=notrunc 2>/dev/null
check "tampered file rejected"          bash -c "! bash '$SCRIPT' restore test '$T/tampered.tfstate.tgz.age' >/dev/null 2>&1"
head -c 100 "$b2" > "$T/trunc.tfstate.tgz.age"
check "truncated file rejected"         bash -c "! bash '$SCRIPT' restore test '$T/trunc.tfstate.tgz.age' >/dev/null 2>&1"
check "state untouched after tamper"    cmp -s "$T/before" "$IAC_STATE_DIR/terraform.tfstate"

# 6. legacy .enc restore needs openssl + legacy key but NOT age
head -c 32 /dev/urandom | base64 > "$IAC_STATE_KEY"
tar -C "$IAC_STATE_DIR" -czf - terraform.tfstate \
  | openssl enc -aes-256-cbc -pbkdf2 -pass "file:$IAC_STATE_KEY" -out "$IAC_BACKUP_DIR/test-20200101-000000.tfstate.tgz.enc"
rm "$IAC_STATE_DIR/terraform.tfstate"
mkdir -p "$T/noage"; for t in bash dirname find sort tr head cut mktemp tar openssl rm cp mkdir date ls cat gzip grep; do ln -sf "$(command -v $t)" "$T/noage/$t"; done
legacy_no_age() { PATH="$T/noage" HOME="$T/nohome" "$BASH" "$SCRIPT" restore test "$IAC_BACKUP_DIR/test-20200101-000000.tfstate.tgz.enc" >/dev/null 2>&1; }
check "legacy .enc restore works without age" legacy_no_age
check "legacy restore content identical" test "$(sha256sum < "$IAC_STATE_DIR/terraform.tfstate")" = "$want"
mv "$IAC_STATE_KEY" "$IAC_STATE_KEY.hidden"
check "legacy restore without key fails" bash -c "! bash '$SCRIPT' restore test '$IAC_BACKUP_DIR/test-20200101-000000.tfstate.tgz.enc' >/dev/null 2>&1"

# 7. missing age binary on backup is a clear error
no_age_backup() { local o; o="$(PATH="$T/noage" HOME="$T/nohome" "$BASH" "$SCRIPT" backup test 2>&1)"; echo "$o" | grep -q "age not found"; }
check "backup without age fails clearly" no_age_backup

# 8. retention keeps 10, never deletes legacy files, handles spaces in the dir
for i in $(seq 1 12); do touch -d "2021-01-$(printf %02d "$i")" "$IAC_BACKUP_DIR/test-2021$i.tfstate.tgz.age"; done
run backup test >/dev/null 2>&1
check "retention keeps 10 .age files"   test "$(find "$IAC_BACKUP_DIR" -name 'test-*.age' | wc -l)" = 10
check "legacy .enc is kept"             test -f "$IAC_BACKUP_DIR/test-20200101-000000.tfstate.tgz.enc"

# 9. usage errors
check "no args -> exit 2"               bash -c "bash '$SCRIPT' >/dev/null 2>&1; [ \$? = 2 ]"

echo "passed $pass, failed $fail"
[ "$fail" = 0 ]
