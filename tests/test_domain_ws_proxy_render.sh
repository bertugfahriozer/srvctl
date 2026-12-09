#!/bin/bash
# shellcheck disable=SC2034,SC2317,SC2329
# ws-proxy şablonları (templates/nginx/ws-board.conf.tpl, ws-http.conf.tpl) ve render çıktısı: bayt kilidi + yapısal kilitler.
#   A  iki şablonun diskteki metni onaylı metinle BİREBİR (bir bayt oynarsa kırmızı)
#   B  render: tek proxy_pass (türetilmiş yol), add_header/error_log/if/{{ yok, günlük konumu, log_format değişken kümesi
#   C  yol uygunsuz / kalan jeton → render reddeder
set -uo pipefail
umask 077
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "${REPO_ROOT}/tests/ws_env.sh"
set +e

echo "══ A: şablon metinleri (bayt kilidi) ══"
EXP_BOARD=$(cat <<'EOF'
# TOKENS: WS_SOCKET LOG_DIR WS_CONN_IP
# Besleyen: lib/edge.sh — yalnız 'srvctl domain ws-proxy <alan> on' (OPT-IN). SRVCTL ÜRETİR — elle düzenlemeyin; 'off' siler.
# Soket yolu alan adından TÜRETİLİR; komut satırından ya da kiracıdan değer girmez. add_header ve error_log KASITLI YOK.
# Bağlantı sınırı AYRI bölgede (conn_per_ip_ws; conf.d/srvctl-ws.conf tanımlar): WS bağlantıları vhost geneli conn_per_ip sayacını tüketmez. WS_CONN_IP: conf/srvctl.conf.
location = /ws/board {
    limit_except GET { deny all; }

    limit_conn conn_per_ip_ws {{WS_CONN_IP}};

    access_log {{LOG_DIR}}/access.log srvctl_ws;

    proxy_pass http://unix:{{WS_SOCKET}};
    proxy_http_version 1.1;
    proxy_set_header Upgrade $srvctl_ws_upgrade;
    proxy_set_header Connection $srvctl_ws_connection;
    proxy_set_header Host $host;
    proxy_set_header X-Forwarded-For $remote_addr;
    proxy_set_header X-Real-IP $remote_addr;
    proxy_set_header X-Forwarded-Proto $scheme;
    proxy_set_header Cookie "";
    proxy_set_header Authorization "";
    proxy_hide_header X-Powered-By;
    proxy_buffering off;
    proxy_connect_timeout 5s;
    proxy_send_timeout 75s;
    proxy_read_timeout 75s;
}
EOF
)
EXP_HTTP=$(cat <<'EOF'
# srvctl: ws-proxy ortak http tanımları. SRVCTL ÜRETİR. Sabit içerik.
map $http_upgrade $srvctl_ws_upgrade {
    default         "";
    "~*^websocket$" websocket;
}
map $http_upgrade $srvctl_ws_connection {
    default         close;
    "~*^websocket$" upgrade;
}
log_format srvctl_ws '$remote_addr - [$time_local] "$request_method $uri" $status $body_bytes_sent $request_time $upstream_status';
# /ws/board'a ÖZEL bağlantı bölgesi: açık WebSocket bağlantıları vhost geneli conn_per_ip sayacını tüketmesin (limit_conn sayısı ws-board.conf.tpl'de).
limit_conn_zone $binary_remote_addr zone=conn_per_ip_ws:10m;
EOF
)
assert_eq "$(cat "$TPL_BOARD")" "$EXP_BOARD" "ws-board.conf.tpl metni onaylı metinle BİREBİR"
assert_eq "$(cat "$TPL_HTTP")" "$EXP_HTTP" "ws-http.conf.tpl metni onaylı metinle BİREBİR"
assert_eq "$(tail -c1 "$TPL_BOARD" | od -An -c | tr -d ' ')" '\n' "ws-board.conf.tpl sonu LF"
assert_eq "$(grep -c '{{' "$TPL_HTTP")" "0" "ws-http.conf.tpl TOKENSİZ"
assert_eq "$(bash "${REPO_ROOT}/tests/test_template_tokens.sh" >/dev/null 2>&1; echo $?)" "0" "mevcut test_template_tokens.sh iki yeni şablonla da geçer (TOKENS beyanı kullanımla eşit)"

echo "══ B: render çıktısı (K18) ══"
ws_reset
R=$(_edge_ws_board_render "$D"); rc=$?
assert_eq "$rc" "0" "render rc 0"
noc() { printf '%s\n' "$1" | grep -v '^[[:space:]]*#'; }
RN=$(noc "$R")
assert_eq "$(printf '%s\n' "$RN" | grep -c '^[[:space:]]*proxy_pass ')" "1" "K18: tek proxy_pass"
assert_eq "$(printf '%s\n' "$RN" | grep '^[[:space:]]*proxy_pass ')" "    proxy_pass http://unix:${SOCK};" "K18: proxy_pass TAM türetilmiş satır (${WEB_ROOT}/<alan>/shared/ws/board.sock)"
assert_eq "$(printf '%s\n' "$RN" | grep -cE '(^|[^a-z_])add_header([^a-z_]|$)')" "0" "K18: add_header YOK"
assert_eq "$(printf '%s\n' "$RN" | grep -cE '(^|[^a-z_])error_log([^a-z_]|$)')" "0" "K18: error_log YOK"
assert_eq "$(printf '%s\n' "$RN" | grep -cE '(^|[^a-z_])if[[:space:]]*\(')" "0" "K18: if YOK"
assert_eq "$(printf '%s\n' "$R" | grep -c '{{')" "0" "K18: kalan jeton YOK"
assert_eq "$(printf '%s\n' "$RN" | grep '^[[:space:]]*access_log ')" "    access_log ${LOGD}/access.log srvctl_ws;" "K18: konum düzeyi access_log kök günlük dizininde, srvctl_ws biçimiyle"
assert_eq "$(printf '%s\n' "$RN" | grep -c '^[[:space:]]*location ')" "1" "yalnız TEK location"
assert_contains "$R" "location = /ws/board {" "tam eşleşmeli konum (=)"
assert_contains "$R" "limit_except GET { deny all; }" "yalnız GET (POST → 403)"
assert_contains "$R" "limit_conn conn_per_ip_ws 200;" "konum düzeyi limit_conn: AYRI bölge, varsayılan 200"
assert_contains "$R" 'proxy_set_header Cookie "";' "Cookie boşaltılır"
assert_contains "$R" 'proxy_set_header Authorization "";' "Authorization boşaltılır"
assert_contains "$R" 'proxy_set_header Upgrade $srvctl_ws_upgrade;' "Upgrade yalnız map değişkeninden"
assert_contains "$R" 'proxy_set_header Connection $srvctl_ws_connection;' "Connection yalnız map değişkeninden"
# yol kökü ortamdan gelir: LOG_DIR/WS_SOCKET jetonları türetilir (komut satırından değil)
OLD_LR="$SRVCTL_DOMAIN_LOG_ROOT"; SRVCTL_DOMAIN_LOG_ROOT="${WEB_ROOT}/baska-log"
assert_contains "$(_edge_ws_board_render "$D")" "access_log ${WEB_ROOT}/baska-log/${D}/access.log srvctl_ws;" "LOG_DIR = SRVCTL_DOMAIN_LOG_ROOT/<alan>"
SRVCTL_DOMAIN_LOG_ROOT="$OLD_LR"
# log_format: değişken kümesi TAM (gizli bilgi taşıyan değişken eklenirse kırmızı)
LF=$(grep '^log_format ' "$TPL_HTTP")
vars=$(printf '%s\n' "$LF" | grep -oE '\$[A-Za-z_][A-Za-z0-9_]*' | LC_ALL=C sort -u | tr '\n' ' ')
assert_eq "$vars" '$body_bytes_sent $remote_addr $request_method $request_time $status $time_local $upstream_status $uri ' "K18: log_format değişken kümesi TAM"
for bad in request request_uri args query_string; do assert_not_contains " ${vars}" " \$${bad} " "K18: log_format '\$${bad}' İÇERMEZ"; done
for pre in http_ arg_ cookie_ sent_http_ upstream_http_; do assert_not_contains " ${vars}" " \$${pre}" "K18: log_format '\$${pre}…' İÇERMEZ"; done
assert_not_contains "$LF" "token" "log_format 'token' içermez"
# yapısal: nginx lexer ile çözümlenir; direktif kümesi beklenen
tmpf="${FM_STUBS}/render.conf"; printf '%s\n' "$R" > "$tmpf"
fm_collect "$tmpf"; assert_eq "$?" "0" "render çıktısı nginx lexer'ından geçer"
dirs=$(printf '%s' "$_FM_COLL" | cut -d'|' -f3 | cut -d' ' -f1 | LC_ALL=C sort -u | tr '\n' ' ')
exp_dirs=$(printf '%s\n' access_log deny limit_conn limit_except location proxy_buffering proxy_connect_timeout proxy_hide_header proxy_http_version proxy_pass proxy_read_timeout proxy_send_timeout proxy_set_header | LC_ALL=C sort | tr '\n' ' ')
assert_eq "$dirs" "$exp_dirs" "K18: direktif kümesi TAM (beklenmeyen direktif yok)"
tmph="${FM_STUBS}/render-http.conf"; printf '%s\n' "$(cat "$TPL_HTTP")" > "$tmph"
fm_collect "$tmph"; assert_eq "$?" "0" "ws-http çıktısı nginx lexer'ından geçer"
exp_http=$(printf '%s\n' 'default' 'limit_conn_zone' 'log_format' 'map' '~*^websocket$' | LC_ALL=C sort | tr '\n' ' ')
assert_eq "$(printf '%s' "$_FM_COLL" | cut -d'|' -f3 | cut -d' ' -f1 | LC_ALL=C sort -u | tr '\n' ' ')" "$exp_http" "ws-http direktif/giriş kümesi TAM (2 map + log_format + limit_conn_zone)"

echo "══ B2: GERÇEK vhost-ssl şablonu on kapılarından geçer ══"
vh=$(render_template "${REPO_ROOT}/templates/nginx/vhost-ssl.conf.tpl" "DOMAIN=${D}" "SAFE_NAME=${S}" "WEB_ROOT=${WEB_ROOT}" "PHP_VERSION=8.3" \
    "RL_REQ_ZONE=rl_standard" "RL_REQ_BURST=20" "RL_LOGIN_ZONE=login_standard" "RL_LOGIN_BURST=5" "RL_CONN=50" "RL_SENSITIVE_PATHS=login|admin" \
    "DENY_DIRS=app|system|vendor")
vh="${vh//\/var\/log\/srvctl\//${SRVCTL_DOMAIN_LOG_ROOT}/}"
printf '%s\n' "$vh" > "$VHOST"
assert_eq "$(printf '%s\n' "$vh" | grep -c "access_log ${LOGD}/access.log security;")" "1" "(ön koşul) şablonun sunucu düzeyi access_log'u kök günlük dizininde"
_edge_vhost_check "$D" "$S"; assert_eq "$?" "0" "gerçek vhost-ssl şablonu: edge.d include'u custom.d'den ÖNCE (vhost kapısı geçer)"
_edge_ws_log_check "$D"; assert_eq "$?" "0" "gerçek vhost-ssl şablonu: günlük kapısı (nginx lexer 443 bloğunu çözer, access_log eşleşir)"
_edge_ws_on_gates "$D" "$S"; assert_eq "$?" "0" "gerçek vhost-ssl şablonu: tüm on kapıları geçer"

echo "══ C: uygunsuz yol / kalan jeton ══"
LONGD="uzun-alt-alan-adi-yuz-bayti-asmak-icin-yazildi.ornek-bir-alan.example.com"
_edge_ws_board_render "$LONGD" >/dev/null 2>&1; assert_eq "$?" "1" "K18: soket yolu >= 100 bayt → render reddeder"
assert_fail _edge_ws_sock_valid "$LONGD"
assert_ok _edge_ws_sock_valid "$D"
OLD_WR="$WEB_ROOT"; WEB_ROOT="/var/w w"; assert_fail _edge_ws_sock_valid "$D"; WEB_ROOT="/var/w;w"; assert_fail _edge_ws_sock_valid "$D"
WEB_ROOT="/var/ww/../x"; assert_fail _edge_ws_sock_valid "$D"; WEB_ROOT="$OLD_WR"
mkdir -p "${FM_STUBS}/tpl/nginx"; printf 'x {{WS_SOCKET}} {{LOG_DIR}} {{BEKLENMEYEN}}\n' > "${FM_STUBS}/tpl/nginx/ws-board.conf.tpl"
OLD_T="$SRVCTL_TEMPLATES"; SRVCTL_TEMPLATES="${FM_STUBS}/tpl"
_edge_ws_board_render "$D" >/dev/null 2>&1; assert_eq "$?" "2" "kalan {{jeton}} → render rc 2"
SRVCTL_TEMPLATES="$OLD_T"

test_summary
