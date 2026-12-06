#!/bin/bash
# fix5 GUV3-02 statik kilit: kökün açtığı günlükler (nginx access/error, FPM master/access/slow)
# kiracı ağacını (WEB_ROOT) göstermez; W'nin kendi günlükleri /logs/ (chroot) kalır.
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WEB_ROOT="$(mktemp -d)"
export WEB_ROOT
source "${REPO_ROOT}/tests/lib.sh"
T="${REPO_ROOT}/templates"

# Şablon satırı kalıbına uyan satırları yaz (yoksa boş).
_lines() { grep -E "$1" "${@:2}" 2>/dev/null || true; }

echo "== nginx: access_log/error_log kiracı ağacında değil =="
for f in vhost.conf.tpl vhost-ssl.conf.tpl; do
    L="$(_lines '^[[:space:]]*(access_log|error_log)[[:space:]]' "${T}/nginx/${f}" | grep -v 'access_log off;')"
    assert_eq "$([[ -n "$L" ]] && echo var || echo yok)" "var" "${f}: günlük yönergeleri var"
    assert_not_contains "$L" "{{WEB_ROOT}}" "${f}: günlük yolu WEB_ROOT ile başlamaz"
    assert_eq "$(printf '%s\n' "$L" | grep -cv '/var/log/srvctl/{{DOMAIN}}/')" "0" "${f}: her yönerge /var/log/srvctl/{{DOMAIN}}/ altında"
done

echo "== FPM: master/access/slow günlükleri kiracı ağacında değil =="
for f in fpm-global.conf.tpl pool.conf.tpl; do
    L="$(_lines '^(error_log|access\.log|slowlog)[[:space:]]*=' "${T}/php-fpm/${f}")"
    assert_not_contains "$L" "{{WEB_ROOT}}" "${f}: kök günlük yolu WEB_ROOT ile başlamaz"
done
assert_contains "$(_lines '^error_log[[:space:]]*=' "${T}/php-fpm/fpm-global.conf.tpl")" "/var/log/srvctl/{{DOMAIN}}/php-fpm-master.log" "fpm-global master günlüğü"
P="$(_lines '^(access\.log|slowlog)[[:space:]]*=' "${T}/php-fpm/pool.conf.tpl")"
assert_contains "$P" "access.log = /var/log/srvctl/{{DOMAIN}}/php-access.log" "pool access.log"
assert_contains "$P" "slowlog = /var/log/srvctl/{{DOMAIN}}/php-slow.log" "pool slowlog"

echo "== pool: W'nin günlükleri chroot-içi /logs/ =="
W="$(_lines '^php_admin_value\[(error_log|mail\.log)\]' "${T}/php-fpm/pool.conf.tpl")"
assert_eq "$(printf '%s\n' "$W" | grep -c '^php_admin_value')" "2" "iki W günlüğü var"
assert_eq "$(printf '%s\n' "$W" | grep -c '= /logs/')" "2" "ikisi de '= /logs/' ile başlar"

echo "== AppArmor: profile.tpl yeni kuralı içerir, profile-cli.tpl içermez =="
RULE='/var/log/srvctl/{{DOMAIN}}/php-{fpm-master,access,slow}.log w,'
assert_contains "$(cat "${T}/apparmor/profile.tpl")" "$RULE" "profile.tpl tek w kuralı"
assert_not_contains "$(cat "${T}/apparmor/profile-cli.tpl")" "/var/log/srvctl" "profile-cli.tpl değişmez"

echo "== şablon düz yolu core.sh varsayılanıyla aynı =="
# shellcheck disable=SC2016  # tek tırnaklı betik alt kabukta açılır
DEF="$(env -u SRVCTL_DOMAIN_LOG_ROOT bash -c 'source "$1"; printf "%s" "$SRVCTL_DOMAIN_LOG_ROOT"' _ "${REPO_ROOT}/lib/core.sh")"
assert_eq "$DEF" "/var/log/srvctl" "core.sh varsayılanı"
for f in nginx/vhost.conf.tpl nginx/vhost-ssl.conf.tpl php-fpm/fpm-global.conf.tpl php-fpm/pool.conf.tpl apparmor/profile.tpl logrotate/domain.tpl; do
    assert_contains "$(cat "${T}/${f}")" "${DEF}/{{DOMAIN}}/" "${f}: ${DEF}/{{DOMAIN}}/ yolu"
done
assert_eq "$(grep -rhoE '/var/log/srvctl' "${T}" | grep -c .)" "$(grep -rhoE '/var/log/srvctl/\{\{DOMAIN\}\}/' "${T}" | grep -c .)" "her /var/log/srvctl geçişi /{{DOMAIN}}/ ile sürer"

rm -rf "$WEB_ROOT"
test_summary
