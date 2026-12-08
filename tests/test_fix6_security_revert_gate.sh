#!/bin/bash
# fix6: _harden_fs_revert, geri alma kapısına istenen alanı AÇIKÇA verir (kayıt yolundan türetmeye güvenmez).
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/fix6revgate.XXXXXX")"
WEB_ROOT="${WORK}/www"; export WEB_ROOT
SRVCTL_STATE_DIR="${WORK}/state"; export SRVCTL_STATE_DIR
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
mkdir -p "$WEB_ROOT" "$SRVCTL_STATE_DIR"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/lib.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/core.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/domain.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/security.sh"

CALLS="${WORK}/cagrilar"; : > "$CALLS"
# shellcheck disable=SC2329
log_action() { :; }
# shellcheck disable=SC2329
_deploy_lock() { :; }
# shellcheck disable=SC2329
flock() { :; }
# shellcheck disable=SC2329
domain_exists() { return 0; }
# shellcheck disable=SC2329
_fs_revert_gate() { printf 'gate [%s] [%s] n=%s\n' "${1:-}" "${2:-}" "$#" >> "$CALLS"; return "${GATE_RC:-0}"; }
# shellcheck disable=SC2329
_fs_revert() { printf 'revert [%s] [%s]\n' "$1" "${2:-}" >> "$CALLS"; return 0; }

D="a.test"
mkdir -p "${SRVCTL_STATE_DIR}/${D}"
REC="${SRVCTL_STATE_DIR}/${D}/fs-before"
printf '%s/%s root 755\n' "$WEB_ROOT" "$D" > "$REC"

echo "== kapı kayıt yolu VE alanla çağrılır =="
GATE_RC=0 _harden_fs_revert "$D" > "${WORK}/.cikti" 2>&1
assert_contains "$(cat "$CALLS")" "gate [${REC}] [${D}] n=2" "kapıya iki argüman: kayıt + alan"
assert_contains "$(cat "$CALLS")" "revert [${REC}] [${D}]" "geri alma da kayıt + alan alır"

echo "== kapı RED verirse geri alma çalışmaz, kayıt korunur =="
: > "$CALLS"
printf '%s/%s root 755\n' "$WEB_ROOT" "$D" > "$REC"
( GATE_RC=1 _harden_fs_revert "$D" ) > "${WORK}/.cikti" 2>&1; rc=$?
assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "kapı RED: sıfır olmayan çıkış"
assert_not_contains "$(cat "$CALLS")" "revert " "kapı RED: _fs_revert çağrılmadı"
assert_eq "$([[ -f "$REC" ]] && echo var || echo yok)" "var" "kapı RED: kayıt korundu"

echo "== statik: _harden_fs_revert kapıyı alan argümanıyla çağırır =="
# shellcheck disable=SC2016
assert_contains "$(declare -f _harden_fs_revert)" '_fs_revert_gate "$rec" "$domain"' "kapı çağrısı alanı içerir"

test_summary
