#!/bin/bash
# SEC-W7A-03 + SEC-SV-04 + F2: 'domain clone' kaynak .env'i hedefe kopyalar.
#  - kaynağın Redis/pano/önbellek kimliği (board.ws.*, cache.redis.*, REDIS_PASSWORD/URL/USERNAME, 'auth[' içeren
#    her satır) hedefte kalmaz; cache.prefix/REDIS_PREFIX hedef önekine, DB kimlikleri hedefin .credentials
#    değerlerine çekilir; kaynak dosyalara dokunulmaz.
#  - düzenleme kök kimliğiyle DEĞİL, hedef W kimliğiyle (runuser -u web_<hedef> --) yapılır; hata yutulmaz.
#  - kaynak .env bağ/FIFO/dizinse klon rsync'ten ÖNCE reddedilir.
# Taklitler: _domain_add (hedef iskeleti + .credentials), rsync, mysql, runuser (macOS'ta yok), sistem komutları.
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SRVCTL_RATE_PROFILES="${REPO_ROOT}/conf/rate-profiles.conf"
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/cloneenv.XXXXXX")"
export WEB_ROOT="${WORK}/www"
export SRVCTL_STATE_DIR="${WORK}/state"
mkdir -p "$WEB_ROOT" "$SRVCTL_STATE_DIR"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/lib.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/core.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/domain.sh"

LOG="${WORK}/out.log"
RUNLOG="${WORK}/runuser.log"
ADDLOG="${WORK}/add.log"
# shellcheck disable=SC2329
log_action() { :; }
# shellcheck disable=SC2329
header() { :; }
# shellcheck disable=SC2329
step() { :; }
# shellcheck disable=SC2329
success() { :; }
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
# rsync taklidi: bayrakları atar, son iki argüman kaynak/hedef
# shellcheck disable=SC2329
rsync() {
    local a src="" dst=""
    local -a pos=()
    for a in "$@"; do [[ "$a" == -* ]] || pos+=("$a"); done
    src="${pos[${#pos[@]}-2]}"; dst="${pos[${#pos[@]}-1]}"
    mkdir -p "$dst"
    command cp -Rp "${src}/." "$dst/"
}
# runuser taklidi: çağrı biçimini kaydeder, komutu aynı kimlikle çalıştırır
# shellcheck disable=SC2329
runuser() { echo "runuser $1 $2 $3 :: $*" >> "$RUNLOG"; shift 3; "$@"; }

SRC=kaynak-a.test
DST=hedef-b.test
SRC_ENV_SHARED="${WEB_ROOT}/${SRC}/shared/.env"
SRC_ENV_PUBLIC="${WEB_ROOT}/${SRC}/public_html/.env"
mkdir -p "${WEB_ROOT}/${SRC}/public_html" "${WEB_ROOT}/${SRC}/private" "${WEB_ROOT}/${SRC}/shared"
cat > "$SRC_ENV_SHARED" <<'EOF'
CI_ENVIRONMENT = production
app.baseURL = https://kaynak-a.test/
database.default.hostname = 127.0.0.1
database.default.database = db_kaynak_a_test
database.default.username = usr_kaynak
database.default.password = KaynakDbSir11
cache.prefix = kaynak_a_test:
cache.redis.password = KaynakCacheSir22
cache.redis.host = 127.0.0.1
board.ws.redisUser = redisws_kaynak_a_test
board.ws.redisPassword = KaynakParola123
  board.ws.secret = KaynakSir
# session.savePath = 'tcp://127.0.0.1:6379?auth[user]=redis_kaynak&auth[pass]=KaynakSessSir33&prefix=kaynak_a_test:'
# Pano WebSocket Redis kimliği: board.ws.* satırlarını buraya taşıyın
EOF
chmod 640 "$SRC_ENV_SHARED"
cat > "$SRC_ENV_PUBLIC" <<'EOF'
APP_URL=https://kaynak-a.test
DB_HOST=127.0.0.1
DB_DATABASE=db_kaynak_a_test
DB_USERNAME=usr_kaynak
export DB_PASSWORD=KaynakDbSir11
REDIS_HOST=127.0.0.1
REDIS_USERNAME=redis_kaynak
REDIS_PASSWORD=LaravelSir44
REDIS_PREFIX=kaynak_a_test:
export REDIS_URL=redis://u:KaynakUrlSir55@127.0.0.1
DATABASE_URL="mysql://usr_kaynak:KaynakDbSir11@127.0.0.1:3306/db_kaynak_a_test?serverVersion=mariadb-10.11&charset=utf8mb4"
cache.prefix=kaynak_a_test:
EOF
SRC_SHARED_BEFORE="$(cat "$SRC_ENV_SHARED")"
SRC_PUBLIC_BEFORE="$(cat "$SRC_ENV_PUBLIC")"

echo "== klon (bağ yok): hedef W kimliğiyle, kaynak kimliği hedefte yok =="
: > "$LOG"; : > "$RUNLOG"; : > "$ADDLOG"
_domain_clone "$SRC" "$DST" >> "$LOG" 2>&1
rc=$?
DST_SHARED="${WEB_ROOT}/${DST}/shared/.env"
DST_PUBLIC="${WEB_ROOT}/${DST}/public_html/.env"
S="$(cat "$DST_SHARED")"
P="$(cat "$DST_PUBLIC")"
assert_eq "$rc" "0" "domain clone başarılı"
assert_eq "$(grep -c '^runuser -u web_hedef_b_test --' "$RUNLOG" | tr -d ' ')" "3" "üç kök (shared, public_html, private) HEDEF W kimliğiyle düzenlendi"
assert_not_contains "$(cat "$RUNLOG")" "HedefDbSir99" "DB parolası runuser argümanlarında YOK"

echo "== shared/.env (ci4) =="
assert_not_contains "$S" "KaynakParola123" "kaynağın pano parolası klonda YOK"
assert_not_contains "$S" "KaynakSir" "kaynağın board.ws.secret değeri klonda YOK"
assert_not_contains "$S" "redisws_kaynak_a_test" "kaynağın pano Redis kullanıcısı klonda YOK"
assert_not_contains "$S" "KaynakCacheSir22" "cache.redis.* kimliği klonda YOK"
assert_not_contains "$S" "KaynakSessSir33" "session.savePath yorumundaki parola klonda YOK"
assert_not_contains "$S" "auth[" "'auth[' içeren satır klonda YOK"
assert_eq "$(grep -c 'board\.ws\.' <<< "$S" | tr -d ' ')" "1" "yalnız yorum satırındaki 'board.ws.*' metni kaldı (anahtar satırı 0)"
assert_contains "$S" "# Pano WebSocket Redis kimliği: board.ws.* satırlarını buraya taşıyın" "yorum satırı silinmedi"
assert_not_contains "$S" "kaynak_a_test" "kaynağın cache.prefix / DB adı değeri klonda YOK"
assert_contains "$S" "cache.prefix = hedef_b_test:" "cache.prefix hedefin kendi öneki"
assert_eq "$(grep -c '^cache\.prefix' <<< "$S" | tr -d ' ')" "1" "TEK cache.prefix satırı"
assert_contains "$S" "app.baseURL = https://hedef-b.test/" "alan adı yer değiştirmesi korundu"
assert_contains "$S" "database.default.hostname = 127.0.0.1" "ilgisiz anahtarlar korundu"
assert_contains "$S" "database.default.database = db_hedef_b_test" "DB adı hedefin"
assert_contains "$S" "database.default.username = usr_hedef" "DB kullanıcısı hedefin .credentials değeri"
assert_contains "$S" "database.default.password = HedefDbSir99" "DB parolası hedefin .credentials değeri"
assert_not_contains "$S" "KaynakDbSir11" "kaynağın DB parolası klonda YOK"
assert_eq "$(_stat_mode "$DST_SHARED")" "640" "dosya modu korundu"

echo "== public_html/.env (laravel + symfony anahtarları, boşluksuz biçim) =="
assert_not_contains "$P" "LaravelSir44" "REDIS_PASSWORD klonda YOK"
assert_not_contains "$P" "KaynakUrlSir55" "REDIS_URL klonda YOK"
assert_eq "$(grep -cE 'REDIS_(URL|PASSWORD|USERNAME)' <<< "$P" | tr -d ' ')" "0" "REDIS_URL/PASSWORD/USERNAME satırı 0"
assert_contains "$P" "REDIS_PREFIX=hedef_b_test:" "REDIS_PREFIX hedef önekine çekildi"
assert_contains "$P" "cache.prefix= hedef_b_test:" "cache.prefix hedefin kendi öneki"
assert_not_contains "$P" "kaynak_a_test" "kaynağın önek/DB adı değeri klonda YOK"
assert_contains "$P" "DB_DATABASE=db_hedef_b_test" "DB_DATABASE hedefin"
assert_contains "$P" "DB_USERNAME=usr_hedef" "DB_USERNAME hedefin"
assert_contains "$P" "export DB_PASSWORD=HedefDbSir99" "DB_PASSWORD hedefin (export biçimi korundu)"
assert_contains "$P" 'DATABASE_URL="mysql://usr_hedef:HedefDbSir99@127.0.0.1:3306/db_hedef_b_test?serverVersion=mariadb-10.11&charset=utf8mb4"' "DATABASE_URL hedefin kimliğiyle, sorgu kısmı korundu"
assert_contains "$P" "REDIS_HOST=127.0.0.1" "ilgisiz anahtar korundu"
assert_contains "$P" "APP_URL=https://hedef-b.test" "alan adı yer değiştirmesi korundu"

echo "== çıktıda kaynak değeri yok =="
for secret in KaynakDbSir11 KaynakParola123 KaynakCacheSir22 KaynakSessSir33 LaravelSir44 KaynakUrlSir55 HedefDbSir99; do
    assert_not_contains "$(cat "$LOG")" "$secret" "klon çıktısında '${secret}' YOK"
done

echo "== kaynak dosyalara dokunulmadı =="
assert_eq "$(cat "$SRC_ENV_SHARED")" "$SRC_SHARED_BEFORE" "kaynak shared/.env aynı"
assert_eq "$(cat "$SRC_ENV_PUBLIC")" "$SRC_PUBLIC_BEFORE" "kaynak public_html/.env aynı"
assert_eq "$(find "${WEB_ROOT}/${DST}" -name '.env.*' | wc -l | tr -d ' ')" "0" "geçici dosya kalmadı"

echo "== yoruma alınmış kimlik/önek satırları da hedefte kalmaz (#, //, ; önekleri) =="
SRC5=kaynak-k.test; DST5=hedef-l.test
mkdir -p "${WEB_ROOT}/${SRC5}/public_html" "${WEB_ROOT}/${SRC5}/private" "${WEB_ROOT}/${SRC5}/shared"
cat > "${WEB_ROOT}/${SRC5}/shared/.env" <<'EOF'
database.default.password = AktifDbSir0
cache.prefix = kaynak_k_test:
# cache.redis.password = YorumCacheSir1
#board.ws.redisPassword=YorumPanoSir2
// board.ws.secret = YorumSlashSir3
; cache.redis.host = yorum_semi_host4
	  # database.default.password = YorumDbSir5
//database.default.username = yorum_kullanici6
;database.default.database = yorum_db7
# cache.prefix = yorum_onek8:
# # cache.redis.username = CiftYorumSir9
// Bu satir kimlik degil, kalmali
EOF
cat > "${WEB_ROOT}/${SRC5}/public_html/.env" <<'EOF'
REDIS_PREFIX=kaynak_k_test:
# REDIS_PASSWORD=YorumRedisSir10
	#REDIS_USERNAME=yorum_redis11
// REDIS_URL=redis://u:YorumUrlSir12@h
; REDIS_PREFIX=yorum_onek13:
# DB_PASSWORD=YorumDbSir14
//export DB_USERNAME=yorum_dbu15
; DB_DATABASE=yorum_dbn16
# DATABASE_URL="mysql://x:YorumUrlDbSir17@h/d"
EOF
: > "$LOG"
_domain_clone "$SRC5" "$DST5" >> "$LOG" 2>&1; rc=$?
assert_eq "$rc" "0" "yorumlu kimlikli klon başarılı"
S5="$(cat "${WEB_ROOT}/${DST5}/shared/.env")"
P5="$(cat "${WEB_ROOT}/${DST5}/public_html/.env")"
for secret in AktifDbSir0 YorumCacheSir1 YorumPanoSir2 YorumSlashSir3 yorum_semi_host4 YorumDbSir5 yorum_kullanici6 \
    yorum_db7 yorum_onek8 CiftYorumSir9 kaynak_k_test; do
    assert_not_contains "$S5" "$secret" "shared/.env: kaynak değeri '${secret}' klonda YOK"
done
for secret in YorumRedisSir10 yorum_redis11 YorumUrlSir12 yorum_onek13 YorumDbSir14 yorum_dbu15 yorum_dbn16 \
    YorumUrlDbSir17 kaynak_k_test; do
    assert_not_contains "$P5" "$secret" "public_html/.env: kaynak değeri '${secret}' klonda YOK"
done
assert_contains "$S5" "database.default.password = HedefDbSir99" "aktif satır eskisi gibi hedefin değerine çekildi"
assert_contains "$S5" "cache.prefix = hedef_l_test:" "aktif cache.prefix hedefin öneki"
assert_contains "$P5" "REDIS_PREFIX=hedef_l_test:" "aktif REDIS_PREFIX hedefin öneki"
assert_contains "$S5" "// Bu satir kimlik degil, kalmali" "kimlik içermeyen yorum satırı silinmedi"
assert_eq "$(grep -c '' <<< "$S5" | tr -d ' ')" "3" "shared/.env: yalnız aktif 2 satır + kimliksiz yorum kaldı"
assert_eq "$(grep -c '' <<< "$P5" | tr -d ' ')" "1" "public_html/.env: yalnız aktif REDIS_PREFIX kaldı"
assert_not_contains "$(cat "$LOG")" "YorumDbSir" "klon çıktısında yorumlu kaynak değeri YOK"

echo "== .env yoksa / önek satırı yoksa yeni satır EKLENMEZ =="
SRC2=kaynak-c.test; DST2=hedef-d.test
mkdir -p "${WEB_ROOT}/${SRC2}/public_html" "${WEB_ROOT}/${SRC2}/private" "${WEB_ROOT}/${SRC2}/shared"
printf 'app.baseURL = https://kaynak-c.test/\n' > "${WEB_ROOT}/${SRC2}/shared/.env"
# shellcheck disable=SC2329
_domain_add() {
    echo "add $1" >> "$ADDLOG"
    mkdir -p "${WEB_ROOT}/$1/public_html" "${WEB_ROOT}/$1/private" "${WEB_ROOT}/$1/shared"
    printf 'DB_USER=usr_hedef\nDB_PASS=HedefDbSir99\n' > "${WEB_ROOT}/$1/.credentials"
}
_domain_clone "$SRC2" "$DST2" >/dev/null 2>&1
assert_eq "$(cat "${WEB_ROOT}/${DST2}/shared/.env")" "app.baseURL = https://hedef-d.test/" "önek/kimlik satırı olmayan .env yalnız alan adı değişti"
assert_eq "$([[ -e "${WEB_ROOT}/${DST2}/public_html/.env" ]] && echo var || echo yok)" "yok" "olmayan public_html/.env oluşturulmadı"

echo "== kaynak .env sembolik bağ: klon rsync'ten ve _domain_add'den ÖNCE RED =="
SRC3=kaynak-e.test; DST3=hedef-f.test
mkdir -p "${WEB_ROOT}/${SRC3}/public_html" "${WEB_ROOT}/${SRC3}/shared"
printf 'GIZLI-KURBAN\n' > "${WORK}/kurban"
ln -s "${WORK}/kurban" "${WEB_ROOT}/${SRC3}/shared/.env"
: > "$LOG"; : > "$ADDLOG"; : > "$RUNLOG"
( _domain_clone "$SRC3" "$DST3" >> "$LOG" 2>&1 ); rc=$?
assert_eq "$([[ $rc -ne 0 ]] && echo red || echo gecti)" "red" "bağ kaynak .env => klon sıfır olmayan çıkış"
assert_eq "$(cat "$ADDLOG")" "" "hedef alan HİÇ oluşturulmadı (_domain_add çağrılmadı)"
assert_eq "$(cat "$RUNLOG")" "" "hiçbir düzenleme başlamadı"
assert_eq "$(cat "${WORK}/kurban")" "GIZLI-KURBAN" "bağın hedefi DEĞİŞMEDİ"
assert_contains "$(cat "$LOG")" "Klon reddedildi" "neden söylenir"

echo "== kaynak .env bağ / FIFO / dizin: denetim işlevi =="
mkdir -p "${WORK}/s/shared" "${WORK}/s/public_html"
printf 'x=1\n' > "${WORK}/s/shared/.env"
_domain_clone_src_env_check "${WORK}/s" 2>/dev/null; assert_eq "$?" "0" "düz dosyalar geçer"
ln -s /etc/passwd "${WORK}/s/public_html/.env"
_domain_clone_src_env_check "${WORK}/s" 2>/dev/null; assert_eq "$?" "2" "kaynak .env bağı => RED (2: deploy düzeni, fix4 karar 7)"
command rm -f "${WORK}/s/public_html/.env"
mkfifo "${WORK}/s/public_html/.env"
_domain_clone_src_env_check "${WORK}/s" 2>/dev/null; assert_eq "$?" "1" "kaynak .env FIFO => RED"
command rm -f "${WORK}/s/public_html/.env"
mkdir "${WORK}/s/public_html/.env"
_domain_clone_src_env_check "${WORK}/s" 2>/dev/null; assert_eq "$?" "1" "kaynak .env dizin => RED"

echo "== hedef .env bağ / dizin / yok: düzenleme işlevi =="
D="${WORK}/d"; mkdir -p "$D"
ln -s "${WORK}/kurban" "${D}/link.env"
: > "$RUNLOG"
_domain_clone_env_edit "${D}/link.env" web_x a b b_ db usr pw 2>/dev/null; assert_eq "$?" "1" "bağ => 1"
assert_eq "$(cat "$RUNLOG")" "" "bağda hiçbir düzenleme başlamadı"
assert_eq "$(cat "${WORK}/kurban")" "GIZLI-KURBAN" "bağın hedefi DEĞİŞMEDİ"
printf 'x=1\n' > "${D}/dosya.env"
_domain_clone_env_edit "${D}/dosya.env" web_x a b b_ db usr pw 2>/dev/null; assert_eq "$?" "1" "dizin olmayan düz dosya => 1"
assert_eq "$(cat "${D}/dosya.env")" "x=1" "düz dosya değişmedi"
: > "$LOG"
_domain_clone_env_edit "${D}/dosya.env" web_x a b b_ db usr pw 2>/dev/null
assert_contains "$(cat "$LOG")" "sembolik bağ ya da dizin değil" "bekçi iletisi: dizin değil"
assert_not_contains "$(cat "$LOG")" "düz dosya değil" "bekçi iletisi 'düz dosya değil' DEMEZ"
_domain_clone_env_edit "${D}/yok" web_x a b b_ db usr pw; assert_eq "$?" "0" "dizin yoksa 0"
assert_eq "$([[ -e "${D}/yok" ]] && echo var || echo yok)" "yok" "olmayan dizin oluşturulmadı"

echo "== hata yolları yutulmaz (sıfır olmayan çıkış, dosya bozulmaz) =="
E2="${D}/e2"; mkdir -p "$E2"
printf 'REDIS_PASSWORD=Sir\napp=1\n' > "${E2}/.env"
: > "$LOG"
_domain_clone_env_edit "$E2" web_x a b b_ "" usr pw; assert_eq "$?" "1" "DB kimliği boş (ortam kaybı) => 1, düzenleme başlamadan"
assert_eq "$(cat "${E2}/.env")" $'REDIS_PASSWORD=Sir\napp=1' "boş kimlikte dosya değişmedi"
assert_eq "$(find "$E2" -name '.env.*' | wc -l | tr -d ' ')" "0" "geçici dosya kalmadı"
# shellcheck disable=SC2329
runuser() { return 1; }
_domain_clone_env_edit "$E2" web_x a b b_ db usr pw; assert_eq "$?" "1" "runuser başarısız => 1 (|| true yok)"
assert_contains "$(cat "$LOG")" "Klon .env düzenlemesi başarısız" "uyarı basıldı"
(
    unset -f runuser
    # shellcheck disable=SC2329
    command() { [[ "$1" == "-v" ]] && return 1; builtin command "$@"; }
    _domain_clone_env_edit "$E2" web_x a b b_ db usr pw 2>/dev/null
); assert_eq "$?" "1" "runuser yok => 1"
# shellcheck disable=SC2329
runuser() { echo "runuser $1 $2 $3 :: $*" >> "$RUNLOG"; shift 3; "$@"; }

echo "== klon içinde düzenleme hatası: uyarı + sıfır olmayan çıkış =="
SRC4=kaynak-g.test; DST4=hedef-h.test
mkdir -p "${WEB_ROOT}/${SRC4}/public_html" "${WEB_ROOT}/${SRC4}/private" "${WEB_ROOT}/${SRC4}/shared"
printf 'REDIS_PASSWORD=KaynakSir77\n' > "${WEB_ROOT}/${SRC4}/shared/.env"
# shellcheck disable=SC2329
runuser() { return 1; }
: > "$LOG"
_domain_clone "$SRC4" "$DST4" >> "$LOG" 2>&1; rc=$?
assert_eq "$rc" "1" "düzenleme başarısız => klon 1 (başarı basılmaz)"
assert_contains "$(cat "$LOG")" "kaynağın kimliği hedefte kalmış olabilir" "operatöre açık uyarı"
assert_not_contains "$(cat "$LOG")" "KaynakSir77" "çıktıda kaynak değeri YOK"

echo "== yapısal: eski kök düzenleme döngüsü SİLİNDİ =="
text="$(<"${REPO_ROOT}/lib/domain.sh")"
body="${text#*$'\n_domain_clone() {'}"
stop=$'\n}'
body="${body%%"$stop"*}"
assert_contains "$body" "_domain_clone_env_edit" "klon W-kimlikli düzenleyiciyi çağırır"
assert_contains "$body" "return 1" "düzenleme hatası klonun çıkışına yansır"
assert_eq "$(grep -c '_inplace' <<< "$body" | tr -d ' ')" "0" "kök, kiracı dizininde bağ izleyen düzenleme çağırmıyor"
assert_eq "$(grep -c 'board\.ws\.' <<< "$body" | tr -d ' ')" "0" "kimlik kuralları klon gövdesinde değil, işlevde"
pre="${body%%_domain_add*}"
assert_contains "$pre" "_domain_clone_src_env_check" "kaynak .env denetimi _domain_add'den önce"

command rm -rf "$WORK"
test_summary
