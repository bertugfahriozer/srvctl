#!/bin/bash
# shellcheck disable=SC2034,SC2317,SC2329,SC2086
# ws-proxy bağlantı bölgesi (conn_per_ip_ws): /ws/board'daki AÇIK WebSocket bağlantıları vhost geneli 'conn_per_ip' sayacını TÜKETMESİN.
#   A  şablon/render/ayar (nginx gerekmez): bölge tek yerde tanımlı, başvuruyla aynı ad; WS_CONN_IP ayarı; vhost şablonları ve profil değerleri değişmedi
#   B  mevcut kurulumdan geçiş (nginx -t taklidi tanımsız bölgede gerçek gibi düşer): her 'nginx -t' çağrısında bölge tanımı ona başvurandan ÖNCE diskte
#   C  GERÇEK nginx (nginx ya da python3 yoksa bu bölüm ATLANIR; SRVCTL_TEST_NGINX=<ikili>): A/B sayım — eski şablon kırmızı, yeni yeşil;
#      sınır aşımı YALNIZ /ws/board'u 429 yapar; tanımsız bölge nginx -t'yi düşürür; üst sınır 65535
# Lab: dinleme YALNIZ 127.0.0.1, portlar SRVCTL_LAB_PORT_BASE (varsayılan 8961) .. +2; dış ağa istek YOK. real_ip (Cloudflare) bu labda YOK: tüm istemciler tek IP.
set -uo pipefail
umask 077
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "${REPO_ROOT}/tests/harness_safe.sh"
source "${REPO_ROOT}/tests/ws_env.sh"
set +e
NEWT="$SRVCTL_TEMPLATES"
LAB=""; PYRE='python[0-9.]*|Python'
lab_down() {
    local pid i
    [[ -n "$LAB" ]] || return 0
    if [[ -f "$LAB/n.pid" ]]; then
        pid=$(cat "$LAB/n.pid")
        "$NG" -s quit -c "$LAB/nginx.conf" -p "$LAB" >/dev/null 2>&1
        for (( i = 0; i < 100; i++ )); do kill -0 "$pid" 2>/dev/null || break; sleep 0.05; done
        hs_kill_pidfile TERM "$LAB/n.pid" 'nginx'
    fi
    hs_kill_pidfile TERM "$LAB/upa.pid" "$PYRE"
}
cleanup() { lab_down; if [[ -n "$LAB" ]]; then rm -rf -- "${LAB:?}"; fi; }
trap 'cleanup; _fm_env_cleanup' EXIT

run() { ( _edge_ws_cmd "$@" ) >"$OUTF" 2>&1; RC=$?; OUT=$(cat "$OUTF"); }
noc() { printf '%s\n' "$1" | grep -v '^[[:space:]]*#'; }
sha_of() { _domconf_sha256_file "$1"; }

# 8aa2c6e'deki (bu işten ÖNCEKİ, canlıdaki) iki şablon: A/B taban çizgisi. sha256 sabitleri gerçek dosyalarla eşleşir (aşağıda doğrulanır).
OLD_BOARD=$(cat <<'EOF'
# TOKENS: WS_SOCKET LOG_DIR
# Besleyen: lib/edge.sh — yalnız 'srvctl domain ws-proxy <alan> on' (OPT-IN). SRVCTL ÜRETİR — elle düzenlemeyin; 'off' siler.
# Soket yolu alan adından TÜRETİLİR; komut satırından ya da kiracıdan değer girmez. add_header ve error_log KASITLI YOK.
location = /ws/board {
    limit_except GET { deny all; }

    limit_conn conn_per_ip 20;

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
OLD_HTTP=$(cat <<'EOF'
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
EOF
)
OLDT="${FM_STUBS}/old-tpl"; NAIVET="${FM_STUBS}/naive-tpl"
mkdir -p "${OLDT}/nginx" "${NAIVET}/nginx"
printf '%s\n' "$OLD_BOARD" > "${OLDT}/nginx/ws-board.conf.tpl"; printf '%s\n' "$OLD_HTTP" > "${OLDT}/nginx/ws-http.conf.tpl"
# "yalnız sayıyı 20→200 yap" (ayrı bölge YOK): şablonun AYNISI, tek satır farklı
printf '%s\n' "${OLD_BOARD/limit_conn conn_per_ip 20;/limit_conn conn_per_ip 200;}" > "${NAIVET}/nginx/ws-board.conf.tpl"; printf '%s\n' "$OLD_HTTP" > "${NAIVET}/nginx/ws-http.conf.tpl"

echo "══ A: şablon, render ve ayar ══"
assert_eq "$(printf '%s\n' "$OLD_BOARD" | _domconf_sha256_stdin)" "a42a1c30a68d21e3c20e7368c4f7f9aefb31647aacb318745f4250eff82d497c" "(ön koşul) gömülü eski ws-board şablonu 8aa2c6e'deki dosyayla BİREBİR (sha256)"
assert_eq "$(printf '%s\n' "$OLD_HTTP" | _domconf_sha256_stdin)" "43e7bd4fa16c00196006c1b4236200399730fcdc7ba3486bc2746673c29d93ee" "(ön koşul) gömülü eski ws-http şablonu 8aa2c6e'deki dosyayla BİREBİR (sha256)"
ws_reset
R=$(_edge_ws_board_render "$D"); RN=$(noc "$R")
assert_eq "$(printf '%s\n' "$RN" | grep '^[[:space:]]*limit_conn ')" "    limit_conn conn_per_ip_ws 200;" "board: TEK limit_conn, AYRI bölge, varsayılan 200"
assert_not_contains "$RN" "limit_conn conn_per_ip " "board vhost geneli conn_per_ip bölgesini KULLANMAZ"
ZDEF=$(grep -E '^limit_conn_zone ' "$TPL_HTTP"); zname="${ZDEF##*zone=}"; zname="${zname%%:*}"
assert_eq "$(grep -cE '^limit_conn_zone ' "$TPL_HTTP")" "1" "ws-http: TEK bölge tanımı"
assert_eq "$ZDEF" 'limit_conn_zone $binary_remote_addr zone=conn_per_ip_ws:10m;' "ws-http: bölge IP anahtarlı, 10m (conn_per_ip ile aynı)"
assert_contains "$RN" "limit_conn ${zname} " "board'un başvurduğu bölge = ws-http'nin tanımladığı bölge"
assert_eq "$(grep -rlE 'zone=conn_per_ip_ws' "${REPO_ROOT}/templates" "${REPO_ROOT}/lib" | tr '\n' ' ')" "${REPO_ROOT}/templates/nginx/ws-http.conf.tpl " "bölge YALNIZ ws-http şablonunda tanımlı (nginx aynı adı iki kez tanımlamayı reddeder)"
assert_eq "$(grep -c 'zone=conn_per_ip:10m' "${REPO_ROOT}/lib/init.sh")" "1" "lib/init.sh: conn_per_ip bölgesi hâlâ TEK ve tek başına"
assert_eq "$(grep -c 'conn_per_ip_ws' "${REPO_ROOT}/lib/init.sh")" "0" "lib/init.sh: yeni bölgeye dokunmaz (init'i yeniden koşmak GEREKMEZ)"
for v in 1 30 65535; do
    WS_CONN_IP=$v; assert_contains "$(_edge_ws_board_render "$D")" "limit_conn conn_per_ip_ws ${v};" "WS_CONN_IP=${v} (conf/srvctl.conf) render'a geçer"
done
for v in abc 0 -5 "1 2" "3;x" 1000000; do
    WS_CONN_IP="$v"; assert_contains "$(_edge_ws_board_render "$D" 2>/dev/null)" "limit_conn conn_per_ip_ws 200;" "geçersiz WS_CONN_IP='${v}' → varsayılan 200 (enjeksiyon yok)"
done
unset WS_CONN_IP
assert_eq "$(grep -c '^# WS_CONN_IP=200$' "${REPO_ROOT}/conf/srvctl.conf")" "1" "conf/srvctl.conf: belgelenmiş varsayılan WS_CONN_IP=200 (kodla aynı)"
for tpl in vhost.conf.tpl vhost-ssl.conf.tpl; do
    t="${REPO_ROOT}/templates/nginx/${tpl}"
    assert_eq "$(grep -c '^    limit_conn conn_per_ip {{RL_CONN}};$' "$t")" "1" "${tpl}: vhost geneli 'limit_conn conn_per_ip {{RL_CONN}}' TEK ve aynen"
    assert_eq "$(grep -c 'conn_per_ip_ws' "$t")" "0" "${tpl}: yeni bölgeye hiç başvurmaz"
done
exp=(strict:20 standard:50 relaxed:100 api:200)
for pe in "${exp[@]}"; do
    rate_profile_load "${pe%%:*}"; assert_eq "$RL_CONN" "${pe##*:}" "hız profili ${pe%%:*}: bağlantı/IP sınırı ${pe##*:} DEĞİŞMEDİ"
    vh=$(render_template "${REPO_ROOT}/templates/nginx/vhost-ssl.conf.tpl" "DOMAIN=${D}" "SAFE_NAME=${S}" "WEB_ROOT=${WEB_ROOT}" "PHP_VERSION=8.3" \
        "RL_REQ_ZONE=rl_standard" "RL_REQ_BURST=20" "RL_LOGIN_ZONE=login_standard" "RL_LOGIN_BURST=5" "RL_CONN=${RL_CONN}" "RL_SENSITIVE_PATHS=login|admin" "DENY_DIRS=app|system|vendor")
    assert_eq "$(printf '%s\n' "$vh" | grep 'limit_conn ' | tr -s ' ')" " limit_conn conn_per_ip ${RL_CONN};" "vhost-ssl çıktısı (${pe%%:*}): yalnız 'limit_conn conn_per_ip ${RL_CONN};'"
done

echo "══ B: mevcut kurulumdan geçiş ve sıra (taklit nginx -t, tanımsız bölgede GERÇEK gibi düşer) ══"
ZLOG="${FM_STUBS}/zone-order.log"; FAIL_NTH=0
nginx() {
    case "${1:-}" in
        -t)
            local h=0 b=0 n
            grep -qs '^limit_conn_zone .*zone=conn_per_ip_ws:' "$WSH" && h=1
            grep -qs 'limit_conn conn_per_ip_ws ' "$WSF" && b=1
            echo "H${h}B${b}" >> "$ZLOG"
            n=$(wc -l < "$ZLOG" | tr -d ' ')
            if (( b && ! h )); then echo 'nginx: [emerg] zero size shared memory zone "conn_per_ip_ws"'; return 1; fi
            if (( n == FAIL_NTH )); then echo "nginx: [emerg] mock hata"; return 1; fi
            ;;
        -T) printf 'real_ip_header CF-Connecting-IP;\n' ;;
    esac
    return 0
}
seq_of() { tr '\n' ' ' < "$ZLOG" | tr -s ' '; }
ws_reset; : > "$ZLOG"; FAIL_NTH=0
run "$D" on; assert_eq "$RC" "0" "B1: sıfırdan on rc 0"
assert_eq "$(seq_of)" "H1B0 H1B1 " "B1: sıfırdan on — 1. -t: bölge VAR + board YOK; 2. -t: ikisi de var (board bölgesiz hiç görülmedi)"
ws_reset; : > "$ZLOG"; SRVCTL_TEMPLATES="$OLDT"
run "$D" on; assert_eq "$RC" "0" "B2: (canlı hâl) ESKİ şablonlarla on rc 0"
assert_contains "$(cat "$WSF")" "limit_conn conn_per_ip 20;" "B2: eski kurulum: board vhost geneli bölgeyi 20 ile kullanıyor"
assert_eq "$(grep -c 'conn_per_ip_ws' "$WSH")" "0" "B2: eski kurulum: srvctl-ws.conf'ta yeni bölge YOK"
OLD_WSF_SHA=$(sha_of "$WSF"); OLD_WSH_SHA=$(sha_of "$WSH")
SRVCTL_TEMPLATES="$NEWT"; : > "$ZLOG"; r0=$(_reloads)
run "$D" on; assert_eq "$RC" "0" "B3: yeni sürümle on (init/repair YOK) rc 0"
assert_eq "$(seq_of)" "H1B0 H1B1 " "B3: geçiş — bölge tanımı (srvctl-ws.conf) board'dan ÖNCE yazılıp nginx -t'den geçti; board bölgesiz HİÇ görülmedi"
assert_eq "$(( $(_reloads) - r0 ))" "2" "B3: iki nginx -t, iki reload"
assert_contains "$(cat "$WSF")" "limit_conn conn_per_ip_ws 200;" "B3: board yeni bölgeyi kullanıyor"
assert_contains "$(cat "$WSH")" "zone=conn_per_ip_ws:10m;" "B3: srvctl-ws.conf bölgeyi tanımlıyor"
: > "$ZLOG"; run "$D" on
assert_contains "$OUT" "değişiklik yok" "B4: ikinci on: değişiklik yok"; assert_eq "$(seq_of)" "" "B4: ikinci on nginx -t çalıştırmaz"
# http yazımı düşerse board'a HİÇ dokunulmaz (eski, geçerli çift kalır)
ws_reset; SRVCTL_TEMPLATES="$OLDT"; run "$D" on; OLD_WSF_SHA=$(sha_of "$WSF"); OLD_WSH_SHA=$(sha_of "$WSH")
SRVCTL_TEMPLATES="$NEWT"; : > "$ZLOG"; FAIL_NTH=1; r0=$(_reloads)
run "$D" on; assert_ne "$RC" "0" "B5: bölge dosyasının -t'si düşerse on rc != 0"
assert_contains "$OUT" "GERİ YÜKLENDİ" "B5: geri yükleme iletisi"
assert_eq "$(seq_of)" "H1B0 " "B5: yalnız TEK -t denendi (board'a hiç geçilmedi)"
assert_eq "$(sha_of "$WSF")/$(sha_of "$WSH")" "${OLD_WSF_SHA}/${OLD_WSH_SHA}" "B5: iki dosya da ESKİ hâlinde (bayt özdeş)"
assert_eq "$(( $(_reloads) - r0 ))" "0" "B5: reload YOK"
# board yazımı düşerse: yeni bölge kalır (zararsız), board eski kalır; nginx yapılandırması geçerli
ws_reset; SRVCTL_TEMPLATES="$OLDT"; run "$D" on; OLD_WSF_SHA=$(sha_of "$WSF")
SRVCTL_TEMPLATES="$NEWT"; : > "$ZLOG"; FAIL_NTH=2
run "$D" on; assert_ne "$RC" "0" "B6: board'un -t'si düşerse on rc != 0"
assert_eq "$(seq_of)" "H1B0 H1B1 " "B6: iki -t denendi"
assert_eq "$(sha_of "$WSF")" "$OLD_WSF_SHA" "B6: board ESKİ hâlinde (geri yüklendi)"
assert_contains "$(cat "$WSH")" "zone=conn_per_ip_ws:10m;" "B6: bölge dosyası yeni (kullanılmayan bölge zararsız)"
: > "$ZLOG"; FAIL_NTH=0; nginx -t >/dev/null; assert_eq "$(seq_of)" "H1B0 " "B6: kalan durum geçerli (bölge var, board bölgeyi kullanmıyor)"
# sürüm DÜŞÜRME: yeni kurulumda ESKİ şablonlarla on, bölgeyi board'dan ÖNCE kaldırmaya çalışır ⇒ nginx -t düşer, geri alınır (zararsız); doğru sıra: off → on
ws_reset; SRVCTL_TEMPLATES="$NEWT"; run "$D" on; NEW_WSF_SHA=$(sha_of "$WSF"); NEW_WSH_SHA=$(sha_of "$WSH")
SRVCTL_TEMPLATES="$OLDT"; : > "$ZLOG"; FAIL_NTH=0
run "$D" on; assert_ne "$RC" "0" "B7: yeni kurulumda ESKİ şablonlarla on (sürüm düşürme) rc != 0"
assert_eq "$(seq_of)" "H0B1 " "B7: tek -t: bölge kalktı ama board hâlâ başvuruyor → düştü"
assert_eq "$(sha_of "$WSF")/$(sha_of "$WSH")" "${NEW_WSF_SHA}/${NEW_WSH_SHA}" "B7: iki dosya da yeni hâlinde kaldı (geri alındı)"
run "$D" off; assert_eq "$RC" "0" "B7: off rc 0"
run "$D" on; assert_eq "$RC" "0" "B7: off sonrası ESKİ şablonlarla on rc 0 (doğru sürüm düşürme sırası)"
assert_contains "$(cat "$WSF")" "limit_conn conn_per_ip 20;" "B7: eski hâle dönüldü"
FAIL_NTH=0; SRVCTL_TEMPLATES="$NEWT"

echo "══ C: GERÇEK nginx — A/B sayım ══"
NG="${SRVCTL_TEST_NGINX:-$(command -v nginx 2>/dev/null || true)}"
if [[ -z "$NG" || ! -x "$NG" ]] || ! command -v python3 >/dev/null 2>&1 || (( WS_HAVE_SOCK == 0 )); then
    echo "── gerçek nginx/python3 yok — C BÖLÜMÜ ÖLÇÜLEMEDİ, ATLANDI (SRVCTL_TEST_NGINX=<nginx ikilisi> ile çalıştırın) ──"
    test_summary; exit 0
fi
BASEP="${SRVCTL_LAB_PORT_BASE:-8961}"
[[ "$BASEP" =~ ^[1-9][0-9]{3,4}$ ]] || { echo "SRVCTL_LAB_PORT_BASE geçersiz"; exit 1; }
LP=$BASEP; LP2=$((BASEP + 1)); LP3=$((BASEP + 2))
port_free() { ! ( exec 3<>"/dev/tcp/127.0.0.1/$1" ) 2>/dev/null; }
for p in $LP $LP2 $LP3; do
    port_free "$p" || { echo "── lab portu ${p} DOLU — C BÖLÜMÜ ATLANDI (SRVCTL_LAB_PORT_BASE ile başka aralık verin) ──"; test_summary; exit 0; }
done
HELPER="${REPO_ROOT}/tests/ws_lab.py"
LAB="$(mktemp -d)"
mkdir -p "$LAB/logs" "$LAB/tmp" "$LAB/extra" "$LAB/www"
# Normal sayfa STATİK dosyadır: 'return 200' rewrite aşamasında biter, limit_conn'a (PREACCESS) hiç ulaşmaz ve sınırı ölçmez.
printf 'ok\n' > "$LAB/www/index.html"
nginx() {   # taklit yerine GERÇEK lab nginx'i
    case "${1:-}" in
        -t) "$NG" -t -c "$LAB/nginx.conf" -p "$LAB" 2>&1 ;;
        -T) "$NG" -T -c "$LAB/nginx.conf" -p "$LAB" 2>/dev/null ;;
        *) return 0 ;;
    esac
}
systemctl() {
    case "${1:-}" in
        reload) echo r >> "$RELOAD_LOG"; "$NG" -s reload -c "$LAB/nginx.conf" -p "$LAB" >/dev/null 2>&1 ;;
        list-units) printf 'srvctl-worker-%s@default.service loaded active running pano worker\n' "$S" ;;
        show) printf '4242\n' ;;
        *) return 0 ;;
    esac
}
cl() { local p="$1"; shift; python3 -I "$HELPER" client "$p" "$@" 2>&1; }
up_start() {   # $1 pidfile adı $2 soket $3 istek günlüğü
    local i
    : > "$LAB/logs/$1.out"
    python3 -I "$HELPER" spawn "$LAB/$1.pid" "$LAB/logs/$1.out" upstream "$2" "$3"
    for (( i = 0; i < 100; i++ )); do grep -q HAZIR "$LAB/logs/$1.out" 2>/dev/null && return 0; sleep 0.05; done
    return 1
}
wexits() { grep -c 'worker process [0-9]* exited with code 0' "$LAB/logs/e.log"; }   # eski nesil işçi çıkışı (worker_processes 1: reload başına TEK satır)
wait_reload() {   # $1 = reload ÖNCESİ wexits. Eski nesil işçi çıkıp sayı 0,3 sn değişmeyene dek bekler (eski işçi çıkmadan yeni yapılandırma "etkin" sayılmaz: yarış; ardışık iki reload birleşebilir)
    local i c=0 last=-1 same=0
    for (( i = 0; i < 200; i++ )); do
        c=$(wexits)
        if (( c > $1 )); then
            if (( c == last )); then same=$((same + 1)); else same=0; fi
            if (( same >= 6 )); then break; fi
        fi
        last=$c; sleep 0.05
    done
    assert_ne "$c" "$1" "reload tamamlandı (eski nesil işçi çıktı)"
}
active() {
    local r
    exec 3<>"/dev/tcp/127.0.0.1/${LP3}" || return 1
    printf 'GET /nstat HTTP/1.0\r\nHost: x\r\n\r\n' >&3; r=$(cat <&3); exec 3<&- 3>&-
    printf '%s' "$r" | grep -o 'Active connections: [0-9]*' | grep -o '[0-9]*$'
}
drain() { local i; for (( i = 0; i < 200; i++ )); do [[ "$(active)" == "1" ]] && return 0; sleep 0.05; done; return 1; }
# holdmix çıktısı: $1 çıktı $2 tür (HOLD|NORMAL|EXTRA|NORMAL2)
st() { printf '%s\n' "$1" | grep "^$2 " | cut -d' ' -f2; }
nhold() { printf '%s\n' "$1" | grep '^HOLD ' | cut -d' ' -f2 | tr ',' '\n' | grep -c "^$2\$"; }
# bir kosum: $1 port $2 N → "<101 sayısı>/<429 sayısı> NORMAL=<kod> EXTRA=<kod> NORMAL2=<kod>"
mix() { local o; o=$(cl "$1" holdmix /ws/board "$2"); printf '%s/%s NORMAL=%s EXTRA=%s NORMAL2=%s' "$(nhold "$o" 101)" "$(nhold "$o" 429)" "$(st "$o" NORMAL)" "$(st "$o" EXTRA)" "$(st "$o" NORMAL2)"; drain; }

TMPP="client_body_temp_path $LAB/tmp/b; proxy_temp_path $LAB/tmp/p; fastcgi_temp_path $LAB/tmp/f; uwsgi_temp_path $LAB/tmp/u; scgi_temp_path $LAB/tmp/s;"   # kök olmayan kullanıcı derleme-zamanı /var/cache/nginx'e yazamaz
ROOT_USER=""; if (( $(id -u) == 0 )); then ROOT_USER="user root;"; fi   # kök olarak koşunca işçi www-data'ya düşer ve 0700 soketi açamaz (502)
cat > "$LAB/nginx.conf" <<EOT
${ROOT_USER}
pid $LAB/n.pid;
worker_processes 1;
error_log $LAB/logs/e.log info;
events { worker_connections 1024; }
http {
 default_type text/plain;
 access_log off;
 ${TMPP}
 limit_conn_zone \$binary_remote_addr zone=conn_per_ip:10m;
 limit_conn_status 429;
 include ${SRVCTL_NGINX_CONF_D}/*.conf;
 include $LAB/extra/*.conf;
 server {
   listen 127.0.0.1:${LP};
   server_name example.com;
   limit_conn conn_per_ip 20;
   include ${SRVCTL_NGINX_EDGE_DIR}/${S}/*.conf;
   location / { root $LAB/www; }
 }
 server {
   listen 127.0.0.1:${LP2};
   server_name example.com;
   limit_conn conn_per_ip 50;
   include ${SRVCTL_NGINX_EDGE_DIR}/${S}/*.conf;
   location / { root $LAB/www; }
 }
 server { listen 127.0.0.1:${LP3}; location = /nstat { stub_status; } }
}
EOT
ws_reset
F0=$TESTS_FAIL
"$NG" -t -c "$LAB/nginx.conf" -p "$LAB" >"$LAB/t0.out" 2>&1
assert_eq "$?" "0" "(ön koşul) lab nginx yapılandırması (boş include'larla) geçer"
if (( TESTS_FAIL > F0 )); then cat "$LAB/t0.out" "$LAB/logs/e.log" >&2; test_summary; exit 1; fi
ULOG="$LAB/logs/up-a-req.log"
up_start upa "$SOCK" "$ULOG"; assert_eq "$?" "0" "(ön koşul) sahte pano süreci soketi dinliyor"
"$NG" -c "$LAB/nginx.conf" -p "$LAB" >/dev/null 2>&1
for (( i = 0; i < 100; i++ )); do ! port_free "$LP" && break; sleep 0.05; done
assert_eq "$(port_free "$LP" && echo kapali || echo acik)" "acik" "(ön koşul) lab nginx dinliyor"
echo "  ÖLÇÜM (bilgi): $("$NG" -v 2>&1 | head -1)"

echo "── C1: ESKİ şablon (canlıdaki: limit_conn conn_per_ip 20 konumda) — vhost sınırı 20 (strict) ──"
SRVCTL_TEMPLATES="$OLDT"; w0=$(wexits); run "$D" on; assert_eq "$RC" "0" "C1: eski şablonlarla on (gerçek nginx -t + reload)"; wait_reload "$w0"
drain
assert_eq "$(mix "$LP" 20)" "20/0 NORMAL=429 EXTRA=429 NORMAL2=429" "C1 KIRMIZI (kusurun kendisi): 20 açık WS bağlantısı varken AYNI IP'den normal sayfa isteği 429; 21. WS de 429 (30+ kişilik ofis bağlanamaz)"
echo "── C2: 'yalnız sayıyı 200 yap' (ayrı bölge YOK) — vhost sınırı 50 (standard) ──"
SRVCTL_TEMPLATES="$NAIVET"; w0=$(wexits); run "$D" on; assert_eq "$RC" "0" "C2: yalnız sayısı 200 olan şablonla on"; wait_reload "$w0"
assert_contains "$(cat "$WSF")" "limit_conn conn_per_ip 200;" "C2: board dosyası 'limit_conn conn_per_ip 200'"
assert_eq "$(mix "$LP2" 49)" "49/0 NORMAL=200 EXTRA=101 NORMAL2=429" "C2 sayaç kanıtı: 49 WS açıkken normal istek 200 (49 < 50); 50. WS (konum sınırı 200) kabul edilince normal istek 429: WS'ler vhost sayacını tüketiyor"
assert_eq "$(mix "$LP2" 50)" "50/0 NORMAL=429 EXTRA=101 NORMAL2=429" "C2 KIRMIZI: 50 WS açıkken normal istek 429 — sınırı 200 yapmak HTTP'yi açlığa düşürür"
echo "── C3: YENİ şablon (ayrı bölge) — mevcut kurulumdan on ile geçiş, init/repair YOK ──"
SRVCTL_TEMPLATES="$NEWT"; w0=$(wexits); run "$D" on; assert_eq "$RC" "0" "C3: yeni şablonlarla on (gerçek nginx -t + reload)"; wait_reload "$w0"
assert_contains "$(cat "$WSF")" "limit_conn conn_per_ip_ws 200;" "C3: board ayrı bölgede, 200"
assert_eq "$(mix "$LP" 200)" "200/0 NORMAL=200 EXTRA=429 NORMAL2=200" "C3 YEŞİL (vhost sınırı 20): 200 açık WS varken normal istek 200; 201. WS 429, normal istek yine 200 (sınır aşımı YALNIZ /ws/board'u etkiler)"
assert_eq "$(mix "$LP2" 60)" "60/0 NORMAL=200 EXTRA=101 NORMAL2=200" "C3 YEŞİL (vhost sınırı 50): 60 > 50 açık WS varken normal istek 200"
echo "── C4: WS_CONN_IP ayarı (conf/srvctl.conf) uçtan uca ──"
WS_CONN_IP=40; w0=$(wexits); run "$D" on; assert_eq "$RC" "0" "C4: WS_CONN_IP=40 ile on"; wait_reload "$w0"
assert_contains "$(cat "$WSF")" "limit_conn conn_per_ip_ws 40;" "C4: board 40'a döndü"
assert_eq "$(mix "$LP2" 40)" "40/0 NORMAL=200 EXTRA=429 NORMAL2=200" "C4: 40 WS tamam, 41. 429, normal istek 200"
WS_CONN_IP=70000; run "$D" on
assert_ne "$RC" "0" "C4: WS_CONN_IP=70000 (nginx üst sınırı 65535): on rc != 0"
assert_contains "$OUT" "GERİ YÜKLENDİ" "C4: nginx -t düştü → geri yükleme iletisi"
assert_contains "$OUT" "connection limit must be less" "C4: nginx'in kendi iletisi gösterilir"
assert_contains "$(cat "$WSF")" "limit_conn conn_per_ip_ws 40;" "C4: board önceki geçerli hâlinde (40)"
WS_CONN_IP=65535; w0=$(wexits); run "$D" on; assert_eq "$RC" "0" "C4: WS_CONN_IP=65535 (üst sınır) kabul"; wait_reload "$w0"
unset WS_CONN_IP; w0=$(wexits); run "$D" on; assert_eq "$RC" "0" "C4: ayar kaldırılınca varsayılan 200'e dönülür"; wait_reload "$w0"
assert_contains "$(cat "$WSF")" "limit_conn conn_per_ip_ws 200;" "C4: board 200"

echo "── C5: bölge tanımı yokken başvuru nginx -t'yi DÜŞÜRÜR (sıra garantisi neden gerekli) + sıra kuralı ──"
cp "$WSF" "$LAB/extra-board.conf"
cat > "$LAB/nozone.conf" <<EOT
pid $LAB/n2.pid;
error_log $LAB/logs/e-nozone.log;
events { }
http {
 ${TMPP}
 limit_conn_zone \$binary_remote_addr zone=conn_per_ip:10m;
 log_format srvctl_ws '\$remote_addr';
 map \$http_upgrade \$srvctl_ws_upgrade { default ""; }
 map \$http_upgrade \$srvctl_ws_connection { default close; }
 access_log off;
 server { listen 127.0.0.1:${LP}; include $LAB/extra-board.conf; }
}
EOT
"$NG" -t -c "$LAB/nozone.conf" -p "$LAB" >"$LAB/t1.out" 2>&1; rc=$?
assert_ne "$rc" "0" "C5: ÖLÇÜM: bölge tanımsızken board nginx -t'yi DÜŞÜRÜR"
assert_contains "$(cat "$LAB/t1.out" "$LAB/logs/e-nozone.log" 2>/dev/null)" 'zero size shared memory zone "conn_per_ip_ws"' "C5: nginx iletisi: tanımsız bölge"
cat > "$LAB/zoneafter.conf" <<EOT
pid $LAB/n3.pid;
error_log $LAB/logs/e-after.log;
events { }
http {
 ${TMPP}
 access_log off;
 server { listen 127.0.0.1:${LP}; location = /w { limit_conn conn_per_ip_ws 200; return 200 x; } }
 limit_conn_zone \$binary_remote_addr zone=conn_per_ip_ws:10m;
}
EOT
"$NG" -t -c "$LAB/zoneafter.conf" -p "$LAB" >"$LAB/t2.out" 2>&1
assert_eq "$?" "0" "C5: ÖLÇÜM: bölge dosyada başvurudan SONRA gelse de geçer (tanım sırası değil, VARLIĞI şart; log_format'tan farklı)"
cat > "$LAB/zonetwice.conf" <<EOT
pid $LAB/n4.pid;
error_log $LAB/logs/e-twice.log;
events { }
http {
 ${TMPP}
 access_log off;
 limit_conn_zone \$binary_remote_addr zone=conn_per_ip_ws:10m;
 limit_conn_zone \$binary_remote_addr zone=conn_per_ip_ws:10m;
}
EOT
"$NG" -t -c "$LAB/zonetwice.conf" -p "$LAB" >"$LAB/t3.out" 2>&1
assert_contains "$(cat "$LAB/t3.out" "$LAB/logs/e-twice.log" 2>/dev/null)" "already bound" "C5: ÖLÇÜM: aynı bölge ADI iki kez tanımlanırsa nginx -t düşer (bölge tek dosyada tanımlı olmalı)"

echo "── C6: off ──"
run "$D" off; assert_eq "$RC" "0" "C6: off rc 0"
assert_eq "$(_exists "$WSF")" "yok" "C6: board gitti"; assert_eq "$(_exists "$WSH")" "var" "C6: ortak dosya (bölge) kaldı — kullanılmayan bölge zararsız"
"$NG" -t -c "$LAB/nginx.conf" -p "$LAB" >"$LAB/t4.out" 2>&1; assert_eq "$?" "0" "C6: off sonrası (bölge var, başvuran yok) nginx -t geçer"

test_summary
