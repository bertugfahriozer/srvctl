#!/bin/bash
# shellcheck disable=SC2016  # yapısal denetimler kaynak metinde LİTERAL ($ genişlemesiz) arar
# N2: _redis_acl_snapshot tüm alanların düz metin Redis parolalarını içeren users.acl kopyası yazar.
#  - kopya /tmp'e değil kök-yalnız durum dizinine (SRVCTL_STATE_DIR) açılır; dizin kök-yalnız değilse RED
#  - domain repair/add bölüm sonuna varmadan çıkarsa (error/exit) kopya YETİM kalmaz
#  - domain repair'in EXIT tuzağı normal bitişte temizlenir; domain add mevcut EXIT tuzağını (rollback) kullanır
# Taklitler: ss, systemctl, redis-cli, mysql ve sistem komutları (gerçek servise dokunulmaz).
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SRVCTL_RATE_PROFILES="${REPO_ROOT}/conf/rate-profiles.conf"
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/aclsnap.XXXXXX")"
export WEB_ROOT="${WORK}/www"
export SRVCTL_STATE_DIR="${WORK}/state"
export SRVCTL_FPM_DIR="${WORK}/fpm"
export SRVCTL_SYSTEMD_DIR="${WORK}/systemd"
export SRVCTL_PHP_POOL_DIR="${WORK}/pool"
export SRVCTL_REDIS_ACL_FILE="${WORK}/users.acl"
OTHER_TMP="${WORK}/baska-tmp"
mkdir -p "$WEB_ROOT" "$SRVCTL_STATE_DIR" "$SRVCTL_FPM_DIR" "$SRVCTL_SYSTEMD_DIR" "$SRVCTL_PHP_POOL_DIR" "$OTHER_TMP"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/lib.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/core.sh"
SRVCTL_TEMPLATES="${REPO_ROOT}/templates"
# shellcheck disable=SC2329
log_action() { :; }
WARNLOG="${WORK}/warn.log"
# shellcheck disable=SC2329
warn() { echo "WARN: $*" >> "$WARNLOG"; }

SS_OUT='LISTEN 0 511 127.0.0.1:6379 0.0.0.0:* users:(("redis-server",pid=612,fd=6))'; MAINPID=612
# shellcheck disable=SC2329
ss() { printf '%s' "$SS_OUT"; }
# shellcheck disable=SC2329
systemctl() {
    [[ "$1" == "show" && "$*" == *"MainPID"* ]] || return 0
    printf '%s\n' "$MAINPID"
}
# shellcheck disable=SC2329
redis-cli() { case "$*" in *"INFO server"*) echo "redis_version:7.2.4" ;; esac; }
SRVCTL_CONF="${WORK}/srvctl.conf"; echo "REDIS_ADMIN_PASS=gizliParola123" > "$SRVCTL_CONF"
printf 'user default off\nuser redis_a on >Eski ~a:*\n' > "$SRVCTL_REDIS_ACL_FILE"

_orphans() { find "$SRVCTL_STATE_DIR" -maxdepth 1 -name '.users.acl.*' | wc -l | tr -d ' '; }

echo "== kopya kök-yalnız durum dizininde, /tmp'te değil =="
snap="$(TMPDIR="$OTHER_TMP" _redis_acl_snapshot)"
assert_contains "$snap" "${SRVCTL_STATE_DIR}/.users.acl." "kopya SRVCTL_STATE_DIR altında"
assert_not_contains "$snap" "$OTHER_TMP" "kopya TMPDIR'de değil"
assert_eq "$(_stat_mode "$snap")" "600" "kopya 0600"
assert_eq "$(cat "$snap")" "$(cat "$SRVCTL_REDIS_ACL_FILE")" "kopya users.acl içeriği"
command rm -f "$snap"

echo "== durum dizini kök-yalnız değilse RED =="
chmod 775 "$SRVCTL_STATE_DIR"
out="$(_redis_acl_snapshot 2>/dev/null)"; rc=$?
assert_eq "$rc" "1" "grup-yazılabilir durum dizini => 1"
assert_eq "$out" "" "yol basılmadı"
assert_eq "$(_orphans)" "0" "hiç kopya açılmadı"
assert_contains "$(cat "$WARNLOG")" "kök-yalnız değil" "neden söylenir"
chmod 755 "$SRVCTL_STATE_DIR"
mv_target="${WORK}/state-gercek"
command cp -R "$SRVCTL_STATE_DIR" "$mv_target"
SAVED_STATE="$SRVCTL_STATE_DIR"
SRVCTL_STATE_DIR="${WORK}/state-bag"; ln -s "$mv_target" "$SRVCTL_STATE_DIR"
_redis_acl_snapshot >/dev/null 2>&1; assert_eq "$?" "1" "durum dizini sembolik bağ => 1"
SRVCTL_STATE_DIR="$SAVED_STATE"

echo "== domain repair: bölüm sonuna varmadan çıkış (exit/error) kopyayı YETİM bırakmaz =="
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
_redis_version_pair() { echo "7 2"; }
_domain_build_redis_acl_line() { printf 'user x on'; }
_domain_redis_ws_prepare() { :; }
_redis_acl_load_or_restore() { return 0; }
d="acl-snap.test"; sname="$(safe_name "$d")"
mkdir -p "${WEB_ROOT}/${d}"
_domain_write_credentials "$d" "${WEB_ROOT}/${d}" "web_${sname}" "8.3" "db_${sname}" "usr_${sname}" "dbpass1234" \
    "redis_${sname}" "redispass1234" "${sname}:" >/dev/null 2>&1
write_meta() { echo "kopya_var=$(_orphans)" >> "$CALLS"; exit 7; }
: > "$CALLS"
( _domain_repair "$d" ) >/dev/null 2>&1; rc=$?
assert_eq "$rc" "7" "repair ACL bölümünden sonra exit ile çıktı"
assert_contains "$(cat "$CALLS")" "kopya_var=1" "çıkış anında kopya vardı (test boş geçmiyor)"
assert_eq "$(_orphans)" "0" "çıkıştan sonra kopya SİLİNDİ"

echo "== domain repair: normal bitiş kopyayı siler ve EXIT tuzağını geri bırakmaz =="
write_meta() { return 0; }
( _domain_repair "$d" ) >/dev/null 2>&1
assert_eq "$(_orphans)" "0" "normal bitişte kopya yok"
trap - EXIT
_domain_repair "$d" >/dev/null 2>&1
assert_eq "$(_orphans)" "0" "doğrudan çağrıda da kopya yok"
assert_eq "$(trap -p EXIT)" "" "repair EXIT tuzağını sonlandırdı"

echo "== domain add: kopya mevcut EXIT tuzağında (rollback) silinir =="
text="$(<"${REPO_ROOT}/lib/domain.sh")"
rb="${text#*$'\n    _domain_add_rollback() {'}"
rb="${rb%%trap _domain_add_rollback EXIT*}"
assert_contains "$rb" 'rm -f -- "$acl_snap"' "rollback kopyayı siler"
pre_rm="${rb%%'rm -f -- "$acl_snap"'*}"
assert_not_contains "$pre_rm" '[[ -n "${domain:-}" ]] || return 0' "kopya silme, domain/base korumalı erken dönüşlerden ÖNCE"
assert_contains "$text" 'trap _domain_add_rollback EXIT' "add'in kendi EXIT tuzağı korundu (yeni tuzak eklenmedi)"
body="${text#*$'\n_domain_add() {'}"
stop=$'\n}'
body="${body%%"$stop"*}"
assert_eq "$(grep -c '^    trap [^-].* EXIT$' <<< "$body" | tr -d ' ')" "1" "domain add'de TEK EXIT tuzağı kurulur"

echo "== yapısal: /tmp'e mktemp yok =="
core="$(<"${REPO_ROOT}/lib/core.sh")"
fn="${core#*$'\n_redis_acl_snapshot() {'}"
fn="${fn%%"$stop"*}"
assert_contains "$fn" '_dir_root_only "$SRVCTL_STATE_DIR"' "kök-yalnız denetimi"
assert_not_contains "$fn" 'snap=$(mktemp)' "çıplak mktemp (TMPDIR//tmp) yok"

command rm -rf "$WORK"
test_summary
