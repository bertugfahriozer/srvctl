#!/bin/bash
# shellcheck disable=SC2034,SC2317,SC2329
# 'srvctl security audit' — _check_ws_proxy (ws-proxy açık alanın denetimi).
#   A  _check_ws_proxy tek başına: ws yok → sessiz; sağlam → PASS; her bozulma → FAIL/WARN
#   B  errexit'li (bin/srvctl 'set -euo pipefail') kabukta cmd_security audit uçtan uca: ws FAIL/PASS satırı + sonuç bölümü + rc
set -uo pipefail
umask 077
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "${REPO_ROOT}/tests/ws_env.sh"
source "${REPO_ROOT}/lib/security.sh"
set +e
if (( WS_HAVE_SOCK == 0 )); then echo "── python3 yok: soket gerektiren testler çalışamaz — ATLANDI ──"; test_summary; exit 0; fi

P=""; F=""; W=""
_p() { P+="$1"$'\n'; }; _f() { F+="$1"$'\n'; }; _w() { W+="$1"$'\n'; }
chk() { P=""; F=""; W=""; _check_ws_proxy _p _f _w "$D" "$S"; CRC=$?; }
on_ok() { ( _edge_ws_cmd "$D" on ) >"$OUTF" 2>&1; }
rewrite_file() { printf '%s\n' "$1" > "$WSF"; _edge_rec_set "$S" ws-board "$(_sha "$WSF")" "$WSF" "tpl=1"; }

echo "══ A: _check_ws_proxy ══"
ws_reset
chk; assert_eq "${CRC}|${P}|${F}|${W}" "0|||" "K17e: ws-proxy kullanılmıyor (kayıt ve dosya yok) → HİÇ çıktı"
on_ok; chk
assert_eq "$CRC" "0" "K17f: sağlam alan: rc 0"
assert_contains "$P" "ws-proxy dosyası srvctl üretimi" "K17f: sağlam alan → PASS"
assert_eq "${F}${W}" "" "K17f: sağlam alan: FAIL/WARN YOK"
OK_FILE=$(cat "$WSF")

printf 'FRAMEWORK=ci4\n' > "${WEB_ROOT}/${D}/.srvctl-meta"; chk
assert_contains "$F" "WORKER_COMMAND" "K17a: WORKER_COMMAND boş → FAIL"; assert_eq "$P" "" "K17a: PASS yok"
printf 'FRAMEWORK=ci4\nWORKER_COMMAND=spark board:serve\n' > "${WEB_ROOT}/${D}/.srvctl-meta"

c="${OK_FILE//http:\/\/unix:$SOCK/http:\/\/unix:\/var\/www\/baska.com\/shared\/ws\/board.sock}"
assert_ne "$c" "$OK_FILE" "(ön koşul) proxy_pass satırı oynatıldı"
rewrite_file "$c"; assert_ok _edge_is_generated "$S" "$WSF"; chk
assert_contains "$F" "proxy_pass" "K17b: proxy_pass başka alanın yoluna değişti (kayıtla EŞİT sha) → FAIL"; assert_eq "$P" "" "K17b: PASS yok"
rewrite_file "${OK_FILE}"$'\n'"location = /x { proxy_pass http://unix:${SOCK}; }"; chk
assert_contains "$F" "proxy_pass" "K17b: ikinci proxy_pass → FAIL"
rewrite_file "${OK_FILE}"$'\n'"add_header X-A b;"; chk
assert_contains "$F" "add_header" "K17b: dosyada add_header → FAIL"
rewrite_file "${OK_FILE}"$'\n'"# proxy_pass http://unix:/x; add_header yorum"; chk
assert_eq "${F}" "" "K17b: YORUM satırındaki proxy_pass/add_header FAIL üretmez"
rewrite_file "$OK_FILE"
printf '# oynandi\n' >> "$WSF"; chk
assert_contains "$F" "kaydıyla eşleşmiyor" "dosya değiştirildi (kayıt eski) → FAIL"
rewrite_file "$OK_FILE"

rm -f "$SOCK"; ln -s "${FM_STUBS}/fixture" "$SOCK"; chk
assert_contains "$F" "sembolik bağ" "K17c: board.sock sembolik bağ → FAIL"; assert_eq "$P" "" "K17c: PASS yok"
rm -f "$SOCK"; ws_sock_make "$SOCK"
rm -rf "$WSDIR"; mkdir -p "${WSDIR}.gercek"; ln -s "${WSDIR}.gercek" "$WSDIR"; chk
assert_contains "$F" "sembolik bağ" "K17c: shared/ws sembolik bağ → FAIL"
rm -f "$WSDIR"; rm -rf "${WSDIR}.gercek"; mkdir -p "$WSDIR"; chmod 750 "$WSDIR"; ws_sock_make "$SOCK"
chmod 770 "$WSDIR"; chk; assert_contains "$F" "750" "shared/ws modu 770 → FAIL"; chmod 750 "$WSDIR"
WS_OWNER="web_baska"; chk; assert_contains "$F" "sahibi" "shared/ws yabancı sahip → FAIL"; WS_OWNER="web_${S}"
mv "${WEB_ROOT}/${D}/shared" "${WEB_ROOT}/${D}.shared-gercek"; ln -s "${WEB_ROOT}/${D}.shared-gercek" "${WEB_ROOT}/${D}/shared"; chk
assert_contains "$F" "/shared sembolik bağ" "K17c: shared/ sembolik bağ (ws/ ve board.sock gerçek) → FAIL"; assert_eq "$P" "" "K17c: shared bağ: PASS yok"
rm -f "${WEB_ROOT}/${D}/shared"; mv "${WEB_ROOT}/${D}.shared-gercek" "${WEB_ROOT}/${D}/shared"

rm -f "$WSF"; chk
assert_contains "$F" "kayıtlı ama" "K17d: kayıt var dosya yok → FAIL"; assert_contains "$F" "yok" "K17d: 'yok' iletisi"
rewrite_file "$OK_FILE"
rm -f "$EREC"; chk
assert_contains "$F" "kaydıyla eşleşmiyor" "kayıtsız dosya (kayıt silindi) → FAIL"
rewrite_file "$OK_FILE"

WORKER_ACTIVE=0; chk; assert_contains "$F" "aktif worker yok" "aktif worker yok → FAIL"; assert_eq "$W" "" "worker yok: WARN değil FAIL"; WORKER_ACTIVE=1
printf 'server {\n    listen 443 ssl;\n    include /etc/nginx/custom.d/example_com/*.conf;\n    access_log %s/access.log security;\n}\n' "$LOGD" > "$VHOST"; chk
assert_contains "$F" "vhost sırası" "vhost edge.d sırası bozuk → FAIL"; ws_vhost

command rm -f "${SRVCTL_APPARMOR_DIR}/srvctl-${S}-cli"; chk
assert_contains "$W" "AppArmor kuralı yok" "AppArmor kuralı yok → WARN"; assert_eq "$F" "" "AppArmor: FAIL DEĞİL"
printf '  %s rw,\n' "$SOCK" > "${SRVCTL_APPARMOR_DIR}/srvctl-${S}-cli"
AA_OUT=$(printf '1 profiles are loaded.\n0 profiles are in enforce mode.\n1 profiles are in complain mode.\n   srvctl-%s-cli\n0 processes have profiles defined.' "$S"); chk
assert_contains "$W" "enforce modda değil" "AppArmor complain → WARN"
AA_OUT=$(printf '1 profiles are loaded.\n1 profiles are in enforce mode.\n   srvctl-%s-cli\n0 processes have profiles defined.' "$S")
WS_REALIP=0; chk; assert_contains "$W" "real_ip_header" "real_ip_header yok → WARN"; WS_REALIP=1
WS_WWW_GROUPS="www-data"; chk; assert_contains "$W" "www-data" "www-data grubu yok → WARN"; WS_WWW_GROUPS="www-data ${WS_OWNER}"
SS_OUT=""; chk; assert_contains "$W" "dinlemiyor" "worker türetilen yolda dinlemiyor (ss -xlp boş) → WARN"; assert_eq "$F" "" "ss: FAIL DEĞİL"
SS_OUT=$(printf 'u_str LISTEN 0 4096 /baska/yol.sock 1 * 0 users:(("php",pid=4242,fd=5))'); chk; assert_contains "$W" "dinlemiyor" "worker başka yolda dinliyor → WARN"
SS_OUT=$(printf 'u_str LISTEN 0 4096 %s 1 * 0 users:(("php",pid=999,fd=5))' "$SOCK"); chk; assert_contains "$W" "dinlemiyor" "yolu başka PID dinliyor → WARN"
SS_OUT=$(printf 'u_str LISTEN 0 4096 %s 12345 * 0 users:(("php",pid=4242,fd=5))' "$SOCK"); chk
assert_eq "${F}${W}" "" "her şey düzeltilince FAIL/WARN YOK"
# yabancı (kayıtsız) dosya + kayıt hiç yok: dosya var ⇒ denetlenir
ws_reset; mkdir -p "${SRVCTL_NGINX_EDGE_DIR}/${S}"; printf 'location = /ws/board { return 204; }\n' > "$WSF"; chk
assert_contains "$F" "kaydıyla eşleşmiyor" "kayıtsız yabancı 30-srvctl-ws-board.conf → FAIL"

echo "══ B: errexit'li kabukta cmd_security audit uçtan uca ══"
export REPO_ROOT
cat > "${FM_STUBS}/audit-child.sh" <<'CHILD'
set -euo pipefail
source "${REPO_ROOT}/tests/ws_env.sh"
source "${REPO_ROOT}/lib/security.sh"
ws_reset
export SRVCTL_LOCK_DIR="${FM_STUBS}/lock" SRVCTL_LOGROTATE_DIR="${FM_STUBS}/lr" SRVCTL_FPM_DIR="${FM_STUBS}/fpm" SRVCTL_SYSTEMD_DIR="${FM_STUBS}/systemd" SRVCTL_PHP_ETC="${FM_STUBS}/php"
mkdir -p "$SRVCTL_LOGROTATE_DIR" "$SRVCTL_FPM_DIR" "$SRVCTL_SYSTEMD_DIR" "${SRVCTL_PHP_ETC}/8.3/fpm/pool.d" "${SRVCTL_LOCK_DIR}/locks/${S}"
printf 'PHP_VERSION=8.3\n' > "${WEB_ROOT}/${D}/.credentials"
: > "${SRVCTL_LOCK_DIR}/locks/${S}/deploy-${S}.lock"; : > "${SRVCTL_LOGROTATE_DIR}/srvctl-${S}"; : > "${SRVCTL_SYSTEMD_DIR}/srvctl-fpm-${S}.service"
printf 'error_log = %s/php-fpm-master.log\n' "$LOGD" > "${SRVCTL_FPM_DIR}/${S}.conf"
log_action() { :; }
if ! type -t mapfile >/dev/null 2>&1; then
    mapfile() {
        local _n="$2" _l _i=0
        eval "${_n}=()"
        while IFS= read -r _l; do eval "${_n}[${_i}]=\${_l}"; _i=$((_i + 1)); done
    }
fi
stat() {
    if [[ "${1:-}" == "-c" ]]; then
        case "${2:-}" in
            %a) if [[ "${3:-}" == "${WEB_ROOT}/${D}/" ]]; then echo 751; else command stat -f '%Lp' "$3"; fi; return ;;
            %U) echo root; return 0 ;;
        esac
    fi
    command stat "$@"
}
systemctl() {
    case "${1:-}" in
        reload) echo r >> "$RELOAD_LOG" ;;
        is-active) [[ "${*: -1}" == srvctl-fpm-*.service ]] ;;
        list-units) printf 'srvctl-worker-%s@default.service loaded active running pano worker\n' "$S" ;;
        show) if [[ "${*: -1}" == srvctl-worker-* ]]; then echo 4242; else echo 0; fi ;;
        *) return 1 ;;
    esac
}
case "${WS_CASE}" in
    none) ;;
    on)   cmd_domain ws-proxy example.com on >/dev/null 2>&1 ;;
    link) cmd_domain ws-proxy example.com on >/dev/null 2>&1; rm -f "$SOCK"; ln -s "${FM_STUBS}/fixture" "$SOCK" ;;
    nowk) cmd_domain ws-proxy example.com on >/dev/null 2>&1; printf 'FRAMEWORK=ci4\n' > "${WEB_ROOT}/${D}/.srvctl-meta" ;;
    dis)  cmd_domain ws-proxy example.com on >/dev/null 2>&1
          ss() { return 1; }; aa-status() { return 1; }; id() { if [[ "${1:-}" == "-nG" ]]; then return 1; fi; command id "$@"; } ;;
esac
cmd_security audit
echo "AUDIT_BITTI"
CHILD
: > "${FM_STUBS}/fixture"
audit_child() { OUT=$(WS_CASE="$1" bash "${FM_STUBS}/audit-child.sh" 2>&1); RC=$?; }
audit_child none
assert_eq "$RC" "0" "B1: ws-proxy kullanmayan alan: audit rc 0 (errexit'li)"; assert_contains "$OUT" "Güvenlik Skoru" "B1: sonuç bölümü"; assert_contains "$OUT" "AUDIT_BITTI" "B1: komut döndü"
assert_not_contains "$OUT" "ws-proxy" "B1: ws-proxy kapalı alanda ws satırı YOK (sessiz)"
audit_child on
assert_eq "$RC" "0" "B2: ws-proxy açık+sağlam: audit rc 0 (errexit'li)"; assert_contains "$OUT" "ws-proxy dosyası srvctl üretimi" "B2: ws PASS satırı"
assert_not_contains "$OUT" "ws-proxy: " "B2: ws FAIL/WARN satırı YOK"; assert_contains "$OUT" "Güvenlik Skoru" "B2: sonuç bölümü basıldı"; assert_contains "$OUT" "AUDIT_BITTI" "B2: audit set -e ile ÖLMEDİ"
audit_child link
assert_eq "$RC" "0" "B3: board.sock sembolik bağ: audit yine rc 0 (FAIL sayılır, süreç ölmez)"; assert_contains "$OUT" "FAIL" "B3: FAIL satırı"
assert_contains "$OUT" "ws-proxy: " "B3: ws FAIL satırı"; assert_contains "$OUT" "sembolik bağ" "B3: neden iletide"; assert_contains "$OUT" "AUDIT_BITTI" "B3: audit sonuna kadar gitti"
audit_child nowk
assert_eq "$RC" "0" "B4: WORKER_COMMAND boş: audit rc 0"; assert_contains "$OUT" "WORKER_COMMAND beyan edilmemiş" "B4: FAIL satırı"; assert_contains "$OUT" "AUDIT_BITTI" "B4: sona kadar gitti"
audit_child dis
assert_eq "$RC" "0" "B5: ss/aa-status/id sıfırdan farklı dönerken audit rc 0 (errexit'li)"; assert_contains "$OUT" "AUDIT_BITTI" "B5: audit ÖLMEDİ"
assert_contains "$OUT" "dinlemiyor" "B5: ss başarısız → 'dinlemiyor' WARN satırı (ss çıktısı boş sayıldı)"; assert_contains "$OUT" "www-data" "B5: id başarısız → www-data WARN satırı"; assert_contains "$OUT" "enforce modda değil" "B5: aa-status başarısız → AppArmor WARN satırı"

test_summary
