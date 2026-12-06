#!/bin/bash
# shellcheck disable=SC2016  # kaynak metinde ve bash -c betiklerinde LİTERAL ($ genişlemesiz) aranır
# SEC-W7A-04: pano kimliği (board.ws.redisUser/redisPassword) boşsa wgart tarafı kimliksiz 'default'
# Redis kullanıcısına düşer. srvctl 'domain add/repair' (ci4) 'default'ın KAPALI olduğunu dosya metninden
# değil, güvenilir dinleyicide CANLI ACL'den (ACL GETUSER default) doğrular; kapalı değilse açık uyarı basar.
# REDIS_REQUIRE_DEFAULT_OFF=true ise (fail-closed) pano kimliği üretilmez ve işlev 1 döner.
# Taklitler: ss, systemctl, redis-cli. wgart tarafı: bkz. rapor önerisi.
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SRVCTL_RATE_PROFILES="${REPO_ROOT}/conf/rate-profiles.conf"
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/wsdefoff.XXXXXX")"
export WEB_ROOT="${WORK}/www"
export SRVCTL_STATE_DIR="${WORK}/state"
export SRVCTL_REDIS_ACL_FILE="${WORK}/users.acl"
mkdir -p "$WEB_ROOT" "$SRVCTL_STATE_DIR"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/lib.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/core.sh"
# shellcheck disable=SC2329
log_action() { :; }
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/domain.sh"

SS_OUT='LISTEN 0 511 127.0.0.1:6379 0.0.0.0:* users:(("redis-server",pid=612,fd=6))'; MAINPID=612
GETUSER_REPLY=$'flags\noff\n'; CLI_LOG="${WORK}/cli.log"
# shellcheck disable=SC2329
ss() { printf '%s' "$SS_OUT"; }
# shellcheck disable=SC2329
systemctl() {
    [[ "$1" == "show" && "$*" == *"MainPID"* ]] || return 0
    printf '%s\n' "$MAINPID"
}
# shellcheck disable=SC2329
redis-cli() {
    printf '%s\n' "$*" >> "$CLI_LOG"
    case "$*" in *"ACL GETUSER default"*) printf '%s' "$GETUSER_REPLY" ;; esac
}
SRVCTL_CONF="${WORK}/srvctl.conf"; echo "REDIS_ADMIN_PASS=gizliParola123" > "$SRVCTL_CONF"

ACL="$SRVCTL_REDIS_ACL_FILE"
ERRF="${WORK}/err.txt"
_prep() { _domain_redis_ws_prepare "$1" "$2" "$3" >"${WORK}/out.txt" 2>"$ERRF"; }
_ws_lines() { grep -c '^user redisws_a_test ' "$ACL" | tr -d ' '; }

echo "== varsayılan: REDIS_REQUIRE_DEFAULT_OFF ayarsızken true (fail-closed) =="
assert_eq "$REDIS_REQUIRE_DEFAULT_OFF" "true" "load_config varsayılanı true (bu test ayar vermedi)"
assert_eq "$(env -u REDIS_REQUIRE_DEFAULT_OFF bash -c 'source "$1/lib/core.sh" >/dev/null 2>&1; echo "$REDIS_REQUIRE_DEFAULT_OFF"' _ "$REPO_ROOT")" "true" "temiz süreçte ayarsız => true"
assert_eq "$(REDIS_REQUIRE_DEFAULT_OFF=false bash -c 'source "$1/lib/core.sh" >/dev/null 2>&1; echo "$REDIS_REQUIRE_DEFAULT_OFF"' _ "$REPO_ROOT")" "false" "açık false değeri korunur (bilinçli gevşetme)"
printf 'user redis_a_test on >AppPass ~a_test:* +@all\n' > "$ACL"
GETUSER_REPLY=$'flags\non\n'
_domain_redis_ws_prepare a.test ci4 supported >"${WORK}/out.txt" 2>"$ERRF"; rc=$?
assert_eq "$rc" "1" "varsayılan + default açık: işlev 1 (işlem başarısız)"
assert_eq "$(_ws_lines)" "0" "varsayılan + default açık: pano kimliği YAZILMADI"
assert_contains "$(cat "$ERRF")" "fail-closed" "net ileti"
GETUSER_REPLY=""
_domain_redis_ws_prepare a.test ci4 supported >"${WORK}/out.txt" 2>/dev/null; rc=$?
assert_eq "$rc" "1" "varsayılan + doğrulanamadı: 1"
GETUSER_REPLY=$'flags\noff\n'
_domain_redis_ws_prepare a.test ci4 supported >"${WORK}/out.txt" 2>/dev/null; rc=$?
assert_eq "$rc" "0" "varsayılan + default kapalı: normal akış"
assert_eq "$(_ws_lines)" "1" "default kapalıyken kimlik üretildi"
text="$(<"${REPO_ROOT}/lib/domain.sh")"
assert_not_contains "$text" 'REDIS_REQUIRE_DEFAULT_OFF:-false' "domain.sh'de false varsayılanı kalmadı"

echo "== REDIS_REQUIRE_DEFAULT_OFF=false (bilinçli gevşetme): yalnız uyarı =="
REDIS_REQUIRE_DEFAULT_OFF=false
echo "== canlı ACL: default KAPALI => uyarı yok (dosyada satır olmasa bile) =="
printf 'user redis_a_test on >AppPass ~a_test:* +@all\n' > "$ACL"
GETUSER_REPLY=$'flags\noff\nsanitize-payload\n'
_prep a.test ci4 supported
assert_not_contains "$(cat "$ERRF")" "KAPALI doğrulanamadı" "canlı ACL kapalı: uyarı YOK"
assert_eq "$(_ws_lines)" "1" "ws satırı yazıldı"
assert_eq "$(grep -c '^user default' "$ACL" | tr -d ' ')" "0" "srvctl 'default' satırı EKLEMEDİ"

echo "== canlı ACL: default AÇIK => uyarı (dosyada 'user default off' yazsa bile) =="
printf 'user default off nopass ~* &* -@all\n' > "$ACL"
GETUSER_REPLY=$'flags\non\nnopass\n'
_prep a.test ci4 supported
assert_contains "$(cat "$ERRF")" "KAPALI doğrulanamadı: AÇIK" "canlıda açık: dosya metnine GÜVENİLMEDİ, UYARI"
assert_contains "$(cat "$ERRF")" "user default off" "uyarı çözümü söyler"
assert_eq "$(_ws_lines)" "1" "varsayılan kipte uyarı kimlik üretimini ENGELLEMEDİ"

echo "== doğrulanamadı: dinleyici güvenilmez / parola yok / yanıt okunamıyor =="
printf 'user default off\n' > "$ACL"
GETUSER_REPLY=$'flags\noff\n'
SS_OUT='LISTEN 0 128 127.0.0.1:6379 0.0.0.0:* users:(("php",pid=7777,fd=4))'
: > "$CLI_LOG"
_prep a.test ci4 supported
assert_contains "$(cat "$ERRF")" "doğrulanamadı (parola yok ya da dinleyici güvenilmez)" "güvenilmez dinleyici: UYARI"
assert_eq "$(grep -c GETUSER "$CLI_LOG" || true)" "0" "güvenilmez dinleyiciye sorgu gitmedi"
SS_OUT='LISTEN 0 511 127.0.0.1:6379 0.0.0.0:* users:(("redis-server",pid=612,fd=6))'
echo "" > "$SRVCTL_CONF"
_prep a.test ci4 supported
assert_contains "$(cat "$ERRF")" "KAPALI doğrulanamadı" "admin parolası yok: UYARI"
echo "REDIS_ADMIN_PASS=gizliParola123" > "$SRVCTL_CONF"
GETUSER_REPLY=""
_prep a.test ci4 supported
assert_contains "$(cat "$ERRF")" "KAPALI doğrulanamadı" "yanıt okunamadı: UYARI"
GETUSER_REPLY=$'flags\noff\n'

echo "== ci4 dışı framework: sorgu da uyarı da yok =="
printf 'user redis_a_test on >AppPass ~a_test:* +@all\n' > "$ACL"
: > "$CLI_LOG"
_prep a.test laravel supported
assert_not_contains "$(cat "$ERRF")" "KAPALI doğrulanamadı" "laravel: pano yolu yok, uyarı YOK"
assert_eq "$(grep -c GETUSER "$CLI_LOG" || true)" "0" "laravel: canlı ACL sorulmadı"

echo "== kanal ACL'i desteklenmiyor: iki ayrı gerçek uyarı =="
printf 'user redis_a_test on >AppPass ~a_test:* +@all\n' > "$ACL"
GETUSER_REPLY=$'flags\noff\n'
_prep a.test ci4 unsupported
assert_contains "$(cat "$ERRF")" "OLUŞTURULMADI" "kanal ACL'i yok: kimlik OLUŞTURULMADI uyarısı korundu"
assert_not_contains "$(cat "$ERRF")" "KAPALI doğrulanamadı" "default kapalı: ek uyarı YOK"
assert_eq "$(_ws_lines)" "0" "kimlik yazılmadı"
GETUSER_REPLY=$'flags\non\n'
_prep a.test ci4 unsupported
assert_contains "$(cat "$ERRF")" "KAPALI doğrulanamadı" "kimlik yok VE default açık: İKİ uyarı"
assert_contains "$(cat "$ERRF")" "OLUŞTURULMADI" "kimlik uyarısı da var"

echo "== REDIS_REQUIRE_DEFAULT_OFF=true: fail-closed =="
REDIS_REQUIRE_DEFAULT_OFF=true
printf 'user redis_a_test on >AppPass ~a_test:* +@all\n' > "$ACL"
GETUSER_REPLY=$'flags\non\n'
_domain_redis_ws_prepare a.test ci4 supported >"${WORK}/out.txt" 2>"$ERRF"; rc=$?
assert_eq "$rc" "1" "default açık + katı kip: işlev 1 döner"
assert_eq "$(_ws_lines)" "0" "pano kimliği YAZILMADI"
assert_eq "$(cat "${WORK}/out.txt")" "" "stdout boş (parola yok)"
assert_contains "$(cat "$ERRF")" "fail-closed" "neden söylenir"
_domain_redis_ws_prepare a.test ci4 supported >"${WORK}/out.txt" 2>/dev/null; rc=$?
assert_eq "$rc" "1" "doğrulanamadı + katı kip: 1"
GETUSER_REPLY=$'flags\noff\n'
_domain_redis_ws_prepare a.test ci4 supported >"${WORK}/out.txt" 2>"$ERRF"; rc=$?
assert_eq "$rc" "0" "default kapalı + katı kip: normal akış"
assert_eq "$(_ws_lines)" "1" "kimlik yazıldı"
REDIS_REQUIRE_DEFAULT_OFF=false

echo "== stdout sözleşmesi: yalnız parola =="
GETUSER_REPLY=$'flags\noff\n'
out="$(_domain_redis_ws_prepare a.test ci4 supported 2>/dev/null)"
assert_eq "$([[ "$out" =~ ^[A-Za-z0-9]{24}$ ]] && echo evet || echo hayır)" "evet" "stdout 24 karakter alfasayısal parola (uyarı stdout'a sızmaz)"
GETUSER_REPLY=$'flags\non\n'
out="$(_domain_redis_ws_prepare a.test ci4 supported 2>/dev/null)"
assert_eq "$([[ "$out" =~ ^[A-Za-z0-9]{24}$ ]] && echo evet || echo hayır)" "evet" "default açıkken de stdout yalnız parola"

echo "== yapısal: dosya metni grep'i kalmadı =="
text="$(<"${REPO_ROOT}/lib/domain.sh")"
body="${text#*$'\n_domain_redis_ws_prepare() {'}"
stop=$'\n}'
body="${body%%"$stop"*}"
assert_not_contains "$body" 'grep -q' "ws_prepare ACL dosyasında 'default off' metni aramıyor"
assert_contains "$body" "_redis_default_user_off" "canlı ACL işlevi kullanılıyor"

echo "== çağıranlar: katı kipte repair başarısız sayılır, add error ile durur =="
frag="${text#*'redis_ws_pass=$(_domain_redis_ws_prepare "$target"'}"
assert_contains "${frag:0:220}" "repair_failed=true" "domain repair: ws_prepare 1 dönünce repair_failed=true"
frag="${text#*'redis_ws_pass=$(_domain_redis_ws_prepare "$domain"'}"
assert_contains "${frag:0:260}" "OLUŞTURULMADI" "domain add: kimlik üretilmediği uyarılır"
assert_contains "${frag:0:260}" '|| error' "domain add: prepare başarısızsa error ile durur (kimliksiz devam yok)"
assert_contains "${frag:0:420}" 'REDIS_REQUIRE_DEFAULT_OFF=false' "domain add: hata iletisi bilinçli çıkışı (false) söyler"
assert_not_contains "${frag:0:420}" 'redis_ws_pass=""' "domain add: kimliksiz devam kalıbı yok"

command rm -rf "$WORK"
test_summary
