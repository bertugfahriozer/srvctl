#!/bin/bash
# shellcheck disable=SC2034,SC2317,SC2329,SC2086
# GERÇEK nginx laboratuvarı — srvctl domain ws-proxy: srvctl'in KENDİ ürettiği iki dosya (30-srvctl-ws-board.conf + srvctl-ws.conf) gerçek nginx'te.
# nginx ya da python3 YOKSA bu dosya ATLANIR (SRVCTL_TEST_NGINX=<nginx ikilisi>; stream/ssl gerekmez, http2 için ssl+http_v2 gerekir).
#
# LAB (dış ağa istek YOK; dinleme YALNIZ 127.0.0.1; portlar SRVCTL_LAB_PORT_BASE (varsayılan 8951) .. +1):
#   python istemci ──► lab nginx (BASE: düz http, BASE+1: TLS+http2; vhost: limit_conn 50, add_header X-Lab-Sec, vhost access_log/error_log)
#       ──► unix soketi <WEB_ROOT>/example.com/shared/ws/board.sock ──► sahte pano süreci (tests/ws_lab.py upstream: başlıkları günlüğe yazar,
#       Upgrade: websocket ise 101 + ham yankı, değilse 200 'plain')
#   'on'/'off' komutu GERÇEK 'nginx -t' ve GERÇEK reload ile çalışır (nginx() / systemctl taklidi lab nginx'ine yönlenir).
# Ölçülen (tasarımda "ölçülmedi" olanlar): boş proxy_set_header başlığı göndermez; Upgrade'siz/yanlış Upgrade'li istekte tünel açılmaz;
#   konum düzeyi access_log vhost günlüğünü ezer ve token'sızdır; POST 403 ve upstream'e ulaşmaz; limit_conn konum düzeyi (conn_per_ip_ws) sunucu düzeyi 50'yi ezer;
#   101 yanıtında vhost güvenlik başlığı; nginx -t günlük dosyasını açar; upstream connect() sembolik bağı izler (WS-1); 502'de token vhost error.log'unda (WS-2);
#   HTTP/2 üzerinden WebSocket; log_format conf.d'de vhost'tan ÖNCE olmalı; gerçek nginx -t düşünce geri alma.
set -uo pipefail
umask 077
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "${REPO_ROOT}/tests/harness_safe.sh"
source "${REPO_ROOT}/tests/ws_env.sh"
set +e

NG="${SRVCTL_TEST_NGINX:-$(command -v nginx 2>/dev/null || true)}"
if [[ -z "$NG" || ! -x "$NG" ]] || ! command -v python3 >/dev/null 2>&1 || (( WS_HAVE_SOCK == 0 )); then
    echo "── gerçek nginx/python3 yok — K23 ÖLÇÜLEMEDİ, BU DOSYA ATLANDI (SRVCTL_TEST_NGINX=<nginx ikilisi> ile çalıştırın) ──"
    test_summary; exit 0
fi
B="${SRVCTL_LAB_PORT_BASE:-8951}"
[[ "$B" =~ ^[1-9][0-9]{3,4}$ ]] || { echo "SRVCTL_LAB_PORT_BASE geçersiz"; exit 1; }
LP=$B; LP2=$((B + 1))
port_free() { ! ( exec 3<>"/dev/tcp/127.0.0.1/$1" ) 2>/dev/null; }
for p in $LP $LP2; do
    port_free "$p" || { echo "── lab portu ${p} DOLU — BU DOSYA ATLANDI (SRVCTL_LAB_PORT_BASE ile başka aralık verin) ──"; test_summary; exit 0; }
done
HELPER="${REPO_ROOT}/tests/ws_lab.py"
LAB="$(mktemp -d)"
mkdir -p "$LAB/logs" "$LAB/tmp" "$LAB/extra" "$LAB/pki"
PYRE='python[0-9.]*|Python'
lab_down() {
    local pid i
    if [[ -f "$LAB/n.pid" ]]; then
        pid=$(cat "$LAB/n.pid")
        "$NG" -s quit -c "$LAB/nginx.conf" -p "$LAB" >/dev/null 2>&1
        for (( i = 0; i < 100; i++ )); do kill -0 "$pid" 2>/dev/null || break; sleep 0.05; done
        hs_kill_pidfile TERM "$LAB/n.pid" 'nginx'
    fi
    hs_kill_pidfile TERM "$LAB/upa.pid" "$PYRE"
    hs_kill_pidfile TERM "$LAB/upb.pid" "$PYRE"
}
cleanup() { lab_down; rm -rf -- "${LAB:?}"; }
trap 'cleanup; _fm_env_cleanup' EXIT

# nginx -t / reload GERÇEK lab nginx'ine gider; geri kalan taklitler ws_env.sh'tan
nginx() {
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
run() { ( _edge_ws_cmd "$@" ) >"$OUTF" 2>&1; RC=$?; OUT=$(cat "$OUTF"); }
cl() { python3 -I "$HELPER" client "$LP" "$@" 2>&1; }
up_start() {   # $1 pidfile adı $2 soket $3 istek günlüğü $4 kip (upstream | greeter; varsayılan upstream)
    local i
    : > "$LAB/logs/$1.out"
    python3 -I "$HELPER" spawn "$LAB/$1.pid" "$LAB/logs/$1.out" "${4:-upstream}" "$2" "$3"
    for (( i = 0; i < 100; i++ )); do grep -q HAZIR "$LAB/logs/$1.out" 2>/dev/null && return 0; sleep 0.05; done
    return 1
}
wait_route() {   # /ws/board 404 olmaktan çıkana (reload tamamlanana) dek bekle
    local i st
    for (( i = 0; i < 100; i++ )); do st=$(cl plain /ws/board | grep '^STATUS' | cut -d' ' -f2); [[ -n "$st" && "$st" != "404" ]] && return 0; sleep 0.05; done
    return 1
}
wait_gone() {
    local i st
    for (( i = 0; i < 100; i++ )); do st=$(cl plain /ws/board | grep '^STATUS' | cut -d' ' -f2); [[ "$st" == "404" ]] && return 0; sleep 0.05; done
    return 1
}
ULOG="$LAB/logs/up-a-req.log"; UBLOG="$LAB/logs/up-b-req.log"
nreq() { local n; n=$(grep -c '^REQ' "$1" 2>/dev/null); echo "${n:-0}"; }

ws_reset
openssl req -x509 -newkey rsa:2048 -nodes -keyout "$LAB/pki/k.pem" -out "$LAB/pki/c.pem" -days 2 -subj "/CN=example.com" >/dev/null 2>&1
cat > "$LAB/nginx.conf" <<EOT
pid $LAB/n.pid;
worker_processes 1;
error_log $LAB/logs/e.log info;
events { worker_connections 256; }
http {
 default_type text/plain;
 client_body_temp_path $LAB/tmp/b; proxy_temp_path $LAB/tmp/p; fastcgi_temp_path $LAB/tmp/f; uwsgi_temp_path $LAB/tmp/u; scgi_temp_path $LAB/tmp/s;
 limit_conn_zone \$binary_remote_addr zone=conn_per_ip:10m;
 include ${SRVCTL_NGINX_CONF_D}/*.conf;
 include $LAB/extra/*.conf;
 server {
   listen 127.0.0.1:${LP};
   server_name example.com;
   limit_conn conn_per_ip 50;
   add_header X-Lab-Sec "1" always;
   access_log $LAB/logs/vhost-access.log;
   error_log $LAB/logs/vhost-error.log info;
   include ${SRVCTL_NGINX_EDGE_DIR}/${S}/*.conf;
   location / { return 404; }
 }
 server {
   listen 127.0.0.1:${LP2} ssl;
   http2 on;
   server_name example.com;
   ssl_certificate $LAB/pki/c.pem; ssl_certificate_key $LAB/pki/k.pem;
   limit_conn conn_per_ip 50;
   add_header X-Lab-Sec "1" always;
   access_log $LAB/logs/vhost-access.log;
   include ${SRVCTL_NGINX_EDGE_DIR}/${S}/*.conf;
   location / { return 404; }
 }
}
EOT
"$NG" -t -c "$LAB/nginx.conf" -p "$LAB" >"$LAB/t0.out" 2>&1
assert_eq "$?" "0" "(ön koşul) lab nginx yapılandırması (boş include'larla) geçer"
if (( TESTS_FAIL > 0 )); then cat "$LAB/t0.out" >&2; test_summary; exit 1; fi
up_start upa "$SOCK" "$ULOG"; assert_eq "$?" "0" "(ön koşul) sahte pano süreci soketi dinliyor"
"$NG" -c "$LAB/nginx.conf" -p "$LAB" >/dev/null 2>&1
for (( i = 0; i < 100; i++ )); do ! port_free "$LP" && break; sleep 0.05; done
assert_eq "$(port_free "$LP" && echo kapali || echo acik)" "acik" "(ön koşul) lab nginx dinliyor"
assert_eq "$(cl plain /ws/board | grep '^STATUS')" "STATUS 404" "ws-proxy KAPALIYKEN /ws/board 404 (konum yok)"

echo "══ K1/K23: on (GERÇEK nginx -t + reload) ══"
LOGF="${LOGD}/access.log"; assert_eq "$(_exists "$LOGF")" "yok" "(ön koşul) on öncesi günlük dosyası yok"
run "$D" on; assert_eq "$RC" "0" "on rc 0 (gerçek nginx -t geçti, gerçek reload)"
assert_eq "$(_exists "$LOGF")" "var" "ÖLÇÜM: 'nginx -t' konum düzeyi access_log dosyasını AÇAR/YARATIR (kök-yalnız dizinde)"
wait_route; assert_eq "$?" "0" "reload sonrası /ws/board artık 404 değil"
vlog0=$(grep -c '/ws/board' "$LAB/logs/vhost-access.log")   # on ÖNCESİ 404 istekleri (konum yokken) vhost günlüğüne düşmüştü
out=$(cl hs "/ws/board?token=SECRET123")
assert_contains "$out" "STATUS 101" "K23: geçerli el sıkışma → 101"
assert_contains "$out" "ECHO ok" "K23: tünel açık (ham bayt yankısı)"
assert_contains "$out" "H x-lab-sec: 1" "K23: 101 yanıtında vhost güvenlik başlığı (add_header always) VAR"
assert_contains "$out" "H sec-websocket-accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=" "K23: Sec-WebSocket-Accept upstream'den geçti"
last=$(tail -1 "$ULOG")
assert_contains "$last" "upgrade=websocket" "K23: upstream 'Upgrade: websocket' görür"
assert_contains "$last" "connection=upgrade" "K23: upstream 'Connection: upgrade' görür"
assert_contains "$last" "cookie=-" "ÖLÇÜM: boş proxy_set_header Cookie başlığı upstream'e GİTMEZ (istemci Cookie gönderdi)"
assert_contains "$last" "authorization=-" "ÖLÇÜM: boş proxy_set_header Authorization başlığı upstream'e GİTMEZ"
assert_contains "$last" "xff=127.0.0.1" "K23: X-Forwarded-For = istemci IP (sahte 6.6.6.6 EKLENMEZ/geçmez)"
assert_contains "$last" "xri=127.0.0.1" "K23: X-Real-IP = istemci IP"
assert_contains "$last" "host=example.com" "Host aktarılır"
assert_contains "$last" "xfp=http" "X-Forwarded-Proto = \$scheme"
assert_contains "$last" "token=SECRET123" "(kontrol) sorgu dizesi upstream'e gider (uygulama doğrular)"

n0=$(nreq "$ULOG")
out=$(cl plain /ws/board); last=$(tail -1 "$ULOG")
assert_contains "$out" "STATUS 200" "Upgrade'siz GET upstream'in düz yanıtını alır"
assert_contains "$last" "upgrade=-" "K23: Upgrade'siz GET'te upstream Upgrade GÖRMEZ (tünel açılmaz)"
assert_contains "$last" "connection=close" "K23: Upgrade'siz GET'te Connection: close"
assert_contains "$last" "cookie=-" "Upgrade'siz GET'te de Cookie gitmez"
out=$(cl foo /ws/board); last=$(tail -1 "$ULOG")
assert_contains "$last" "upgrade=-" "ÖLÇÜM: 'Upgrade: foo' (websocket değil) upstream'e İLETİLMEZ (map)"
assert_contains "$last" "connection=close" "ÖLÇÜM: 'Upgrade: foo' → Connection close"
assert_eq "$(( $(nreq "$ULOG") - n0 ))" "2" "iki Upgrade'siz istek upstream'e ulaştı"
n1=$(nreq "$ULOG"); out=$(cl post /ws/board)
assert_contains "$out" "STATUS 403" "K23: POST → 403"
assert_eq "$(nreq "$ULOG")" "$n1" "K23: POST upstream'e ULAŞMAZ"
cl root / >/dev/null
assert_ne "$(grep -c 'GET /ws/board' "$LOGF")" "0" "ÖLÇÜM: konum düzeyi access_log kök-yalnız dizindeki dosyaya yazıyor"
assert_eq "$(grep -c 'token=' "$LOGF")" "0" "K23: erişim günlüğünde 'token=' YOK (srvctl_ws \$uri kullanır)"
assert_contains "$(cat "$LOGF")" '"GET /ws/board" 101' "srvctl_ws satırı: \"GET /ws/board\" 101"
assert_eq "$(( $(grep -c '/ws/board' "$LAB/logs/vhost-access.log") - vlog0 ))" "0" "ÖLÇÜM: konum düzeyi access_log vhost (sunucu düzeyi) günlüğünü EZER: konum varken /ws/board istekleri (el sıkışma, düz GET, POST) orada YOK"
assert_ne "$(grep -c 'GET / ' "$LAB/logs/vhost-access.log")" "0" "(kontrol) vhost günlüğü başka yolları yazıyor"

echo "══ limit_conn mirası ══"
out=$(cl hold /ws/board 60)
n101=$(printf '%s' "$out" | tr ',' '\n' | grep -c '101'); n503=$(printf '%s' "$out" | tr ',' '\n' | grep -c '503')
assert_eq "${n101}/${n503}" "60/0" "ÖLÇÜM: konum düzeyi 'limit_conn conn_per_ip_ws 200' sunucu düzeyi conn_per_ip 50'yi ezer (60 tünelin hepsi 101, 503 yok)"

echo "══ HTTP/2 üzerinden WebSocket (bilgi) ══"
if command -v curl >/dev/null 2>&1; then
    n2=$(nreq "$ULOG")
    h2=$(curl -sk --http2 -o /dev/null -D - --noproxy '*' --max-time 5 -H 'Upgrade: websocket' -H 'Connection: Upgrade' -H 'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==' -H 'Sec-WebSocket-Version: 13' --resolve "example.com:${LP2}:127.0.0.1" "https://example.com:${LP2}/ws/board" 2>&1)
    echo "  ÖLÇÜM (bilgi): h2 ilk satır: $(printf '%s' "$h2" | head -1 | tr -d '\r') — upstream'e ulaşan istek: $(( $(nreq "$ULOG") - n2 )); son upstream kaydı: $(tail -1 "$ULOG")"
    assert_contains "$h2" "HTTP/" "h2 isteği tamamlandı (nginx düşmedi)"
    assert_eq "$(cl plain /ws/board | grep '^STATUS')" "STATUS 200" "h2 denemesi sonrası nginx hâlâ sağlam"
else
    echo "  ATLANDI: curl yok — h2 ölçülemedi"
fi

echo "══ WS-1: kiracı board.sock'u başka yola bağlarsa nginx bağı İZLER ══"
OTHER="${WEB_ROOT}/diger.sock"
up_start upb "$OTHER" "$UBLOG"; assert_eq "$?" "0" "(ön koşul) ikinci sahte süreç (başka alanın soketi)"
rm -f "$SOCK"; ln -s "$OTHER" "$SOCK"
nb=$(nreq "$UBLOG"); out=$(cl hs /ws/board)
assert_contains "$out" "STATUS 101" "WS-1: istek SEMBOLİK BAĞ üzerinden başka soketin sürecine ulaştı (101)"
assert_eq "$(( $(nreq "$UBLOG") - nb ))" "1" "WS-1: ÖLÇÜM: nginx connect() sembolik bağı İZLER (istek 'başka alanın' sürecinde)"
run "$D" status; assert_eq "$RC" "1" "WS-1: status bağı TESPİT eder (rc 1)"; assert_contains "$OUT" "sembolik bağ" "WS-1: status iletisi"
run "$D" on; assert_ne "$RC" "0" "WS-1: bağ varken on yine REDDEDER (yeniden yazım yok)"
rm -f "$SOCK"

echo "══ WS-2: üst süreç yokken 502; token vhost error.log'una düşer ══"
hs_kill_pidfile TERM "$LAB/upa.pid" "$PYRE"; hs_kill_pidfile TERM "$LAB/upb.pid" "$PYRE"
rm -f "$OTHER"; ws_sock_make "$SOCK"
out=$(cl hs "/ws/board?token=SECRET123")
assert_contains "$out" "STATUS 502" "üst süreç dinlemiyor → 502"
assert_contains "$(cat "$LAB/logs/vhost-error.log")" "token=SECRET123" "WS-2: ÖLÇÜM: 502'de token vhost error.log'unda (kabul edilen artık risk)"
assert_eq "$(grep -c 'token=' "$LOGF")" "0" "WS-2: srvctl_ws erişim günlüğünde yine YOK"

echo "══ WS-1 kapsamı (W1, bilgi): HTTP konuşmayan bir süreç board.sock'a bağlıyken istemci ne alır? ══"
# Geçti/kaldı ölçütü DEĞİL (nginx sürümüne bağlı): nginx geçersiz upstream yanıtını HTTP/0.9 diye istemciye aktarırsa WS-1 etkisi 'yalnız yük'ten
# 'upstream baytlarının sızması'na (C:L) genişler.
GLOG="$LAB/logs/greeter-conn.log"; : > "$GLOG"
rm -f "$SOCK"
up_start upa "$SOCK" "$GLOG" greeter; assert_eq "$?" "0" "(ön koşul) HTTP konuşmayan selamlayıcı süreç soketi dinliyor"
echo "  ÖLÇÜM (bilgi): $("$NG" -v 2>&1 | head -1)"
for m in rawhs rawplain; do
    c0=$(grep -c CONN "$GLOG"); : > "$LAB/logs/vhost-error.log"
    out=$(cl "$m" /ws/board)
    if [[ "$out" == *UPSTREAM-SELAM-7f3a* ]]; then reach="EVET (upstream baytları istemciye aktarıldı)"; else reach="HAYIR"; fi
    echo "  ÖLÇÜM (bilgi): W1 ${m}: selamlayıcıya bağlantı=$(( $(grep -c CONN "$GLOG") - c0 )); istemciye ulaştı mı=${reach}; ${out}"
    echo "  ÖLÇÜM (bilgi): W1 ${m}: vhost error.log (son 3 satır, zaman damgasız): $(tail -3 "$LAB/logs/vhost-error.log" | cut -d' ' -f3- | cut -c1-160 | tr '\n' '|')"
done
hs_kill_pidfile TERM "$LAB/upa.pid" "$PYRE"; rm -f "$SOCK"; ws_sock_make "$SOCK"

echo "══ K4 (gerçek nginx -t düşünce geri alma) + off ══"
run "$D" off; assert_eq "$RC" "0" "off rc 0 (gerçek -t + reload)"
assert_eq "$(_exists "$WSF")" "yok" "off: dosya gitti"; assert_eq "$(_exists "$WSH")" "var" "off: ortak dosya kaldı"
wait_gone; assert_eq "$?" "0" "off sonrası /ws/board tekrar 404 (reload etkili)"
printf 'bu_bir_direktif_degil on;\n' > "$LAB/extra/bad.conf"
r0=$(_reloads); run "$D" on
assert_ne "$RC" "0" "gerçek nginx -t düştü → on rc != 0"
assert_contains "$OUT" "GERİ YÜKLENDİ" "gerçek -t hatasında geri yükleme iletisi"
assert_eq "$(_exists "$WSF")" "yok" "geri alma: ws-board dosyası YOK"; assert_eq "$(_exists "$EREC")" "yok" "geri alma: kayıt YOK"
assert_eq "$(( $(_reloads) - r0 ))" "0" "geri alma: reload YOK"
command rm -f "$LAB/extra/bad.conf"
run "$D" on; assert_eq "$RC" "0" "bozukluk giderilince on yine çalışır"
run "$D" off; assert_eq "$RC" "0" "tekrar off"

echo "══ log_format sırası ══"
run "$D" on; assert_eq "$RC" "0" "(ön koşul) on"
cat > "$LAB/ters.conf" <<EOT
pid $LAB/n2.pid;
events { }
http {
 limit_conn_zone \$binary_remote_addr zone=conn_per_ip:1m;
 server { listen 127.0.0.1:${LP}; include ${SRVCTL_NGINX_EDGE_DIR}/${S}/*.conf; }
 include ${SRVCTL_NGINX_CONF_D}/*.conf;
}
EOT
"$NG" -t -c "$LAB/ters.conf" -p "$LAB" >"$LAB/t1.out" 2>&1; rc=$?
echo "  ÖLÇÜM (bilgi): conf.d vhost'tan SONRA include edilirse nginx -t rc=${rc}: $(head -2 "$LAB/t1.out" | tr '\n' ' ')"
assert_ne "$rc" "0" "ÖLÇÜM: log_format vhost'tan SONRA tanımlanırsa nginx -t reddeder (conf.d, vhost'lardan ÖNCE include edilmeli — Ubuntu varsayılanı)"
run "$D" off

test_summary
