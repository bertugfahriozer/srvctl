#!/bin/bash
# fix4 karar 3 (GUV2-03): 'domain clone' kaynağın DB/Redis/pano kimliklerini hedefte BIRAKMAZ.
#  Anahtar tabanlı: database.<herhangi grup>.* (default grubunun database/username/password'ü hedefe çekilir;
#    default.DSN ve diğer TÜM grupların kimlik/DSN anahtarları silinir), DB_URL/DATABASE_URL hedefe kurulur ya da silinir.
#  Değer tabanlı: kaynağın .credentials'ındaki gizli değerlerden (DB_PASS, REDIS_PASS, REDIS_WS_PASS) biri sabit dize
#    olarak geçen HER satır (keyfi anahtar, yorum satırı dahil) silinir; boş değer atlanır; APP anahtarı aynen kalır.
#  Değerler stdout/stderr/log/runuser argümanlarında GÖRÜNMEZ (ortam değişkeniyle geçer).
# Taklitler: _domain_add (hedef iskeleti + .credentials), rsync, mysql, runuser (macOS'ta yok), sistem komutları.
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SRVCTL_RATE_PROFILES="${REPO_ROOT}/conf/rate-profiles.conf"
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/fix4creds.XXXXXX")"
export WEB_ROOT="${WORK}/www"
export SRVCTL_STATE_DIR="${WORK}/state"
mkdir -p "$WEB_ROOT" "$SRVCTL_STATE_DIR"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/lib.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/core.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/domain.sh"

LOG="${WORK}/out.log"; RUNLOG="${WORK}/runuser.log"; ACTLOG="${WORK}/action.log"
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
    mkdir -p "${WEB_ROOT}/${d}/public_html" "${WEB_ROOT}/${d}/private" "${WEB_ROOT}/${d}/shared"
    printf 'CI_ENVIRONMENT = production\ncache.prefix = %s:\n' "$sn" > "${WEB_ROOT}/${d}/shared/.env"
    printf 'DB_NAME=db_%s\nDB_USER=usr_hedef\nDB_PASS=HedefDbSir99\n' "$sn" > "${WEB_ROOT}/${d}/.credentials"
}
# shellcheck disable=SC2329
rsync() {
    local a src="" dst=""
    local -a pos=()
    for a in "$@"; do [[ "$a" == -* ]] || pos+=("$a"); done
    src="${pos[${#pos[@]}-2]}"; dst="${pos[${#pos[@]}-1]}"
    mkdir -p "$dst"
    command cp -Rp "${src}/." "$dst/"
}
# shellcheck disable=SC2329
runuser() { echo "runuser $1 $2 $3 :: $*" >> "$RUNLOG"; shift 3; "$@"; }

SRC_DBP='SrcDbPw7Kq'
SRC_RDP='SrcRdPw8Lm'
SRC_WSP='Wsp+Q/9xZ=='
# shellcheck disable=SC2329
mk_src() { # alan => iskelet + .credentials (üç gizli değer)
    mkdir -p "${WEB_ROOT}/$1/public_html" "${WEB_ROOT}/$1/private" "${WEB_ROOT}/$1/shared"
    printf 'DOMAIN=%s\nSAFE_NAME=%s\nWEB_USER=web_%s\nPHP_VERSION=8.3\nDB_NAME=db_%s\nDB_USER=usr_kaynak\nDB_PASS=%s\nREDIS_USER=redis_kaynak\nREDIS_PASS=%s\nREDIS_PREFIX=%s:\nREDIS_WS_PASS=%s\n' \
        "$1" "$(safe_name "$1")" "$(safe_name "$1")" "$(safe_name "$1")" "${2-$SRC_DBP}" "${3-$SRC_RDP}" "$(safe_name "$1")" "${4-$SRC_WSP}" \
        > "${WEB_ROOT}/$1/.credentials"
}
# shellcheck disable=SC2329
reset_logs() { : > "$LOG"; : > "$RUNLOG"; : > "$ACTLOG"; }
# shellcheck disable=SC2329
# satır ya yok ya da hedef parolasını taşıyor
url_ok() { # içerik anahtar-deseni
    local l bad=0
    while IFS= read -r l; do
        [[ "$l" == *"HedefDbSir99"* ]] || bad=1
    done < <(grep -iE "$2" <<< "$1" || true)
    echo "$bad"
}

SRC=kaynak-a.test; DST=hedef-b.test
mk_src "$SRC"
cat > "${WEB_ROOT}/${SRC}/shared/.env" <<EOF
CI_ENVIRONMENT = production
app.baseURL = https://kaynak-a.test/
APP_KEY=base64:KeepKeyTok1=
database.default.hostname = 127.0.0.1
database.default.database = db_kaynak_a_test
database.default.username = usr_kaynak
database.default.password = ${SRC_DBP}
database.default.DSN = mysqli://usr_kaynak:${SRC_DBP}@127.0.0.1/db_kaynak_a_test
database.tests.hostname = 127.0.0.1
database.tests.database = db_tests_x
database.tests.username = usr_tests_x
database.tests.password = TestsGrpPw55
database.tests.DSN = mysqli://usr_tests_x:TestsGrpPw55@h/d
DATABASE.TESTS.Username = TestsUpperUsr56
Database.Other.Password = OtherGrpPw66
database.other.DSN = mysqli://x:OtherGrpPw66@h/d
# database.tests.password = TestsCommentPw57
DB_URL=mysql://usr_kaynak:${SRC_DBP}@127.0.0.1:3306/db_kaynak_a_test
export DATABASE_URL="mysql://usr_kaynak:${SRC_DBP}@127.0.0.1:3306/db_kaynak_a_test?x=1"
CUSTOM_BACKUP_SECRET=${SRC_DBP}
mail.smtp.pass = ${SRC_RDP}
export OBSCURE_KEY="pre-${SRC_WSP}-post"
# eski parola: ${SRC_DBP}
// redis: ${SRC_RDP}
; ws=${SRC_WSP}
keep=WspppQ/9xZ==
innocent=Abc123
APP_NAME=Demo
EOF
cat > "${WEB_ROOT}/${SRC}/public_html/.env" <<EOF
APP_URL=https://kaynak-a.test
DB_URL=mysql://u:${SRC_DBP}@h/d
MY_DB_COPY=${SRC_DBP}
  INDENTED_KEY = ${SRC_RDP}
APP_SECRET=KeepSecretTok2
APP_NAME=Demo
EOF
mkdir -p "${WEB_ROOT}/${SRC}/private/deep"
cat > "${WEB_ROOT}/${SRC}/private/deep/.env.production" <<EOF
random.key = ${SRC_WSP}
database.default.DSN = mysqli://a:b@h/d
APP_NAME=Demo
EOF
SRC_SHARED_BEFORE="$(cat "${WEB_ROOT}/${SRC}/shared/.env")"
SRC_CREDS_BEFORE="$(cat "${WEB_ROOT}/${SRC}/.credentials")"

echo "== klon: kaynak parolası hiçbir hedef .env* dosyasında YOK =="
reset_logs
_domain_clone "$SRC" "$DST" >> "$LOG" 2>&1; rc=$?
assert_eq "$rc" "0" "klon başarılı"
S="$(cat "${WEB_ROOT}/${DST}/shared/.env")"
P="$(cat "${WEB_ROOT}/${DST}/public_html/.env")"
V="$(cat "${WEB_ROOT}/${DST}/private/deep/.env.production")"
ALL="${S}"$'\n'"${P}"$'\n'"${V}"
for secret in "$SRC_DBP" "$SRC_RDP" "$SRC_WSP"; do
    assert_not_contains "$ALL" "$secret" "[değer] hedef .env* dosyalarında kaynak gizli değeri '${secret}' YOK (anahtar/yorum ne olursa olsun)"
done
assert_eq "$(find "${WEB_ROOT}/${DST}" -name '.env*' -type f -exec grep -lF "$SRC_DBP" {} + 2>/dev/null | wc -l | tr -d ' ')" "0" "[değer] hiçbir .env* dosyasında DB parolası kalmadı"

echo "== anahtar tabanlı: grup anahtarları =="
assert_eq "$(grep -ciE '^[[:space:]]*(#|;|//)*[[:space:]]*database\.default\.dsn' <<< "$S" | tr -d ' ')" "0" "database.default.DSN silindi"
assert_eq "$(grep -ciE 'database\.tests\.(password|username|database|dsn)' <<< "$S" | tr -d ' ')" "0" "database.tests.* kimlik/DSN anahtarları (yorumlu dahil) silindi"
assert_not_contains "$S" "TestsGrpPw55" "tests grubu parolası hedefte YOK"
assert_not_contains "$S" "TestsUpperUsr56" "büyük harfli tests grubu kullanıcısı hedefte YOK"
assert_not_contains "$S" "TestsCommentPw57" "yorumlu tests parolası hedefte YOK"
assert_eq "$(grep -ciE 'database\.other\.(password|username|database|dsn)' <<< "$S" | tr -d ' ')" "0" "database.other.* kimlik/DSN anahtarları silindi"
assert_not_contains "$S" "OtherGrpPw66" "other grubu parolası hedefte YOK"
assert_contains "$S" "database.default.database = db_hedef_b_test" "default.database hedefin"
assert_contains "$S" "database.default.username = usr_hedef" "default.username hedefin"
assert_contains "$S" "database.default.password = HedefDbSir99" "default.password hedefin"
assert_eq "$(url_ok "$S" '^[[:space:]]*(export[[:space:]]+)?(DB_URL|DATABASE_URL)[[:space:]]*=')" "0" "DB_URL/DATABASE_URL yok ya da hedef kimliğiyle"
assert_not_contains "$S" "usr_kaynak" "kaynağın DB kullanıcısı hedefte YOK"
assert_eq "$(url_ok "$P" '^[[:space:]]*(export[[:space:]]+)?(DB_URL|DATABASE_URL)[[:space:]]*=')" "0" "public_html: DB_URL yok ya da hedef kimliğiyle"
assert_not_contains "$V" "database.default.DSN" "private/.env.production: default.DSN silindi"

echo "== değer tabanlı: sabit dize eşleşmesi, ilgisiz satırlar korunur =="
assert_contains "$S" "keep=WspppQ/9xZ==" "regex-benzeri satır (Wsp+Q yerine WspppQ) KORUNDU (sabit dize eşleşmesi)"
assert_contains "$S" "innocent=Abc123" "ilgisiz satır korundu"
assert_contains "$S" "APP_NAME=Demo" "APP_NAME korundu"
assert_contains "$S" "CI_ENVIRONMENT = production" "CI_ENVIRONMENT korundu"
assert_contains "$S" "app.baseURL = https://hedef-b.test/" "alan adı yer değiştirmesi korundu"
assert_contains "$P" "APP_NAME=Demo" "public_html: ilgisiz satır korundu"
assert_contains "$V" "APP_NAME=Demo" "private/deep/.env.production: ilgisiz satır korundu"

echo "== APP anahtarı aynen kalır ('Taşı, yalnız uyar') =="
assert_contains "$S" "APP_KEY=base64:KeepKeyTok1=" "APP_KEY AYNEN kaldı (shared/.env)"
assert_contains "$P" "APP_SECRET=KeepSecretTok2" "APP_SECRET AYNEN kaldı (public_html/.env)"

echo "== değerler hiçbir çıktıya/loga/runuser argümanına düşmez =="
for secret in "$SRC_DBP" "$SRC_RDP" "$SRC_WSP" TestsGrpPw55 OtherGrpPw66; do
    assert_not_contains "$(cat "$LOG")" "$secret" "klon çıktısında '${secret}' YOK"
    assert_not_contains "$(cat "$ACTLOG")" "$secret" "log_action'da '${secret}' YOK"
    assert_not_contains "$(cat "$RUNLOG")" "$secret" "runuser argümanlarında '${secret}' YOK (ortam değişkeniyle geçer)"
done
assert_not_contains "$(cat "$RUNLOG")" "HedefDbSir99" "hedef DB parolası da runuser argümanlarında YOK"

echo "== kaynak dosyalara dokunulmadı =="
assert_eq "$(cat "${WEB_ROOT}/${SRC}/shared/.env")" "$SRC_SHARED_BEFORE" "kaynak shared/.env aynı"
assert_eq "$(cat "${WEB_ROOT}/${SRC}/.credentials")" "$SRC_CREDS_BEFORE" "kaynak .credentials aynı"
assert_eq "$(find "${WEB_ROOT}/${DST}" -name '.env*.*' ! -name '.env.production' | wc -l | tr -d ' ')" "0" "geçici dosya kalmadı"

echo "== boş değer atlanır: boş REDIS_WS_PASS/REDIS_PASS hiçbir satırı silmez =="
SRC2=kaynak-c.test; DST2=hedef-d.test
mk_src "$SRC2" "SrcDb2Pw9Zx" "" ""
printf 'APP_NAME=Demo\n\nkeep=1\n# yorum\nAPP_KEY=base64:KeepKeyTok3=\nzzz=SrcDb2Pw9Zx\n' > "${WEB_ROOT}/${SRC2}/shared/.env"
reset_logs
_domain_clone "$SRC2" "$DST2" >> "$LOG" 2>&1; rc=$?
assert_eq "$rc" "0" "boş değerli kaynak: klon başarılı"
S2="$(cat "${WEB_ROOT}/${DST2}/shared/.env")"
assert_contains "$S2" "APP_NAME=Demo" "boş değer: APP_NAME korundu"
assert_contains "$S2" "keep=1" "boş değer: keep=1 korundu"
assert_contains "$S2" "# yorum" "boş değer: yorum korundu"
assert_contains "$S2" "APP_KEY=base64:KeepKeyTok3=" "boş değer: APP_KEY korundu"
assert_not_contains "$S2" "SrcDb2Pw9Zx" "dolu değer (DB_PASS) yine de silindi"
assert_eq "$(grep -c '' <<< "$S2" | tr -d ' ')" "5" "boş değer: yalnız parola satırı silindi (5 satır kaldı)"

command rm -rf "$WORK"
test_summary
