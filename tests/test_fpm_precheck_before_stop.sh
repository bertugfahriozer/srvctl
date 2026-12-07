#!/bin/bash
# K1: 'domain repair' / 'domain php-switch' per-domain FPM'i DURDURDUKTAN SONRA render ediyordu. Geçersiz bir
# /etc/srvctl/php.d/<sname>.ini (ör. 'php_admin_value[...] = 0' satırı: "anahtar = değer biçiminde değil") render'da error() ile
# betiği öldürüyor, birim durmuş kalıyor, site 502 veriyordu. Düzeltme: durdurmadan ÖNCE yeni yapılandırma geçici dizinde
# üretilip (ini + şablon) php-fpm -t'den geçirilir; geçmezse FPM'e dokunulmaz.
#   A  repair, geçersiz ini: stop 0, etkinleştirme 0, konfig+birim bayt bayt aynı, net ileti, rc≠0, geçici dizin sızıntısı yok
#   B  repair, geçerli ini (kontrol): stop 1, etkinleştirme 1, ini yürürlükte
#   C  repair, php-fpm -t yeni yapılandırmayı reddeder: stop 0, php-fpm çıktısı gösterilir; -t GEÇİCİ dosyaya uygulanır
#   D  php-switch: aynı iki durum + geçerli kontrol
#   E  errexit'in YOK SAYILDIĞI bağlamda (precheck alt kabuğu '|| rc=1') render hataları: komut ikamesi içindeki error(), şablon yok, yazılamayan hedef
#   F  kök günlük dizini kök-yalnız değilse php-fpm -t ÇALIŞTIRILMADAN ret; repair'de dizin precheck'ten ÖNCE kurulur (kendini kilitlemez)
#   G  php-switch sürüm doğrulaması precheck'ten önce; php-fpm ikilisi yoksa uyarı
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SRVCTL_RATE_PROFILES="${REPO_ROOT}/conf/rate-profiles.conf"
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
WORK="$(mktemp -d)"
trap 'command rm -rf "$WORK"' EXIT
export WEB_ROOT="${WORK}/www" SRVCTL_STATE_DIR="${WORK}/state" SRVCTL_LOCK_DIR="${WORK}/lock"
export SRVCTL_DOMAIN_LOG_ROOT="${WORK}/varlog"
export SITES_AVAILABLE="${WORK}/sites" SRVCTL_NGINX_CUSTOM_DIR="${WORK}/custom.d" SRVCTL_LOGROTATE_DIR="${WORK}/logrotate.d"
export SRVCTL_FPM_DIR="${WORK}/fpm" SRVCTL_SYSTEMD_DIR="${WORK}/systemd" SRVCTL_PHP_POOL_DIR="${WORK}/pool.d"
export SRVCTL_PHP_INI_DIR="${WORK}/php.d" SRVCTL_PHP_FPM_SBIN_DIR="${WORK}/sbin"
export TMPDIR="${WORK}/tmp"
mkdir -p "$WEB_ROOT" "$SRVCTL_STATE_DIR" "$SRVCTL_LOCK_DIR" "$SITES_AVAILABLE" "$SRVCTL_NGINX_CUSTOM_DIR" \
    "$SRVCTL_LOGROTATE_DIR" "$SRVCTL_FPM_DIR" "$SRVCTL_SYSTEMD_DIR" "$SRVCTL_PHP_POOL_DIR" "$SRVCTL_PHP_INI_DIR" \
    "$SRVCTL_PHP_FPM_SBIN_DIR" "$TMPDIR"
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
# Gerçek işlevlerin kopyaları: E/F bölümleri hata dikişi ve gerçek günlük dizini kurulumu için kullanır
eval "_real$(declare -f _domain_log_dir_ensure)"
for _fn in _domain_read_resource_profile _domain_read_framework _domain_framework_declared; do
    eval "_real$(declare -f "$_fn")"
done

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
_domain_render_apparmor_profiles() { return 0; }
# shellcheck disable=SC2329
_domain_activate_fpm_unit() { echo "ACTIVATE $1" >> "$CALLS"; }
# php-switch yan etkileri (nginx/seccomp/kayıt) bu testin konusu değil
# shellcheck disable=SC2329
php_version_exists() { return 0; }
# shellcheck disable=SC2329
_apply_seccomp_hardening() { :; }
# shellcheck disable=SC2329
_sed_inplace() { :; }
# shellcheck disable=SC2329
nginx_test() { return 0; }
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

D="iso.pre.test"; S="$(safe_name "$D")"
_setup_domain "$D"
_domain_render_fpm_unit "$D" 8.3
FPMC="${SRVCTL_FPM_DIR}/${S}.conf"; UNIT="${SRVCTL_SYSTEMD_DIR}/srvctl-fpm-${S}.service"; INI="${SRVCTL_PHP_INI_DIR}/${S}.ini"
BEFORE_CONF="$(cat "$FPMC")"; BEFORE_UNIT="$(cat "$UNIT")"
# Olayın ini'si: ham FPM sözdizimi 'anahtar = değer' değil
printf '; incident\nmemory_limit = 512M\nphp_admin_value[session.upload_progress.enabled] = 0\n' > "$INI"
TMP_BEFORE="$(find "$TMPDIR" -mindepth 1 | wc -l | tr -d ' ')"

echo "== A: repair, geçersiz ini => FPM'e DOKUNULMAZ =="
: > "$CALLS"
out="$(_domain_repair "$D" 2>&1)"; rc=$?
assert_eq "$([[ $rc -ne 0 ]] && echo sifirdan-farkli || echo sifir)" "sifirdan-farkli" "A: repair sıfırdan farklı döner"
assert_eq "$(cnt "^systemctl stop srvctl-fpm-")" "0" "A: FPM birimi DURDURULMADI"
assert_eq "$(cnt "^ACTIVATE")" "0" "A: birim etkinleştirme/başlatma denenmedi"
assert_eq "$(cat "$FPMC")" "$BEFORE_CONF" "A: FPM konfigi bayt bayt aynı"
assert_eq "$(cat "$UNIT")" "$BEFORE_UNIT" "A: systemd birimi bayt bayt aynı"
assert_contains "$out" "Geçersiz per-domain PHP ini" "A: ini hatası adıyla söylenir"
assert_contains "$out" "biçiminde değil" "A: parse hatası satırı gösterilir"
assert_contains "$out" "FPM'e DOKUNULMADI" "A: FPM'e dokunulmadığı açıkça yazılır"
assert_not_contains "$out" "Domain onarıldı:" "A: başarı iletisi basılmadı"
assert_contains "$out" "Domain KISMEN onarıldı" "A: kısmi onarım iletisi"
assert_eq "$(find "$TMPDIR" -mindepth 1 | wc -l | tr -d ' ')" "$TMP_BEFORE" "A: geçici dizin sızıntısı yok"

echo "== B: repair, geçerli ini (kontrol) => stop + etkinleştirme, ini yürürlükte =="
printf 'memory_limit = 512M\n' > "$INI"
: > "$CALLS"
out="$(_domain_repair "$D" 2>&1)"; rc=$?
assert_eq "$rc" "0" "B: repair başarılı"
assert_eq "$(cnt "^systemctl stop srvctl-fpm-")" "1" "B: FPM durduruldu (normal akış)"
assert_eq "$(cnt "^ACTIVATE")" "1" "B: birim etkinleştirildi"
assert_contains "$(cat "$FPMC")" "php_admin_value[memory_limit] = 512M" "B: ini yeni konfigte"
assert_eq "$(find "$TMPDIR" -mindepth 1 | wc -l | tr -d ' ')" "$TMP_BEFORE" "B: geçici dizin sızıntısı yok"

echo "== C: repair, php-fpm -t yeni yapılandırmayı reddeder => FPM'e dokunulmaz =="
cat > "${SRVCTL_PHP_FPM_SBIN_DIR}/php-fpm8.3" <<'FAKE'
#!/bin/bash
# sahte php-fpm: '--fpm-config <yol> -t'; yolu kaydeder, 'memory_limit = 999M' içeren konfigi reddeder
conf=""
while [[ $# -gt 0 ]]; do
    case "$1" in --fpm-config) conf="$2"; shift ;; esac
    shift
done
printf '%s\n' "$conf" >> "${FAKE_FPM_LOG:?}"
if grep -q 'memory_limit\] = 999M' "$conf"; then
    echo "ERROR: [pool x] the chdir path '/public_html' within the chroot path does not exist" >&2
    exit 78
fi
exit 0
FAKE
chmod 755 "${SRVCTL_PHP_FPM_SBIN_DIR}/php-fpm8.3"
export FAKE_FPM_LOG="${WORK}/fakefpm.log"; : > "$FAKE_FPM_LOG"
printf 'memory_limit = 999M\n' > "$INI"
BEFORE_CONF="$(cat "$FPMC")"; BEFORE_UNIT="$(cat "$UNIT")"
: > "$CALLS"
out="$(_domain_repair "$D" 2>&1)"; rc=$?
assert_eq "$([[ $rc -ne 0 ]] && echo sifirdan-farkli || echo sifir)" "sifirdan-farkli" "C: repair sıfırdan farklı döner"
assert_eq "$(cnt "^systemctl stop srvctl-fpm-")" "0" "C: FPM birimi DURDURULMADI"
assert_eq "$(cnt "^ACTIVATE")" "0" "C: birim etkinleştirme denenmedi"
assert_eq "$(cat "$FPMC")" "$BEFORE_CONF" "C: FPM konfigi bayt bayt aynı"
assert_eq "$(cat "$UNIT")" "$BEFORE_UNIT" "C: systemd birimi bayt bayt aynı"
assert_contains "$out" "the chdir path '/public_html'" "C: php-fpm'in asıl hata satırı gösterilir"
assert_contains "$out" "FPM'e DOKUNULMADI" "C: FPM'e dokunulmadığı açıkça yazılır"
assert_eq "$([[ "$(cat "$FAKE_FPM_LOG")" == "$FPMC" ]] && echo gercek || echo gecici)" "gecici" "C: -t gerçek konfige değil GEÇİCİ kopyaya uygulandı"
assert_eq "$(find "$TMPDIR" -mindepth 1 | wc -l | tr -d ' ')" "$TMP_BEFORE" "C: geçici dizin sızıntısı yok"

echo "== C2: -t geçerse (kontrol) akış sürer =="
printf 'memory_limit = 512M\n' > "$INI"
: > "$CALLS"
out="$(_domain_repair "$D" 2>&1)"; rc=$?
assert_eq "$rc" "0" "C2: repair başarılı"
assert_eq "$(cnt "^systemctl stop srvctl-fpm-")" "1" "C2: FPM durduruldu"
assert_eq "$(cnt "^ACTIVATE")" "1" "C2: birim etkinleştirildi"

echo "== D: php-switch, geçersiz ini => FPM'e DOKUNULMAZ =="
printf 'php_admin_value[session.upload_progress.enabled] = 0\n' > "$INI"
BEFORE_CONF="$(cat "$FPMC")"; BEFORE_UNIT="$(cat "$UNIT")"
: > "$CALLS"
out="$(_domain_php_switch "$D" 8.4 2>&1)"; rc=$?
assert_eq "$([[ $rc -ne 0 ]] && echo sifirdan-farkli || echo sifir)" "sifirdan-farkli" "D: php-switch sıfırdan farklı döner"
assert_eq "$(cnt "^systemctl stop srvctl-fpm-")" "0" "D: FPM birimi DURDURULMADI"
assert_eq "$(cnt "^ACTIVATE")" "0" "D: birim etkinleştirme denenmedi"
assert_eq "$(cat "$FPMC")" "$BEFORE_CONF" "D: FPM konfigi bayt bayt aynı"
assert_eq "$(cat "$UNIT")" "$BEFORE_UNIT" "D: systemd birimi bayt bayt aynı"
assert_contains "$out" "Geçersiz per-domain PHP ini" "D: ini hatası adıyla söylenir"
assert_contains "$out" "FPM'e DOKUNULMADI" "D: FPM'e dokunulmadığı açıkça yazılır"
assert_eq "$(find "$TMPDIR" -mindepth 1 | wc -l | tr -d ' ')" "$TMP_BEFORE" "D: geçici dizin sızıntısı yok"

echo "== D2: php-switch, geçerli ini (kontrol) => stop + etkinleştirme =="
printf 'memory_limit = 512M\n' > "$INI"
: > "$CALLS"
out="$(_domain_php_switch "$D" 8.4 2>&1)"; rc=$?
assert_eq "$rc" "0" "D2: php-switch başarılı"
assert_eq "$(cnt "^systemctl stop srvctl-fpm-")" "1" "D2: FPM durduruldu"
assert_eq "$(cnt "^ACTIVATE")" "1" "D2: birim etkinleştirildi"

nz() { [[ "$1" -ne 0 ]] && echo sifirdan-farkli || echo sifir; }
fakecalls() { wc -l < "$FAKE_FPM_LOG" | tr -d ' '; }
tmpcount() { find "$TMPDIR" -mindepth 1 | wc -l | tr -d ' '; }
E="iso.errx.test"; SE="$(safe_name "$E")"
_setup_domain "$E"
_domain_render_fpm_unit "$E" 8.3
EC="${SRVCTL_FPM_DIR}/${SE}.conf"; EU="${SRVCTL_SYSTEMD_DIR}/srvctl-fpm-${SE}.service"
BEFORE_CONF="$(cat "$EC")"; BEFORE_UNIT="$(cat "$EU")"
TMP_BEFORE="$(tmpcount)"
# Yalnız precheck içinde (çağrı zincirinde _domain_fpm_precheck varken) error() atan dikiş: repair'in öteki çağrıları gerçek kalır
_fail_in_precheck() {
    eval "${1}() { if [[ \" \${FUNCNAME[*]} \" == *' _domain_fpm_precheck '* ]]; then error 'SIMULE: ${1}'; fi; _real${1} \"\$@\"; }"
}

echo "== E: render hatası errexit'in YOK SAYILDIĞI bağlamda (komut ikamesi içinde error) => precheck ret, FPM'e dokunulmaz =="
for fn in _domain_read_resource_profile _domain_read_framework _domain_framework_declared; do
    : > "$CALLS"
    out="$( _fail_in_precheck "$fn"; _domain_fpm_precheck "$E" 8.3 2>&1 )"; rc=$?
    assert_eq "$(nz "$rc")" "sifirdan-farkli" "E ${fn}: precheck BAŞARISIZ"
    assert_contains "$out" "SIMULE: ${fn}" "E ${fn}: asıl hata gösterilir"
    : > "$CALLS"
    out="$( _fail_in_precheck "$fn"; _domain_repair "$E" 2>&1 )"; rc=$?
    assert_eq "$(nz "$rc")" "sifirdan-farkli" "E ${fn}: repair sıfırdan farklı döner"
    assert_eq "$(cnt "^systemctl stop srvctl-fpm-")" "0" "E ${fn}: FPM birimi DURDURULMADI"
    assert_eq "$(cnt "^ACTIVATE")" "0" "E ${fn}: birim etkinleştirme denenmedi"
    assert_eq "$(cat "$EC")" "$BEFORE_CONF" "E ${fn}: FPM konfigi bayt bayt aynı"
    assert_eq "$(cat "$EU")" "$BEFORE_UNIT" "E ${fn}: systemd birimi bayt bayt aynı"
    assert_contains "$out" "FPM'e DOKUNULMADI" "E ${fn}: FPM'e dokunulmadığı açıkça yazılır"
done
echo "== E2: havuz şablonu yok (pool_out komut ikamesi) / yazılamayan konfig ve birim hedefi =="
TPL_NP="${WORK}/tpl-nopool"; mkdir -p "${TPL_NP}/php-fpm" "${TPL_NP}/systemd"
cp "${REPO_ROOT}/templates/php-fpm/fpm-global.conf.tpl" "${TPL_NP}/php-fpm/"
cp "${REPO_ROOT}/templates/systemd/srvctl-fpm.service.tpl" "${TPL_NP}/systemd/"
out="$( SRVCTL_TEMPLATES="$TPL_NP"; _domain_fpm_precheck "$E" 8.3 2>&1 )"; rc=$?
assert_eq "$(nz "$rc")" "sifirdan-farkli" "E2: havuz şablonu yok => precheck BAŞARISIZ"
assert_contains "$out" "Template bulunamadı" "E2: şablon hatası gösterilir"
_domain_render_fpm_files "$E" 8.3 "${WORK}/yok/a.conf" "${WORK}/e2-u.service" 2>/dev/null; rc=$?
assert_eq "$(nz "$rc")" "sifirdan-farkli" "E2: yazılamayan konfig hedefi => dönüş ≠ 0"
_domain_render_fpm_files "$E" 8.3 "${WORK}/e2-a.conf" "${WORK}/yok/u.service" 2>/dev/null; rc=$?
assert_eq "$(nz "$rc")" "sifirdan-farkli" "E2: yazılamayan birim hedefi => dönüş ≠ 0"
: > "$FAKE_FPM_LOG"
out="$(_domain_fpm_precheck "$E" 8.3 2>&1)"; rc=$?
assert_eq "$rc" "0" "E2: kontrol — hatasız render precheck'ten geçer"
assert_eq "$(fakecalls)" "1" "E2: kontrol — php-fpm -t bir kez çalıştı"
assert_eq "$(tmpcount)" "$TMP_BEFORE" "E2: geçici dizin sızıntısı yok"

echo "== F: kök günlük dizini kök-yalnız değil => php-fpm -t ÇALIŞTIRILMADAN ret =="
LD="${SRVCTL_DOMAIN_LOG_ROOT}/${E}"
chmod 777 "$LD"
: > "$FAKE_FPM_LOG"; : > "$CALLS"
out="$(_domain_fpm_precheck "$E" 8.3 2>&1)"; rc=$?
assert_eq "$(nz "$rc")" "sifirdan-farkli" "F: grup/diğer yazılabilir günlük dizini => precheck BAŞARISIZ"
assert_eq "$(fakecalls)" "0" "F: php-fpm -t ÇALIŞTIRILMADI"
assert_contains "$out" "kök-yalnız değil" "F: neden söylenir"
assert_contains "$out" "srvctl domain repair ${E}" "F: çözüm yolu söylenir"
out="$(_domain_php_switch "$E" 8.4 2>&1)"; rc=$?
assert_eq "$(nz "$rc")" "sifirdan-farkli" "F: php-switch sıfırdan farklı döner"
assert_eq "$(cnt "^systemctl stop srvctl-fpm-")" "0" "F: php-switch FPM birimini DURDURMADI"
assert_eq "$(cnt "^ACTIVATE")" "0" "F: php-switch birim etkinleştirmedi"
assert_eq "$(fakecalls)" "0" "F: php-switch php-fpm -t çalıştırmadı"
assert_eq "$(cat "$EC")" "$BEFORE_CONF" "F: FPM konfigi bayt bayt aynı"
assert_contains "$out" "FPM'e DOKUNULMADI" "F: FPM'e dokunulmadığı açıkça yazılır"
command rm -rf "$LD"; mkdir -p "${WORK}/baska"; ln -s "${WORK}/baska" "$LD"
out="$(_domain_fpm_precheck "$E" 8.3 2>&1)"; rc=$?
assert_eq "$(nz "$rc")" "sifirdan-farkli" "F: günlük dizini sembolik bağ => precheck BAŞARISIZ"
assert_eq "$(fakecalls)" "0" "F: bağ durumunda php-fpm -t ÇALIŞTIRILMADI"
command rm -f "$LD"; mkdir -p "$LD"; chmod 750 "$LD"
out="$(_domain_fpm_precheck "$E" 8.3 2>&1)"; rc=$?
assert_eq "$rc" "0" "F: kontrol — kök-yalnız 750 dizinle precheck geçer"
assert_eq "$(fakecalls)" "1" "F: kontrol — php-fpm -t çalıştı"

echo "== F2: ilk repair (günlük dizini YOK) kendini kilitlemez: dizin precheck'ten ÖNCE kurulur =="
E2="iso.first.test"
_setup_domain "$E2"
_domain_render_fpm_unit "$E2" 8.3
command rm -rf "${SRVCTL_DOMAIN_LOG_ROOT}/${E2}"
: > "$CALLS"
out="$( _domain_log_dir_ensure() { _real_domain_log_dir_ensure "$@"; }; _domain_repair "$E2" 2>&1 )"; rc=$?
assert_eq "$rc" "0" "F2: dizinsiz alanda repair başarılı"
assert_eq "$(cnt "^systemctl stop srvctl-fpm-")" "1" "F2: FPM yenilendi (precheck dizini görüp geçti)"
assert_eq "$(_dir_root_only "${SRVCTL_DOMAIN_LOG_ROOT}/${E2}" && echo koku-yalniz || echo degil)" "koku-yalniz" "F2: dizin repair tarafından kök-yalnız kuruldu"

echo "== G: php-switch sürüm doğrulaması precheck'ten ÖNCE; php-fpm ikilisi yoksa uyarı =="
: > "$CALLS"; : > "$FAKE_FPM_LOG"
out="$(_domain_php_switch "$E" '8.4/..' 2>&1)"; rc=$?
assert_eq "$(nz "$rc")" "sifirdan-farkli" "G: geçersiz sürüm => php-switch sıfırdan farklı"
assert_eq "$(cnt "^systemctl stop srvctl-fpm-")" "0" "G: FPM birimi DURDURULMADI"
assert_eq "$(cnt "^ACTIVATE")" "0" "G: birim etkinleştirme denenmedi"
assert_eq "$(fakecalls)" "0" "G: precheck/php-fpm -t hiç çalışmadı"
assert_contains "$out" "Geçersiz PHP sürümü" "G: neden söylenir"
out="$(_domain_fpm_precheck "$E" 8.5 2>&1)"; rc=$?
assert_eq "$rc" "0" "G: ikili yok => dönüş kodu değişmez (0)"
assert_contains "$out" "php-fpm8.5" "G: eksik ikili adıyla uyarılır"
assert_contains "$out" "ATLANDI" "G: php-fpm -t atlandığı söylenir"
out="$(_domain_fpm_precheck "$E" 8.3 2>&1)"; rc=$?
assert_not_contains "$out" "ATLANDI" "G: ikili varken uyarı yok"

test_summary
