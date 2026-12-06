#!/bin/bash
# Pano WebSocket Redis kimliği (L1): alan başına 'redisws_<sname>' ACL kullanıcısı.
#
# Sözleşme (ws/w7/SOZLESME.md §2): TAM satır
#   user redisws_<sname> on >PAROLA resetkeys resetchannels &<sname>:request_board -@all +publish +subscribe
# 'default' kullanıcı açılmaz, '&*'/'allchannels'/'allkeys'/'nopass'/'+@pubsub' yok; kanal ACL'i
# desteklenmiyorsa (6.2 altı / belirsiz) kullanıcı OLUŞTURULMAZ; parola dosyası
# <alan>/shared/.redis-ws'e WEB KULLANICISI olarak yazılır (kök web-yazılabilir dizinde yazmaz).
#
# Bölümler: 1) saf satır üretici  2) users.acl yazımı (prepare)  3) .credentials
# 4) parola dosyası  5) repair akışı  6) remove (purge)  7) kablolama  8) GERÇEK özel Redis.
# Bölüm 8 redis-server (>=6.2) yoksa/port doluysa ATLANIR; sonuç özeti 'gerçek-Redis ATLANDI'
# notunu basar, çıkış kodu değişmez (SRVCTL_TEST_REDIS_PORT, SRVCTL_REDIS_SERVER ile ayarlanır;
# varsayılan port 19665).
# shellcheck disable=SC2016  # statik kablolama desenlerindeki '$değişken' metni BİLEREK literal
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SRVCTL_RATE_PROFILES="${REPO_ROOT}/conf/rate-profiles.conf"
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/redisws.XXXXXX")"
export WEB_ROOT="${WORK}/www"
export SRVCTL_STATE_DIR="${WORK}/state"
export SRVCTL_FPM_DIR="${WORK}/fpm"
export SRVCTL_SYSTEMD_DIR="${WORK}/systemd"
export SRVCTL_PHP_POOL_DIR="${WORK}/pool"
export SRVCTL_LOCK_DIR="${WORK}/lock"
export SRVCTL_REDIS_ACL_FILE="${WORK}/users.acl"
mkdir -p "$WEB_ROOT" "$SRVCTL_STATE_DIR" "$SRVCTL_FPM_DIR" "$SRVCTL_SYSTEMD_DIR" "$SRVCTL_PHP_POOL_DIR" "$SRVCTL_LOCK_DIR"
CUR_USER="$(id -un)"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/lib.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/core.sh"
# Bu dosya pano kimliği üretimini/ACL satırını ölçer; 'default' kullanıcı kapısı (varsayılan true) test_redis_ws_default_off.sh'te.
REDIS_REQUIRE_DEFAULT_OFF=false
export SRVCTL_TEMPLATES="${REPO_ROOT}/templates"
# shellcheck disable=SC2329
log_action() { :; }
# shellcheck disable=SC2329
_redis_listener_trusted() { return 0; }
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/domain.sh"
repair_log_isolate
# shellcheck disable=SC2329
_chroot_bootid_ensure() { return 0; }
_domain_load_conf_lib() { return 0; }
_domain_repair_fm_step() { return 0; }

ACL="$SRVCTL_REDIS_ACL_FILE"
ERRF="${WORK}/stderr.txt"
_nlines() { grep -c "$1" "$2" 2>/dev/null || true; }
_ws_line_of() { grep "^user redisws_${1} " "$ACL" | head -1; }
_ws_pass_in_acl() { _ws_line_of "$1" | tr ' ' '\n' | grep '^>' | head -1 | cut -c2-; }
_cred() { grep "^$2=" "${WEB_ROOT}/$1/.credentials" | head -1 | cut -d= -f2-; }
_is_alnum() { [[ "$1" =~ ^[A-Za-z0-9]+$ ]] && echo evet || echo hayır; }
ATLANDI_SAYI=0; REDIS_ATLANDI=hayır
_atlandi() { echo "  ATLANDI: $1"; ATLANDI_SAYI=$((ATLANDI_SAYI + 1)); }

echo "== 1) saf satır üretici: _domain_build_redis_ws_acl_line =="

EXPECTED='user redisws_a_test on >Parola123 resetkeys resetchannels &a_test:request_board -@all +publish +subscribe'
line="$(_domain_build_redis_ws_acl_line redisws_a_test Parola123 a_test)"
assert_eq "$line" "$EXPECTED" "TAM satır (alan kullanıcısı + tek kendi kanalı + yalnız publish/subscribe)"
read -r -a toks <<< "$line"
assert_eq "${#toks[@]}" "10" "satır TAM 10 token (fazladan token yok)"
for bad_tok in allchannels allkeys nopass '+@pubsub' '+@all' '~*' '&*'; do
    hit=hayır
    for t in "${toks[@]}"; do [[ "$t" == "$bad_tok" ]] && hit=evet; done
    assert_eq "$hit" "hayır" "yasak token satırda YOK: ${bad_tok}"
done
assert_eq "$(printf '%s' "$line" | tr -cd '\n' | wc -c | tr -d ' ')" "0" "satır TEK satır (newline yok)"

_rej() {
    local out rc
    out="$(_domain_build_redis_ws_acl_line "$@")"; rc=$?
    assert_eq "${rc}:${out}" "1:" "reddedildi, hiçbir şey basılmadı: $(printf '%q ' "$@")"
}
_rej redisws_a_test 'a b' a_test
_rej redisws_a_test 'x ~* &* +@all' a_test
_rej redisws_a_test 'x~*' a_test
_rej redisws_a_test 'x&*' a_test
_rej redisws_a_test 'x allchannels' a_test
_rej redisws_a_test 'x allkeys' a_test
_rej redisws_a_test 'p>q' a_test
_rej redisws_a_test 'p#q' a_test
_rej redisws_a_test '' a_test
_rej redisws_a_test $'abc\n+@all' a_test
_rej redisws_a_test $'abc\nuser default on nopass +@all' a_test
_rej redisws_a_test Parola123 'a b'
_rej redisws_a_test Parola123 'a_test allchannels'
_rej redisws_a_test Parola123 'a:b'
_rej redisws_a_test Parola123 'A_test'
_rej redisws_a_test Parola123 'a*'
_rej redisws_a_test Parola123 ''
_rej default Parola123 default
_rej default Parola123 a_test
_rej redisws_b_test Parola123 a_test
_rej redis_a_test Parola123 a_test
_rej 'redisws_a_test on' Parola123 a_test
# sname beyaz listesi TEK BAŞINA: kullanıcı adı 'redisws_<sname>' ile eşleşir, yalnız sname oynanmıştır
for bad_sn in 'a_test allchannels' 'a_test ~*' 'a_test&*' 'a b' 'a:b' 'a.b' 'a..b' 'a-b' 'A_test' 'a*' 'a/b' '' \
    $'a_test\n' $'a_test\nuser default on nopass +@all' $'a_test\tallkeys'; do
    _rej "redisws_${bad_sn}" Parola123 "$bad_sn"
done

echo ""
echo "== 2) users.acl yazımı: _domain_redis_ws_prepare =="

printf 'user default off\nuser redis_a_test on >AppPass ~a_test:*\nuser redisws_a_test on >ESKIPAROLA resetkeys\nuser redisws_a_test2 on >Komsu resetkeys\n' > "$ACL"
for st in unsupported unknown ''; do
    out="$(_domain_redis_ws_prepare a.test ci4 "$st" 2>"$ERRF")"
    assert_eq "$out" "" "kanal ACL '${st:-boş}': parola basılmadı (kullanıcı oluşturulmadı)"
    assert_eq "$(_nlines '^user redisws_a_test ' "$ACL")" "0" "kanal ACL '${st:-boş}': ws satırı YAZILMADI, eskisi de silindi"
    assert_contains "$(cat "$ERRF")" "OLUŞTURULMADI" "kanal ACL '${st:-boş}': operatör UYARILDI"
    assert_eq "$(_nlines '^user redisws_a_test2 ' "$ACL")" "1" "kanal ACL '${st:-boş}': önek kardeşi alan (a_test2) satırına DOKUNULMADI"
    assert_eq "$(_nlines '^user redis_a_test ' "$ACL")" "1" "kanal ACL '${st:-boş}': uygulama kullanıcısı (redis_<sname>) satırına DOKUNULMADI"
    assert_eq "$(_nlines '^user default off$' "$ACL")" "1" "kanal ACL '${st:-boş}': 'user default off' korundu"
    printf 'user redisws_a_test on >ESKIPAROLA resetkeys\n' >> "$ACL"
done
_domain_redis_ws_prepare a.test laravel supported >/dev/null 2>&1
assert_eq "$(_nlines '^user redisws_a_test ' "$ACL")" "0" "laravel: ws kullanıcısı yok (eski satır silindi)"
_domain_redis_ws_prepare a.test symfony supported >/dev/null 2>&1
assert_eq "$(_nlines '^user redisws_a_test ' "$ACL")" "0" "symfony: ws kullanıcısı yok"

p1="$(_domain_redis_ws_prepare a.test ci4 supported 2>/dev/null)"
assert_eq "$(_is_alnum "$p1")" "evet" "supported: üretilen parola alfanümerik"
assert_eq "${#p1}" "24" "supported: parola 24 karakter"
assert_eq "$(_nlines '^user redisws_a_test ' "$ACL")" "1" "supported: TEK ws satırı"
assert_eq "$(_ws_line_of a_test)" "$(_domain_build_redis_ws_acl_line redisws_a_test "$p1" a_test)" "supported: satır saf üreticinin TAM çıktısı"
assert_eq "$(_nlines '^user redisws_a_test2 ' "$ACL")" "1" "supported: kardeş alan satırı korundu"
p2="$(_domain_redis_ws_prepare a.test ci4 supported "$p1" 2>/dev/null)"
assert_eq "$p2" "$p1" "geçerli mevcut parola KORUNDU (.env kopyaları bozulmaz)"
assert_eq "$(_nlines '^user redisws_a_test ' "$ACL")" "1" "yeniden çalıştırma: yine TEK satır (idempotent)"
p3="$(_domain_redis_ws_prepare a.test ci4 supported 'x ~* &* +@all' 2>/dev/null)"
assert_eq "$(_is_alnum "$p3")" "evet" "oynanmış parola reddedildi, alfanümerik yenisi üretildi"
assert_not_contains "$(cat "$ACL")" '~*' "oynanmış parola ACL dosyasına GİRMEDİ"
assert_eq "$(_ws_pass_in_acl a_test)" "$p3" "ACL'deki parola = yeni üretilen"

echo ""
echo "== 3) .credentials: REDIS_WS_PASS =="

mkdir -p "${WEB_ROOT}/c1.test"
_domain_write_credentials c1.test "${WEB_ROOT}/c1.test" web_c1_test 8.3 db_c1_test usr_c1_test DbPass1 redis_c1_test RedisPass1 c1_test: WsPass1234 2>/dev/null
assert_eq "$(_cred c1.test REDIS_WS_PASS)" "WsPass1234" ".credentials REDIS_WS_PASS satırını yazar"
assert_eq "$(_stat_mode "${WEB_ROOT}/c1.test/.credentials")" "600" ".credentials 0600 kaldı"
REDIS_WS_PASS=""
read_credentials c1.test 2>/dev/null
assert_eq "$REDIS_WS_PASS" "WsPass1234" "read_credentials REDIS_WS_PASS'i okur"
mkdir -p "${WEB_ROOT}/c2.test"
_domain_write_credentials c2.test "${WEB_ROOT}/c2.test" web_c2_test 8.3 db_c2_test usr_c2_test DbPass2 redis_c2_test RedisPass2 c2_test: 2>/dev/null
assert_eq "$(_cred c2.test REDIS_WS_PASS)" "" "10 argümanlı eski çağrı: REDIS_WS_PASS boş yazılır"
mkdir -p "${WEB_ROOT}/c3.test"
printf 'DOMAIN=c3.test\nSAFE_NAME=c3_test\nWEB_USER=web_c3_test\nPHP_VERSION=8.3\nDB_NAME=db_c3_test\nDB_USER=usr_c3_test\nDB_PASS=DbPass3\nREDIS_USER=redis_c3_test\nREDIS_PASS=RedisPass3\nREDIS_PREFIX=c3_test:\n' > "${WEB_ROOT}/c3.test/.credentials"
REDIS_WS_PASS="baska-alanin-parolasi"
read_credentials c3.test 2>/dev/null
assert_eq "$REDIS_WS_PASS" "" "eski .credentials (REDIS_WS_PASS satırı yok): önceki alanın parolası MİRAS KALMAZ (alanlar arası bulaşma yok)"

echo ""
echo "== 4) parola dosyası: _domain_redis_ws_write_file =="

RUNUSER_LOG="${WORK}/runuser.log"; : > "$RUNUSER_LOG"
ROOTOPS_LOG="${WORK}/rootops.log"; : > "$ROOTOPS_LOG"
# shellcheck disable=SC2329
runuser() { printf '%s\n' "$*" >> "$RUNUSER_LOG"; shift 3; "$@"; }
base="${WEB_ROOT}/ws.test"; mkdir -p "${base}/shared"
pf="${base}/shared/.redis-ws"
SECRET_PW="GizliParola9876"
# shellcheck disable=SC2329
chown() { printf 'chown %s\n' "$*" >> "$ROOTOPS_LOG"; }
# shellcheck disable=SC2329
chmod() { printf 'chmod %s\n' "$*" >> "$ROOTOPS_LOG"; }
_domain_redis_ws_write_file ws.test "$CUR_USER" redisws_ws_test "$SECRET_PW" >/dev/null 2>&1; rc=$?
unset -f chown chmod
assert_eq "$rc" "0" "yazım başarılı"
assert_eq "$(cat "$pf")" "$(printf 'board.ws.redisUser = redisws_ws_test\nboard.ws.redisPassword = %s' "$SECRET_PW")" "iki satır .env sözdiziminde"
assert_eq "$(_stat_mode "$pf")" "600" "dosya modu 0600"
assert_eq "$(_stat_owner "$pf")" "$CUR_USER" "dosya sahibi web kullanıcısı"
assert_eq "$(_nlines "^-u ${CUR_USER} -- bash -c" "$RUNUSER_LOG")" "1" "yazım WEB KULLANICISI olarak (runuser -u <web_user> --) TAM 1 kez çağrıldı"
assert_not_contains "$(cat "$RUNUSER_LOG")" "$SECRET_PW" "parola runuser argv'sinde YOK (stdin ile geçti)"
assert_eq "$(cat "$ROOTOPS_LOG")" "" "kök 'shared/' içinde chown/chmod ÇAĞIRMADI"
assert_eq "$(compgen -G "${base}/shared/.redis-ws.*" >/dev/null && echo var || echo yok)" "yok" "geçici dosya kalıntısı yok"

_domain_redis_ws_write_file ws.test "$CUR_USER" redisws_ws_test YeniParola55 >/dev/null 2>&1
assert_contains "$(cat "$pf")" "board.ws.redisPassword = YeniParola55" "var olan dosya web kullanıcısı olarak GÜNCELLENDİ"

: > "$RUNUSER_LOG"
_domain_redis_ws_write_file ws.test web_baska redisws_ws_test X1y2Z3 >/dev/null 2>&1; rc=$?
assert_eq "$([[ "$rc" -ne 0 ]] && echo RED || echo KABUL)" "RED" "sahip beklenen web kullanıcısı değilse reddedilir (sahip doğrulaması)"

d_sl="${WEB_ROOT}/wsl.test"; mkdir -p "${d_sl}/shared"
printf 'HEDEF-ORIJINAL\n' > "${WORK}/hedef-sl"
ln -s "${WORK}/hedef-sl" "${d_sl}/shared/.redis-ws"
: > "$RUNUSER_LOG"
out_sl="$(_domain_redis_ws_write_file wsl.test "$CUR_USER" redisws_wsl_test SembolikPw1 2>&1)"; rc=$?
assert_eq "$([[ "$rc" -ne 0 ]] && echo DUR || echo DEVAM)" "DUR" "var olan dosya sembolik bağ: DUR"
assert_eq "$(cat "${WORK}/hedef-sl")" "HEDEF-ORIJINAL" "sembolik bağın hedefi DEĞİŞMEDİ"
assert_eq "$(cat "$RUNUSER_LOG")" "" "sembolik bağda runuser HİÇ çağrılmadı"
assert_contains "$out_sl" "SEMBOLİK BAĞ REDDEDİLDİ" "ihlal güvenlik olayı olarak bildirildi"

unset -f runuser
if ! command -v runuser >/dev/null 2>&1; then
    d_nr="${WEB_ROOT}/wsn.test"; mkdir -p "${d_nr}/shared"
    _domain_redis_ws_write_file wsn.test "$CUR_USER" redisws_wsn_test X1 >/dev/null 2>&1; rc=$?
    assert_eq "${rc}:$([[ -e "${d_nr}/shared/.redis-ws" ]] && echo var || echo yok)" "1:yok" "runuser yoksa kök'e DÜŞÜLMEZ (fail-closed), dosya yazılmaz"
else
    _atlandi "bu makinede gerçek runuser var — 'runuser yok' vakası yalnız yokken koşar"
fi
# shellcheck disable=SC2329
runuser() { printf '%s\n' "$*" >> "$RUNUSER_LOG"; shift 3; "$@"; }

echo ""
echo "== 5) repair akışı (mock) =="

if [[ -w /etc/redis/users.acl || -w /etc/redis ]]; then
    _atlandi "/etc/redis yazılabilir — repair/purge bölümleri gerçek ACL'e dokunabileceğinden koşulmadı"
else
    SRVCTL_CONF="${WORK}/srvctl.conf"; echo "REDIS_ADMIN_PASS=test-admin-pass-123" > "$SRVCTL_CONF"
    REDIS_VER="7.4.1"
    # shellcheck disable=SC2329
    redis-cli() { printf 'redis_version:%s\n' "$REDIS_VER"; }
    # shellcheck disable=SC2329
    _redis_acl_load() { return 0; }
    # shellcheck disable=SC2329
    mysql() { return 0; }
    # shellcheck disable=SC2329
    id() { return 0; }
    # shellcheck disable=SC2329
    systemctl() { return 0; }
    # shellcheck disable=SC2329
    _domain_activate_fpm_unit() { return 0; }
    # shellcheck disable=SC2329
    _stat_owner() {
        if [[ "$1" == */shared/.redis-ws ]]; then printf 'web_%s' "$(basename "$(dirname "$(dirname "$1")")" | tr '.-' '__')"; return 0; fi
        stat -c '%U' "$1" 2>/dev/null || stat -f '%Su' "$1"
    }

    _setup() {
        local d="$1" fw="${2:-ci4}" ws="${3:-}" sn
        sn="$(safe_name "$d")"
        mkdir -p "${WEB_ROOT}/${d}/shared"
        [[ "$fw" == ci4 ]] || printf 'FRAMEWORK=%s\n' "$fw" > "${WEB_ROOT}/${d}/.srvctl-meta"
        _domain_write_credentials "$d" "${WEB_ROOT}/${d}" "web_${sn}" 8.3 "db_${sn}" "usr_${sn}" DbPass1234 \
            "redis_${sn}" RedisPass1234 "${sn}:" "$ws" 2>/dev/null
    }
    _repair() { _domain_repair "$1" > "${WORK}/repair.out" 2>&1; echo $?; }

    : > "$ACL"; : > "$RUNUSER_LOG"
    _setup r1.test ci4 ""
    assert_eq "$(_repair r1.test)" "0" "R1 ci4 (eski .credentials, REDIS_WS_PASS yok): repair BAŞARILI"
    assert_not_contains "$(cat "${WORK}/repair.out")" "tamper şüphesi" "R1: boş REDIS_WS_PASS için tamper uyarısı YOK (yanlış alarm yok)"
    ws1="$(_cred r1.test REDIS_WS_PASS)"
    assert_eq "$(_is_alnum "$ws1")" "evet" "R1: .credentials'a alfanümerik REDIS_WS_PASS yazıldı"
    assert_eq "$(_nlines '^user redisws_r1_test ' "$ACL")" "1" "R1: users.acl'de TEK redisws_r1_test satırı"
    assert_eq "$(_ws_line_of r1_test)" "$(_domain_build_redis_ws_acl_line redisws_r1_test "$ws1" r1_test)" "R1: satır TAM sözleşme satırı, parola = .credentials"
    assert_eq "$(cat "${WEB_ROOT}/r1.test/shared/.redis-ws")" "$(printf 'board.ws.redisUser = redisws_r1_test\nboard.ws.redisPassword = %s' "$ws1")" "R1: parola dosyası .credentials ile aynı"
    assert_eq "$(_stat_mode "${WEB_ROOT}/r1.test/shared/.redis-ws")" "600" "R1: parola dosyası 0600"
    assert_contains "$(cat "$RUNUSER_LOG")" "-u web_r1_test --" "R1: dosya web_<sname> olarak yazıldı"
    assert_not_contains "$(cat "$RUNUSER_LOG")" "$ws1" "R1: parola runuser argv'sinde YOK"
    assert_eq "$(_cred r1.test REDIS_PASS)" "RedisPass1234" "R1: uygulama kullanıcısı parolası (REDIS_PASS) DEĞİŞMEDİ"

    assert_eq "$(_repair r1.test)" "0" "R2 ikinci repair BAŞARILI"
    assert_not_contains "$(cat "${WORK}/repair.out")" "tamper şüphesi" "R2: geçerli REDIS_WS_PASS için tamper uyarısı YOK"
    assert_eq "$(_cred r1.test REDIS_WS_PASS)" "$ws1" "R2: geçerli REDIS_WS_PASS KORUNDU (.env kopyaları bozulmaz)"
    assert_eq "$(_nlines '^user redisws_r1_test ' "$ACL")" "1" "R2: yine TEK satır"

    : > "$ACL"
    _setup r3.test ci4 'x ~* &* +@all'
    assert_eq "$(_repair r3.test)" "0" "R3 oynanmış REDIS_WS_PASS: repair BAŞARILI"
    assert_contains "$(cat "${WORK}/repair.out")" "REDIS_WS_PASS beklenmeyen karakter içeriyor (r3.test) — tamper şüphesi" "R3: oynanmış REDIS_WS_PASS için tamper şüphesi UYARISI basıldı"
    ws3="$(_cred r3.test REDIS_WS_PASS)"
    assert_eq "$(_is_alnum "$ws3")" "evet" "R3: oynanmış parola yerine alfanümerik yenisi yazıldı"
    assert_eq "$(_ws_pass_in_acl r3_test)" "$ws3" "R3: ACL'deki parola = .credentials'a yazılan yeni parola"
    read -r -a toks3 <<< "$(_ws_line_of r3_test)"
    assert_eq "${#toks3[@]}" "10" "R3: oynanmış parola ACL satırına token ekleyemedi (10 token)"
    assert_not_contains "$(cat "$ACL")" '~*' "R3: '~*' ACL dosyasına GİRMEDİ"

    : > "$ACL"; REDIS_VER="6.0.16"
    _setup r4.test ci4 ""
    assert_eq "$(_repair r4.test)" "0" "R4 Redis 6.0 (kanal ACL yok): repair akışı bozulmadı"
    assert_eq "$(_nlines '^user redisws_' "$ACL")" "0" "R4: kullanıcı OLUŞTURULMADI (fail-closed)"
    assert_eq "$(_cred r4.test REDIS_WS_PASS)" "" "R4: REDIS_WS_PASS boş"
    assert_eq "$([[ -e "${WEB_ROOT}/r4.test/shared/.redis-ws" ]] && echo var || echo yok)" "yok" "R4: parola dosyası yazılmadı"
    assert_contains "$(cat "${WORK}/repair.out")" "OLUŞTURULMADI" "R4: operatör UYARILDI"
    REDIS_VER="7.4.1"

    : > "$ACL"
    _setup r5.test laravel ""
    assert_eq "$(_repair r5.test)" "0" "R5 laravel: repair BAŞARILI"
    assert_eq "$(_nlines '^user redisws_' "$ACL")" "0" "R5: laravel domain'e ws kullanıcısı YOK"
    assert_eq "$([[ -e "${WEB_ROOT}/r5.test/shared/.redis-ws" ]] && echo var || echo yok)" "yok" "R5: laravel domain'e parola dosyası YOK"

    : > "$ACL"
    _setup r6.test ci4 ""
    printf 'HEDEF-ORIJINAL\n' > "${WORK}/hedef-r6"
    ln -s "${WORK}/hedef-r6" "${WEB_ROOT}/r6.test/shared/.redis-ws"
    rc6="$(_repair r6.test)"
    assert_eq "$([[ "$rc6" -ne 0 ]] && echo NONZERO || echo ZERO)" "NONZERO" "R6 parola dosyası sembolik bağ: repair dürüstçe BAŞARISIZ"
    assert_eq "$(cat "${WORK}/hedef-r6")" "HEDEF-ORIJINAL" "R6: sembolik bağın hedefi DEĞİŞMEDİ"
    assert_contains "$(cat "${WORK}/repair.out")" "KISMEN onarıldı" "R6: sonuç 'KISMEN onarıldı'"

    echo ""
    echo "== 6) remove: _domain_purge_resources =="
    # shellcheck disable=SC2329
    certbot() { return 0; }
    # shellcheck disable=SC2329
    nginx() { return 0; }
    # shellcheck disable=SC2329
    aa-disable() { return 0; }
    # shellcheck disable=SC2329
    userdel() { return 0; }
    # shellcheck disable=SC2329
    groupdel() { return 0; }
    printf 'user default off\nuser redisws_p_test on >A1 resetkeys\nuser redisws_p_test2 on >B2 resetkeys\nuser redisws_q_test on >C3 resetkeys\n' > "$ACL"
    mkdir -p "${WEB_ROOT}/p.test"
    _domain_purge_resources p.test 8.3 0 0 >/dev/null 2>&1
    assert_eq "$(_nlines '^user redisws_p_test ' "$ACL")" "0" "purge: redisws_p_test satırı silindi"
    assert_eq "$(_nlines '^user redisws_p_test2 ' "$ACL")" "1" "purge: önek kardeşi (p_test2) satırı KALDI"
    assert_eq "$(_nlines '^user redisws_q_test ' "$ACL")" "1" "purge: başka alanın satırı KALDI"
    assert_eq "$(_nlines '^user default off$' "$ACL")" "1" "purge: 'user default off' KALDI"
fi

echo ""
echo "== 7) kablolama (statik) =="

add_body="$(declare -f _domain_add)"
pos() { local pre="${add_body%%"$1"*}"; [[ "$pre" == "$add_body" ]] && echo -1 || echo "${#pre}"; }
p_prep="$(pos '_domain_redis_ws_prepare "$domain" "$framework" "$channel_status"')"
p_load="$(pos '_redis_acl_load_or_restore "$redis_admin_pass"')"
p_cred="$(pos '"$redis_user" "$redis_pass" "${sname}:" "$redis_ws_pass"')"
p_env="$(pos '_domain_write_env_skeleton')"
p_file="$(pos '_domain_redis_ws_write_file "$domain" "$web_user" "redisws_${sname}" "$redis_ws_pass"')"
assert_eq "$([[ "$p_prep" -gt 0 && "$p_prep" -lt "$p_load" ]] && echo sıralı)" "sıralı" "domain add: ws satırı ACL LOAD'dan ÖNCE yazılıyor (tek yükleme)"
assert_eq "$([[ "$p_cred" -gt "$p_load" ]] && echo sıralı)" "sıralı" "domain add: REDIS_WS_PASS .credentials'a yazılıyor"
assert_eq "$([[ "$p_file" -gt "$p_env" && "$p_env" -gt 0 ]] && echo sıralı)" "sıralı" "domain add: parola dosyası env iskeletinden SONRA yazılıyor"
assert_eq "$(grep -c '_redis_acl_load_or_restore "\$redis_admin_pass"' "${REPO_ROOT}/lib/domain.sh")" "2" "ACL LOAD çağrı sitesi sayısı DEĞİŞMEDİ (2): ws kullanıcısı için ayrı yükleme yok"
assert_eq "$(declare -f _domain_repair | grep -c '_domain_redis_ws_prepare')" "1" "domain repair: ws hazırlığı çağrılıyor"
assert_eq "$(declare -f _domain_purge_resources | grep -c 'redisws_\${sname}')" "1" "domain remove/rollback: ws satırı siliniyor"
assert_eq "$(declare -f _domain_clone | grep -c -- "--exclude '.redis-ws'")" "1" "domain clone: kaynağın parola dosyası (shared/.redis-ws) klona KOPYALANMIYOR (kendi kimliği ezilmez)"

env_dir="${WEB_ROOT}/env.test"; mkdir -p "${env_dir}/shared"
_domain_write_env_skeleton env.test "$env_dir" "$CUR_USER" ci4 db_env usr_env DbPassX redis_env RedisPassX env_test: >/dev/null 2>&1
env_txt="$(cat "${env_dir}/shared/.env")"
assert_eq "$(printf '%s\n' "$env_txt" | grep -c 'shared/.redis-ws')" "1" ".env iskeleti (ci4): parola dosyasına işaret eden TEK satır"
assert_eq "$(printf '%s\n' "$env_txt" | grep -c '^board\.ws\.')" "0" ".env iskeleti: board.ws.* ANAHTARI yazılmaz (yalnız yorum)"
assert_not_contains "$env_txt" "redisws_" ".env iskeleti: ws kullanıcı adı/parolası taşımaz"

echo ""
echo "== 8) GERÇEK özel Redis: kanal izolasyonu =="

RPORT="${SRVCTL_TEST_REDIS_PORT:-19665}"
RSERVER="${SRVCTL_REDIS_SERVER:-}"
[[ -n "$RSERVER" ]] || RSERVER="$(command -v redis-server || true)"
[[ -n "$RSERVER" ]] || { [[ -x /opt/homebrew/bin/redis-server ]] && RSERVER=/opt/homebrew/bin/redis-server; }
RCLI="${SRVCTL_REDIS_CLI:-$(dirname "${RSERVER:-/nonexistent}")/redis-cli}"
RVER=""
[[ -x "$RSERVER" && -x "$RCLI" ]] && RVER="$("$RSERVER" --version 2>/dev/null | grep -o 'v=[0-9]*\.[0-9]*' | head -1 | cut -c3-)"
rmaj="${RVER%%.*}"; rmin="${RVER#*.}"
if [[ -z "$RVER" ]] || ! (( rmaj > 6 || (rmaj == 6 && rmin >= 2) )); then
    _atlandi "bu bölüm ATLANDI — redis-server >= 6.2 bulunamadı (sürüm='${RVER:-yok}'); gerçek kanal ACL kanıtı BU KOŞUDA YOK"; REDIS_ATLANDI=evet
elif (exec 7<>"/dev/tcp/127.0.0.1/${RPORT}") 2>/dev/null; then
    _atlandi "bu bölüm ATLANDI — ${RPORT} portu dolu (SRVCTL_TEST_REDIS_PORT ile başka port verin)"; REDIS_ATLANDI=evet
else
    RDIR="${WORK}/redis"; mkdir -p "$RDIR"
    RACL="${RDIR}/users.acl"; ADMIN_PW="AdminParola000"
    printf 'user default off\nuser admin on >%s ~* &* +@all\n' "$ADMIN_PW" > "$RACL"
    SRVCTL_REDIS_ACL_FILE="$RACL"
    PA="$(_domain_redis_ws_prepare a.test ci4 supported 2>/dev/null)"
    PB="$(_domain_redis_ws_prepare b.test ci4 supported 2>/dev/null)"
    SRVCTL_REDIS_ACL_FILE="$ACL"
    UA=redisws_a_test; UB=redisws_b_test; CA=a_test:request_board; CB=b_test:request_board

    _rcli() { local u="$1" pw="$2"; shift 2; REDISCLI_AUTH="$pw" "$RCLI" -p "$RPORT" --user "$u" --no-auth-warning "$@" 2>&1 | tr -d '\r'; }
    _rcli_anon() { "$RCLI" -p "$RPORT" "$@" 2>&1 | tr -d '\r'; }
    _redis_stop() {
        local pid
        [[ -n "${RDIR:-}" && -f "${RDIR}/redis.pid" ]] || return 0
        pid="$(cat "${RDIR}/redis.pid")"
        _rcli admin "$ADMIN_PW" shutdown nosave >/dev/null 2>&1
        if ps -p "$pid" -o args= 2>/dev/null | grep -q -- "--port ${RPORT}"; then kill "$pid" 2>/dev/null || true; fi
    }
    trap _redis_stop EXIT

    "$RSERVER" --port "$RPORT" --bind 127.0.0.1 --aclfile "$RACL" --save "" --appendonly no --dir "$RDIR" \
        --daemonize yes --pidfile "${RDIR}/redis.pid" --logfile "${RDIR}/redis.log" >/dev/null 2>&1
    ready=hayır
    for _i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30; do
        if [[ "$(_rcli admin "$ADMIN_PW" ping)" == "PONG" ]]; then ready=evet; break; fi
        sleep 0.2
    done
    assert_eq "$ready" "evet" "özel Redis ${RVER} ayağa kalktı (port ${RPORT}, --aclfile, 'user default off')"

    if [[ "$ready" == "evet" ]]; then
        acl_a="$(_rcli admin "$ADMIN_PW" acl list | grep "^user ${UA} ")"
        assert_contains "$acl_a" "resetchannels &${CA} -@all +publish +subscribe" "ACL LIST: kanal TAM &${CA}, komutlar -@all +publish +subscribe"
        for bad in allchannels allkeys nopass ' ~' '+@'; do
            assert_not_contains "$acl_a" "$bad" "ACL LIST: '${bad}' YOK"
        done
        assert_contains "$(_rcli admin "$ADMIN_PW" acl list)" "user default off" "'default' kullanıcı KAPALI (açılmadı)"

        for who in "A|${UA}|${PA}|${CA}|${CB}" "B|${UB}|${PB}|${CB}|${CA}"; do
            IFS='|' read -r tag u pw own other <<< "$who"
            assert_eq "$(_rcli "$u" "$pw" publish "$own" merhaba)" "0" "${tag}: kendi kanalına PUBLISH çalışır"
            assert_contains "$(_rcli "$u" "$pw" publish "$other" yetkisiz)" "NOPERM" "${tag}: BAŞKA alanın kanalına PUBLISH → NOPERM"
            for cmd in "get ${tag}:x" "set ${tag}:x 1" "keys *" "acl whoami" "pubsub channels" "ping"; do
                read -r -a argv <<< "$cmd"
                assert_contains "$(_rcli "$u" "$pw" "${argv[@]}")" "NOPERM" "${tag}: '${cmd}' → NOPERM"
            done
            assert_contains "$(_rcli "$u" "wrong${pw}" publish "$own" x)" "WRONGPASS" "${tag}: yanlış parola → WRONGPASS"
        done
        assert_contains "$(_rcli_anon publish "$CA" x)" "NOAUTH" "parolasız bağlantı → NOAUTH"
        assert_contains "$(_rcli default "$PA" publish "$CA" x)" "WRONGPASS" "'default' kullanıcıyla (alan parolasıyla) bağlantı → WRONGPASS"
        assert_contains "$(_rcli default "$ADMIN_PW" publish "$CA" x)" "WRONGPASS" "'default' kullanıcıyla (admin parolasıyla) bağlantı → WRONGPASS"
        assert_contains "$(_rcli "$UB" "$PA" publish "$CB" x)" "WRONGPASS" "A'nın parolası B kimliğiyle GEÇMEZ"

        _sub() {
            local u="$1" pw="$2" chan="$3" publish_as="$4" line out="" n=0
            exec 5<>"/dev/tcp/127.0.0.1/${RPORT}" || { echo "BAĞLANILAMADI"; return 1; }
            printf 'AUTH %s %s\r\nSUBSCRIBE %s\r\n' "$u" "$pw" "$chan" >&5
            while (( n < 7 )) && IFS= read -r -t 3 line <&5; do out+="${line%$'\r'}"$'\n'; n=$((n + 1)); done
            if [[ "$publish_as" == admin ]]; then
                _rcli admin "$ADMIN_PW" publish "$chan" "ileti-${chan}" >/dev/null
                n=0
                while (( n < 7 )) && IFS= read -r -t 3 line <&5; do out+="${line%$'\r'}"$'\n'; n=$((n + 1)); done
            fi
            exec 5<&- 5>&-
            printf '%s' "$out"
        }
        sub_own="$(_sub "$UA" "$PA" "$CA" admin)"
        assert_contains "$sub_own" "subscribe" "A: kendi kanalına SUBSCRIBE çalışır"
        assert_contains "$sub_own" "ileti-${CA}" "A: kendi kanalındaki yayını ALIR (uçtan uca)"
        assert_not_contains "$sub_own" "NOPERM" "A: kendi kanalında NOPERM yok"
        sub_other="$(_sub "$UA" "$PA" "$CB" none)"
        assert_contains "$sub_other" "NOPERM" "A: BAŞKA alanın kanalına SUBSCRIBE → NOPERM"
        assert_not_contains "$sub_other" "subscribe" "A: başka alanın kanalına abonelik KURULMADI"
        sub_b="$(_sub "$UB" "$PB" "$CA" none)"
        assert_contains "$sub_b" "NOPERM" "B: A'nın kanalına SUBSCRIBE → NOPERM"
    fi
    _redis_stop
    trap - EXIT
    for _i in 1 2 3 4 5 6 7 8 9 10; do
        (exec 7<>"/dev/tcp/127.0.0.1/${RPORT}") 2>/dev/null || break
        sleep 0.2
    done
    assert_eq "$( (exec 7<>"/dev/tcp/127.0.0.1/${RPORT}") 2>/dev/null && echo dinliyor || echo kapali)" "kapali" "özel Redis durduruldu (dinleyen 0)"
fi

rm -rf "$WORK"
if (( ATLANDI_SAYI > 0 )); then
    echo ""
    echo "  ATLANDI özeti: ${ATLANDI_SAYI} bölüm/vaka atlandı (yukarıdaki 'ATLANDI:' satırları)"
    [[ "$REDIS_ATLANDI" == evet ]] && echo "  gerçek-Redis ATLANDI: kanal ACL kanıtı BU KOŞUDA YOK (assert sayısı gerçek-Redis'li koşudan düşüktür)"
fi
test_summary
