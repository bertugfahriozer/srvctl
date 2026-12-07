#!/bin/bash
# fix6 karar 8 (+ karar 9 kalite): logrotate kök stanza'sı döndürme sonrası alan FPM birimine USR1 gönderir
# (FPM silinmiş inode'a yazıp günlük kaybetmesin; birim yoksa sessiz). SAFE_NAME add ve repair'in ortak yazıcısından gelir.
# Kalite: üretim koduna/şablonlara iç iş kimliği yazılmaz; fpm-global render'ında ölü WEB_ROOT argümanı yok.
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SRVCTL_RATE_PROFILES="${REPO_ROOT}/conf/rate-profiles.conf"
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
WORK="$(mktemp -d)"
export WEB_ROOT="${WORK}/www" SRVCTL_STATE_DIR="${WORK}/state" SRVCTL_LOGROTATE_DIR="${WORK}/logrotate.d"
mkdir -p "$WEB_ROOT" "$SRVCTL_STATE_DIR" "$SRVCTL_LOGROTATE_DIR"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/lib.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/core.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/domain.sh"
SRVCTL_TEMPLATES="${REPO_ROOT}/templates"

D="my-site.example.com"; SN="$(safe_name "$D")"
echo "== _domain_write_logrotate: USR1 satırı ve SAFE_NAME =="
_domain_write_logrotate "$D" "$SN" "web_${SN}" "8.4"; assert_eq "$?" "0" "logrotate yazıldı"
OUT="$(cat "${SRVCTL_LOGROTATE_DIR}/srvctl-${SN}")"
assert_not_contains "$OUT" "{{" "eşlenmemiş {{...}} yok"
assert_contains "$OUT" "systemctl kill -s USR1 --kill-whom=main srvctl-fpm-${SN}.service" "alan FPM birimine USR1 (doğru SAFE_NAME)"
assert_contains "$OUT" "srvctl-fpm-${SN}.service > /dev/null 2>&1 || true" "birim yoksa sessiz, başarısızlık logrotate'i düşürmez"
assert_eq "$(grep -c 'USR1' <<< "$OUT" | tr -d ' ')" "1" "tek USR1 satırı"

# kök stanza'sının postrotate'inde, W stanza'sında betik yok
ROOT_PART="${OUT%%\}*}"
assert_contains "$ROOT_PART" "USR1" "USR1 kök stanza'sının postrotate betiğinde"
assert_contains "$ROOT_PART" "sharedscripts" "sharedscripts: glob başına tek postrotate"
W_PART="${OUT#*\}}"
assert_not_contains "$W_PART" "USR1" "W stanza'sında betik yok"
assert_not_contains "$W_PART" "postrotate" "W stanza'sında postrotate yok"

echo "== add ve repair aynı yazıcıyı kullanır =="
assert_contains "$(declare -f _domain_add)" "_domain_write_logrotate" "_domain_add ortak yazıcıdan"
assert_contains "$(declare -f _domain_repair_log_paths)" "_domain_write_logrotate" "_domain_repair_log_paths ortak yazıcıdan"
# shellcheck disable=SC2016  # desen düz metin
assert_contains "$(declare -f _domain_write_logrotate)" 'SAFE_NAME=${sname}' "yazıcı SAFE_NAME'i render'a verir"

echo "== şablon: TOKENS başlığı SAFE_NAME'i beyan eder =="
assert_contains "$(head -1 "${SRVCTL_TEMPLATES}/logrotate/domain.tpl")" "SAFE_NAME" "TOKENS satırında SAFE_NAME"

echo "== kalite: iç iş kimliği yok =="
assert_eq "$(grep -cE 'GUV[0-9]+-[0-9]+' "${REPO_ROOT}/lib/domain.sh" | tr -d ' ')" "0" "lib/domain.sh'ta iç iş kimliği yok"
for f in logrotate/domain.tpl php-fpm/pool.conf.tpl apparmor/profile.tpl; do
    assert_eq "$(grep -cE 'GUV[0-9]+-[0-9]+' "${SRVCTL_TEMPLATES}/${f}" | tr -d ' ')" "0" "templates/${f}: iç iş kimliği yok"
done

echo "== kalite: _domain_render_fpm_files fpm-global render'ında ölü WEB_ROOT yok =="
BODY="$(declare -f _domain_render_fpm_files)"
assert_eq "$(grep -c '{{WEB_ROOT}}' "${SRVCTL_TEMPLATES}/php-fpm/fpm-global.conf.tpl" | tr -d ' ')" "0" "fpm-global şablonu WEB_ROOT kullanmaz"
GLOBAL_CALL="${BODY#*fpm-global.conf.tpl}"
GLOBAL_CALL="${GLOBAL_CALL%%pool.conf.tpl*}"
assert_not_contains "$GLOBAL_CALL" "WEB_ROOT=" "fpm-global render çağrısında WEB_ROOT argümanı yok"
assert_contains "$BODY" "WEB_ROOT=" "pool render çağrısı WEB_ROOT'u (şablon kullanıyor) vermeye devam eder"

test_summary
