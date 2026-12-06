#!/bin/bash
# fix5 (O2): _check_log_paths — kök günlük yönergesi kiracı ağacını gösteriyorsa FAIL
# (+ 'domain repair' önerisi), düzeltilmişse PASS, logrotate dosyası yoksa WARN.
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export WEB_ROOT="/var/www"
W="$(mktemp -d)"
export SITES_AVAILABLE="${W}/sites"
export SRVCTL_FPM_DIR="${W}/fpm"
export SRVCTL_PHP_ETC="${W}/php"
export SRVCTL_LOGROTATE_DIR="${W}/lr"
mkdir -p "$SITES_AVAILABLE" "$SRVCTL_FPM_DIR" "${SRVCTL_PHP_ETC}/8.4/fpm/pool.d" "$SRVCTL_LOGROTATE_DIR"
source "${REPO_ROOT}/tests/lib.sh"
source "${REPO_ROOT}/lib/core.sh"
source "${REPO_ROOT}/lib/security.sh"

D="example.com"; S="example_com"
RES=""
_p() { RES+="PASS:$1"$'\n'; }
_f() { RES+="FAIL:$1"$'\n'; }
_w() { RES+="WARN:$1"$'\n'; }
_run() { RES=""; _check_log_paths _p _f _w "$D" "$S" 8.4; }
_reset() {
    : > "${SITES_AVAILABLE}/${D}.conf"; : > "${SRVCTL_FPM_DIR}/${S}.conf"
    : > "${SRVCTL_PHP_ETC}/8.4/fpm/pool.d/${S}.conf"; : > "${SRVCTL_LOGROTATE_DIR}/srvctl-${S}"
}
_good_vhost() { printf '    access_log /var/log/srvctl/%s/access.log security;\n    error_log  /var/log/srvctl/%s/error.log warn;\n        access_log off;\n' "$D" "$D" > "${SITES_AVAILABLE}/${D}.conf"; }

echo "== düzeltilmiş alan: PASS, FAIL/WARN yok =="
_reset; _good_vhost
printf 'error_log = /var/log/srvctl/%s/php-fpm-master.log\naccess.log = /var/log/srvctl/%s/php-access.log\nslowlog = /var/log/srvctl/%s/php-slow.log\n' "$D" "$D" "$D" > "${SRVCTL_FPM_DIR}/${S}.conf"
_run
assert_contains "$RES" "PASS:" "PASS"
assert_not_contains "$RES" "FAIL:" "FAIL yok"
assert_not_contains "$RES" "WARN:" "WARN yok"

echo "== vhost eski yolda: FAIL + repair önerisi =="
_reset; _good_vhost
printf '    access_log /var/www/%s/logs/access.log security;\n' "$D" > "${SITES_AVAILABLE}/${D}.conf"
_run
assert_contains "$RES" "FAIL:" "vhost access_log kiracı ağacında"
assert_contains "$RES" "kök günlükleri kiracı ağacını gösteriyor" "açıklayıcı ileti"
assert_not_contains "$RES" "GUV3-02" "iç iş kimliği iletide yok"
assert_contains "$RES" "srvctl domain repair ${D}" "repair önerisi"

echo "== vhost error_log eski yolda: FAIL =="
_reset; _good_vhost
printf '    error_log  /var/www/%s/logs/error.log warn;\n' "$D" > "${SITES_AVAILABLE}/${D}.conf"
_run
assert_contains "$RES" "FAIL:" "vhost error_log kiracı ağacında"

echo "== FPM konfiginde eski yol (her üç yönerge): FAIL =="
for key in "error_log = " "access.log = " "slowlog = "; do
    _reset; _good_vhost
    printf '%s/var/www/%s/logs/x.log\n' "$key" "$D" > "${SRVCTL_FPM_DIR}/${S}.conf"
    _run
    assert_contains "$RES" "FAIL:" "izole FPM konfig: ${key%% *}"
done

echo "== paylaşılan havuzda eski yol: FAIL =="
_reset; _good_vhost
printf 'slowlog = /var/www/%s/logs/php-slow.log\n' "$D" > "${SRVCTL_PHP_ETC}/8.4/fpm/pool.d/${S}.conf"
_run
assert_contains "$RES" "FAIL:" "paylaşılan havuz slowlog"

echo "== W'nin /logs/ php_admin_value satırı FAIL üretmez =="
_reset; _good_vhost
printf 'php_admin_value[error_log] = /logs/php-error.log\n' > "${SRVCTL_FPM_DIR}/${S}.conf"
_run
assert_not_contains "$RES" "FAIL:" "chroot-içi W günlüğü sorun değil"

echo "== logrotate dosyası yok: WARN =="
_reset; _good_vhost
command rm -f "${SRVCTL_LOGROTATE_DIR}/srvctl-${S}"
_run
assert_contains "$RES" "WARN:" "logrotate yok: WARN"
assert_not_contains "$RES" "FAIL:" "yalnız WARN"

echo "== _security_audit alan döngüsü _check_log_paths'i çağırır =="
AUDIT_BODY="$(declare -f _security_audit)"
# shellcheck disable=SC2016
CALL='_check_log_paths _pass _fail _warn_result "$domain" "$sname" "$php_ver"'
assert_contains "$AUDIT_BODY" "$CALL" "audit bağlantısı"

command rm -rf "$W"
test_summary
