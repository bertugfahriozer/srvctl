#!/bin/bash
# fix6 karar 6: _domain_log_dir_ensure önceden var olan günlük kök dizini ya da <alan> dizini kök sahipli değilse
# (başka sahip, grup/diğer yazılabilir, bağ, düz dosya) REDDEDER: chown/chmod çağrısı yok, mod/sahip değişmez.
# Yoksa oluşturur; zaten doğru sahip/modda ise kabul eder (idempotent). Sahip taklidi: _stat_owner.
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SRVCTL_RATE_PROFILES="${REPO_ROOT}/conf/rate-profiles.conf"
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
WORK="$(mktemp -d)"
export WEB_ROOT="${WORK}/www" SRVCTL_STATE_DIR="${WORK}/state"
mkdir -p "$WEB_ROOT" "$SRVCTL_STATE_DIR"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/lib.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/core.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/domain.sh"

CALLS="${WORK}/calls.log"; : > "$CALLS"
FAKE_OWNER_PATH=""
eval "_real$(declare -f _stat_owner)"
# shellcheck disable=SC2329
_stat_owner() { if [[ "$1" == "$FAKE_OWNER_PATH" ]]; then echo syslog; else _real_stat_owner "$@"; fi; }
# shellcheck disable=SC2329
chmod() { printf 'chmod %s\n' "$*" >> "$CALLS"; command chmod "$@"; }
# shellcheck disable=SC2329
chown() { printf 'chown %s\n' "$*" >> "$CALLS"; command chown "$@"; }
# shellcheck disable=SC2329
security_event() { printf 'SEC %s\n' "$*" >> "$CALLS"; }

fresh_root() { SRVCTL_DOMAIN_LOG_ROOT="${WORK}/log-$1"; FAKE_OWNER_PATH=""; : > "$CALLS"; }
mode_of() { _stat_mode "$1"; }

echo "== yoksa oluşturur; doğru sahip/modda ise kabul eder =="
fresh_root a
_domain_log_dir_ensure d.test web_d_test; assert_eq "$?" "0" "dizinler yok: oluşturuldu"
assert_eq "$(mode_of "$SRVCTL_DOMAIN_LOG_ROOT")" "751" "kök dizin 751"
assert_eq "$(mode_of "${SRVCTL_DOMAIN_LOG_ROOT}/d.test")" "750" "alan dizini 750"
_domain_log_dir_ensure d.test web_d_test; assert_eq "$?" "0" "doğru sahip/mod: ikinci çağrı kabul"
_domain_log_dir_ensure e.test web_e_test; assert_eq "$?" "0" "kök dizin zaten doğru, yeni alan dizini oluşturulur"

echo "== önceden var olan <alan> dizini başka sahipli => RED, sahiplenilmez =="
fresh_root b
mkdir -m 751 "$SRVCTL_DOMAIN_LOG_ROOT"; mkdir -m 750 "${SRVCTL_DOMAIN_LOG_ROOT}/s.test"
FAKE_OWNER_PATH="${SRVCTL_DOMAIN_LOG_ROOT}/s.test"
out="$(_domain_log_dir_ensure s.test web_s_test 2>&1)"; rc=$?
assert_eq "$rc" "1" "alan dizini sahibi syslog: RED"
assert_eq "$(grep -c '^chown\|^chmod' "$CALLS" | tr -d ' ')" "0" "chown/chmod çağrısı yok"
assert_eq "$(mode_of "${SRVCTL_DOMAIN_LOG_ROOT}/s.test")" "750" "mod değişmedi"
assert_contains "$(cat "$CALLS")" "${SRVCTL_DOMAIN_LOG_ROOT}/s.test" "security_event dizinin yolunu yazar"
assert_contains "$out$(cat "$CALLS")" "REDDEDİLDİ" "net ret iletisi"

echo "== önceden var olan kök günlük dizini başka sahipli => RED =="
fresh_root c
mkdir -m 751 "$SRVCTL_DOMAIN_LOG_ROOT"
FAKE_OWNER_PATH="$SRVCTL_DOMAIN_LOG_ROOT"
_domain_log_dir_ensure s.test web_s_test >/dev/null 2>&1; rc=$?
assert_eq "$rc" "1" "kök dizin sahibi syslog: RED"
assert_eq "$(grep -c '^chown\|^chmod' "$CALLS" | tr -d ' ')" "0" "chown/chmod çağrısı yok"
assert_eq "$([[ -e "${SRVCTL_DOMAIN_LOG_ROOT}/s.test" ]] && echo var || echo yok)" "yok" "alan dizini oluşturulmadı"

echo "== önceden var olan dizin grup/diğer yazılabilir => RED =="
fresh_root d
mkdir "$SRVCTL_DOMAIN_LOG_ROOT"; command chmod 751 "$SRVCTL_DOMAIN_LOG_ROOT"
mkdir "${SRVCTL_DOMAIN_LOG_ROOT}/w.test"; command chmod 770 "${SRVCTL_DOMAIN_LOG_ROOT}/w.test"
: > "$CALLS"
_domain_log_dir_ensure w.test web_w_test >/dev/null 2>&1; rc=$?
assert_eq "$rc" "1" "alan dizini 770: RED"
assert_eq "$(mode_of "${SRVCTL_DOMAIN_LOG_ROOT}/w.test")" "770" "mod 750'ye çekilmedi (sahiplenilmedi)"
assert_eq "$(grep -c '^chown\|^chmod' "$CALLS" | tr -d ' ')" "0" "chown/chmod çağrısı yok"
command chmod 757 "$SRVCTL_DOMAIN_LOG_ROOT"
_domain_log_dir_ensure w2.test web_w2_test >/dev/null 2>&1; assert_eq "$?" "1" "kök dizin diğer-yazılabilir: RED"
command chmod 751 "$SRVCTL_DOMAIN_LOG_ROOT"

echo "== yapısal: var olan dizin sahiplenilmeden önce doğrulanır =="
BODY="$(declare -f _domain_log_dir_ensure)"
pre="${BODY%%secure_dir*}"
assert_contains "$pre" "_dir_root_only" "secure_dir'den önce kök-yalnız doğrulaması"

test_summary
