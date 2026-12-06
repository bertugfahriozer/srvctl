#!/bin/bash
# fix5 faz 2 (kök günlükleri kiracı ağacının dışında): kök günlük dizini (_domain_log_dir_ensure), vhost/logrotate geçişi (_domain_repair_log_paths),
# _domain_repair adım sırası, _domain_add sırası ve _domain_purge_resources dizin silme.
# Bağ vektörü testleri (V1-V6: nginx/FPM/logrotate'in bağı gerçekten izleyip izlemediği) macOS'ta ÖLÇÜLEMEZ;
# burada komut/şablon düzeyindedir. V7 (önceden konmuş bağ) gerçektir.
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SRVCTL_RATE_PROFILES="${REPO_ROOT}/conf/rate-profiles.conf"
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/fix5logrepair.XXXXXX")"
export WEB_ROOT="${WORK}/www" SRVCTL_STATE_DIR="${WORK}/state" SRVCTL_LOCK_DIR="${WORK}/lock"
export SRVCTL_DOMAIN_LOG_ROOT="${WORK}/varlog"
export SITES_AVAILABLE="${WORK}/sites" SRVCTL_NGINX_CUSTOM_DIR="${WORK}/custom.d" SRVCTL_LOGROTATE_DIR="${WORK}/logrotate.d"
export SRVCTL_FPM_DIR="${WORK}/fpm" SRVCTL_SYSTEMD_DIR="${WORK}/systemd" SRVCTL_PHP_POOL_DIR="${WORK}/pool.d"
mkdir -p "$WEB_ROOT" "$SRVCTL_STATE_DIR" "$SRVCTL_LOCK_DIR" "$SITES_AVAILABLE" "$SRVCTL_NGINX_CUSTOM_DIR" \
    "$SRVCTL_LOGROTATE_DIR" "$SRVCTL_FPM_DIR" "$SRVCTL_SYSTEMD_DIR" "$SRVCTL_PHP_POOL_DIR"
chmod 700 "$SITES_AVAILABLE"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/lib.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/core.sh"
SRVCTL_TEMPLATES="${REPO_ROOT}/templates"
REDIS_REQUIRE_DEFAULT_OFF=false

CALLS="${WORK}/calls.log"
: > "$CALLS"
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
nginx() { printf 'nginx %s\n' "$*" >> "$CALLS"; [[ -z "${NGINX_FAIL:-}" ]]; }
# shellcheck disable=SC2329
systemctl() {
    printf 'systemctl %s\n' "$*" >> "$CALLS"
    if [[ "$*" == "reload nginx" && -n "${RELOAD_FAIL:-}" ]]; then return 1; fi
    return 0
}
# shellcheck disable=SC2329
chmod() { printf 'chmod %s\n' "$*" >> "$CALLS"; command chmod "$@"; }
# shellcheck disable=SC2329
chown() { printf 'chown %s\n' "$*" >> "$CALLS"; command chown "$@"; }
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/domain.sh"

cnt() { grep -c -- "$1" "$CALLS" || true; }
leftover() { local n=0 f; for f in "$SITES_AVAILABLE"/.srvctl-vhost*; do [[ -e "$f" ]] && n=$((n + 1)); done; echo "$n"; }
mode_of() { _stat_mode "$1"; }

echo "== _domain_log_dir_ensure: modlar =="
D1="ensure.test"
: > "$CALLS"
_domain_log_dir_ensure "$D1" "web_ensure_test"; rc=$?
assert_eq "$rc" "0" "ensure başarılı"
assert_eq "$(mode_of "$SRVCTL_DOMAIN_LOG_ROOT")" "751" "kök dizin 751"
assert_eq "$(mode_of "${SRVCTL_DOMAIN_LOG_ROOT}/${D1}")" "750" "alan dizini 750"
assert_contains "$(cat "$CALLS")" "root:web_ensure_test ${SRVCTL_DOMAIN_LOG_ROOT}/${D1}" "alan dizini root:web_<sname> sahiplenmeye çalışılır"
_domain_log_dir_ensure "$D1" "web_ensure_test"; assert_eq "$?" "0" "ensure ikinci kez de başarılı (idempotent)"

echo "== _domain_log_dir_ensure: V7 önceden konmuş bağ (gerçek) =="
VICTIM="${WORK}/victim"
mkdir -m 700 "$VICTIM"
SAVE_ROOT="$SRVCTL_DOMAIN_LOG_ROOT"
# kök düzeyinde bağ
SRVCTL_DOMAIN_LOG_ROOT="${WORK}/linkroot"
ln -s "$VICTIM" "$SRVCTL_DOMAIN_LOG_ROOT"
: > "$CALLS"
_domain_log_dir_ensure "v7.test" "web_v7_test"; rc=$?
assert_eq "$rc" "1" "kök düzeyi bağ: ensure reddeder"
assert_eq "$(mode_of "$VICTIM")" "700" "kök düzeyi bağ: hedefin modu değişmedi"
assert_eq "$(cnt "$VICTIM")" "0" "kök düzeyi bağ: hedefe chmod/chown çağrısı yok"
assert_eq "$([[ -e "${VICTIM}/v7.test" ]] && echo var || echo yok)" "yok" "kök düzeyi bağ: hedefte alan dizini oluşmadı"
# alan düzeyinde bağ
SRVCTL_DOMAIN_LOG_ROOT="$SAVE_ROOT"
ln -s "$VICTIM" "${SRVCTL_DOMAIN_LOG_ROOT}/v7b.test"
: > "$CALLS"
_domain_log_dir_ensure "v7b.test" "web_v7b_test"; rc=$?
assert_eq "$rc" "1" "alan düzeyi bağ: ensure reddeder"
assert_eq "$(mode_of "$VICTIM")" "700" "alan düzeyi bağ: hedefin modu değişmedi"
assert_eq "$(cnt "$VICTIM")" "0" "alan düzeyi bağ: hedefe chmod/chown çağrısı yok"
# sarkan bağ
ln -s "${WORK}/yok-boyle-bir-yer" "${SRVCTL_DOMAIN_LOG_ROOT}/v7c.test"
_domain_log_dir_ensure "v7c.test" "web_v7c_test"; assert_eq "$?" "1" "sarkan bağ: ensure reddeder"
assert_eq "$([[ -e "${WORK}/yok-boyle-bir-yer" ]] && echo var || echo yok)" "yok" "sarkan bağın hedefi oluşturulmadı"
# aynı adda düz dosya
: > "${SRVCTL_DOMAIN_LOG_ROOT}/dosya.test"
_domain_log_dir_ensure "dosya.test" "web_dosya_test"; assert_eq "$?" "1" "alan adında düz dosya: ensure reddeder"
assert_eq "$([[ -f "${SRVCTL_DOMAIN_LOG_ROOT}/dosya.test" ]] && echo dosya || echo degisti)" "dosya" "düz dosya yerinde"
SRVCTL_DOMAIN_LOG_ROOT="${WORK}/dosyaroot"
: > "$SRVCTL_DOMAIN_LOG_ROOT"
_domain_log_dir_ensure "d.test" "web_d_test"; assert_eq "$?" "1" "kök adında düz dosya: ensure reddeder"
SRVCTL_DOMAIN_LOG_ROOT="$SAVE_ROOT"
# geçersiz alan adı
_domain_log_dir_ensure "../x" "web_x"; assert_eq "$?" "1" "geçersiz alan adı reddedilir"
assert_eq "$([[ -e "${WORK}/x" ]] && echo var || echo yok)" "yok" "geçersiz alan adı: dizin oluşmadı"
# son koşul: kök-yalnız değilse ret
( _dir_root_only() { return 1; }; _domain_log_dir_ensure "son.test" "web_son_test" ); assert_eq "$?" "1" "son koşul _dir_root_only sağlanmazsa ret"

echo "== _domain_repair_log_paths: fixture =="
sn() { safe_name "$1"; }
mk_vhost() {
    local mode="$1" d="$2" tpl="${SRVCTL_TEMPLATES}/nginx/vhost.conf.tpl" txt p r
    [[ "$mode" == "ssl" ]] && tpl="${SRVCTL_TEMPLATES}/nginx/vhost-ssl.conf.tpl"
    txt="$(<"$tpl")"
    p='/var/log/srvctl/{{DOMAIN}}/'; r='{{WEB_ROOT}}/{{DOMAIN}}/logs/'
    printf '%s\n' "${txt//"$p"/$r}" > "${WORK}/old-${mode}.tpl"
    render_template "${WORK}/old-${mode}.tpl" "DOMAIN=${d}" "SAFE_NAME=$(sn "$d")" "WEB_ROOT=${WEB_ROOT}" \
        "PHP_VERSION=8.3" RL_REQ_ZONE=rz RL_REQ_BURST=5 RL_LOGIN_ZONE=lz RL_LOGIN_BURST=2 RL_CONN=10 \
        "RL_SENSITIVE_PATHS=wp-login" "DENY_DIRS=app|system" > "${SITES_AVAILABLE}/${d}.conf"
    chmod 644 "${SITES_AVAILABLE}/${d}.conf"
}
fresh_new() {
    local mode="$1" d="$2" tpl="${SRVCTL_TEMPLATES}/nginx/vhost.conf.tpl" out p r
    [[ "$mode" == "ssl" ]] && tpl="${SRVCTL_TEMPLATES}/nginx/vhost-ssl.conf.tpl"
    out="$(render_template "$tpl" "DOMAIN=${d}" "SAFE_NAME=$(sn "$d")" "WEB_ROOT=${WEB_ROOT}" \
        "PHP_VERSION=8.3" RL_REQ_ZONE=rz RL_REQ_BURST=5 RL_LOGIN_ZONE=lz RL_LOGIN_BURST=2 RL_CONN=10 \
        "RL_SENSITIVE_PATHS=wp-login" "DENY_DIRS=app|system")"
    # şablonun düz '/var/log/srvctl/' önekini test kökü (SRVCTL_DOMAIN_LOG_ROOT dikişi) ile eşle
    p="/var/log/srvctl/${d}/"; r="${SRVCTL_DOMAIN_LOG_ROOT}/${d}/"
    printf '%s\n' "${out//"$p"/$r}"
}
run_paths() { local d="$1"; _domain_repair_log_paths "$d" "$(sn "$d")" "web_$(sn "$d")" "8.3" >/dev/null 2>&1; }

for mode in http ssl; do
    echo "== _domain_repair_log_paths: ${mode} vhost =="
    d="${mode}.log-paths.test"
    mk_vhost "$mode" "$d"
    cp -p "${SITES_AVAILABLE}/${d}.conf" "${WORK}/before-${mode}.conf"
    : > "$CALLS"
    run_paths "$d"; rc=$?
    assert_eq "$rc" "0" "${mode}: başarılı"
    n="$(diff "${WORK}/before-${mode}.conf" "${SITES_AVAILABLE}/${d}.conf" | grep -c '^[<>]')"
    assert_eq "$n" "4" "${mode}: tam olarak 2 satır değişti (2 silinen + 2 eklenen)"
    changed="$(diff "${WORK}/before-${mode}.conf" "${SITES_AVAILABLE}/${d}.conf" | grep '^>')"
    assert_contains "$changed" "access_log ${SRVCTL_DOMAIN_LOG_ROOT}/${d}/access.log security;" "${mode}: access_log yeni yolda"
    assert_contains "$changed" "error_log  ${SRVCTL_DOMAIN_LOG_ROOT}/${d}/error.log warn;" "${mode}: error_log yeni yolda (boşluklar korundu)"
    assert_eq "$(cmp -s <(fresh_new "$mode" "$d") "${SITES_AVAILABLE}/${d}.conf" && echo ayni || echo fark)" "ayni" "${mode}: sonuç yeni şablonun taze render'ıyla bayt bayt aynı"
    assert_eq "$(mode_of "${SITES_AVAILABLE}/${d}.conf")" "644" "${mode}: dosya modu korundu"
    assert_eq "$(cnt "^nginx -t")" "1" "${mode}: nginx -t bir kez"
    assert_eq "$(cnt "^systemctl reload nginx")" "1" "${mode}: reload bir kez"
    assert_eq "$([[ -f "${SRVCTL_LOGROTATE_DIR}/srvctl-$(sn "$d")" ]] && echo var || echo yok)" "var" "${mode}: logrotate dosyası üretildi"
    assert_contains "$(cat "${SRVCTL_LOGROTATE_DIR}/srvctl-$(sn "$d")")" "/var/log/srvctl/${d}/*.log {" "${mode}: logrotate kök stanza'sı yeni yolda"
    # idempotent
    cp -p "${SITES_AVAILABLE}/${d}.conf" "${WORK}/after1-${mode}.conf"
    command rm -f "${SRVCTL_LOGROTATE_DIR}/srvctl-$(sn "$d")"
    : > "$CALLS"
    run_paths "$d"; rc=$?
    assert_eq "$rc" "0" "${mode}: ikinci çalışma başarılı"
    assert_eq "$(cmp -s "${WORK}/after1-${mode}.conf" "${SITES_AVAILABLE}/${d}.conf" && echo ayni || echo fark)" "ayni" "${mode}: ikinci çalışmada vhost değişmedi"
    assert_eq "$(cnt "^systemctl reload")" "0" "${mode}: ikinci çalışmada reload yok"
    assert_eq "$(cnt "^nginx")" "0" "${mode}: ikinci çalışmada nginx -t yok"
    assert_eq "$([[ -f "${SRVCTL_LOGROTATE_DIR}/srvctl-$(sn "$d")" ]] && echo var || echo yok)" "var" "${mode}: logrotate her çalışmada yeniden üretilir"
done

echo "== _domain_repair_log_paths: custom.d'de eski önek =="
d="custom.log-paths.test"
mk_vhost http "$d"
cp -p "${SITES_AVAILABLE}/${d}.conf" "${WORK}/before-custom.conf"
mkdir -p "${SRVCTL_NGINX_CUSTOM_DIR}/$(sn "$d")"
printf 'access_log %s/%s/logs/extra.log;\n' "$WEB_ROOT" "$d" > "${SRVCTL_NGINX_CUSTOM_DIR}/$(sn "$d")/00-custom.conf"
: > "$CALLS"
out="$(_domain_repair_log_paths "$d" "$(sn "$d")" "web_$(sn "$d")" "8.3" 2>&1)"; rc=$?
assert_eq "$rc" "1" "custom.d eski önek: ret"
assert_eq "$(cmp -s "${WORK}/before-custom.conf" "${SITES_AVAILABLE}/${d}.conf" && echo ayni || echo fark)" "ayni" "custom.d eski önek: vhost bayt bayt geri"
assert_eq "$(cnt "^systemctl reload")" "0" "custom.d eski önek: reload yok"
assert_eq "$(cnt "^nginx")" "0" "custom.d eski önek: nginx -t çalışmadı"
assert_contains "$out" "00-custom.conf" "custom.d eski önek: güvenlik olayı dosya adını yazar"
assert_not_contains "$out" "extra.log" "custom.d eski önek: dosya İÇERİĞİ yazılmaz"
assert_eq "$(leftover)" "0" "custom.d eski önek: geçici dosya kalmadı"

echo "== _domain_repair_log_paths: nginx -t başarısız =="
d="ngfail.log-paths.test"
mk_vhost ssl "$d"
cp -p "${SITES_AVAILABLE}/${d}.conf" "${WORK}/before-ngfail.conf"
: > "$CALLS"
NGINX_FAIL=1 _domain_repair_log_paths "$d" "$(sn "$d")" "web_$(sn "$d")" "8.3" >/dev/null 2>&1; rc=$?
assert_eq "$rc" "1" "nginx -t başarısız: ret"
assert_eq "$(cmp -s "${WORK}/before-ngfail.conf" "${SITES_AVAILABLE}/${d}.conf" && echo ayni || echo fark)" "ayni" "nginx -t başarısız: vhost bayt bayt geri"
assert_eq "$(cnt "^systemctl reload")" "0" "nginx -t başarısız: reload yok"
echo "== _domain_repair_log_paths: reload başarısız =="
: > "$CALLS"
RELOAD_FAIL=1 _domain_repair_log_paths "$d" "$(sn "$d")" "web_$(sn "$d")" "8.3" >/dev/null 2>&1; rc=$?
assert_eq "$rc" "1" "reload başarısız: ret"
assert_eq "$(cmp -s "${WORK}/before-ngfail.conf" "${SITES_AVAILABLE}/${d}.conf" && echo ayni || echo fark)" "ayni" "reload başarısız: vhost bayt bayt geri"

echo "== _domain_repair_log_paths: vhost bağ / yok =="
d="link.log-paths.test"
mk_vhost http "$d"
cp -p "${SITES_AVAILABLE}/${d}.conf" "${WORK}/lnk-hedef.conf"
command rm -f "${SITES_AVAILABLE}/${d}.conf"
ln -s "${WORK}/lnk-hedef.conf" "${SITES_AVAILABLE}/${d}.conf"
: > "$CALLS"
run_paths "$d"; rc=$?
assert_eq "$rc" "1" "vhost sembolik bağ: ret"
assert_eq "$(cmp -s "${WORK}/before-http.conf" "${WORK}/lnk-hedef.conf" && echo ayni || echo fark)" "fark" "(fixture: hedef farklı alan için üretildi)"
assert_contains "$(cat "${WORK}/lnk-hedef.conf")" "${WEB_ROOT}/${d}/logs/access.log" "vhost bağ: hedef dosyaya yazılmadı"
assert_eq "$(cnt "^systemctl reload")" "0" "vhost bağ: reload yok"
assert_eq "$(leftover)" "0" "vhost bağ: geçici dosya yok"
run_paths "yok.log-paths.test"; assert_eq "$?" "1" "vhost yok: ret"
d="grupyaz.log-paths.test"
mk_vhost http "$d"
command chmod 770 "$SITES_AVAILABLE"
run_paths "$d"; assert_eq "$?" "1" "vhost dizini kök-yalnız değil: ret"
assert_contains "$(cat "${SITES_AVAILABLE}/${d}.conf")" "${WEB_ROOT}/${d}/logs/access.log" "vhost dizini kök-yalnız değil: vhost değişmedi"
command chmod 700 "$SITES_AVAILABLE"

echo "== _domain_repair_log_paths: satır sonu/boşluk/ters bölü korunur =="
d="bytes.log-paths.test"
OLD="${WEB_ROOT}/${d}/logs/"
printf 'server {\r\n    access_log %saccess.log security;   \r\n    root /x\\y;\n\terror_log\t%serror.log\twarn;\n    # access_log %skomentli.log;\n    location / { access_log off; }\n}\n    error_log %slast.log' "$OLD" "$OLD" "$OLD" "$OLD" > "${SITES_AVAILABLE}/${d}.conf"
EXP="${WORK}/bytes.expected"
# yorum satırında eski önek KALIR; kapalı kalan doğrulama bunu yakalar => bu fixture'da ret beklenir
run_paths "$d"; rc=$?
assert_eq "$rc" "1" "yorum satırında eski önek kalırsa kapalı kalan doğrulama reddeder"
assert_eq "$(cmp -s "${SITES_AVAILABLE}/${d}.conf" <(printf 'server {\r\n    access_log %saccess.log security;   \r\n    root /x\\y;\n\terror_log\t%serror.log\twarn;\n    # access_log %skomentli.log;\n    location / { access_log off; }\n}\n    error_log %slast.log' "$OLD" "$OLD" "$OLD" "$OLD") && echo ayni || echo fark)" "ayni" "ret sonrası dosya bayt bayt eski hâlinde"
# yorum satırı olmadan: yalnız 3 yönerge satırı değişir, CRLF/sekme/ters bölü/sondaki boşluk/son satırda newline yokluğu korunur
printf 'server {\r\n    access_log %saccess.log security;   \r\n    root /x\\y;\n\terror_log\t%serror.log\twarn;\n    location / { access_log off; }\n}\n    error_log %slast.log' "$OLD" "$OLD" "$OLD" > "${SITES_AVAILABLE}/${d}.conf"
NEW="${SRVCTL_DOMAIN_LOG_ROOT}/${d}/"
printf 'server {\r\n    access_log %saccess.log security;   \r\n    root /x\\y;\n\terror_log\t%serror.log\twarn;\n    location / { access_log off; }\n}\n    error_log %slast.log' "$NEW" "$NEW" "$NEW" > "$EXP"
run_paths "$d"; rc=$?
assert_eq "$rc" "0" "bayt fixture: başarılı"
assert_eq "$(cmp -s "$EXP" "${SITES_AVAILABLE}/${d}.conf" && echo ayni || echo fark)" "ayni" "bayt fixture: CRLF, sekme, ters bölü, sondaki boşluk ve son satırda newline yokluğu korundu"

echo "== statik: _domain_repair_log_paths kiracı logs/ dizinine dokunmaz =="
BODY="$(declare -f _domain_repair_log_paths)"
# shellcheck disable=SC2016  # desen düz metin
assert_not_contains "$BODY" '${base}/logs' "gövdede \${base}/logs geçmez"
assert_not_contains "$BODY" 'chown -R' "gövdede özyinelemeli chown yok"
assert_not_contains "$BODY" 'rm -rf' "gövdede rm -rf yok"
# shellcheck disable=SC2016  # desen düz metin
assert_eq "$(printf '%s' "$BODY" | grep -c 'mktemp "\${vdir}/')" "2" "geçici dosyalar kök-yalnız vhost dizininde (mktemp)"
assert_contains "$BODY" 'mv -f --' "atomik yerleştirme mv -f --"
assert_contains "$BODY" "_dir_root_only \"\$vdir\"" "vhost dizini kök-yalnız doğrulanır"

echo "== _domain_repair: adım sırası =="
_setup_domain() {
    local domain="$1" sname
    sname=$(safe_name "$domain")
    mkdir -p "${WEB_ROOT}/${domain}"
    _domain_write_credentials "$domain" "${WEB_ROOT}/${domain}" "web_${sname}" "8.3" \
        "db_${sname}" "usr_${sname}" "cleanpassdb1234" \
        "redis_${sname}" "cleanpassredis1234" "${sname}:"
}
eval "_real$(declare -f _domain_log_dir_ensure)"
eval "_real$(declare -f _domain_render_fpm_unit)"
# shellcheck disable=SC2329
_domain_log_dir_ensure() { echo "ENSURE" >> "$CALLS"; [[ -z "${ENSURE_FAIL:-}" ]] && _real_domain_log_dir_ensure "$@"; }
# shellcheck disable=SC2329
_domain_repair_log_paths() { echo "LOGPATHS" >> "$CALLS"; [[ -z "${PATHS_FAIL:-}" ]]; }
# shellcheck disable=SC2329
_domain_repair_fix_docroot() { echo "DOCROOT" >> "$CALLS"; }
# shellcheck disable=SC2329
_domain_repair_lock_dir() { echo "LOCK" >> "$CALLS"; }
# shellcheck disable=SC2329
_apply_chroot_php_deps() { echo "CHROOT" >> "$CALLS"; }
# shellcheck disable=SC2329
_chroot_bootid_ensure() { echo "BOOTID" >> "$CALLS"; }
_domain_load_conf_lib() { return 0; }
_domain_repair_fm_step() { return 0; }
# shellcheck disable=SC2329
_domain_render_apparmor_profiles() { echo "apparmor_parser $1" >> "$CALLS"; }
# shellcheck disable=SC2329
_domain_render_fpm_unit() { echo "FPMRENDER" >> "$CALLS"; [[ -z "${REAL_FPM:-}" ]] || _real_domain_render_fpm_unit "$@"; }
# shellcheck disable=SC2329
_domain_activate_fpm_unit() { echo "systemctl enable --now srvctl-fpm-$(safe_name "$1")" >> "$CALLS"; }

dR="order.log-paths.test"
snR="$(safe_name "$dR")"
_setup_domain "$dR"
printf 'listen = /run/php/php8.3-fpm-%s.sock\n' "$snR" > "${SRVCTL_FPM_DIR}/${snR}.conf"
: > "$CALLS"
_domain_repair "$dR" >/dev/null 2>&1
line_of() { grep -n -m1 -- "$1" "$CALLS" | cut -d: -f1; }
LN_ENSURE="$(line_of '^ENSURE')"; LN_PATHS="$(line_of '^LOGPATHS')"; LN_DOC="$(line_of '^DOCROOT')"
LN_LOCK="$(line_of '^LOCK')"; LN_CH="$(line_of '^CHROOT')"; LN_BOOT="$(line_of '^BOOTID')"
LN_AA="$(line_of '^apparmor_parser')"; LN_STOP="$(line_of '^systemctl stop srvctl-fpm-')"
LN_REND="$(line_of '^FPMRENDER')"; LN_ACT="$(line_of '^systemctl enable --now srvctl-fpm-')"
assert_eq "$([[ -n "$LN_ENSURE" && -n "$LN_ACT" ]] && echo var || echo yok)" "var" "çağrı günlüğünde ensure ve FPM aktivasyonu var"
ord() { local prev=0 v ok=ok; for v in "$@"; do [[ -n "$v" ]] && (( v > prev )) || ok=bozuk; prev="${v:-0}"; done; echo "$ok"; }
assert_eq "$(ord "$LN_ENSURE" "$LN_PATHS" "$LN_DOC" "$LN_LOCK" "$LN_CH" "$LN_BOOT" "$LN_AA" "$LN_STOP" "$LN_REND" "$LN_ACT")" "ok" \
    "sıra: ensure < log_paths < docroot < kilit < chroot < bootid < apparmor < fpm stop < render < enable --now"
assert_eq "$([[ -n "$LN_AA" && -n "$LN_ACT" ]] && (( LN_AA < LN_ACT )) && echo once || echo sonra)" "once" "apparmor_parser, systemctl enable --now srvctl-fpm-*'dan ÖNCE"
assert_eq "$(cnt "^apparmor_parser ${dR}")" "1" "AppArmor tek kez (taşınmış blok, kopya yok)"

echo "== _domain_repair: ensure başarısız => FPM'e dokunulmaz =="
: > "$CALLS"
out="$(ENSURE_FAIL=1 _domain_repair "$dR" 2>&1)"; rc=$?
assert_eq "$([[ $rc -ne 0 ]] && echo sifirdan-farkli || echo sifir)" "sifirdan-farkli" "ensure başarısız: repair sıfırdan farklı"
assert_contains "$out" "REDDEDİLDİ" "ensure başarısız: güvenlik olayı yazıldı"
assert_eq "$(cnt "^systemctl stop srvctl-fpm-")" "0" "ensure başarısız: FPM durdurulmadı"
assert_eq "$(cnt "^apparmor_parser")" "0" "ensure başarısız: AppArmor'a dokunulmadı"
assert_eq "$(cnt "^FPMRENDER")" "0" "ensure başarısız: FPM render edilmedi"
assert_eq "$(cnt "^LOGPATHS")" "0" "ensure başarısız: vhost'a dokunulmadı"

echo "== _domain_repair: log_paths başarısız => repair_failed, akış sürer =="
: > "$CALLS"
out="$(PATHS_FAIL=1 _domain_repair "$dR" 2>&1)"; rc=$?
assert_eq "$([[ $rc -ne 0 ]] && echo sifirdan-farkli || echo sifir)" "sifirdan-farkli" "log_paths başarısız: repair sıfırdan farklı"
assert_not_contains "$out" "Domain onarıldı:" "log_paths başarısız: başarı mesajı basılmadı"
assert_eq "$(cnt "^FPMRENDER")" "1" "log_paths başarısız: FPM adımı yine de koştu"

echo "== _domain_repair: izole ve paylaşılan dalda render edilen günlük yolları =="
: > "$CALLS"
REAL_FPM=1 _domain_repair "$dR" >/dev/null 2>&1
FPMC="$(cat "${SRVCTL_FPM_DIR}/${snR}.conf" 2>/dev/null)"
assert_contains "$FPMC" "error_log = /var/log/srvctl/${dR}/php-fpm-master.log" "izole: master error_log yeni kökte"
assert_contains "$FPMC" "access.log = /var/log/srvctl/${dR}/php-access.log" "izole: access.log yeni kökte"
assert_contains "$FPMC" "slowlog = /var/log/srvctl/${dR}/php-slow.log" "izole: slowlog yeni kökte"
assert_not_contains "$FPMC" "${WEB_ROOT}/${dR}/logs/php-" "izole: kiracı logs/ altına kök günlüğü yok"
dS="shared.log-paths.test"
_setup_domain "$dS"
: > "$CALLS"
_domain_repair "$dS" >/dev/null 2>&1
POOL="$(cat "${SRVCTL_PHP_POOL_DIR}/$(safe_name "$dS").conf" 2>/dev/null)"
assert_contains "$POOL" "access.log = /var/log/srvctl/${dS}/php-access.log" "paylaşılan: access.log yeni kökte"
assert_contains "$POOL" "slowlog = /var/log/srvctl/${dS}/php-slow.log" "paylaşılan: slowlog yeni kökte"
assert_not_contains "$POOL" "${WEB_ROOT}/${dS}/logs/php-access.log" "paylaşılan: kiracı logs/ altına kök günlüğü yok (access)"
assert_not_contains "$POOL" "${WEB_ROOT}/${dS}/logs/php-slow.log" "paylaşılan: kiracı logs/ altına kök günlüğü yok (slow)"
assert_eq "$([[ -d "${SRVCTL_DOMAIN_LOG_ROOT}/${dS}" ]] && echo var || echo yok)" "var" "paylaşılan: kök günlük dizini pool'dan önce hazır"

echo "== _domain_add: ensure, pool ve vhost üretiminden önce =="
ADD="$(declare -f _domain_add)"
pos() { local pre="${ADD%%"$1"*}"; [[ "$pre" == "$ADD" ]] && echo 999999 || echo "${#pre}"; }
P_ENS="$(pos '_domain_log_dir_ensure')"; P_POOL="$(pos 'php-fpm/pool.conf.tpl')"; P_VH="$(pos '_domain_write_vhost')"; P_MK="$(pos "mkdir -p \"\${base}\"")"
assert_eq "$(( P_ENS < P_POOL && P_ENS < P_VH ))" "1" "_domain_add: ensure pool/vhost üretiminden önce"
assert_eq "$(( P_ENS < P_MK ))" "1" "_domain_add: ensure alan dizin yapısından da önce"
AFTER_ENS="${ADD#*_domain_log_dir_ensure}"
assert_contains "${AFTER_ENS:0:200}" "|| error" "_domain_add: ensure başarısızsa hata ile durur"
assert_contains "$ADD" "_domain_write_logrotate" "_domain_add: logrotate ortak yardımcıdan"
assert_not_contains "$ADD" '/etc/logrotate.d/srvctl' "_domain_add: sabit logrotate yolu yok"

echo "== _domain_purge_resources: kök günlük dizini =="
PURGE="$(declare -f _domain_purge_resources)"
assert_contains "$PURGE" 'SRVCTL_LOGROTATE_DIR' "purge: logrotate yolu dikişten"
assert_not_contains "$PURGE" '/etc/logrotate.d/srvctl' "purge: sabit logrotate yolu yok"
assert_contains "$PURGE" "validate_domain \"\$domain\"" "purge: alan adı doğrulanır"
assert_contains "$PURGE" "-n \"\${SRVCTL_DOMAIN_LOG_ROOT:-}\"" "purge: boş kök koruması"
dP="purge.log-paths.test"
mkdir -p "${SRVCTL_DOMAIN_LOG_ROOT}/${dP}" "${SRVCTL_DOMAIN_LOG_ROOT}/komsu.test"
: > "${SRVCTL_DOMAIN_LOG_ROOT}/${dP}/access.log"; : > "${SRVCTL_DOMAIN_LOG_ROOT}/komsu.test/access.log"
: > "${SRVCTL_LOGROTATE_DIR}/srvctl-$(safe_name "$dP")"
aa-disable() { return 0; }
certbot() { return 0; }
userdel() { return 0; }
groupdel() { return 0; }
( _domain_purge_resources "" ) >/dev/null 2>&1
assert_eq "$([[ -d "${SRVCTL_DOMAIN_LOG_ROOT}/${dP}" ]] && echo var || echo yok)" "var" "boş alan: hiçbir şey silinmedi"
( _domain_purge_resources "$dP" "" 1 1 ) >/dev/null 2>&1
assert_eq "$([[ -e "${SRVCTL_DOMAIN_LOG_ROOT}/${dP}" ]] && echo var || echo yok)" "yok" "purge: alanın kök günlük dizini silindi"
assert_eq "$([[ -e "${SRVCTL_DOMAIN_LOG_ROOT}/komsu.test/access.log" ]] && echo var || echo yok)" "var" "purge: komşu alanın günlükleri duruyor"
assert_eq "$([[ -d "$SRVCTL_DOMAIN_LOG_ROOT" ]] && echo var || echo yok)" "var" "purge: kök günlük dizini duruyor"
assert_eq "$([[ -e "${SRVCTL_LOGROTATE_DIR}/srvctl-$(safe_name "$dP")" ]] && echo var || echo yok)" "yok" "purge: logrotate dosyası dikişten silindi"

command rm -rf "$WORK"
test_summary
