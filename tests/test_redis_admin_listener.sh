#!/bin/bash
# SEC-W7B2-03: admin Redis parolası yalnız 127.0.0.1:6379'u dinleyen TEK süreç
# redis-server servisinin MainPID'i ise gönderilir (fail-closed). Taklitler: ss, systemctl, redis-cli.
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$(mktemp -d)"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/lib.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/core.sh"
# shellcheck disable=SC2329
log_action() { :; }

SS_OUT=""; MAINPID="0"; CLI_LOG="${WORK}/cli.log"
# shellcheck disable=SC2329
ss() { printf '%s' "$SS_OUT"; }
# shellcheck disable=SC2329
systemctl() {
    [[ "$1" == "show" && "$*" == *"MainPID"* ]] || return 0
    printf '%s\n' "$MAINPID"
}
# shellcheck disable=SC2329
redis-cli() {
    printf 'AUTH=%s ARGS=%s\n' "${REDISCLI_AUTH:-}" "$*" >> "$CLI_LOG"
    case "$*" in *"ACL LOAD"*) echo OK ;; *"INFO server"*) echo "redis_version:7.2.4" ;; esac
}
SRVCTL_CONF="${WORK}/srvctl.conf"; echo "REDIS_ADMIN_PASS=gizliParola123" > "$SRVCTL_CONF"

LINE_REDIS='LISTEN 0 511 127.0.0.1:6379 0.0.0.0:* users:(("redis-server",pid=612,fd=6))'
LINE_TENANT='LISTEN 0 128 127.0.0.1:6379 0.0.0.0:* users:(("php",pid=7777,fd=4))'

_reset() { : > "$CLI_LOG"; }
_sent() { grep -c 'gizliParola123' "$CLI_LOG" || true; }

echo "== doğrulanmış dinleyici =="
SS_OUT="$LINE_REDIS"; MAINPID=612
assert_ok _redis_listener_trusted
_reset; _redis_acl_load gizliParola123 >/dev/null 2>&1; rc=$?
assert_eq "$rc" "0" "ACL LOAD doğrulanmış dinleyicide çalışır"
assert_eq "$(_sent)" "1" "parola doğrulanmış dinleyiciye gitti"
_reset; out="$(_redis_version_pair)"
assert_eq "$out" "7 2" "sürüm okuma doğrulanmış dinleyicide çalışır"

echo "== kiracı portu bağlamış, Redis kapalı =="
SS_OUT="$LINE_TENANT"; MAINPID=0
_reset; _redis_acl_load gizliParola123 >/dev/null 2>&1; rc=$?
assert_eq "$rc" "1" "ACL LOAD REDDEDİLDİ"
assert_eq "$(_sent)" "0" "parola kiracı dinleyicisine GİTMEDİ"
_reset; out="$(_redis_version_pair 2>/dev/null)"; rc=$?
assert_eq "$rc" "1" "sürüm okuma REDDEDİLDİ"
assert_eq "$(_sent)" "0" "sürüm okumada parola kiracıya GİTMEDİ"

echo "== kiracı süreci Redis'in adını taşıyor ama MainPID değil =="
SS_OUT='LISTEN 0 128 127.0.0.1:6379 0.0.0.0:* users:(("redis-server",pid=7777,fd=4))'; MAINPID=612
_reset; _redis_acl_load gizliParola123 >/dev/null 2>&1; rc=$?
assert_eq "$rc" "1" "ad taklidi REDDEDİLDİ (karar MainPID ile)"
assert_eq "$(_sent)" "0" "parola gitmedi (ad taklidi)"

echo "== iki dinleyici (Redis ::1, kiracı 127.0.0.1) =="
SS_OUT="${LINE_REDIS}"$'\n'"${LINE_TENANT}"; MAINPID=612
_reset; _redis_acl_load gizliParola123 >/dev/null 2>&1; rc=$?
assert_eq "$rc" "1" "çoklu dinleyici REDDEDİLDİ"
assert_eq "$(_sent)" "0" "parola gitmedi (çoklu dinleyici)"

echo "== karma dinleyici: biri MainPID'e eşit pid'li, öbürü pid'siz =="
LINE_NOPID='LISTEN 0 128 0.0.0.0:6379 0.0.0.0:*'
SS_OUT="${LINE_REDIS}"$'\n'"${LINE_NOPID}"; MAINPID=612
_reset; _redis_acl_load gizliParola123 >/dev/null 2>&1; rc=$?
assert_eq "$rc" "1" "karma dinleyici (pid'li + pid'siz) REDDEDİLDİ"
assert_eq "$(_sent)" "0" "parola gitmedi (karma dinleyici)"
SS_OUT="${LINE_NOPID}"$'\n'"${LINE_REDIS}"
_reset; _redis_acl_load gizliParola123 >/dev/null 2>&1; rc=$?
assert_eq "$rc" "1" "karma dinleyici (pid'siz + pid'li) REDDEDİLDİ"
assert_eq "$(_sent)" "0" "parola gitmedi (karma dinleyici, ters sıra)"

echo "== dinleyici yok / ss yok / pid okunamıyor / MainPID geçersiz =="
SS_OUT=""; MAINPID=612
_reset; _redis_acl_load gizliParola123 >/dev/null 2>&1; rc=$?
assert_eq "$rc" "1" "dinleyici yok REDDEDİLDİ"
SS_OUT='LISTEN 0 511 127.0.0.1:6379 0.0.0.0:*'; MAINPID=612
_reset; _redis_acl_load gizliParola123 >/dev/null 2>&1; rc=$?
assert_eq "$rc" "1" "pid bilgisi olmayan dinleyici REDDEDİLDİ"
SS_OUT="$LINE_REDIS"; MAINPID="abc"
_reset; _redis_acl_load gizliParola123 >/dev/null 2>&1; rc=$?
assert_eq "$rc" "1" "MainPID sayı değil REDDEDİLDİ"
assert_eq "$(_sent)" "0" "parola gitmedi (geçersiz MainPID)"

echo "== parolasız ilk kurulum yolu etkilenmez =="
echo "" > "$SRVCTL_CONF"
SS_OUT=""; MAINPID=0
_reset; _redis_version_pair >/dev/null 2>&1
assert_eq "$(_sent)" "0" "parola yokken gönderilecek sır yok"

echo "== yedek: BGSAVE aynı kapıdan =="
body="$(grep -n '_redis_listener_trusted' "${REPO_ROOT}/lib/backup.sh" || true)"
assert_contains "$body" "_redis_listener_trusted" "backup BGSAVE admin parolasını doğrulamadan göndermiyor"

command rm -rf "$WORK"
test_summary
