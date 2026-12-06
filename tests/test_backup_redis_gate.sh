#!/bin/bash
# SEC-W7B2-03: `backup run` BGSAVE adımı admin parolasını yalnız doğrulanmış
# Redis dinleyicisine gönderir. Kapının MANTIĞI davranışsal ölçülür (taklit
# ss/systemctl/redis-cli; gerçek _redis_listener_trusted): güvenilmez dinleyicide
# ve parolasızken redis-cli çağrılmaz, güvenilirde BGSAVE parolayla gider.
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$(mktemp -d)"
export WEB_ROOT="${WORK}/www"; mkdir -p "$WEB_ROOT"
export BACKUP_DIR="${WORK}/backups"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/lib.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/core.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/backup.sh"
BACKUP_RETENTION_DAYS=30
# shellcheck disable=SC2329
log_action() { :; }
# shellcheck disable=SC2329
sleep() { :; }
# shellcheck disable=SC2329
mysql() { return 0; }
# shellcheck disable=SC2329
_backup_free_mb() { echo 999999; }
# shellcheck disable=SC2329
_backup_configs_tar_no_secrets() { : > "$1"; }

SS_OUT=""; MAINPID="0"; CLI_LOG="${WORK}/cli.log"
# shellcheck disable=SC2329
ss() { printf '%s' "$SS_OUT"; }
# shellcheck disable=SC2329
systemctl() {
    [[ "$1" == "show" && "$*" == *"MainPID"* ]] || return 0
    printf '%s\n' "$MAINPID"
}
# shellcheck disable=SC2329
redis-cli() { printf 'AUTH=%s ARGS=%s\n' "${REDISCLI_AUTH:-}" "$*" >> "$CLI_LOG"; }
SRVCTL_CONF="${WORK}/srvctl.conf"

LINE_REDIS='LISTEN 0 511 127.0.0.1:6379 0.0.0.0:* users:(("redis-server",pid=612,fd=6))'
LINE_TENANT='LISTEN 0 128 127.0.0.1:6379 0.0.0.0:* users:(("php",pid=7777,fd=4))'

# shellcheck disable=SC2329
cp() {
    if [[ "$1" == /var/lib/redis/dump.rdb ]]; then
        [[ -n "${DUMP_PRESENT:-}" ]] && echo rdb > "$2"
    else
        command cp "$@"
    fi
}
DUMP_PRESENT=1
_run() { : > "$CLI_LOG"; _backup_run "" > "${WORK}/run.out" 2>&1; }
_bgsave() { grep -c 'BGSAVE' "$CLI_LOG" || true; }
_leak() { grep -c 'gizliParola123' "$CLI_LOG" || true; }

echo "== güvenilir dinleyici + parola: BGSAVE parolayla gider =="
echo "REDIS_ADMIN_PASS=gizliParola123" > "$SRVCTL_CONF"
SS_OUT="$LINE_REDIS"; MAINPID=612
_run
assert_eq "$(_bgsave)" "1" "güvenilir dinleyicide BGSAVE çağrıldı"
assert_eq "$(_leak)" "1" "admin parolası güvenilir dinleyiciye gitti"
assert_contains "$(cat "$CLI_LOG")" "--user admin" "admin kullanıcısıyla"
assert_contains "$(cat "${WORK}/run.out")" "Redis yedeklendi" "BGSAVE yapıldı: 'Redis yedeklendi'"

echo "== güvenilmez dinleyici (kiracı portu bağlamış): parola GİTMEZ =="
SS_OUT="$LINE_TENANT"; MAINPID=0
_run
assert_eq "$(_bgsave)" "0" "kiracı dinleyicisine BGSAVE gönderilmedi"
assert_eq "$(_leak)" "0" "parola kiracıya GİTMEDİ"
assert_not_contains "$(cat "${WORK}/run.out")" "Redis yedeklendi" "BGSAVE atlandı: 'Redis yedeklendi' BASILMAZ"
assert_contains "$(cat "${WORK}/run.out")" "BGSAVE yapılamadı" "dürüst ileti: eski dump.rdb kopyalandı"
DUMP_PRESENT=""
command rm -rf "$BACKUP_DIR"
_run
assert_contains "$(cat "${WORK}/run.out")" "Redis yedeği ALINAMADI" "BGSAVE yok ve dump.rdb yok: yedek ALINAMADI"
assert_not_contains "$(cat "${WORK}/run.out")" "Redis yedeklendi" "yedek yokken 'Redis yedeklendi' BASILMAZ"
DUMP_PRESENT=1

echo "== ad taklidi (redis-server adı, MainPID değil): parola GİTMEZ =="
SS_OUT='LISTEN 0 128 127.0.0.1:6379 0.0.0.0:* users:(("redis-server",pid=7777,fd=4))'; MAINPID=612
_run
assert_eq "$(_leak)" "0" "ad taklidinde parola gitmedi"

echo "== dinleyici yok: parola GİTMEZ =="
SS_OUT=""; MAINPID=612
_run
assert_eq "$(_leak)" "0" "dinleyici yokken parola gitmedi"

echo "== güvenilir dinleyici ama parola yok: BGSAVE hiç çağrılmaz =="
echo "" > "$SRVCTL_CONF"
SS_OUT="$LINE_REDIS"; MAINPID=612
_run
assert_eq "$(_bgsave)" "0" "parolasızken redis-cli çağrılmadı"

command rm -rf "$WORK"
test_summary
