#!/bin/bash
# K2: slowlog × seccomp çelişkisi. FPM ana süreci request_slowlog_timeout dolunca istek sürecini ptrace ile izler;
# srvctl-fpm birimi (ve paylaşılan php<ver>-fpm drop-in'i) SystemCallFilter ile ptrace'i YASAKLAR → 5 sn'yi aşan her istek
# ana süreci SIGSYS ile öldürür (status=31/SYS). Karar: seccomp listesi DEĞİŞMEZ; pool'da request_slowlog_timeout = 0.
#   A  render edilen izole pool ve paylaşılan pool: request_slowlog_timeout = 0 (tek satır, slowlog satırı yerinde)
#   B  seccomp listesi hâlâ ptrace'i yasaklıyor (karar kilidi: liste gevşetilmedi)
#   C  per-domain .ini pool direktifini yeniden AÇAMAZ (yalnız php_admin_value[...] üretir)
#   D  _check_fpm_slowlog_ptrace: iki yönlü (FAIL / PASS / WARN), izole ve paylaşılan
#   E  _security_audit alan döngüsü kontrolü çağırır
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SRVCTL_RATE_PROFILES="${REPO_ROOT}/conf/rate-profiles.conf"
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
W="$(mktemp -d)"
trap 'command rm -rf "$W"' EXIT
export WEB_ROOT="${W}/www" SRVCTL_FPM_DIR="${W}/fpm" SRVCTL_SYSTEMD_DIR="${W}/systemd" SRVCTL_PHP_INI_DIR="${W}/php.d"
export SRVCTL_PHP_ETC="${W}/php"
mkdir -p "$WEB_ROOT" "$SRVCTL_FPM_DIR" "$SRVCTL_SYSTEMD_DIR" "$SRVCTL_PHP_INI_DIR" "${SRVCTL_PHP_ETC}/8.3/fpm/pool.d"
source "${REPO_ROOT}/tests/lib.sh"
source "${REPO_ROOT}/lib/core.sh"
SRVCTL_TEMPLATES="${REPO_ROOT}/templates"
source "${REPO_ROOT}/lib/domain.sh"
source "${REPO_ROOT}/lib/security.sh"

D="slow.example.com"; S="$(safe_name "$D")"
FPMC="${SRVCTL_FPM_DIR}/${S}.conf"

echo "== A1: izole pool (_domain_render_fpm_unit) request_slowlog_timeout = 0 =="
_domain_render_fpm_unit "$D" 8.3
CONF="$(cat "$FPMC")"
assert_eq "$(grep -c '^request_slowlog_timeout' "$FPMC")" "1" "A1: pool direktifi tek satır"
assert_eq "$(grep '^request_slowlog_timeout' "$FPMC")" "request_slowlog_timeout = 0" "A1: değer 0 (kapalı)"
assert_not_contains "$CONF" "request_slowlog_timeout = 5s" "A1: 5s kalmadı"
assert_contains "$CONF" "slowlog = /var/log/srvctl/${D}/php-slow.log" "A1: slowlog yolu yerinde"

echo "== A2: paylaşılan pool (pool.conf.tpl doğrudan) aynı değer =="
POOL="$(render_template "${SRVCTL_TEMPLATES}/php-fpm/pool.conf.tpl" \
    "SAFE_NAME=${S}" "DOMAIN=${D}" "WEB_USER=web_${S}" "WEB_ROOT=${WEB_ROOT}" "PHP_VERSION=8.3" \
    "PM_MODE=dynamic" "PM_MAX_CHILDREN=8" "PM_START_SERVERS=2" "PM_MIN_SPARE_SERVERS=1" "PM_MAX_SPARE_SERVERS=4" \
    "MEMORY_LIMIT=256M" "DISABLE_FUNCTIONS=exec")"
assert_eq "$(printf '%s\n' "$POOL" | grep -c '^request_slowlog_timeout')" "1" "A2: pool direktifi tek satır"
assert_contains "$POOL" "request_slowlog_timeout = 0" "A2: değer 0"

echo "== B: seccomp listesi DEĞİŞMEDİ (ptrace yasağı kalır) =="
UNIT_TPL="$(cat "${REPO_ROOT}/templates/systemd/srvctl-fpm.service.tpl")"
assert_contains "$UNIT_TPL" "keyctl ptrace process_vm_readv process_vm_writev kcmp" "B: birim şablonu ptrace'i yasaklıyor"
assert_contains "$(declare -f _apply_seccomp_hardening)" "keyctl ptrace process_vm_readv process_vm_writev kcmp" "B: _apply_seccomp_hardening ptrace'i yasaklıyor"

echo "== C: per-domain .ini pool direktifini yeniden açamaz =="
printf 'request_slowlog_timeout = 5s\nmemory_limit = 512M\n' > "${SRVCTL_PHP_INI_DIR}/${S}.ini"
_domain_render_fpm_unit "$D" 8.3
assert_eq "$(grep -c '^request_slowlog_timeout' "$FPMC")" "1" "C: pool direktifi hâlâ tek satır"
assert_eq "$(grep '^request_slowlog_timeout' "$FPMC")" "request_slowlog_timeout = 0" "C: pool direktifi 0 kaldı"
assert_contains "$(cat "$FPMC")" "php_admin_value[request_slowlog_timeout] = 5s" "C: ini yalnız php_admin_value olarak basıldı (FPM'in yoksaydığı PHP anahtarı)"
command rm -f "${SRVCTL_PHP_INI_DIR}/${S}.ini"

# D: denetim. Fixture: izole (conf + birim) ve paylaşılan (pool.d + drop-in)
RES=""
_p() { RES+="PASS:$1"$'\n'; }
_f() { RES+="FAIL:$1"$'\n'; }
_w() { RES+="WARN:$1"$'\n'; }
_run() { RES=""; _check_fpm_slowlog_ptrace _p _f _w "$D" "$S" 8.3; }
UNIT="${SRVCTL_SYSTEMD_DIR}/srvctl-fpm-${S}.service"
DENY='SystemCallFilter=~kexec_load reboot keyctl ptrace process_vm_readv process_vm_writev kcmp'
ALLOW='SystemCallFilter=~kexec_load reboot keyctl process_vm_readv kcmp'
_iso() { printf '%s\n' "$@" > "$FPMC"; }
_unit() { printf '[Service]\n%s\nNoNewPrivileges=true\n' "$1" > "$UNIT"; }

echo "== D1: izole — zaman aşımı 5s + birim ptrace yasaklıyor: FAIL (+ repair önerisi) =="
_iso '[x]' 'slowlog = /var/log/srvctl/x/slow.log' 'request_slowlog_timeout = 5s'; _unit "$DENY"
_run
assert_contains "$RES" "FAIL:${D}: request_slowlog_timeout=5s" "D1: FAIL ve değer iletide"
assert_contains "$RES" "ptrace" "D1: neden iletide"
assert_contains "$RES" "srvctl domain repair ${D}" "D1: repair önerisi"
assert_not_contains "$RES" "PASS:" "D1: PASS yok"

echo "== D2: izole — zaman aşımı 0 + birim ptrace yasaklıyor: PASS =="
_iso '[x]' 'request_slowlog_timeout = 0'; _unit "$DENY"
_run
assert_contains "$RES" "PASS:${D}" "D2: PASS"
assert_not_contains "$RES" "FAIL:" "D2: FAIL yok"

echo "== D3: izole — direktif hiç yok (varsayılan kapalı): PASS =="
_iso '[x]' 'slowlog = /var/log/srvctl/x/slow.log'; _unit "$DENY"
_run
assert_contains "$RES" "PASS:${D}" "D3: PASS"
assert_not_contains "$RES" "FAIL:" "D3: FAIL yok"

echo "== D4: izole — zaman aşımı 5s ama birim ptrace'i YASAKLAMIYOR: çelişki yok, PASS =="
_iso '[x]' 'request_slowlog_timeout = 5s'; _unit "$ALLOW"
_run
assert_contains "$RES" "PASS:${D}" "D4: PASS"
assert_not_contains "$RES" "FAIL:" "D4: FAIL yok"

echo "== D5: izole — zaman aşımı 5s, birim dosyası yok: WARN (kanıt yok), FAIL değil =="
_iso '[x]' 'request_slowlog_timeout = 5s'; command rm -f "$UNIT"
_run
assert_contains "$RES" "WARN:${D}" "D5: WARN"
assert_not_contains "$RES" "FAIL:" "D5: FAIL yok"

echo "== D6: yalnız php_admin_value[request_slowlog_timeout] ve yorum satırı pool direktifi sayılmaz: PASS =="
_iso '[x]' 'php_admin_value[request_slowlog_timeout] = 5s' '; request_slowlog_timeout = 5s'; _unit "$DENY"
_run
assert_contains "$RES" "PASS:${D}" "D6: PASS"
assert_not_contains "$RES" "FAIL:" "D6: FAIL yok"

echo "== D7: son atama geçerli (php-fpm ini sırası): 5s sonra 0 → PASS; 0 sonra 5s → FAIL =="
_iso '[x]' 'request_slowlog_timeout = 5s' 'request_slowlog_timeout = 0'; _unit "$DENY"
_run
assert_not_contains "$RES" "FAIL:" "D7a: 5s sonra 0 → FAIL yok"
_iso '[x]' 'request_slowlog_timeout = 0' 'request_slowlog_timeout = 10s'; _unit "$DENY"
_run
assert_contains "$RES" "FAIL:${D}: request_slowlog_timeout=10s" "D7b: 0 sonra 10s → FAIL"

echo "== D8: '0s' ve '0' kapalı sayılır =="
for v in 0 0s; do
    _iso '[x]' "request_slowlog_timeout = ${v}"; _unit "$DENY"
    _run
    assert_not_contains "$RES" "FAIL:" "D8: '${v}' kapalı"
done

echo "== D9: paylaşılan havuz — pool.d + 10-srvctl-seccomp drop-in =="
command rm -f "$FPMC" "$UNIT"
SHPOOL="${SRVCTL_PHP_ETC}/8.3/fpm/pool.d/${S}.conf"
DROPIN_DIR="${SRVCTL_SYSTEMD_DIR}/php8.3-fpm.service.d"; mkdir -p "$DROPIN_DIR"
printf '[x]\nrequest_slowlog_timeout = 5s\n' > "$SHPOOL"
printf '[Service]\n%s\n' "$DENY" > "${DROPIN_DIR}/10-srvctl-seccomp.conf"
_run
assert_contains "$RES" "FAIL:${D}: request_slowlog_timeout=5s" "D9: paylaşılan havuz 5s + drop-in ptrace yasağı → FAIL"
printf '[x]\nrequest_slowlog_timeout = 0\n' > "$SHPOOL"
_run
assert_contains "$RES" "PASS:${D}" "D9: paylaşılan havuz 0 → PASS"
command rm -f "$SHPOOL"

echo "== D10: yapılandırma hiç yok → sessiz (olmayan konfig için _check_log_paths FAIL verir) =="
_run
assert_eq "$RES" "" "D10: çıktı yok"

echo "== D11: render edilen gerçek izole pool + gerçek birim şablonu PASS =="
_domain_render_fpm_unit "$D" 8.3
_run
assert_contains "$RES" "PASS:${D}" "D11: düzeltilmiş şablon audit'te PASS"
assert_not_contains "$RES" "FAIL:" "D11: FAIL yok"

echo "== E: _security_audit alan döngüsü kontrolü çağırır =="
# shellcheck disable=SC2016  # desen düz metin
CALL='_check_fpm_slowlog_ptrace _pass _fail _warn_result "$domain" "$sname" "$php_ver"'
assert_contains "$(declare -f _security_audit)" "$CALL" "E: audit bağlantısı"

test_summary
