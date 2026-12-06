#!/bin/bash
# 'domain rate-limit <alan> <profil>': write_meta reddederse (alan dizini kök-yalnız değil) vhost yeni profilde
# kalmaz: yedekten geri yüklenir, nginx yeniden yüklenmez, çıkış sıfırdan farklıdır (vhost/meta tutarsızlığı yok).
# Taklitler: cp/mv/rm (çağrı günlüğü), nginx, systemctl, _domain_write_vhost, write_meta, read_credentials, require_root.
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SRVCTL_RATE_PROFILES="${REPO_ROOT}/conf/rate-profiles.conf"
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/ratemeta.XXXXXX")"
export WEB_ROOT="${WORK}/www"
mkdir -p "${WEB_ROOT}/rl.test"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/lib.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/core.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/domain.sh"
CALLS="${WORK}/calls.log"
META_OK=1; NGINX_OK=1
# shellcheck disable=SC2329
log_action() { :; }
# shellcheck disable=SC2329
require_root() { :; }
# shellcheck disable=SC2329
read_credentials() { PHP_VERSION=8.3; }
# shellcheck disable=SC2329
cp() { echo "cp $*" >> "$CALLS"; }
# shellcheck disable=SC2329
mv() { echo "mv $*" >> "$CALLS"; }
# shellcheck disable=SC2329
rm() { echo "rm $*" >> "$CALLS"; }
# shellcheck disable=SC2329
_domain_write_vhost() { echo "write_vhost $3" >> "$CALLS"; }
# shellcheck disable=SC2329
nginx() { echo "nginx $*" >> "$CALLS"; (( NGINX_OK )); }
# shellcheck disable=SC2329
systemctl() { echo "systemctl $*" >> "$CALLS"; }
# shellcheck disable=SC2329
write_meta() { echo "write_meta $*" >> "$CALLS"; (( META_OK )); }

_run() { : > "$CALLS"; ( set -e; _domain_rate_limit rl.test strict ) >"${WORK}/out.txt" 2>&1; }

echo "== write_meta reddeder: vhost geri alınır =="
META_OK=0; NGINX_OK=1
_run; rc=$?
assert_eq "$([[ $rc -ne 0 ]] && echo sifirdan-farkli || echo sifir)" "sifirdan-farkli" "çıkış sıfırdan farklı"
assert_contains "$(cat "$CALLS")" "mv /etc/nginx/sites-available/rl.test.conf.bak." "yedek geri yüklendi (mv yedek -> vhost)"
assert_not_contains "$(cat "$CALLS")" "systemctl reload nginx" "nginx yeni vhost ile yeniden YÜKLENMEDİ"
assert_eq "$(grep -c '^rm ' "$CALLS" || true)" "0" "yedek meta yazımı doğrulanmadan silinmedi"
assert_contains "$(cat "${WORK}/out.txt")" "vhost geri alındı" "operatöre açık ileti"

echo "== write_meta başarılı: normal akış =="
META_OK=1
_run; rc=$?
assert_eq "$rc" "0" "çıkış 0"
assert_contains "$(cat "$CALLS")" "systemctl reload nginx" "nginx yeniden yüklendi"
assert_contains "$(cat "$CALLS")" "rm -f /etc/nginx/sites-available/rl.test.conf.bak." "yedek silindi"
assert_not_contains "$(cat "$CALLS")" "mv " "geri yükleme yapılmadı"

echo "== nginx testi başarısız: eski davranış korunur =="
META_OK=1; NGINX_OK=0
_run; rc=$?
assert_eq "$([[ $rc -ne 0 ]] && echo sifirdan-farkli || echo sifir)" "sifirdan-farkli" "çıkış sıfırdan farklı"
assert_contains "$(cat "$CALLS")" "mv /etc/nginx/sites-available/rl.test.conf.bak." "yedek geri yüklendi"
assert_not_contains "$(cat "$CALLS")" "write_meta" "meta yazılmadı"

command rm -rf "$WORK"
test_summary
