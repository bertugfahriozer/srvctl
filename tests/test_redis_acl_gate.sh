#!/bin/bash
# SEC-SV-06 (dinleyici + ACL disk sırası) ve SEC-W7A-04 (canlı ACL'den 'default' kapalı doğrulaması):
#  - _redis_listener_trusted yalnız redis-cli'nin bağlandığı adresleri sayar (127.0.0.2'deki kiracı hizmeti kesemez)
#  - _redis_acl_gate güvenilmezse domain repair users.acl'e HİÇ dokunmaz (sürüm okuma/ACL satırı üretimi çağrılmaz)
#  - ACL LOAD başarısızsa users.acl yük öncesi kopyasına döner
#  - _redis_default_user_off canlı ACL'i (ACL GETUSER default) okur
# Taklitler: ss, systemctl, redis-cli (gerçek servise dokunulmaz).
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SRVCTL_RATE_PROFILES="${REPO_ROOT}/conf/rate-profiles.conf"
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/aclgate.XXXXXX")"
export WEB_ROOT="${WORK}/www"
export SRVCTL_STATE_DIR="${WORK}/state"
export SRVCTL_FPM_DIR="${WORK}/fpm"
export SRVCTL_SYSTEMD_DIR="${WORK}/systemd"
export SRVCTL_PHP_POOL_DIR="${WORK}/pool"
export SRVCTL_REDIS_ACL_FILE="${WORK}/users.acl"
mkdir -p "$WEB_ROOT" "$SRVCTL_STATE_DIR" "$SRVCTL_FPM_DIR" "$SRVCTL_SYSTEMD_DIR" "$SRVCTL_PHP_POOL_DIR"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/lib.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/core.sh"
SRVCTL_TEMPLATES="${REPO_ROOT}/templates"
# shellcheck disable=SC2329
log_action() { :; }

SS_OUT=""; MAINPID="0"; CLI_LOG="${WORK}/cli.log"; LOAD_REPLY="OK"; GETUSER_REPLY=""
# shellcheck disable=SC2329
ss() { printf '%s' "$SS_OUT"; }
# shellcheck disable=SC2329
systemctl() {
    [[ "$1" == "show" && "$*" == *"MainPID"* ]] || return 0
    printf '%s\n' "$MAINPID"
}
# shellcheck disable=SC2329
redis-cli() {
    printf '%s\n' "$*" >> "$CLI_LOG"
    case "$*" in
        *"ACL LOAD"*) printf '%s\n' "$LOAD_REPLY" ;;
        *"ACL GETUSER default"*) printf '%s' "$GETUSER_REPLY" ;;
        *"INFO server"*) echo "redis_version:7.2.4" ;;
    esac
}
SRVCTL_CONF="${WORK}/srvctl.conf"; echo "REDIS_ADMIN_PASS=gizliParola123" > "$SRVCTL_CONF"

LINE_REDIS='LISTEN 0 511 127.0.0.1:6379 0.0.0.0:* users:(("redis-server",pid=612,fd=6))'
SS_OUT="$LINE_REDIS"; MAINPID=612

echo "== dinleyici kontrolü yalnız redis-cli'nin bağlandığı adreslere bakar =="
SS_OUT="${LINE_REDIS}"$'\n''LISTEN 0 128 127.0.0.2:6379 0.0.0.0:* users:(("php",pid=7777,fd=4))'
assert_ok _redis_listener_trusted
SS_OUT="${LINE_REDIS}"$'\n''LISTEN 0 128 [::1]:6379 [::]:* users:(("php",pid=7777,fd=4))'
assert_ok _redis_listener_trusted
SS_OUT="${LINE_REDIS}"$'\n''LISTEN 0 128 0.0.0.0:6379 0.0.0.0:* users:(("php",pid=7777,fd=4))'
assert_fail _redis_listener_trusted
SS_OUT="${LINE_REDIS}"$'\n''LISTEN 0 128 127.0.0.1:6379 0.0.0.0:* users:(("php",pid=7777,fd=4))'
assert_fail _redis_listener_trusted
SS_OUT='LISTEN 0 128 127.0.0.2:6379 0.0.0.0:* users:(("php",pid=7777,fd=4))'; MAINPID=0
assert_fail _redis_listener_trusted
SS_OUT="$LINE_REDIS"; MAINPID=612

echo "== _redis_acl_gate =="
assert_ok _redis_acl_gate
SS_OUT='LISTEN 0 128 127.0.0.1:6379 0.0.0.0:* users:(("php",pid=7777,fd=4))'
assert_fail _redis_acl_gate
echo "" > "$SRVCTL_CONF"
assert_ok _redis_acl_gate
echo "REDIS_ADMIN_PASS=gizliParola123" > "$SRVCTL_CONF"
SS_OUT="$LINE_REDIS"

echo "== kopya + ACL LOAD başarısızlığında geri yükleme =="
printf 'user default off\nuser redis_a on >Eski ~a:*\n' > "$SRVCTL_REDIS_ACL_FILE"
ONCE="$(cat "$SRVCTL_REDIS_ACL_FILE")"
snap="$(_redis_acl_snapshot)"
assert_eq "$([[ -n "$snap" && -f "$snap" ]] && echo var || echo yok)" "var" "kopya alındı"
assert_eq "$(cat "$snap")" "$ONCE" "kopya yük öncesi içerik"
assert_eq "$(_stat_mode "$snap")" "600" "kopya 0600"
printf 'user redis_a on >ZAYIF ~* +@all\n' > "$SRVCTL_REDIS_ACL_FILE"
LOAD_REPLY="ERR Syntax error"
_redis_acl_load_or_restore gizliParola123 "$snap" >/dev/null 2>&1; rc=$?
assert_eq "$rc" "1" "ACL LOAD başarısız => 1"
assert_eq "$(cat "$SRVCTL_REDIS_ACL_FILE")" "$ONCE" "users.acl önceki kopyasına döndü"
assert_eq "$([[ -e "$snap" ]] && echo var || echo yok)" "yok" "kopya silindi (sır kalıntısı yok)"

snap="$(_redis_acl_snapshot)"
printf 'user redis_a on >YENI ~a:*\n' > "$SRVCTL_REDIS_ACL_FILE"
LOAD_REPLY="OK"
_redis_acl_load_or_restore gizliParola123 "$snap" >/dev/null 2>&1; rc=$?
assert_eq "$rc" "0" "ACL LOAD başarılı => 0"
assert_contains "$(cat "$SRVCTL_REDIS_ACL_FILE")" ">YENI" "başarıda yeni içerik KORUNDU"
assert_eq "$([[ -e "$snap" ]] && echo var || echo yok)" "yok" "kopya silindi (başarı)"

snap="$(_redis_acl_snapshot)"
printf 'user redis_a on >YENI2 ~a:*\n' > "$SRVCTL_REDIS_ACL_FILE"
SS_OUT='LISTEN 0 128 127.0.0.1:6379 0.0.0.0:* users:(("php",pid=7777,fd=4))'
: > "$CLI_LOG"
_redis_acl_load_or_restore gizliParola123 "$snap" >/dev/null 2>&1; rc=$?
assert_eq "$rc" "1" "güvenilmez dinleyici => ACL LOAD reddi => 1"
assert_not_contains "$(cat "$SRVCTL_REDIS_ACL_FILE")" "YENI2" "güvenilmez dinleyicide de dosya geri yüklendi"
SS_OUT="$LINE_REDIS"
echo "" > "$SRVCTL_CONF"
assert_eq "$(_redis_acl_snapshot)" "" "admin parolası yoksa kopya alınmaz (ACL LOAD yok)"
echo "REDIS_ADMIN_PASS=gizliParola123" > "$SRVCTL_CONF"
command rm -f "$SRVCTL_REDIS_ACL_FILE"
assert_eq "$(_redis_acl_snapshot)" "" "users.acl yoksa kopya yok"

echo "== _redis_default_user_off: canlı ACL =="
GETUSER_REPLY=$'flags\noff\nsanitize-payload\npasswords\ncommands\n-@all\n'
_redis_default_user_off; assert_eq "$?" "0" "flags off => 0"
GETUSER_REPLY=$'flags\non\nnopass\nsanitize-payload\npasswords\ncommands\n+@all\n'
_redis_default_user_off; assert_eq "$?" "1" "flags on => 1 (AÇIK)"
GETUSER_REPLY=$'flags\r\n"off"\r\n'
_redis_default_user_off; assert_eq "$?" "0" "CRLF/tırnaklı yanıt çözülür"
GETUSER_REPLY=$'passwords\ncommands\n-@all\n'
_redis_default_user_off; assert_eq "$?" "2" "flags yok => doğrulanamadı"
GETUSER_REPLY=""
_redis_default_user_off; assert_eq "$?" "2" "boş yanıt => doğrulanamadı"
GETUSER_REPLY=$'flags\noff\n'
SS_OUT='LISTEN 0 128 127.0.0.1:6379 0.0.0.0:* users:(("php",pid=7777,fd=4))'
: > "$CLI_LOG"
_redis_default_user_off; assert_eq "$?" "2" "güvenilmez dinleyici => 2"
assert_eq "$(grep -c 'GETUSER' "$CLI_LOG" || true)" "0" "güvenilmez dinleyiciye sorgu gitmedi"
SS_OUT="$LINE_REDIS"
echo "" > "$SRVCTL_CONF"
_redis_default_user_off; assert_eq "$?" "2" "admin parolası yok => 2"
echo "REDIS_ADMIN_PASS=gizliParola123" > "$SRVCTL_CONF"

echo "== domain repair: güvenilmez dinleyicide users.acl'e HİÇ dokunulmaz =="
mysql() { return 0; }
certbot() { return 0; }
nginx() { return 0; }
aa-disable() { return 0; }
userdel() { return 0; }
groupdel() { return 0; }
id() { return 0; }
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/domain.sh"
repair_log_isolate
_domain_load_conf_lib() { return 0; }
_domain_repair_fm_step() { return 0; }
CALLS="${WORK}/calls.log"
_redis_version_pair() { echo "_redis_version_pair" >> "$CALLS"; echo "7 2"; }
_domain_build_redis_acl_line() { echo "build_acl_line" >> "$CALLS"; printf 'user x on'; }
_domain_redis_ws_prepare() { echo "ws_prepare" >> "$CALLS"; }
_redis_acl_load_or_restore() {
    echo "load_or_restore snap_var=$([[ -f "${2:-}" ]] && echo evet || echo hayir)" >> "$CALLS"
    return 1
}
d="acl-gate.test"; sname="$(safe_name "$d")"
mkdir -p "${WEB_ROOT}/${d}"
_domain_write_credentials "$d" "${WEB_ROOT}/${d}" "web_${sname}" "8.3" "db_${sname}" "usr_${sname}" "dbpass1234" \
    "redis_${sname}" "redispass1234" "${sname}:" >/dev/null 2>&1
printf 'user default off\nuser redis_%s on >Eski ~x:*\n' "$sname" > "$SRVCTL_REDIS_ACL_FILE"
ACL_BEFORE="$(cat "$SRVCTL_REDIS_ACL_FILE")"

: > "$CALLS"
SS_OUT='LISTEN 0 128 127.0.0.1:6379 0.0.0.0:* users:(("php",pid=7777,fd=4))'
out="$(_domain_repair "$d" 2>&1)"; rc=$?
assert_eq "$rc" "1" "güvenilmez dinleyici: repair başarısız sayılır"
assert_contains "$out" "Redis ACL adımı ATLANDI" "operatör uyarıldı"
assert_not_contains "$(cat "$CALLS")" "_redis_version_pair" "sürüm okunmadı (kiracıya sorulmadı)"
assert_not_contains "$(cat "$CALLS")" "build_acl_line" "ACL satırı üretilmedi"
assert_not_contains "$(cat "$CALLS")" "ws_prepare" "pano kimliği hazırlanmadı"
assert_not_contains "$(cat "$CALLS")" "load_or_restore" "ACL LOAD denenmedi"
assert_eq "$(cat "$SRVCTL_REDIS_ACL_FILE")" "$ACL_BEFORE" "users.acl BAYTI BAYTINA aynı"

echo "== domain repair: güvenilir dinleyici, ACL LOAD kopyayla çağrılır =="
SS_OUT="$LINE_REDIS"
: > "$CALLS"
out="$(_domain_repair "$d" 2>&1)"; rc=$?
assert_eq "$rc" "1" "ACL LOAD başarısız: repair başarısız sayılır"
assert_contains "$(cat "$CALLS")" "load_or_restore snap_var=evet" "ACL LOAD, users.acl kopyasıyla çağrıldı"
assert_contains "$(cat "$CALLS")" "build_acl_line" "ACL satırı güvenilir dinleyicide üretildi"
assert_eq "$(cat "$SRVCTL_REDIS_ACL_FILE")" "$ACL_BEFORE" "kopya, çağrı anındaki dosya içeriğini yansıtır"

echo "== domain repair: users.acl kopyası alınamazsa geri yükleme imkânsız => dosyaya HİÇ dokunulmaz =="
_redis_acl_snapshot() { return 1; }
: > "$CALLS"
out="$(_domain_repair "$d" 2>&1)"; rc=$?
assert_eq "$rc" "1" "kopya alınamadı: repair başarısız sayılır"
assert_contains "$out" "Redis ACL adımı ATLANDI" "kopya alınamadı: operatör uyarıldı"
assert_not_contains "$(cat "$CALLS")" "build_acl_line" "kopya yokken ACL satırı üretilmedi"
assert_not_contains "$(cat "$CALLS")" "load_or_restore" "kopya yokken ACL LOAD denenmedi"
assert_eq "$(cat "$SRVCTL_REDIS_ACL_FILE")" "$ACL_BEFORE" "kopya yokken users.acl BAYTI BAYTINA aynı"

echo "== domain add: aynı kapı, kapı ACL dosyasına dokunmadan ÖNCE =="
text="$(<"${REPO_ROOT}/lib/domain.sh")"
body="${text#*$'\n_domain_add() {'}"
stop=$'\n}'
body="${body%%"$stop"*}"
gate_pos="${body%%_redis_acl_gate*}"
ver_pos="${body%%_redis_version_pair*}"
assert_contains "$body" "_redis_acl_gate" "domain add kapıyı çağırıyor"
assert_eq "$([[ ${#gate_pos} -lt ${#ver_pos} ]] && echo evet || echo hayir)" "evet" "kapı sürüm okumadan ve ACL yazımından ÖNCE"
# shellcheck disable=SC2016  # aranan metin değişken genişlemesi olmadan LİTERAL
assert_contains "$body" '_redis_acl_load_or_restore "$redis_admin_pass" "$acl_snap"' "ACL LOAD başarısızlığında geri yükleme bağlı"

command rm -rf "$WORK"
test_summary
