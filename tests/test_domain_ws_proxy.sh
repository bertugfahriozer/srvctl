#!/bin/bash
# shellcheck disable=SC2034,SC2317,SC2329  # ws_env.sh bayrakları; işlevler dolaylı çağrılır
# srvctl domain ws-proxy <alan> on|off|status [--dry] — komut davranışı (nginx/systemctl/id/aa-status/ss TAKLİT; gerçek nginx:
# tests/test_domain_ws_proxy_real.sh). Şablon baytları tests/test_domain_ws_proxy_render.sh, audit tests/test_security_ws_proxy_audit.sh.
#   A  on / idempotent / --dry / nginx -t geri alma / off          B  yabancı dosya (on ve off reddeder)
#   C  ret koşulları (her biri: rc 1, HİÇBİR yazım, neden iletide)  D  yalnız-uyarı koşulları (on devam eder)
#   E  domain remove / clone / status / nginx-audit                 F  yetki, kullanım, --capabilities
#   G  statik kilitler (yazım yalnız 'on'; self-update/init/install üretmez)
#   H  errexit'li (bin/srvctl'in 'set -euo pipefail') çocuk kabukta uçtan uca
set -uo pipefail
umask 077
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "${REPO_ROOT}/tests/ws_env.sh"
set +e
if (( WS_HAVE_SOCK == 0 )); then echo "── python3 yok: soket gerektiren testler çalışamaz — ATLANDI ──"; test_summary; exit 0; fi

run() { ( _edge_ws_cmd "$@" ) >"$OUTF" 2>&1; RC=$?; OUT=$(cat "$OUTF"); }
files_state() { find "${SRVCTL_NGINX_EDGE_DIR}" "${SRVCTL_NGINX_CONF_D}" "${SRVCTL_STATE_DIR}/_edge" -type f 2>/dev/null | LC_ALL=C sort | tr '\n' ' '; }
want_board() {   # bağımsız (bash ile) beklenen ws-board içeriği: şablon + jeton değiştirme
    local t a='{{WS_SOCKET}}' b='{{LOG_DIR}}' c='{{WS_CONN_IP}}'; t=$(cat "$TPL_BOARD"); t="${t//$a/$SOCK}"; t="${t//$b/$LOGD}"; t="${t//$c/200}"; printf '%s' "$t"
}
nothing_written() { assert_eq "$(files_state)" "" "$1: HİÇBİR dosya yazılmadı (edge.d/conf.d/kayıt boş)"; }

echo "══ A: on / idempotent / dry / geri alma / off ══"
ws_reset
run "$D" on; assert_eq "$RC" "0" "K1: on rc 0"
assert_eq "$(cat "$WSF")" "$(want_board)" "K1: ws-board dosyası beklenen baytlarla (şablon + türetilmiş yol/günlük dizini)"
assert_eq "$(cat "$WSH")" "$(cat "$TPL_HTTP")" "K1: srvctl-ws.conf şablonun baytları"
assert_eq "$(_mode "$WSF")" "644" "K1: ws-board 0644"
assert_eq "$(_mode "$WSH")" "644" "K1: srvctl-ws.conf 0644"
assert_contains "$(cat "$EREC")" "ws-board $(_sha "$WSF") ${WSF} tpl=1" "K1: kayıt (ws-board): sha256 + yol + tpl=1"
assert_contains "$(cat "$GREC")" "ws-http $(_sha "$WSH") ${WSH} tpl=1" "K1: ortak kayıt (GLOBAL ws-http): sha256 + yol + tpl=1"
assert_eq "$(( $(tcount) >= 1 ? 1 : 0 ))" "1" "K1: nginx -t >= 1 ($(tcount))"
assert_eq "$(_reloads)" "2" "K1: reload (ortak dosya + ws-board)"
assert_contains "$OUT" "ws-proxy AÇIK" "K1: başarı iletisi"
ino_b=$(_ino "$WSF"); ino_h=$(_ino "$WSH"); sha_b=$(_sha "$WSF"); sha_h=$(_sha "$WSH"); t0=$(tcount); r0=$(_reloads)
run "$D" on; assert_eq "$RC" "0" "K2: ikinci on rc 0"
assert_eq "$(( $(tcount) - t0 ))" "0" "K2: nginx -t ÇALIŞMADI"
assert_eq "$(( $(_reloads) - r0 ))" "0" "K2: reload ÇALIŞMADI"
assert_eq "$(_ino "$WSF")/$(_ino "$WSH")" "${ino_b}/${ino_h}" "K2: dosyalar yeniden YAZILMADI (inode aynı)"
assert_eq "$(_sha "$WSF")/$(_sha "$WSH")" "${sha_b}/${sha_h}" "K2: sha aynı"
assert_contains "$OUT" "değişiklik yok" "K2: 'değişiklik yok' iletisi"
# eski (kayıtla eşleşen ama güncel şablondan farklı) ortak dosya: on onu yeniler, ws-board'a dokunmaz
printf '%s\n# eski\n' "$(cat "$TPL_HTTP")" > "$WSH"; _edge_rec_set GLOBAL ws-http "$(_sha "$WSH")" "$WSH" "tpl=1"; r0=$(_reloads)
run "$D" on; assert_eq "$RC" "0" "eski ortak dosya: on rc 0"
assert_eq "$(cat "$WSH")" "$(cat "$TPL_HTTP")" "eski ortak dosya güncel şablonla YENİLENDİ"
assert_eq "$(_ino "$WSF")" "$ino_b" "eski ortak dosya: ws-board DOKUNULMADI (inode aynı)"
assert_eq "$(( $(_reloads) - r0 ))" "1" "eski ortak dosya: tek reload"

ws_reset
run "$D" on --dry; assert_eq "$RC" "0" "K3: on --dry rc 0"
assert_contains "$OUT" "DRY-OK" "K3: DRY-OK satırı"
assert_contains "$OUT" "location = /ws/board {" "K3: ws-board içeriği basıldı"
assert_contains "$OUT" "log_format srvctl_ws" "K3: ortak http içeriği basıldı"
assert_eq "$(_exists "${SRVCTL_NGINX_EDGE_DIR}")" "yok" "K3: edge.d dizini YARATILMADI"
assert_eq "$(_exists "${SRVCTL_STATE_DIR}/_edge")" "yok" "K3: kayıt dizini YARATILMADI"
assert_eq "$(_exists "${SRVCTL_STATE_DIR}/_fm-auth")" "yok" "K3: kilit dizini/dosyası YARATILMADI"
nothing_written "K3"
assert_eq "$(tcount)/$(_reloads)" "0/0" "K3: nginx -t/reload YOK"
run "$D" off --dry; assert_eq "$RC" "0" "K3: off --dry (kapalı) rc 0"; assert_contains "$OUT" "zaten KAPALI" "K3: off --dry kapalı"

# K4: nginx -t düşer — (a) ilk yazım (b) var olan üretilmiş dosyanın yeniden yazımı
ws_reset; NGINX_TEST_RC=1
run "$D" on; assert_ne "$RC" "0" "K4a: nginx -t düştü → rc != 0"
assert_contains "$OUT" "GERİ YÜKLENDİ" "K4a: iletide geri yükleme"
nothing_written "K4a"
assert_eq "$(_reloads)" "0" "K4a: reload YOK"
assert_eq "$(find "${SRVCTL_NGINX_CONF_D}" "${SRVCTL_NGINX_EDGE_DIR}" -name '*.srvctl*' 2>/dev/null | wc -l | tr -d ' ')" "0" "K4a: yedek/artık dosya kalmadı"
ws_reset; NGINX_TEST_RC=0; run "$D" on
OLD=$(cat "$WSF"); old_rec=$(cat "$EREC"); old_h=$(_sha "$WSH")
# eski şablonla üretilmiş (kayıtla eşleşen) bir hâl: içerik farklı → on yeniden yazmak ister
printf '%s\n# eski\n' "$OLD" > "$WSF"; sha_old=$(_sha "$WSF"); _edge_rec_set "$S" ws-board "$sha_old" "$WSF" "tpl=1"
rec_before=$(cat "$EREC"); md5_before=$(_md5 "$WSF"); r0=$(_reloads)
NGINX_TEST_RC=1; run "$D" on; NGINX_TEST_RC=0
assert_ne "$RC" "0" "K4b: yeniden yazımda nginx -t düştü → rc != 0"
assert_eq "$(_md5 "$WSF")" "$md5_before" "K4b: dosya ÖNCEKİ hâlinde"
assert_eq "$(cat "$EREC")" "$rec_before" "K4b: kayıt DEĞİŞMEDİ"
assert_eq "$(( $(_reloads) - r0 ))" "0" "K4b: reload YOK"
assert_eq "$(_sha "$WSH")" "$old_h" "K4b: ortak dosya da yerinde"

ws_reset; run "$D" on
run "$D" off; assert_eq "$RC" "0" "K5: off rc 0"
assert_eq "$(_exists "$WSF")" "yok" "K5: ws-board dosyası silindi"
assert_eq "$(_exists "$EREC")" "yok" "K5: boş kayıt dosyası kalktı"
assert_eq "$(_exists "$WSH")" "var" "K5: ortak conf.d/srvctl-ws.conf KALDI"
assert_contains "$(cat "$GREC")" "ws-http " "K5: ortak kayıt KALDI"
assert_eq "$(_exists "${SRVCTL_NGINX_EDGE_DIR}/${S}")" "yok" "K5: boşalan edge.d/<safe> dizini kalktı"
run "$D" off; assert_eq "$RC" "0" "K5: ikinci off rc 0"; assert_contains "$OUT" "zaten KAPALI" "K5: 'zaten KAPALI'"
run "$D" status; assert_contains "$OUT" "KAPALI" "K5: status KAPALI"; assert_eq "$RC" "0" "K5: status KAPALI rc 0"
ws_reset; run "$D" on; NGINX_TEST_RC=1; r0=$(_reloads); run "$D" off; NGINX_TEST_RC=0
assert_ne "$RC" "0" "off: nginx -t düştü → rc != 0"
assert_eq "$(_exists "$WSF")" "var" "off: nginx -t düştü → dosya GERİ geldi"
assert_ok _edge_is_generated "$S" "$WSF"
assert_eq "$(( $(_reloads) - r0 ))" "0" "off: nginx -t düştü → reload YOK"

echo "══ B: yabancı (kayıtsız/değiştirilmiş) dosya ══"
ws_reset; mkdir -p "${SRVCTL_NGINX_EDGE_DIR}/${S}"; printf '# elle yazildi\nlocation = /ws/board { return 204; }\n' > "$WSF"; b=$(_md5 "$WSF")
run "$D" on; assert_ne "$RC" "0" "K6: kayıtsız yabancı ws-board: on REDDEDER"
assert_eq "$(_md5 "$WSF")" "$b" "K6: on sonrası baytlar AYNI"; assert_eq "$(_exists "$WSH")" "yok" "K6: ortak dosya da YAZILMADI"
run "$D" off; assert_ne "$RC" "0" "K6: kayıtsız yabancı ws-board: off REDDEDER"
assert_eq "$(_md5 "$WSF")" "$b" "K6: off sonrası baytlar AYNI"; assert_contains "$OUT" "SİLİNMEDİ" "K6: off 'SİLİNMEDİ' der"
run "$D" status; assert_contains "$OUT" "BOZUK" "K6: status BOZUK"; assert_eq "$RC" "1" "K6: BOZUK rc 1"
ws_reset; run "$D" on; printf '# oynandi\n' >> "$WSF"; b=$(_md5 "$WSF")
run "$D" on; assert_ne "$RC" "0" "K6: kayıtlı ama DEĞİŞTİRİLMİŞ dosya: on yazmaz"; assert_eq "$(_md5 "$WSF")" "$b" "K6: baytlar AYNI"
run "$D" off; assert_ne "$RC" "0" "K6: değiştirilmiş dosya: off silmez"; assert_eq "$(_md5 "$WSF")" "$b" "K6: baytlar AYNI"
ws_reset; printf '# yabanci http\n' > "$WSH"; b=$(_md5 "$WSH")
run "$D" on; assert_ne "$RC" "0" "K6: kayıtsız yabancı conf.d/srvctl-ws.conf: on REDDEDER"; assert_eq "$(_md5 "$WSH")" "$b" "K6: baytlar AYNI"
assert_eq "$(_exists "$WSF")" "yok" "K6: ws-board da YAZILMADI"
ws_reset; mkdir -p "${SRVCTL_NGINX_EDGE_DIR}/${S}"; ln -s "${FM_STUBS}/hedef" "$WSF"
run "$D" on; assert_ne "$RC" "0" "K6: ws-board bir SEMBOLİK BAĞ: on reddeder"; assert_eq "$([[ -L "$WSF" ]] && echo bag || echo yok)" "bag" "K6: bağ DOKUNULMADI"
assert_eq "$(_exists "${FM_STUBS}/hedef")" "yok" "K6: bağın hedefi YARATILMADI"
# Kilit içi yeniden denetim: kapılar GEÇTİKTEN SONRA, kilit alınırken yabancı dosya konur (kapı-kilit yarışı); üzerine yazılmamalı.
eval "_real$(declare -f _edge_with_lock)"
_plant_before_lock() {   # $1 yol $2 içerik
    PLANT_PATH="$1"; PLANT_BODY="$2"
    _edge_with_lock() { mkdir -p "$(dirname "$PLANT_PATH")"; printf '%s\n' "$PLANT_BODY" > "$PLANT_PATH"; _real_edge_with_lock "$@"; }
}
_plant_clear() { _edge_with_lock() { _real_edge_with_lock "$@"; }; }
ws_reset; _plant_before_lock "$WSF" '# yarista konan yabanci ws-board'
run "$D" on; assert_ne "$RC" "0" "K6b: kapılar geçtikten sonra konan yabancı ws-board: on REDDEDER (kilit içi yeniden denetim)"
assert_contains "$OUT" "ÜZERİNE YAZILMADI" "K6b: ret iletisi kilit içi denetimden"
assert_eq "$(cat "$WSF")" "$PLANT_BODY" "K6b: yabancı dosyanın baytları AYNI"
assert_eq "$(_exists "$WSH")" "yok" "K6b: ortak dosya YAZILMADI"; assert_eq "$(_exists "$EREC")" "yok" "K6b: kayıt YOK"; assert_eq "$(_reloads)" "0" "K6b: reload YOK"
ws_reset; _plant_before_lock "$WSH" '# yarista konan yabanci http'
run "$D" on; assert_ne "$RC" "0" "K6b: kapılar geçtikten sonra konan yabancı conf.d/srvctl-ws.conf: on REDDEDER"
assert_contains "$OUT" "ÜZERİNE YAZILMADI" "K6b: ret iletisi kilit içi denetimden (ortak dosya)"
assert_eq "$(cat "$WSH")" "$PLANT_BODY" "K6b: yabancı ortak dosyanın baytları AYNI"
assert_eq "$(_exists "$WSF")" "yok" "K6b: ws-board YAZILMADI"; assert_eq "$(_reloads)" "0" "K6b: reload YOK (ortak dosya)"
_plant_clear

echo "══ C: ret koşulları (rc 1, hiçbir yazım) ══"
ws_reset; : > "${FM_STUBS}/fixture"; chmod 600 "${FM_STUBS}/fixture"; rm -f "$SOCK"; ln -s "${FM_STUBS}/fixture" "$SOCK"
m0=$(_mtime "${FM_STUBS}/fixture"); mode0=$(_mode "${FM_STUBS}/fixture")
run "$D" on; assert_ne "$RC" "0" "K7: board.sock sembolik bağ → ret"; assert_contains "$OUT" "sembolik bağ" "K7: neden iletide"
nothing_written "K7"
assert_eq "$(_mtime "${FM_STUBS}/fixture")/$(_mode "${FM_STUBS}/fixture")" "${m0}/${mode0}" "K7: hedefin mtime/modu DEĞİŞMEDİ"
run "$D" status; assert_eq "$RC" "0" "K7: kapalı alanda status ws-proxy kapalı rc 0"
ws_reset; rm -rf "${WEB_ROOT}/${D}/shared"
run "$D" on; assert_ne "$RC" "0" "K8: shared/ws yok → ret"; assert_contains "$OUT" "YARATMAZ" "K8: srvctl yaratmaz iletisi"
assert_eq "$(_exists "${WEB_ROOT}/${D}/shared")" "yok" "K8: shared/ HÂLÂ yok (kök mkdir yapmadı)"; nothing_written "K8"
ws_reset; mv "$WSDIR" "${WSDIR}.gercek"; ln -s "${WSDIR}.gercek" "$WSDIR"
run "$D" on; assert_ne "$RC" "0" "K9: shared/ws sembolik bağ → ret"; nothing_written "K9 (bağ)"
# shared/ bağ: ws/ ve board.sock gerçek, sahip/mod taklidi yol kalıbıyla doğru görünür — yalnız shared'in bağ olması ret nedeni
ws_reset; mv "${WEB_ROOT}/${D}/shared" "${WEB_ROOT}/${D}.shared-gercek"; ln -s "${WEB_ROOT}/${D}.shared-gercek" "${WEB_ROOT}/${D}/shared"
run "$D" on; assert_ne "$RC" "0" "K9: shared/ sembolik bağ → ret"; assert_contains "$OUT" "/shared sembolik bağ" "K9: neden shared'in kendisi (ws/ ya da board.sock değil)"
nothing_written "K9 (shared bağ)"; assert_eq "$(_exists "${WEB_ROOT}/${D}.shared-gercek/ws/board.sock")" "var" "K9: bağın hedefine DOKUNULMADI"
rm -f "${WEB_ROOT}/${D}/shared"; command rm -rf "${WEB_ROOT}/${D}.shared-gercek"
ws_reset; chmod 770 "$WSDIR"
run "$D" on; assert_ne "$RC" "0" "K9: shared/ws modu 770 → ret"; assert_contains "$OUT" "750" "K9: mod iletide"; nothing_written "K9 (770)"
assert_eq "$(_mode "$WSDIR")" "770" "K9: dizin modu DEĞİŞMEDİ (kök chmod yapmadı)"
ws_reset; WS_OWNER="web_baska"
run "$D" on; assert_ne "$RC" "0" "K9: shared/ws yabancı sahipli → ret"; nothing_written "K9 (sahip)"
ws_reset; rm -f "$SOCK"; : > "$SOCK"
run "$D" on; assert_ne "$RC" "0" "board.sock düz dosya (soket değil) → ret"; assert_contains "$OUT" "soket değil" "board.sock: neden iletide"; nothing_written "board.sock düz dosya"
ws_reset; WS_OWNER="web_baska"; mkdir -p "$WSDIR"; chmod 750 "$WSDIR"
_stat_owner() { case "$1" in */shared/ws) printf 'web_%s' "$S" ;; */shared/ws/board.sock) printf 'web_baska' ;; *) printf root ;; esac; }
run "$D" on; assert_ne "$RC" "0" "board.sock yabancı sahipli → ret"; nothing_written "board.sock sahip"
_stat_owner() { case "$1" in */shared/ws|*/shared/ws/board.sock) printf '%s' "$WS_OWNER" ;; *) printf 'root' ;; esac; }
ws_reset; printf 'FRAMEWORK=laravel\nWORKER_COMMAND=spark board:serve\n' > "${WEB_ROOT}/${D}/.srvctl-meta"
run "$D" on; assert_ne "$RC" "0" "K10: framework laravel → ret"; assert_contains "$OUT" "ci4" "K10: neden iletide"; nothing_written "K10"
ws_reset; printf 'server {\n    listen 80;\n    listen 443 ssl;\n    server_name example.com;\n    include /etc/nginx/custom.d/example_com/*.conf;\n    access_log %s/access.log security;\n}\n' "$LOGD" > "$VHOST"
run "$D" on; assert_ne "$RC" "0" "K11: vhost edge.d include'u yok → ret"; assert_contains "$OUT" "rate-limit" "K11: iletide rate-limit tarifi"; assert_contains "$OUT" "include ETMİYOR" "K11: neden = edge.d include'u yok (günlük kapısı değil)"; nothing_written "K11 (include yok)"
ws_reset; printf 'server {\n    listen 80;\n    server_name example.com;\n}\n' > "$VHOST"
run "$D" on; assert_ne "$RC" "0" "K11: yalnız-HTTP vhost → ret"; assert_contains "$OUT" "rate-limit" "K11: yalnız-HTTP: rate-limit tarifi"; nothing_written "K11 (yalnız HTTP)"
ws_reset; printf 'server {\n    listen 80;\n    include /etc/nginx/edge.d/example_com/*.conf;\n    include /etc/nginx/custom.d/example_com/*.conf;\n}\nserver {\n    listen 443 ssl;\n    access_log %s/access.log security;\n}\n' "$LOGD" > "$VHOST"
run "$D" on; assert_ne "$RC" "0" "K11: edge.d include'u 443 olmayan blokta → ret"; assert_contains "$OUT" "443 dinlemeyen" "K11: neden = 443 dışı blok"; nothing_written "K11 (443 değil)"
ws_reset; printf 'server {\n    listen 443 ssl;\n    include /etc/nginx/custom.d/example_com/*.conf;\n    include /etc/nginx/edge.d/example_com/*.conf;\n    access_log %s/access.log security;\n}\n' "$LOGD" > "$VHOST"
run "$D" on; assert_ne "$RC" "0" "K11: edge.d include'u custom.d'den SONRA → ret"; assert_contains "$OUT" "custom.d include'undan SONRA" "K11: neden = sıra"; nothing_written "K11 (sıra)"
ws_reset; command rm -f "$VHOST"
run "$D" on; assert_ne "$RC" "0" "vhost yok → ret"; nothing_written "vhost yok"
ws_reset
run "$D" on --socket=/x; assert_ne "$RC" "0" "K12: --socket=/x → hata"; assert_contains "$OUT" "Bilinmeyen" "K12: neden iletide"; nothing_written "K12 (--socket)"
run "$D" on --path=/y; assert_ne "$RC" "0" "K12: --path=/y → hata"; nothing_written "K12 (--path)"
run "$D" on fazla; assert_ne "$RC" "0" "K12: üçüncü konumsal argüman → hata"; nothing_written "K12 (konumsal)"
run "$D" status --socket=/x; assert_ne "$RC" "0" "K12: status --socket → hata"
run "$D" on --dry --socket=/x; assert_ne "$RC" "0" "K12: --dry ile birlikte bilinmeyen seçenek yine hata"; nothing_written "K12 (dry)"
run "$D" bogus; assert_ne "$RC" "0" "bilinmeyen eylem → hata"
ws_reset; printf 'tiny:rl_standard:10:login_standard:5:10\nstandard:rl_standard:20:login_standard:5:50\n' > "${FM_STUBS}/rate.conf"
OLD_RP="$SRVCTL_RATE_PROFILES"; SRVCTL_RATE_PROFILES="${FM_STUBS}/rate.conf"
printf 'FRAMEWORK=ci4\nWORKER_COMMAND=spark board:serve\nRATE_PROFILE=tiny\n' > "${WEB_ROOT}/${D}/.srvctl-meta"
run "$D" on; assert_ne "$RC" "0" "K13: RL_CONN=10 → ret"; assert_contains "$OUT" "20" "K13: neden iletide"; nothing_written "K13"
printf 'FRAMEWORK=ci4\nWORKER_COMMAND=spark board:serve\nRATE_PROFILE=standard\n' > "${WEB_ROOT}/${D}/.srvctl-meta"
run "$D" on --dry; assert_eq "$RC" "0" "K13: RL_CONN=50 → geçer"
SRVCTL_RATE_PROFILES="$OLD_RP"
ws_reset; printf 'location = /ws/board { return 204; }\n' > "${CUR_DIR}/00-custom.conf"
run "$D" on; assert_ne "$RC" "0" "K14: custom.d'de 'location = /ws/board' → ret"; assert_contains "$OUT" "/ws/board" "K14: neden iletide"; nothing_written "K14"
printf '# location = /ws/board { return 204; }\nclient_max_body_size 5m;\n' > "${CUR_DIR}/00-custom.conf"
run "$D" on --dry; assert_eq "$RC" "0" "K14: YORUM satırındaki location engel DEĞİL"
printf 'location = /ws/board {\n' > "${CUR_DIR}/00-custom.conf"
run "$D" on --dry; assert_ne "$RC" "0" "K14: custom.d dosyası çözümlenemiyorsa fail-closed ret"
ws_reset; mkdir -p "${SRVCTL_STATE_DIR}/_edge"; chmod 755 "${SRVCTL_STATE_DIR}/_edge"
run "$D" on; assert_ne "$RC" "0" "kayıt dizini modu 755 (güvenilmez) → ret"; assert_eq "$(find "${SRVCTL_NGINX_EDGE_DIR}" "${SRVCTL_NGINX_CONF_D}" -type f 2>/dev/null | wc -l | tr -d ' ')" "0" "kayıt dizini güvensiz: dosya yazılmadı"
ws_reset; mkdir -p "${SRVCTL_NGINX_EDGE_DIR}"; ln -s "${FM_STUBS}" "${SRVCTL_NGINX_EDGE_DIR}/${S}"
run "$D" on; assert_ne "$RC" "0" "edge.d/<safe> sembolik bağ → ret"; assert_eq "$(_exists "${FM_STUBS}/30-srvctl-ws-board.conf")" "yok" "bağın hedefine YAZILMADI"
nothing_written "edge.d/<safe> sembolik bağ (ortak conf.d dosyası da yazılmadı: ret kilitten ÖNCE)"
rm -f "${SRVCTL_NGINX_EDGE_DIR}/${S}"
LONGD="uzun-alt-alan-adi-yuz-bayti-asmak-icin-yazildi.ornek-bir-alan.example.com"; LONGS=$(safe_name "$LONGD")
ws_reset; mkdir -p "${WEB_ROOT}/${LONGD}"; ws_vhost "$LONGD"
run "$LONGD" on; assert_ne "$RC" "0" "soket yolu >= 100 bayt → ret"; assert_contains "$OUT" "100" "100 bayt iletide"
assert_eq "$(find "${SRVCTL_NGINX_EDGE_DIR}" "${SRVCTL_NGINX_CONF_D}" -type f 2>/dev/null | wc -l | tr -d ' ')" "0" "uzun yol: dosya yazılmadı"
rm -rf "${WEB_ROOT:?}/${LONGD}" "${SITES_AVAILABLE}/${LONGD}.conf"
ws_reset; rm -rf "$LOGD"; mkdir -p "${LOGD}.gercek"; chmod 750 "${LOGD}.gercek"; ln -s "${LOGD}.gercek" "$LOGD"
run "$D" on; assert_ne "$RC" "0" "günlük dizini sembolik bağ → ret"; assert_contains "$OUT" "kök-yalnız" "günlük dizini: neden iletide"; nothing_written "günlük dizini bağ"
ws_reset; chmod 777 "$LOGD"
run "$D" on; assert_ne "$RC" "0" "günlük dizini herkese yazılabilir → ret"; nothing_written "günlük dizini 777"
ws_reset; printf 'server {\n    listen 443 ssl;\n    include /etc/nginx/edge.d/example_com/*.conf;\n    include /etc/nginx/custom.d/example_com/*.conf;\n    access_log %s/logs/access.log security;\n}\n' "${WEB_ROOT}/${D}" > "$VHOST"
run "$D" on; assert_ne "$RC" "0" "vhost access_log kök günlük dizinini göstermiyor → ret"; assert_contains "$OUT" "access_log" "access_log: neden iletide"; nothing_written "vhost access_log"
ws_reset; printf 'server {\n    listen 443 ssl;\n    include /etc/nginx/edge.d/example_com/*.conf;\n    include /etc/nginx/custom.d/example_com/*.conf;\n    location /x { access_log %s/access.log; }\n}\n' "$LOGD" > "$VHOST"
run "$D" on; assert_ne "$RC" "0" "yalnız KONUM düzeyi access_log var (sunucu düzeyi yok) → ret"; nothing_written "konum düzeyi access_log"
ws_reset; printf 'FRAMEWORK=ci4\n' > "${WEB_ROOT}/${D}/.srvctl-meta"
run "$D" on; assert_ne "$RC" "0" "K11b: WORKER_COMMAND beyan edilmemiş → ret"; assert_contains "$OUT" "WORKER_COMMAND" "WORKER_COMMAND: neden iletide"; nothing_written "WORKER_COMMAND"

echo "══ D: yalnız-uyarı koşulları (on devam eder) ══"
ws_reset; rm -f "$SOCK"
run "$D" on; assert_eq "$RC" "0" "board.sock yok: on yine rc 0"; assert_contains "$OUT" "board.sock yok" "uyarı: board.sock yok"; assert_eq "$(_exists "$WSF")" "var" "board.sock yok: dosya yazıldı"
ws_reset; WORKER_ACTIVE=0; run "$D" on; assert_eq "$RC" "0" "worker etkin değil: on rc 0"; assert_contains "$OUT" "worker" "uyarı: worker etkin değil"
ws_reset; command rm -f "${SRVCTL_APPARMOR_DIR}/srvctl-${S}-cli"; run "$D" on; assert_eq "$RC" "0" "AppArmor kuralı yok: on rc 0"; assert_contains "$OUT" "AppArmor kuralı yok" "uyarı: AppArmor kuralı yok"
ws_reset; AA_OUT=$(printf '1 profiles are loaded.\n0 profiles are in enforce mode.\n1 profiles are in complain mode.\n   srvctl-%s-cli\n0 processes have profiles defined.' "$S"); run "$D" on
assert_eq "$RC" "0" "AppArmor enforce değil: on rc 0"; assert_contains "$OUT" "enforce modda değil" "uyarı: AppArmor enforce değil"
ws_reset; WS_REALIP=0; run "$D" on; assert_eq "$RC" "0" "real_ip_header yok: on rc 0"; assert_contains "$OUT" "real_ip_header" "uyarı: real_ip_header"
ws_reset; WS_WWW_GROUPS="www-data"; run "$D" on; assert_eq "$RC" "0" "www-data grup dışı: on rc 0"; assert_contains "$OUT" "www-data" "uyarı: www-data grubu"
ws_reset; run "$D" on; assert_not_contains "$OUT" "UYARI" "sağlam alan: UYARI satırı YOK"

echo "══ E: domain remove / clone / status / nginx-audit ══"
ws_reset; run "$D" on
mkdir -p "${SRVCTL_NGINX_EDGE_DIR}/${S}"; printf '# kullanici\n' > "${SRVCTL_NGINX_EDGE_DIR}/${S}/99-user.conf"
_domain_purge_conf_files "$D" >"$OUTF" 2>&1
assert_eq "$(_exists "$WSF")" "yok" "K15: domain remove ws-board dosyasını sildi"
assert_eq "$(_exists "$EREC")" "yok" "K15: alan kaydı kalktı"
assert_eq "$(_exists "${SRVCTL_NGINX_EDGE_DIR}/${S}/99-user.conf")" "var" "K15: edge.d'deki yabancı dosya SİLİNMEDİ"
assert_eq "$(_exists "$WSH")" "var" "K15: ortak conf.d/srvctl-ws.conf kaldı"
ws_reset; run "$D" on; printf '# elle\n' >> "$WSF"; _domain_purge_conf_files "$D" >"$OUTF" 2>&1
assert_eq "$(_exists "$WSF")" "var" "K15: değiştirilmiş (tanınmayan) ws-board silinmedi"; assert_contains "$(cat "$OUTF")" "SİLİNMEDİ" "K15: ileti"
ws_reset; run "$D" on; mkdir -p "${WEB_ROOT}/hedef.com"; b1=$(_md5 "$WSF"); b2=$(_md5 "$EREC"); b3=$(_md5 "$WSH")
_domain_clone_conf_files "$D" hedef.com 0 >"$OUTF" 2>&1
assert_eq "$(_exists "${SRVCTL_NGINX_EDGE_DIR}/hedef_com")" "yok" "K16: hedefte edge.d/<safe> YOK"
assert_eq "$(_exists "${SRVCTL_STATE_DIR}/_edge/hedef_com.edge")" "yok" "K16: hedefte köken kaydı YOK"
assert_eq "$(_md5 "$WSF")/$(_md5 "$EREC")/$(_md5 "$WSH")" "${b1}/${b2}/${b3}" "K16: kaynak DEĞİŞMEDİ"
ws_reset; run "$D" on; run "$D" status; assert_eq "$RC" "0" "status AÇIK + sağlam: rc 0"; assert_contains "$OUT" "ws-proxy ${D}: AÇIK" "status AÇIK"
rm -f "$SOCK"; run "$D" status; assert_eq "$RC" "1" "status: board.sock yok → UYARI rc 1"; assert_contains "$OUT" "UYARI" "status: UYARI satırı"
ws_reset; run "$D" on; rm -f "$SOCK"; ln -s "${FM_STUBS}/fixture" "$SOCK"
run "$D" status; assert_eq "$RC" "1" "WS-1: board.sock bağa çevrildi → status rc 1"; assert_contains "$OUT" "sembolik bağ" "WS-1: status bağı TESPİT eder"
ws_reset; run "$D" on; rm -f "$WSF"; run "$D" status; assert_contains "$OUT" "BOZUK" "kayıtlı ama dosya yok: status BOZUK"
( _domconf_nginx_audit "$D" ) >"$OUTF" 2>&1; assert_contains "$(cat "$OUTF")" "WS-YOK" "nginx-audit: WS-YOK (kayıt var dosya yok)"
ws_reset; run "$D" on; ( _domconf_nginx_audit "$D" ) >"$OUTF" 2>&1
assert_contains "$(cat "$OUTF")" "WS-BİLGİ" "nginx-audit: WS-BİLGİ (tanındı)"; assert_not_contains "$(cat "$OUTF")" "WS-BOZUK" "nginx-audit: sağlam: WS-BOZUK yok"
printf '# oynandi\n' >> "$WSF"; ( _domconf_nginx_audit "$D" ) >"$OUTF" 2>&1; assert_contains "$(cat "$OUTF")" "WS-BOZUK" "nginx-audit: değiştirilmiş: WS-BOZUK"
ws_reset; run "$D" on; printf 'server {\n    listen 443 ssl;\n    include /etc/nginx/custom.d/example_com/*.conf;\n}\n' > "$VHOST"
( _domconf_nginx_audit "$D" ) >"$OUTF" 2>&1; assert_contains "$(cat "$OUTF")" "WS-VHOST-SIRASI" "nginx-audit: WS-VHOST-SIRASI"

echo "══ F: yetki / kullanım / --capabilities ══"
ws_reset
CAPS=$(_edge_ws_cmd --capabilities)
assert_eq "$CAPS" "srvctl-ws-proxy-caps v1 path=/ws/board sock=shared/ws/board.sock dry=1 rollback-nginx-t=1 audit=1 http-conf=conf.d/srvctl-ws.conf" "K21: --capabilities birebir"
run --capabilities extra; assert_ne "$RC" "0" "--capabilities + fazla argüman → hata"
run --help; assert_eq "$RC" "0" "--help rc 0"; assert_contains "$OUT" "ws-proxy <alan> <on|off|status>" "kullanım metni"
run; assert_ne "$RC" "0" "argümansız → hata"
run "$D"; assert_ne "$RC" "0" "eylemsiz → hata"
run yok.example.com on; assert_ne "$RC" "0" "K1/R1: var olmayan alan → hata"; assert_contains "$OUT" "bulunamadı" "alan yok iletisi"
mkdir -p "${FM_STUBS}/users"; export SRVCTL_USERS_DIR="${FM_STUBS}/users"
printf 'ROLE=developer\nDOMAINS=%s\n' "$D" > "${FM_STUBS}/users/ali.conf"; printf 'ROLE=admin\nDOMAINS=baska.com\n' > "${FM_STUBS}/users/mehmet.conf"
SUDO_USER=ali run "$D" on; assert_ne "$RC" "0" "K19: admin olmayan (alan yetkili) → security_error"; assert_contains "$OUT" "Yetki yok" "K19: Yetki yok iletisi"; nothing_written "K19 (developer)"
SUDO_USER=ali run "$D" status; assert_ne "$RC" "0" "K19: admin olmayan status da reddedilir"
SUDO_USER=mehmet run "$D" on --dry; assert_eq "$RC" "0" "K19: admin her alana erişir (on --dry)"
SUDO_USER='Gecersiz Ad!' run "$D" on; assert_ne "$RC" "0" "K19: geçersiz SUDO_USER → security_error"; assert_contains "$OUT" "Yetki yok" "K19: geçersiz çağıran reddedildi"
body=$(declare -f _edge_ws_cmd)
assert_eq "$([[ "$body" == *'require_role admin'* && "$body" == *'require_domain_grant "$domain"'* ]] && echo var || echo yok)" "var" "K19: _edge_ws_cmd require_role admin + require_domain_grant çağırır"
assert_eq "$(bash "${REPO_ROOT}/tests/test_domain_cmd_parity.sh" >/dev/null 2>&1; echo $?)" "0" "K22: mevcut test_domain_cmd_parity.sh geçer (ws-proxy dağıtıcı/yardım/tamamlamada)"

echo "══ G: statik kilitler ══"
src=$(cat "${REPO_ROOT}/lib/edge.sh")
n_apply=$(grep -cE '_edge_apply_file .*(ws-board|ws-http)' "${REPO_ROOT}/lib/edge.sh")
assert_eq "$n_apply" "2" "K20: ws dosyalarını yazan _edge_apply_file çağrısı TAM 2 (ws-http, ws-board)"
on_locked=$(declare -f _edge_ws_on_locked)
assert_eq "$(printf '%s\n' "$on_locked" | grep -cE '_edge_apply_file .*(ws-board|ws-http)')" "2" "K20: ikisi de _edge_ws_on_locked içinde"
for f in selfupdate init install; do
    p="${REPO_ROOT}/lib/${f}.sh"; [[ "$f" == "install" ]] && p="${REPO_ROOT}/install.sh"
    assert_eq "$(grep -cE 'ws-proxy|ws-board|ws-http|srvctl-ws\.conf|_edge_ws_' "$p")" "0" "K20: ${p##*/} ws dosyası ÜRETMEZ/çağırmaz"
done
assert_eq "$(grep -lE '_edge_ws_(on_locked|cmd)' "${REPO_ROOT}"/lib/*.sh | LC_ALL=C sort | tr '\n' ' ')" "${REPO_ROOT}/lib/domain.sh ${REPO_ROOT}/lib/edge.sh " "K20: ws komutunu yalnız edge.sh tanımlar ve domain.sh dağıtır"

echo "══ H: errexit'li çocuk kabuk (bin/srvctl 'set -euo pipefail') — uçtan uca ══"
export REPO_ROOT
cat > "${FM_STUBS}/child.sh" <<'CHILD'
set -euo pipefail
source "${REPO_ROOT}/tests/ws_env.sh"
ws_reset
case "${WS_CASE}" in
    ok)
        cmd_domain ws-proxy example.com on --dry; echo "ADIM dry"
        cmd_domain ws-proxy example.com on; echo "ADIM on"
        cmd_domain ws-proxy example.com on; echo "ADIM on2"
        cmd_domain ws-proxy example.com status; echo "ADIM status"
        cmd_domain ws-proxy example.com off; echo "ADIM off"
        cmd_domain ws-proxy example.com off; echo "ADIM off2"
        cmd_domain ws-proxy example.com status; echo "ADIM status2"
        ;;
    ret)
        rm -rf "${WEB_ROOT}/example.com/shared"
        cmd_domain ws-proxy example.com on; echo "ASLA"
        ;;
    nginxt)
        NGINX_TEST_RC=1
        cmd_domain ws-proxy example.com on; echo "ASLA"
        ;;
    dis)
        # dış araçlar sıfırdan farklı döner (www-data kullanıcısı yok, aa-status hata verir): uyarı üretilir, kabuk ÖLMEZ
        id() { if [[ "${1:-}" == "-nG" ]]; then return 1; fi; command id "$@"; }
        aa-status() { return 1; }
        cmd_domain ws-proxy example.com on; echo "ADIM on"
        cmd_domain ws-proxy example.com status; echo "ASLA status rc 1 vermeli"
        ;;
esac
echo "COCUK_BITTI"
CHILD
child() { WS_CASE="$1" OUT=$(WS_CASE="$1" bash "${FM_STUBS}/child.sh" 2>&1); RC=$?; }
child ok
assert_eq "$RC" "0" "H1: dry/on/on/status/off/off/status errexit'li kabukta rc 0"
for st in dry on on2 status off off2 status2; do assert_contains "$OUT" "ADIM ${st}" "H1: '${st}' adımından sonra kabuk ÖLMEDİ"; done
assert_contains "$OUT" "COCUK_BITTI" "H1: sona kadar gitti"
assert_contains "$OUT" "ws-proxy AÇIK" "H1: on başarı iletisi"; assert_contains "$OUT" "ws-proxy KAPALI" "H1: off başarı iletisi"
child ret
assert_eq "$RC" "1" "H2: ret koşulu errexit'li kabukta rc 1 (error → çıkış)"; assert_contains "$OUT" "ws-proxy açılamaz" "H2: ret iletisi"; assert_not_contains "$OUT" "ASLA" "H2: ret sonrası kod ÇALIŞMADI"
child nginxt
assert_ne "$RC" "0" "H3: nginx -t düşünce errexit'li kabukta rc != 0"; assert_contains "$OUT" "GERİ YÜKLENDİ" "H3: geri yükleme iletisi"; assert_not_contains "$OUT" "ASLA" "H3: hata sonrası kod ÇALIŞMADI"
child dis
assert_contains "$OUT" "ADIM on" "H4: id/aa-status hata verirken on errexit'li kabukta SONUNA kadar gitti"
assert_contains "$OUT" "UYARI: www-data" "H4: www-data grubu uyarısı üretildi (uyarı işlevi yarıda ölmedi)"
assert_contains "$OUT" "enforce modda değil" "H4: aa-status hatası uyarıya çevrildi"
assert_eq "$RC" "1" "H4: status UYARI satırlarıyla rc 1 (kabuk status'ün KENDİ dönüşüyle çıktı)"; assert_not_contains "$OUT" "ASLA" "H4: status'ten sonraki satır çalışmadı (rc 1 ile çıkış)"

test_summary
