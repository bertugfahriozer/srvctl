#!/bin/bash
# shellcheck disable=SC2034,SC2317,SC2329  # bu dosyayı source eden testler değişkenleri/işlevleri kullanır; taklitler dolaylı çağrılır
# ws-proxy (srvctl domain ws-proxy) testleri için ORTAK iskele (tests/fm_env.sh üstüne). Çalıştırılabilir test DEĞİLDİR
# (tests/run.sh yalnız test_*.sh'i koşar). errexit'li çocuk kabuklar da bunu source eder: burada 'set -e/+e' DEĞİŞTİRİLMEZ.
#
# Taklitler: nginx -t/-T, systemctl (reload/list-units/show), id, aa-status, ss ve _stat_owner (shared/ws ile board.sock
# WS_OWNER sahipli görünür, geri kalan yollar root). Gerçek unix soketi python3 ile bağlanır; python3 yoksa WS_HAVE_SOCK=0 olur
# ve soket gerektiren testler kendini ATLAR.
umask 077
REPO_ROOT="${REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
source "${REPO_ROOT}/tests/fm_env.sh"
source "${REPO_ROOT}/lib/domconf.sh"
source "${REPO_ROOT}/lib/domain.sh"
source "${REPO_ROOT}/lib/edge.sh"
require_root() { return 0; }
assert_ne() { TESTS_RUN=$((TESTS_RUN + 1)); if [[ "$1" != "$2" ]]; then echo "  PASS ${3:-}"; else echo "  FAIL ${3:-} ('$1' == '$2')"; TESTS_FAIL=$((TESTS_FAIL + 1)); fi; }

D="example.com"; S="example_com"
export SRVCTL_NGINX_EDGE_DIR="${WEB_ROOT}/.edge.d" SRVCTL_APPARMOR_DIR="${WEB_ROOT}/.apparmor.d"
WSDIR="${WEB_ROOT}/${D}/shared/ws"; SOCK="${WSDIR}/board.sock"; LOGD="${SRVCTL_DOMAIN_LOG_ROOT}/${D}"
WSF="${SRVCTL_NGINX_EDGE_DIR}/${S}/30-srvctl-ws-board.conf"; WSH="${SRVCTL_NGINX_CONF_D}/srvctl-ws.conf"
EREC="${SRVCTL_STATE_DIR}/_edge/${S}.edge"; GREC="${SRVCTL_STATE_DIR}/_edge/GLOBAL.edge"
OUTF="${FM_STUBS}/out.txt"
TPL_BOARD="${REPO_ROOT}/templates/nginx/ws-board.conf.tpl"; TPL_HTTP="${REPO_ROOT}/templates/nginx/ws-http.conf.tpl"
WS_OWNER="web_${S}"

_stat_owner() {
    case "$1" in
        */shared/ws|*/shared/ws/board.sock) printf '%s' "$WS_OWNER" ;;
        *) printf 'root' ;;
    esac
}
nginx() {
    case "${1:-}" in
        -t) echo t >> "$NGINX_T_LOG"; if [[ "$NGINX_TEST_RC" != "0" ]]; then echo "nginx: [emerg] mock hata"; return 1; fi ;;
        -T) if [[ "${WS_REALIP:-1}" == "1" ]]; then printf '# configuration file /etc/nginx/conf.d/x.conf:\n    real_ip_header CF-Connecting-IP;\n'; fi ;;
    esac
    return 0
}
systemctl() {
    case "${1:-}" in
        reload) echo r >> "$RELOAD_LOG"; [[ "${SYSTEMCTL_RC:-0}" == "0" ]] ;;
        list-units) if [[ "${WORKER_ACTIVE:-1}" == "1" ]]; then printf 'srvctl-worker-%s@default.service loaded active running pano worker\n' "$S"; fi; return 0 ;;
        show) printf '%s\n' "${WORKER_PID:-4242}" ;;
        *) return 0 ;;
    esac
}
id() { if [[ "${1:-}" == "-nG" && "${2:-}" == "www-data" ]]; then printf '%s\n' "$WS_WWW_GROUPS"; else command id "$@"; fi; }
aa-status() { printf '%s\n' "$AA_OUT"; }
ss() { printf '%s\n' "$SS_OUT"; }

tcount() { local n; n=$(grep -c '^t$' "$NGINX_T_LOG" 2>/dev/null); echo "${n:-0}"; }
_ino() { stat -c '%i' "$1" 2>/dev/null || stat -f '%i' "$1"; }
_mtime() { stat -c '%Y' "$1" 2>/dev/null || stat -f '%m' "$1"; }
_sha() { _domconf_sha256_file "$1"; }

# vhost: $1 alan (varsayılan example.com). 443 bloğunda edge.d include'u custom.d'den ÖNCE; sunucu düzeyi access_log kök günlük dizininde.
ws_vhost() {
    local d="${1:-$D}" s ld
    s=$(safe_name "$d"); ld="${SRVCTL_DOMAIN_LOG_ROOT}/${d}"
    printf 'server {\n    listen 80;\n    server_name %s;\n    return 301 https://$server_name$request_uri;\n}\nserver {\n    listen 443 ssl http2;\n    server_name %s;\n    include /etc/nginx/edge.d/%s/*.conf;\n    include /etc/nginx/custom.d/%s/*.conf;\n    access_log %s/access.log security;\n    error_log  %s/error.log warn;\n    location = /favicon.ico { log_not_found off; access_log off; }\n}\n' \
        "$d" "$d" "$s" "$s" "$ld" "$ld" > "${SITES_AVAILABLE}/${d}.conf"
}
# gerçek unix soketi (python3 bind eder, çıkar; dosya KALIR). $1 yol
ws_sock_make() { python3 -I -c 'import socket, sys; s = socket.socket(socket.AF_UNIX); s.bind(sys.argv[1])' "$1" 2>/dev/null; }
WS_HAVE_SOCK=0; if command -v python3 >/dev/null 2>&1; then WS_HAVE_SOCK=1; fi

# Tüm durumu sağlam bir ci4 alanına sıfırlar (on için uygun; soket var, worker etkin, AppArmor kuralı + enforce, real_ip + grup tamam).
ws_reset() {
    _fm_reset
    rm -rf "${SRVCTL_STATE_DIR:?}/_edge" "${SRVCTL_NGINX_EDGE_DIR:?}" "${SRVCTL_NGINX_CONF_D:?}"/* "${SRVCTL_APPARMOR_DIR:?}" \
        "${WEB_ROOT:?}/${D}/shared" "${SRVCTL_DOMAIN_LOG_ROOT:?}/${D}"
    mkdir -p "$SRVCTL_NGINX_CONF_D" "$SRVCTL_APPARMOR_DIR" "$WSDIR" "$LOGD"
    chmod 750 "$WSDIR" "$LOGD"
    printf 'FRAMEWORK=ci4\nWORKER_COMMAND=spark board:serve\n' > "${WEB_ROOT}/${D}/.srvctl-meta"
    ws_vhost
    printf '  %s rw,\n' "$SOCK" > "${SRVCTL_APPARMOR_DIR}/srvctl-${S}-cli"
    if (( WS_HAVE_SOCK )); then ws_sock_make "$SOCK"; fi
    WS_OWNER="web_${S}"; WORKER_ACTIVE=1; WORKER_PID=4242; WS_REALIP=1; WS_WWW_GROUPS="www-data ${WS_OWNER}"
    AA_OUT=$(printf 'apparmor module is loaded.\n1 profiles are loaded.\n1 profiles are in enforce mode.\n   srvctl-%s-cli\n0 profiles are in complain mode.\n0 processes have profiles defined.' "$S")
    SS_OUT=$(printf 'u_str LISTEN 0 4096 %s 12345 * 0 users:(("php",pid=4242,fd=5))' "$SOCK")
    unset SUDO_USER SRVCTL_USERS_DIR
    NGINX_TEST_RC=0
}
