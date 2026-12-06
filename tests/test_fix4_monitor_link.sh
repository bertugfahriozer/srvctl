#!/bin/bash
# fix4 karar 5 (B10) + fix5 GUV3-02: 'monitor traffic' günlüğü kök-yalnız ağaçtan
# (SRVCTL_DOMAIN_LOG_ROOT/<alan>/access.log) okur; kiracı ağacındaki logs/ yolunu hiç izlemez.
#  - günlük dizini ya da access.log sembolik bağ ise REDDEDİLİR (kök dosyasının içeriği çıktıya sızmaz);
#  - meşru günlük W kimliğiyle okunur ve özet basılır.
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SRVCTL_RATE_PROFILES="${REPO_ROOT}/conf/rate-profiles.conf"
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/fix4monlink.XXXXXX")"
WORK="$(cd "$WORK" && pwd -P)"
export WORK
export WEB_ROOT="${WORK}/www"
export SRVCTL_DOMAIN_LOG_ROOT="${WORK}/vlog"
mkdir -p "$WEB_ROOT" "$SRVCTL_DOMAIN_LOG_ROOT"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/lib.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/fix4_ident.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/core.sh"
# shellcheck disable=SC2329
log_action() { :; }
# shellcheck disable=SC2329
id() { return 0; }
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/deploy.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/monitor.sh"
ident_setup

SECRET="TOPSECRET-DEGER-9"
printf '%s\n' "$SECRET" > "${ROOTONLY_DIR}/gizli.conf"
mkdir -p "${ROOTONLY_DIR}/logsdir"
printf '%s\n' "$SECRET" > "${ROOTONLY_DIR}/logsdir/access.log"

# shellcheck disable=SC2329
_traffic() { # alan => çıkış kodu (çıktı .cikti)
    ident_reset
    ( _monitor_traffic "$1" ) > "${WORK}/.cikti" 2>&1
    echo $?
}
# shellcheck disable=SC2329
_leak() { [[ "$(cat "${WORK}/.cikti")" == *"$SECRET"* ]] && echo sizdi || echo sizmadi; }

echo "== access.log sembolik bağ (kök-yalnız dosyaya) => REDDEDİLİR, içerik sızmaz =="
mkdir -p "${WEB_ROOT}/l1.test" "${SRVCTL_DOMAIN_LOG_ROOT}/l1.test"
ln -s "${ROOTONLY_DIR}/gizli.conf" "${SRVCTL_DOMAIN_LOG_ROOT}/l1.test/access.log"
rc="$(_traffic l1.test)"
assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "bağlı access.log: sıfır olmayan çıkış"
assert_eq "$(_leak)" "sizmadi" "kök dosyasının içeriği çıktıya sızmadı"

echo "== günlük dizini sembolik bağ => REDDEDİLİR =="
mkdir -p "${WEB_ROOT}/l2.test"
ln -s "${ROOTONLY_DIR}/logsdir" "${SRVCTL_DOMAIN_LOG_ROOT}/l2.test"
rc="$(_traffic l2.test)"
assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "bağlı günlük dizini: sıfır olmayan çıkış"
assert_eq "$(_leak)" "sizmadi" "bağlı dizin üzerinden kök dosyasının içeriği sızmadı"

echo "== günlük dizini W-okunabilir bir dizine bağ => yine REDDEDİLİR (yalnız W kimliği engeli yetmez) =="
mkdir -p "${WEB_ROOT}/l5.test" "${WORK}/okunur"
printf '%s\n' "$SECRET" > "${WORK}/okunur/access.log"
ln -s "${WORK}/okunur" "${SRVCTL_DOMAIN_LOG_ROOT}/l5.test"
rc="$(_traffic l5.test)"
assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "okunabilir hedefe bağlı dizin: sıfır olmayan çıkış"
assert_eq "$(_leak)" "sizmadi" "bağlı dizin içeriği çıktıya sızmadı"

echo "== sarkan access.log bağı => REDDEDİLİR =="
mkdir -p "${WEB_ROOT}/l3.test" "${SRVCTL_DOMAIN_LOG_ROOT}/l3.test"
ln -s "${ROOTONLY_DIR}/yok.log" "${SRVCTL_DOMAIN_LOG_ROOT}/l3.test/access.log"
rc="$(_traffic l3.test)"
assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "sarkan bağ: sıfır olmayan çıkış"

echo "== kiracı ağacındaki logs/ artık okunmaz =="
mkdir -p "${WEB_ROOT}/l4.test/logs"
printf '%s\n' "$SECRET" > "${WEB_ROOT}/l4.test/logs/access.log"
rc="$(_traffic l4.test)"
assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "yalnız eski logs/ var: günlük bulunamadı"
assert_eq "$(_leak)" "sizmadi" "kiracı logs/ içeriği okunmadı"

echo "== YEŞİL: meşru günlük W kimliğiyle okunur, özet basılır =="
mkdir -p "${WEB_ROOT}/ok.test" "${SRVCTL_DOMAIN_LOG_ROOT}/ok.test"
printf '203.0.113.7 - - [01/Jan/2026:10:00:00 +0000] "GET /index.php HTTP/1.1" 200 12 "-" "ua" 0.01 -\n' \
    > "${SRVCTL_DOMAIN_LOG_ROOT}/ok.test/access.log"
rc="$(_traffic ok.test)"
assert_eq "$rc" "0" "bağsız günlük: başarılı"
assert_contains "$(cat "${WORK}/.cikti")" "203.0.113.7" "özet günlükteki IP'yi içerir"
assert_eq "$([[ "$(ident_n ROOT runuser "-u web_ok_test --")" -ge 1 ]] && echo var || echo yok)" "var" "okuma web_ok_test (W) kimliğiyle"
assert_contains "$(grep -F 'runuser|' "$IDENT_LOG" 2>/dev/null | head -1)" "${SRVCTL_DOMAIN_LOG_ROOT}/ok.test/access.log" "W çağrısı yeni kök günlük yolunu taşır"

command rm -rf "$WORK"
test_summary
