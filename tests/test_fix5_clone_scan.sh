#!/bin/bash
# fix5 kararları 3/4/6a: 'domain clone'
#  - GUV3-03: kaynak alan dizini kök-yalnız değilse klon, kaynak '.credentials' okunmadan REDDEDİLİR.
#  - GUV3-04: hedefte HİÇBİR şey oluşmadan önce kaynak ağaçları (public_html/private/shared) KAYNAK W kimliğiyle,
#    '.credentials' gizli değerleri için sabit dize olarak taranır; '.env'/'.env.*' ve framework önbellekleri
#    (bootstrap/cache/*.php, writable/cache/*, var/cache/*) taramadan ve kopyadan hariç; başka dosyada eşleşme =>
#    RED, yalnız dosya yolları; değer hiçbir kanalda (stdout/stderr/log/runuser/grep argv) görünmez.
#  - CI4 alt çizgili anahtarlar database_<grup>_<anahtar> noktalı biçimle aynı işlenir.
#  - 6a: '.credentials'ta OLMAYAN kimlikli DB_URL satırı klonda silinir (anahtar tabanlı kural).
# Taklitler: _domain_add, mysql, runuser (macOS'ta yok); rsync GERÇEK (excludes kopyada denenir; yoksa o bölüm atlanır).
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SRVCTL_RATE_PROFILES="${REPO_ROOT}/conf/rate-profiles.conf"
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/fix5scan.XXXXXX")"
export WEB_ROOT="${WORK}/www"
export SRVCTL_STATE_DIR="${WORK}/state"
mkdir -p "$WEB_ROOT" "$SRVCTL_STATE_DIR" "${WORK}/bin"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/lib.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/core.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/domain.sh"

LOG="${WORK}/out.log"; RUNLOG="${WORK}/runuser.log"; ACTLOG="${WORK}/action.log"; ADDLOG="${WORK}/add.log"
ARGLOG="${WORK}/grep-argv.log"
REAL_GREP="$(command -v grep)"
# grep sarmalayıcısı: argv'yi kaydeder, gerçek grep'e devreder (değerin argv'de görünmediğini kanıtlar)
printf '#!/bin/bash\nprintf "%%s\\n" "$*" >> "%s"\nexec "%s" "$@"\n' "$ARGLOG" "$REAL_GREP" > "${WORK}/bin/grep"
command chmod 755 "${WORK}/bin/grep"
export PATH="${WORK}/bin:${PATH}"

# shellcheck disable=SC2329
log_action() { echo "$*" >> "$ACTLOG"; }
# shellcheck disable=SC2329
header() { :; }
# shellcheck disable=SC2329
step() { :; }
# shellcheck disable=SC2329
success() { echo "SUCCESS: $*" >> "$LOG"; }
# shellcheck disable=SC2329
warn() { echo "WARN: $*" >> "$LOG"; }
# shellcheck disable=SC2329
error() { echo "ERROR: $*" >> "$LOG"; exit 1; }
# shellcheck disable=SC2329
chown() { :; }
# shellcheck disable=SC2329
mysql() { return 1; }
# shellcheck disable=SC2329
domain_exists() { [[ -d "${WEB_ROOT}/$1/public_html" ]]; }
# shellcheck disable=SC2329
_derive_php() { printf '8.3'; }
# shellcheck disable=SC2329
_domain_clone_conf_files() { :; }
# shellcheck disable=SC2329
_domain_add() {
    local d="$1" sn
    sn="$(safe_name "$d")"
    echo "add $d" >> "$ADDLOG"
    mkdir -p "${WEB_ROOT}/${d}/public_html" "${WEB_ROOT}/${d}/private" "${WEB_ROOT}/${d}/shared"
    printf 'CI_ENVIRONMENT = production\ncache.prefix = %s:\n' "$sn" > "${WEB_ROOT}/${d}/shared/.env"
    printf 'DB_NAME=db_%s\nDB_USER=usr_hedef\nDB_PASS=HedefDbSir99\n' "$sn" > "${WEB_ROOT}/${d}/.credentials"
}
# shellcheck disable=SC2329
runuser() { echo "runuser $1 $2 $3 :: $*" >> "$RUNLOG"; shift 3; "$@"; }

SRC_DBP='SrcDbPw7Kq'
SRC_RDP='SrcRdPw8Lm'
SRC_WSP='Wsp+Q/9xZ=='
OTHER_URLPW='Totally9Different'
# shellcheck disable=SC2329
mk_src() { # alan => iskelet + .credentials (üç gizli değer)
    local d="$1"
    mkdir -p "${WEB_ROOT}/${d}/public_html" "${WEB_ROOT}/${d}/private" "${WEB_ROOT}/${d}/shared"
    command chmod 755 "${WEB_ROOT}/${d}"
    printf 'DOMAIN=%s\nSAFE_NAME=%s\nWEB_USER=web_%s\nPHP_VERSION=8.3\nDB_NAME=db_%s\nDB_USER=usr_kaynak\nDB_PASS=%s\nREDIS_USER=redis_kaynak\nREDIS_PASS=%s\nREDIS_PREFIX=%s:\nREDIS_WS_PASS=%s\n' \
        "$d" "$(safe_name "$d")" "$(safe_name "$d")" "$(safe_name "$d")" "$SRC_DBP" "$SRC_RDP" "$(safe_name "$d")" "$SRC_WSP" \
        > "${WEB_ROOT}/${d}/.credentials"
}
# shellcheck disable=SC2329
reset_logs() { : > "$LOG"; : > "$RUNLOG"; : > "$ACTLOG"; : > "$ADDLOG"; : > "$ARGLOG"; }
# shellcheck disable=SC2329
clone() { reset_logs; ( _domain_clone "$1" "$2" >> "$LOG" 2>&1 ); echo $?; }
# shellcheck disable=SC2329
channels() { cat "$LOG" "$RUNLOG" "$ACTLOG" "$ARGLOG"; }
# shellcheck disable=SC2329
assert_no_values() {
    local v
    for v in "$SRC_DBP" "$SRC_RDP" "$SRC_WSP" "$OTHER_URLPW"; do
        assert_not_contains "$(channels)" "$v" "$1: '${v}' stdout/stderr/log/runuser/grep argv'de YOK"
    done
}

echo "== GUV3-03: kaynak alan dizini kök-yalnız değil => klon RED (kaynak .credentials okunmadan) =="
mk_src s1.test
command chmod 777 "${WEB_ROOT}/s1.test"
rc="$(clone s1.test d1.test)"
assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "grup/diğer yazılabilir alan dizini: klon RED"
assert_eq "$(cat "$ADDLOG")" "" "hedef alan HİÇ oluşturulmadı"
assert_eq "$(cat "$RUNLOG")" "" "hiçbir düzenleme/tarama başlamadı"
assert_contains "$(cat "$LOG")" "harden-fs s1.test --apply" "ileti eyleme dönük: önce harden-fs"
assert_not_contains "$(cat "$LOG")" "Klon reddedildi: '.credentials" "ileti .credentials okuma aşamasına varmadı"
assert_eq "$(grep -c 'GÜVENLİK REDDİ' "$ACTLOG" | tr -d ' ')" "1" "güvenlik reddi kaydı"
command chmod 755 "${WEB_ROOT}/s1.test"
command chmod 770 "${WEB_ROOT}/s1.test"
rc="$(clone s1.test d1.test)"
assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "grup yazılabilir (770) alan dizini: klon RED"
command chmod 755 "${WEB_ROOT}/s1.test"
rc="$(clone s1.test d1b.test)"
assert_eq "$rc" "0" "kök-yalnız (755) alan dizini: klon geçer"

echo "== GUV3-04 PoC: private/app/Config/Database.php içinde parola => klon hedef OLUŞMADAN RED =="
mk_src s2.test
mkdir -p "${WEB_ROOT}/s2.test/private/app/Config"
printf "<?php\nreturn ['password' => '%s', 'redis' => '%s'];\n" "$SRC_DBP" "$SRC_RDP" > "${WEB_ROOT}/s2.test/private/app/Config/Database.php"
printf 'ws=%s\n' "$SRC_WSP" > "${WEB_ROOT}/s2.test/public_html/config.inc"
rc="$(clone s2.test d2.test)"
assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "kodda gömülü parola: klon RED"
assert_eq "$(cat "$ADDLOG")" "" "hedef alan HİÇ oluşturulmadı (_domain_add çağrılmadı)"
assert_eq "$([[ -e "${WEB_ROOT}/d2.test" ]] && echo var || echo yok)" "yok" "hedef dizin yok"
assert_contains "$(cat "$LOG")" "${WEB_ROOT}/s2.test/private/app/Config/Database.php" "dosya yolu listelendi (Database.php)"
assert_contains "$(cat "$LOG")" "${WEB_ROOT}/s2.test/public_html/config.inc" "dosya yolu listelendi (config.inc)"
assert_contains "$(cat "$LOG")" "'.env'" "ileti eyleme dönük (.env'e taşı)"
assert_contains "$(cat "$RUNLOG")" "runuser -u web_s2_test --" "tarama KAYNAK W kimliğiyle"
assert_no_values "RED çıktısı"
assert_contains "$(cat "$ARGLOG")" "-f /dev/fd/" "grep desenleri /dev/fd üzerinden alındı (argv'de değil)"
assert_contains "$(cat "$ARGLOG")" "-rlF" "sabit dize (-F) taraması"
assert_not_contains "$(cat "$ARGLOG")" "-rIlF" "ikili dosyalar da taranır (-I yok)"

echo "== tarama başarısız (runuser hata verir) => fail-closed, hedef oluşmaz =="
mk_src s3.test
# shellcheck disable=SC2329
runuser() { echo "runuser $1 $2 $3 :: $*" >> "$RUNLOG"; return 1; }
rc="$(clone s3.test d3.test)"
assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "tarama başarısız: klon RED"
assert_eq "$(cat "$ADDLOG")" "" "hedef alan oluşturulmadı"
assert_contains "$(cat "$LOG")" "taranamadı" "ileti: taranamadı"
# shellcheck disable=SC2329
runuser() { echo "runuser $1 $2 $3 :: $*" >> "$RUNLOG"; shift 3; "$@"; }

echo "== önbellekler ve .env: taramayı ENGELLEMEZ ve kopyalanmaz =="
mk_src s4.test
b="${WEB_ROOT}/s4.test"
mkdir -p "$b/public_html/bootstrap/cache" "$b/private/writable/cache/sub" "$b/shared/writable/cache/sub" "$b/public_html/var/cache/prod" "$b/public_html/app"
printf '<?php return ["db" => "%s"];\n' "$SRC_DBP" > "$b/public_html/bootstrap/cache/config.php"
printf 'x %s\n' "$SRC_RDP" > "$b/private/writable/cache/a.cache"
printf 'x %s\n' "$SRC_RDP" > "$b/private/writable/cache/sub/b.cache"
printf 'x %s\n' "$SRC_DBP" > "$b/shared/writable/cache/sub/c.cache"
printf '<?php /* %s */\n' "$SRC_DBP" > "$b/public_html/var/cache/prod/App.php"
printf 'WS=%s\n' "$SRC_WSP" > "$b/shared/.redis-ws"
printf 'DB_PASSWORD=%s\nAPP_NAME=x\n' "$SRC_DBP" > "$b/public_html/.env"
printf 'DB_PASSWORD=%s\n' "$SRC_DBP" > "$b/public_html/.env.production"
printf 'ok\n' > "$b/public_html/app/index.php"
rc="$(clone s4.test d4.test)"
assert_eq "$rc" "0" "yalnız önbellek/.env/.redis-ws'te geçen gizli değer: klon GEÇER"
assert_eq "$(cat "$ADDLOG")" "add d4.test" "hedef oluşturuldu"
assert_no_values "başarılı klon"
if command -v rsync >/dev/null 2>&1; then
    d="${WEB_ROOT}/d4.test"
    assert_eq "$([[ -f "$d/public_html/app/index.php" ]] && echo var || echo yok)" "var" "normal dosya kopyalandı"
    assert_eq "$([[ -e "$d/public_html/bootstrap/cache/config.php" ]] && echo var || echo yok)" "yok" "Laravel bootstrap/cache/*.php KOPYALANMADI"
    assert_eq "$([[ -e "$d/private/writable/cache/a.cache" ]] && echo var || echo yok)" "yok" "private/writable/cache/* KOPYALANMADI"
    assert_eq "$([[ -e "$d/private/writable/cache/sub/b.cache" ]] && echo var || echo yok)" "yok" "writable/cache alt dizin dosyası KOPYALANMADI"
    assert_eq "$([[ -e "$d/shared/writable/cache/sub/c.cache" ]] && echo var || echo yok)" "yok" "shared/writable/cache alt dizin dosyası KOPYALANMADI"
    assert_eq "$([[ -e "$d/public_html/var/cache/prod/App.php" ]] && echo var || echo yok)" "yok" "Symfony var/cache/* KOPYALANMADI"
    assert_eq "$([[ -e "$d/shared/.redis-ws" ]] && echo var || echo yok)" "yok" ".redis-ws KOPYALANMADI"
    assert_eq "$(grep -rlF "$SRC_DBP" "$d" 2>/dev/null | wc -l | tr -d ' ')" "0" "hedef ağaçta kaynak DB parolası hiçbir dosyada yok"
    assert_eq "$(grep -rlF "$SRC_RDP" "$d" 2>/dev/null | wc -l | tr -d ' ')" "0" "hedef ağaçta kaynak Redis parolası hiçbir dosyada yok"
fi

echo "== önbellek istisnası dar: bootstrap/cache/<alt>/x.php ve cache dışı dizin ENGELLER =="
mk_src s5.test
b="${WEB_ROOT}/s5.test"
mkdir -p "$b/public_html/bootstrap/cache/sub" "$b/public_html/app/cache"
printf '<?php /* %s */\n' "$SRC_DBP" > "$b/public_html/bootstrap/cache/sub/x.php"
rc="$(clone s5.test d5.test)"
assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "bootstrap/cache/<alt>/x.php (rsync de kopyalar): klon RED"
assert_eq "$(cat "$ADDLOG")" "" "hedef oluşmadı"
command rm -f "$b/public_html/bootstrap/cache/sub/x.php"
printf 'k=%s\n' "$SRC_RDP" > "$b/public_html/app/cache/y.txt"
rc="$(clone s5.test d5.test)"
assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "app/cache/y.txt (önbellek deseni dışı): klon RED"
assert_contains "$(cat "$LOG")" "${b}/public_html/app/cache/y.txt" "yol listelendi"
assert_no_values "dar istisna"

echo "== _domain_clone_cache_path: yalnız rsync dışlamasıyla aynı küme =="
for p in /w/a/public_html/bootstrap/cache/config.php /w/a/private/writable/cache/x /w/a/shared/writable/cache/s/x \
    /w/a/public_html/var/cache/prod/A.php /w/a/public_html/var/cache/x; do
    _domain_clone_cache_path "$p"; assert_eq "$?" "0" "önbellek yolu: ${p#/w/a/}"
done
for p in /w/a/public_html/bootstrap/cache/s/x.php /w/a/public_html/bootstrap/cache/x.txt /w/a/public_html/app/cache/x \
    /w/a/public_html/cache/x /w/a/public_html/writable/x /w/a/public_html/var/x; do
    _domain_clone_cache_path "$p"; assert_eq "$?" "1" "önbellek DEĞİL: ${p#/w/a/}"
done

echo "== 6a: .credentials'ta OLMAYAN kimlikli DB_URL satırı klonda silinir =="
mk_src s6.test
b="${WEB_ROOT}/s6.test"
printf 'APP_NAME=x\nDB_URL=mysql://baska:%s@h.example/d\nexport DB_URL = mysql://baska2:%s@h2.example/d\nAPP_ENV=prod\n' "$OTHER_URLPW" "$OTHER_URLPW" > "$b/public_html/.env"
rc="$(clone s6.test d6.test)"
assert_eq "$rc" "0" "klon başarılı"
E6="$(cat "${WEB_ROOT}/d6.test/public_html/.env")"
assert_not_contains "$E6" "DB_URL" "DB_URL satırı (export'lu da) hedefte YOK"
assert_not_contains "$E6" "$OTHER_URLPW" "DB_URL'deki .credentials-dışı parola hedefte YOK"
assert_contains "$E6" "APP_NAME=x" "ilgisiz satır korundu"
assert_contains "$E6" "APP_ENV=prod" "ilgisiz satır korundu (2)"
assert_no_values "DB_URL"

echo "== CI4 alt çizgili anahtarlar: database_<grup>_<anahtar> =="
mk_src s7.test
b="${WEB_ROOT}/s7.test"
cat > "$b/shared/.env" <<'EOF'
CI_ENVIRONMENT = production
database_default_hostname = 127.0.0.1
database_default_database = db_kaynak
database_default_username = usr_kaynak
database_default_password = KaynakAltCizgi1
database_default_DSN = mysql://u:DsnAltCizgi2@h/d
database_tests_password = TestsAltCizgi3
database_tests_hostname = test-host.example
database_my_group_username = GrupKullanici4
Database_Other_Database = DigerDb5
# database_default_password = YorumAltCizgi6
; database_other_password = YorumDiger7
database_default_port = 3306
EOF
rc="$(clone s7.test d7.test)"
assert_eq "$rc" "0" "klon başarılı"
S7="$(cat "${WEB_ROOT}/d7.test/shared/.env")"
for v in KaynakAltCizgi1 DsnAltCizgi2 TestsAltCizgi3 test-host.example GrupKullanici4 DigerDb5 YorumAltCizgi6 YorumDiger7 db_kaynak usr_kaynak; do
    assert_not_contains "$S7" "$v" "hedefte '${v}' YOK"
done
assert_contains "$S7" "database_default_database = db_d7_test" "default.database hedefin DB adı"
assert_contains "$S7" "database_default_username = usr_hedef" "default.username hedefin"
assert_contains "$S7" "database_default_password = HedefDbSir99" "default.password hedefin"
assert_contains "$S7" "database_default_hostname = 127.0.0.1" "default.hostname korundu"
assert_contains "$S7" "database_default_port = 3306" "ilgisiz anahtar korundu"
assert_eq "$(grep -c -i 'database_.*_DSN\|database_tests\|database_my_group\|database_other' <<< "$S7" | tr -d ' ')" "0" "DSN ve diğer gruplar silindi"

echo "== yapısal: tarama _domain_add'den ÖNCE =="
text="$(declare -f _domain_clone)"
pre="${text%%_domain_add*}"
assert_contains "$pre" "_domain_clone_src_secret_scan" "tarama _domain_add'den önce"
assert_contains "$pre" "_dir_root_only" "kaynak alan dizini kapısı _domain_add'den önce"
pre_cred="${text%%_domain_clone_src_secrets*}"
assert_contains "$pre_cred" "_dir_root_only" "kaynak alan dizini kapısı .credentials okumasından önce"

command rm -rf "$WORK"
test_summary
