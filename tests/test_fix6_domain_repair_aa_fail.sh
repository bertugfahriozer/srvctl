#!/bin/bash
# fix6 karar 5: 'domain repair'de AppArmor profilleri yüklenemezse FPM adımı (durdur / pool-unit üret / başlat) ATLANIR;
# FPM eski hâliyle çalışmaya devam eder, repair başarısız döner (repair_failed), ileti net.
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SRVCTL_RATE_PROFILES="${REPO_ROOT}/conf/rate-profiles.conf"
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
WORK="$(mktemp -d)"
export WEB_ROOT="${WORK}/www" SRVCTL_STATE_DIR="${WORK}/state" SRVCTL_LOCK_DIR="${WORK}/lock"
export SRVCTL_DOMAIN_LOG_ROOT="${WORK}/varlog"
export SITES_AVAILABLE="${WORK}/sites" SRVCTL_NGINX_CUSTOM_DIR="${WORK}/custom.d" SRVCTL_LOGROTATE_DIR="${WORK}/logrotate.d"
export SRVCTL_FPM_DIR="${WORK}/fpm" SRVCTL_SYSTEMD_DIR="${WORK}/systemd" SRVCTL_PHP_POOL_DIR="${WORK}/pool.d"
mkdir -p "$WEB_ROOT" "$SRVCTL_STATE_DIR" "$SRVCTL_LOCK_DIR" "$SITES_AVAILABLE" "$SRVCTL_NGINX_CUSTOM_DIR" \
    "$SRVCTL_LOGROTATE_DIR" "$SRVCTL_FPM_DIR" "$SRVCTL_SYSTEMD_DIR" "$SRVCTL_PHP_POOL_DIR"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/lib.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/core.sh"
SRVCTL_TEMPLATES="${REPO_ROOT}/templates"
REDIS_REQUIRE_DEFAULT_OFF=false

CALLS="${WORK}/calls.log"; : > "$CALLS"
# shellcheck disable=SC2329
log_action() { :; }
# shellcheck disable=SC2329
mysql() { return 0; }
# shellcheck disable=SC2329
redis-cli() { return 0; }
# shellcheck disable=SC2329
_redis_listener_trusted() { return 0; }
# shellcheck disable=SC2329
id() { return 0; }
# shellcheck disable=SC2329
systemctl() { printf 'systemctl %s\n' "$*" >> "$CALLS"; return 0; }
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/domain.sh"

# shellcheck disable=SC2329
_domain_log_dir_ensure() { return 0; }
# shellcheck disable=SC2329
_domain_repair_log_paths() { return 0; }
# shellcheck disable=SC2329
_domain_repair_fix_docroot() { :; }
# shellcheck disable=SC2329
_domain_repair_lock_dir() { :; }
# shellcheck disable=SC2329
_apply_chroot_php_deps() { :; }
# shellcheck disable=SC2329
_chroot_bootid_ensure() { :; }
_domain_load_conf_lib() { return 0; }
_domain_repair_fm_step() { return 0; }
# shellcheck disable=SC2329
_domain_render_apparmor_profiles() { echo "apparmor_parser $1" >> "$CALLS"; [[ -z "${AA_FAIL:-}" ]]; }
# shellcheck disable=SC2329
_domain_render_fpm_unit() { echo "FPMRENDER" >> "$CALLS"; }
# shellcheck disable=SC2329
_domain_activate_fpm_unit() { echo "ACTIVATE $1" >> "$CALLS"; }
cnt() { grep -c -- "$1" "$CALLS" || true; }
_setup_domain() {
    local domain="$1" sname
    sname=$(safe_name "$domain")
    mkdir -p "${WEB_ROOT}/${domain}" "${SRVCTL_DOMAIN_LOG_ROOT}/${domain}"
    chmod 750 "${SRVCTL_DOMAIN_LOG_ROOT}/${domain}"
    _domain_write_credentials "$domain" "${WEB_ROOT}/${domain}" "web_${sname}" "8.3" \
        "db_${sname}" "usr_${sname}" "cleanpassdb1234" \
        "redis_${sname}" "cleanpassredis1234" "${sname}:"
}

dI="iso.aafail.test"; snI="$(safe_name "$dI")"
_setup_domain "$dI"
printf 'listen = /run/php/php8.3-fpm-%s.sock\n' "$snI" > "${SRVCTL_FPM_DIR}/${snI}.conf"
BEFORE_I="$(cat "${SRVCTL_FPM_DIR}/${snI}.conf")"

echo "== kontrol: profil yüklenir => FPM adımı koşar =="
: > "$CALLS"
out="$(_domain_repair "$dI" 2>&1)"; rc=$?
assert_eq "$rc" "0" "profil tamam: repair başarılı"
assert_eq "$(cnt "^systemctl stop srvctl-fpm-")" "1" "FPM durduruldu (normal akış)"
assert_eq "$(cnt "^FPMRENDER")" "1" "pool/unit üretildi"
assert_eq "$(cnt "^ACTIVATE")" "1" "birim etkinleştirildi"

echo "== izole FPM: profil yüklenemez => FPM adımı ATLANIR =="
: > "$CALLS"
out="$(AA_FAIL=1 _domain_repair "$dI" 2>&1)"; rc=$?
assert_eq "$([[ $rc -ne 0 ]] && echo sifirdan-farkli || echo sifir)" "sifirdan-farkli" "repair sıfırdan farklı döner (repair_failed)"
assert_eq "$(cnt "^systemctl stop srvctl-fpm-")" "0" "FPM durdurulmadı"
assert_eq "$(cnt "^FPMRENDER")" "0" "pool/unit yeniden üretilmedi"
assert_eq "$(cnt "^ACTIVATE")" "0" "birim etkinleştirilmedi/başlatılmadı"
assert_eq "$(cnt "^systemctl .*php8.3-fpm")" "0" "paylaşılan FPM'e dokunulmadı"
assert_eq "$(cat "${SRVCTL_FPM_DIR}/${snI}.conf")" "$BEFORE_I" "FPM konfigi eski hâlinde"
assert_contains "$out" "FPM adımı ATLANDI" "net ileti: FPM adımı atlandı"
assert_contains "$out" "eski hâliyle çalışmaya devam" "net ileti: FPM eski hâliyle çalışıyor"
assert_not_contains "$out" "Domain onarıldı:" "başarı iletisi basılmadı"
assert_contains "$out" "Domain KISMEN onarıldı" "kısmi onarım iletisi"

echo "== paylaşılan FPM: profil yüklenemez => pool üretilmez, FPM yeniden başlatılmaz =="
dS="shr.aafail.test"; snS="$(safe_name "$dS")"
_setup_domain "$dS"
: > "$CALLS"
out="$(AA_FAIL=1 _domain_repair "$dS" 2>&1)"; rc=$?
assert_eq "$([[ $rc -ne 0 ]] && echo sifirdan-farkli || echo sifir)" "sifirdan-farkli" "paylaşılan: repair sıfırdan farklı"
assert_eq "$(cnt "^systemctl restart php8.3-fpm")" "0" "paylaşılan FPM yeniden başlatılmadı"
assert_eq "$([[ -e "${SRVCTL_PHP_POOL_DIR}/${snS}.conf" ]] && echo var || echo yok)" "yok" "pool dosyası yazılmadı"
: > "$CALLS"
out="$(_domain_repair "$dS" 2>&1)"; rc=$?
assert_eq "$(cnt "^systemctl restart php8.3-fpm")" "1" "kontrol: profil tamamken paylaşılan FPM yeniden başlatılır"
assert_eq "$([[ -e "${SRVCTL_PHP_POOL_DIR}/${snS}.conf" ]] && echo var || echo yok)" "var" "kontrol: pool dosyası yazıldı"

test_summary
