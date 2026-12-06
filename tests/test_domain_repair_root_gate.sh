#!/bin/bash
# SEC-SV-05: 'domain repair' harden edilmemiş alanda (alan dizini kök-yalnız değil) hiçbir şeye dokunmadan
# reddedilir (FPM yeniden başlatılıp site düşürülmez, .credentials bağı izlenmez); REDIS_PREFIX
# '^[a-z0-9_]+:$' ile doğrulanır; _domain_write_credentials secure_file reddini yutmaz ve hedef bağı izlemez.
# Test ortamında kök yok: "kök-yalnız" = sahibi çalıştıran kullanıcı, grup/diğer yazamaz (_dir_root_only).
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SRVCTL_RATE_PROFILES="${REPO_ROOT}/conf/rate-profiles.conf"
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/repairgate.XXXXXX")"
export WEB_ROOT="${WORK}/www"
export SRVCTL_STATE_DIR="${WORK}/state"
export SRVCTL_FPM_DIR="${WORK}/fpm"
export SRVCTL_SYSTEMD_DIR="${WORK}/systemd"
export SRVCTL_PHP_POOL_DIR="${WORK}/pool"
mkdir -p "$WEB_ROOT" "$SRVCTL_STATE_DIR" "$SRVCTL_FPM_DIR" "$SRVCTL_SYSTEMD_DIR" "$SRVCTL_PHP_POOL_DIR"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/lib.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/core.sh"
SRVCTL_TEMPLATES="${REPO_ROOT}/templates"
# shellcheck disable=SC2329
log_action() { :; }
CALLS="${WORK}/calls.log"
# shellcheck disable=SC2329
mysql() { echo "mysql" >> "$CALLS"; }
# shellcheck disable=SC2329
systemctl() { echo "systemctl $*" >> "$CALLS"; }
# shellcheck disable=SC2329
redis-cli() { return 0; }
# shellcheck disable=SC2329
nginx() { return 0; }
# shellcheck disable=SC2329
id() { return 0; }
# shellcheck disable=SC2329
_redis_listener_trusted() { return 0; }
# shellcheck disable=SC2329
_redis_version_pair() { echo "7 2"; }
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/domain.sh"
repair_log_isolate
_domain_load_conf_lib() { return 0; }
_domain_repair_fm_step() { return 0; }

_mk() {
    local d="$1" mode="$2" sname
    sname="$(safe_name "$d")"
    mkdir -p "${WEB_ROOT}/${d}"
    _domain_write_credentials "$d" "${WEB_ROOT}/${d}" "web_${sname}" "8.3" "db_${sname}" "usr_${sname}" "dbpass1234" \
        "redis_${sname}" "redispass1234" "${3:-${sname}:}" >/dev/null 2>&1
    chmod "$mode" "${WEB_ROOT}/${d}"
}

echo "== alan dizini kök-yalnız değil (grup yazabilir) => repair REDDEDİLİR =="
_mk gate-open.test 775
CREDS_BEFORE="$(cat "${WEB_ROOT}/gate-open.test/.credentials")"
: > "$CALLS"
out="$( ( _domain_repair gate-open.test ) 2>&1 )"; rc=$?
assert_eq "$rc" "1" "repair sıfırdan farklı çıkar"
assert_contains "$out" "Onarım reddedildi" "net ret iletisi"
assert_contains "$out" "harden-fs gate-open.test --apply" "harden-fs yönlendirmesi"
assert_eq "$(cat "$CALLS")" "" "FPM/DB'ye hiç dokunulmadı (systemctl/mysql çağrısı yok)"
assert_eq "$(cat "${WEB_ROOT}/gate-open.test/.credentials")" "$CREDS_BEFORE" ".credentials DEĞİŞMEDİ"

echo "== diğer-yazılabilir ve sembolik bağ alan dizini de reddedilir =="
_mk gate-other.test 757
: > "$CALLS"
( _domain_repair gate-other.test ) >/dev/null 2>&1; assert_eq "$?" "1" "diğer-yazılabilir reddedildi"
assert_eq "$(cat "$CALLS")" "" "hiçbir işlem yapılmadı (diğer-yazılabilir)"
_mk gate-real.test 755
ln -s "${WEB_ROOT}/gate-real.test" "${WEB_ROOT}/gate-link.test"
: > "$CALLS"
( _domain_repair gate-link.test ) >/dev/null 2>&1; rc=$?
assert_eq "$rc" "1" "sembolik bağ alan dizini reddedildi"
assert_eq "$(cat "$CALLS")" "" "hiçbir işlem yapılmadı (bağ)"

echo "== kök-yalnız alan dizini kapıdan geçer =="
_mk gate-ok.test 755
: > "$CALLS"
out="$( ( _domain_repair gate-ok.test ) 2>&1 )"
assert_not_contains "$out" "Onarım reddedildi" "harden edilmiş alan reddedilmedi"
assert_contains "$(cat "$CALLS")" "systemctl" "onarım adımlarına geçildi"

echo "== --all: reddedilen alan listelenir, döngü sürer =="
out="$( ( _domain_repair --all ) 2>&1 )"; rc=$?
assert_eq "$rc" "1" "--all en az bir ret: 1"
assert_contains "$out" "gate-open.test" "reddedilen alan raporlandı"

echo "== REDIS_PREFIX doğrulaması =="
_mk gate-prefix.test 755 'x;touch /tmp/PWNED:'
( _domain_repair gate-prefix.test ) >/dev/null 2>&1
creds="$(cat "${WEB_ROOT}/gate-prefix.test/.credentials")"
assert_not_contains "$creds" "PWNED" "enjeksiyonlu önek .credentials'a geri YAZILMADI"
assert_contains "$creds" "REDIS_PREFIX=gate_prefix_test:" "önek kanonik değere döndü"
_mk gate-prefix2.test 755 'ozel_onek1:'
( _domain_repair gate-prefix2.test ) >/dev/null 2>&1
assert_contains "$(cat "${WEB_ROOT}/gate-prefix2.test/.credentials")" "REDIS_PREFIX=ozel_onek1:" "geçerli önek korunur"
_mk gate-prefix3.test 755 'BUYUK:'
( _domain_repair gate-prefix3.test ) >/dev/null 2>&1
assert_contains "$(cat "${WEB_ROOT}/gate-prefix3.test/.credentials")" "REDIS_PREFIX=gate_prefix3_test:" "büyük harfli önek reddedilir"

echo "== _domain_write_credentials: secure_file reddi yutulmaz =="
mkdir -p "${WEB_ROOT}/wc.test"
ln -s "${WORK}/kurban" "${WEB_ROOT}/wc.test/.credentials"
: > "${WORK}/kurban"
_domain_write_credentials wc.test "${WEB_ROOT}/wc.test" web_wc 8.3 db usr dbp ru rp "wc_test:" >/dev/null 2>&1; rc=$?
assert_eq "$rc" "1" "bağ => secure_file reddi => 1"
assert_eq "$(cat "${WORK}/kurban")" "" "bağın hedefi yazılmadı"

echo "== _domain_write_credentials: yazım bağı izlemez (kontrolden sonra takas) =="
command rm -f "${WEB_ROOT}/wc.test/.credentials"
# shellcheck disable=SC2329
secure_file() { ln -s "${WORK}/kurban" "$1"; return 0; }
_domain_write_credentials wc.test "${WEB_ROOT}/wc.test" web_wc 8.3 db usr dbp ru rp "wc_test:" >/dev/null 2>&1
assert_eq "$(cat "${WORK}/kurban")" "" "kontrol sonrası konan bağın hedefi YAZILMADI"
assert_eq "$([[ -L "${WEB_ROOT}/wc.test/.credentials" ]] && echo bag || echo dosya)" "dosya" ".credentials gerçek dosya olarak yerleşti"
assert_contains "$(cat "${WEB_ROOT}/wc.test/.credentials")" "REDIS_PREFIX=wc_test:" "içerik doğru"
assert_eq "$(_stat_mode "${WEB_ROOT}/wc.test/.credentials")" "600" "mod 0600"
assert_eq "$(find "${WEB_ROOT}/wc.test" -name '.credentials.*' | wc -l | tr -d ' ')" "0" "geçici dosya kalmadı"
# shellcheck disable=SC2329
secure_file() { return 1; }
command rm -f "${WEB_ROOT}/wc.test/.credentials"
_domain_write_credentials wc.test "${WEB_ROOT}/wc.test" web_wc 8.3 db usr dbp ru rp "wc_test:" >/dev/null 2>&1; rc=$?
assert_eq "$rc" "1" "secure_file başarısız => fonksiyon 1"
assert_eq "$([[ -e "${WEB_ROOT}/wc.test/.credentials" ]] && echo var || echo yok)" "yok" "dosya yazılmadı"

command rm -rf "$WORK"
test_summary
