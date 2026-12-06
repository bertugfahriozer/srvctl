#!/bin/bash
# shellcheck disable=SC2016  # yapısal aramalarda LİTERAL ($ genişlemesiz) metin aranır
# fix3: 'domain add' / 'domain clone' dış davranışı (üretimin iç ayrıntısından bağımsız).
#  1. REDIS_REQUIRE_DEFAULT_OFF=true + pano kimliği üretilemedi (default açık/doğrulanamadı) => 'domain add' BAŞARISIZ,
#     mevcut rollback tuzağı geri alır, kimliksiz devam YOK; false => eski davranış; klon add hatasında durur.
#  2. klon .env temizliğinde anahtarlar büyük/küçük harfe duyarsız (yorum önekli ve yorumsuz).
#  3. .env.* varyantları (shared/public_html/private, alt dizinler) aynı temizlikten geçer; kaynakta bağ/düz-olmayan
#     .env* girişi => klon RED (add çağrılmadan); hedefte temizlenemeyen varyant => sıfır olmayan çıkış, başarı yok.
#  4. APP_KEY/APP_SECRET/encryption.key klonda AYNEN kalır; uyarı basılır + log_action; anahtar DEĞERİ çıktıda/günlükte yok.
# Taklitler: sistem komutları, runuser (macOS'ta yok), rsync, mysql; 'add' sınamasında ağır yardımcılar.
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SRVCTL_RATE_PROFILES="${REPO_ROOT}/conf/rate-profiles.conf"
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/fix3qa.XXXXXX")"
export WEB_ROOT="${WORK}/www"
export SRVCTL_STATE_DIR="${WORK}/state"
export SRVCTL_REDIS_ACL_FILE="${WORK}/users.acl"
mkdir -p "$WEB_ROOT" "$SRVCTL_STATE_DIR"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/lib.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/core.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/domain.sh"
SRVCTL_CONF="${WORK}/srvctl.conf"; : > "$SRVCTL_CONF"

LOG="${WORK}/out.log"
ACTLOG="${WORK}/action.log"
CALLS="${WORK}/calls.log"
RSYNCLOG="${WORK}/rsync.log"
ADDLOG="${WORK}/add.log"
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
runuser() { shift 3; "$@"; }
# shellcheck disable=SC2329
rsync() {
    local a src="" dst=""
    local -a pos=()
    echo "rsync" >> "$RSYNCLOG"
    for a in "$@"; do [[ "$a" == -* ]] || pos+=("$a"); done
    src="${pos[${#pos[@]}-2]}"; dst="${pos[${#pos[@]}-1]}"
    mkdir -p "$dst"
    command cp -Rp "${src}/." "$dst/"
    [[ -z "${POST_RSYNC:-}" ]] || "$POST_RSYNC"
    return 0
}

# ═══════════════════════════════════════════════════════════════
echo "== 1. domain add: REDIS_REQUIRE_DEFAULT_OFF + pano kimliği =="
# ═══════════════════════════════════════════════════════════════
if [[ "$(id -u)" == "0" || -e /etc/redis || -e /etc/nginx || -e /etc/php ]]; then
    echo "  SKIP: kök ya da /etc/{redis,nginx,php} var — 'domain add' gövdesi gerçek yollara yazabilir"
else
    # add'in sistem yan etkileri taklit; Redis ACL/pano kararı GERÇEK kod (yalnız canlı 'default' sorgusu taklit)
    for f in groupadd useradd usermod setfacl mknod; do eval "${f}() { :; }"; done
    # shellcheck disable=SC2329
    cp() { case "$*" in */etc/*|*/usr/share/*) return 0 ;; *) command cp "$@" ;; esac; }
    # shellcheck disable=SC2329
    php_version_exists() { return 0; }
    for f in _domain_capacity_check _domain_apply_fs_ownership _domain_fs_plan _domain_fpm_purge_ghost_pools \
        render_template write_meta _domain_provision_conf_skeletons _domain_write_vhost nginx_test systemctl \
        _apply_cgroups_slice _apply_seccomp_hardening _domain_migrate_to_isolated_fpm divider info \
        _domain_redis_ws_write_file _domain_write_env_skeleton; do
        eval "${f}() { :; }"
    done
    for f in _apply_chroot_php_deps _chroot_bootid_ensure _domain_add_bootstrap_shared_fpm _domain_load_apparmor_profile \
        _redis_acl_gate _redis_acl_load_or_restore _domain_log_dir_ensure _domain_write_logrotate \
        _domain_load_conf_lib _domconf_fm_root_precheck _domconf_fm_root_provision; do
        eval "${f}() { return 0; }"
    done
    # shellcheck disable=SC2329
    secure_dir() { mkdir -p "$1"; }
    # shellcheck disable=SC2329
    assert_root_owned_path() { return 0; }
    # shellcheck disable=SC2329
    certbot() { return 1; }
    # shellcheck disable=SC2329
    _redis_version_pair() { printf '7 2'; }
    # shellcheck disable=SC2329
    _redis_default_user_off() { return "${DEFAULT_RC:-0}"; }
    # shellcheck disable=SC2329
    _redis_acl_snapshot() { local s="${SRVCTL_STATE_DIR}/.users.acl.snap"; : > "$s"; printf '%s' "$s"; }
    # shellcheck disable=SC2329
    _domain_purge_resources() { echo "purge $1" >> "$CALLS"; }
    # shellcheck disable=SC2329
    _domain_write_credentials() {
        echo "credentials $1" >> "$CALLS"
        cat > "${2}/.credentials" <<CREDS
DB_NAME=$5
DB_USER=usr_hedef
DB_PASS=HedefDbSir99
REDIS_PASS=
REDIS_WS_PASS=
CREDS
    }
    # shellcheck disable=SC2329
    run_add() { # alan framework => çıkış kodu
        : > "$LOG"; : > "$CALLS"; : > "$ACTLOG"
        command rm -f "${SRVCTL_STATE_DIR}"/.users.acl.snap
        printf 'user redis_x on >AppPass ~x:* +@all\n' > "$SRVCTL_REDIS_ACL_FILE"
        ( _domain_add "$1" --no-ssl "--framework=$2" --php=8.3 ) >> "$LOG" 2>&1
    }
    # shellcheck disable=SC2329
    count_calls() { grep -c "^$1" "$CALLS" | tr -d ' '; }

    echo "-- strict (true) + default AÇIK: add BAŞARISIZ, rollback tam, kimliksiz devam yok --"
    REDIS_REQUIRE_DEFAULT_OFF=true; DEFAULT_RC=1
    run_add add-a.test ci4; rc=$?
    assert_eq "$([[ $rc -ne 0 ]] && echo red || echo gecti)" "red" "[F-C] strict + default açık => domain add sıfır olmayan çıkış"
    errl="$(grep '^ERROR:' "$LOG" || true)"
    assert_contains "$errl" "REDIS_REQUIRE_DEFAULT_OFF=false" "[F-C] error iletisi 'REDIS_REQUIRE_DEFAULT_OFF=false' seçeneğini söyler"
    assert_contains "$errl" "default" "[F-C] error iletisi nedeni (default kullanıcı) söyler"
    assert_eq "$(count_calls 'purge add-a.test')" "1" "[F-C] mevcut rollback tuzağı alanı geri aldı"
    assert_eq "$(count_calls credentials)" "0" "[F-C] kimliksiz devam YOK (.credentials yazılmadı)"
    assert_eq "$([[ -e "${SRVCTL_STATE_DIR}/.users.acl.snap" ]] && echo var || echo yok)" "yok" "[F-C] ACL kopyası rollback ile silindi"
    assert_eq "$(grep -c '^user redisws_' "$SRVCTL_REDIS_ACL_FILE" | tr -d ' ')" "0" "[F-C] pano ACL kullanıcısı yazılmadı"

    echo "-- strict (true) + default doğrulanamadı: add BAŞARISIZ --"
    DEFAULT_RC=2
    run_add add-b.test ci4; rc=$?
    assert_eq "$([[ $rc -ne 0 ]] && echo red || echo gecti)" "red" "[F-C] strict + doğrulanamadı => sıfır olmayan çıkış"
    assert_eq "$(count_calls 'purge add-b.test')" "1" "[F-C] rollback çalıştı"
    assert_eq "$(count_calls credentials)" "0" "[F-C] .credentials yazılmadı"

    echo "-- ZATEN YEŞİL: strict + default kapalı / laravel / false (eski davranış) --"
    DEFAULT_RC=0
    run_add add-c.test ci4; rc=$?
    assert_eq "$rc" "0" "[yeşil] strict + default kapalı => add geçer"
    assert_eq "$(count_calls credentials)" "1" "[yeşil] .credentials yazıldı"
    assert_eq "$(count_calls purge)" "0" "[yeşil] rollback çalışmadı"
    assert_eq "$(grep -c '^user redisws_add_c_test ' "$SRVCTL_REDIS_ACL_FILE" | tr -d ' ')" "1" "[yeşil] pano kimliği üretildi"
    DEFAULT_RC=1
    run_add add-d.test laravel; rc=$?
    assert_eq "$rc" "0" "[yeşil] strict + default açık ama laravel (pano yolu yok) => add geçer"
    REDIS_REQUIRE_DEFAULT_OFF=false
    run_add add-e.test ci4; rc=$?
    assert_eq "$rc" "0" "[yeşil] false + default açık => eski davranış: add geçer"
    assert_eq "$(count_calls credentials)" "1" "[yeşil] false: add sonuna kadar gitti"
    assert_eq "$(count_calls purge)" "0" "[yeşil] false: rollback yok"
    assert_contains "$(cat "$LOG")" "default" "[yeşil] false: açık uyarı basıldı"
    DEFAULT_RC=2
    run_add add-f.test ci4; rc=$?
    assert_eq "$rc" "0" "[yeşil] false + doğrulanamadı => add geçer"

    echo "-- domain clone içinde add başarısızlığı klonu durdurur --"
    SRCQ=kaynak-q.test; DSTQ=hedef-q.test
    mkdir -p "${WEB_ROOT}/${SRCQ}/public_html" "${WEB_ROOT}/${SRCQ}/private" "${WEB_ROOT}/${SRCQ}/shared"
    printf 'APP_NAME=Demo\n' > "${WEB_ROOT}/${SRCQ}/shared/.env"
    REDIS_REQUIRE_DEFAULT_OFF=true; DEFAULT_RC=1
    : > "$LOG"; : > "$CALLS"; : > "$RSYNCLOG"
    printf 'user redis_x on >AppPass ~x:* +@all\n' > "$SRVCTL_REDIS_ACL_FILE"
    ( _domain_clone "$SRCQ" "$DSTQ" ) >> "$LOG" 2>&1; rc=$?
    assert_eq "$([[ $rc -ne 0 ]] && echo red || echo gecti)" "red" "[F-C] klon: strict + default açık => sıfır olmayan çıkış"
    assert_eq "$(grep -c rsync "$RSYNCLOG" | tr -d ' ')" "0" "[F-C] klon: dosyalar HİÇ kopyalanmadı"
    assert_eq "$(count_calls 'purge hedef-q.test')" "1" "[F-C] klon: hedef alan geri alındı"
    assert_not_contains "$(cat "$LOG")" "SUCCESS: Tamamlandı" "[F-C] klon: başarı mesajı yok"
    REDIS_REQUIRE_DEFAULT_OFF=false
    DSTQ2=hedef-q2.test
    : > "$LOG"; : > "$RSYNCLOG"
    ( _domain_clone "$SRCQ" "$DSTQ2" ) >> "$LOG" 2>&1; rc=$?
    assert_eq "$rc" "0" "[yeşil] klon: false => eski davranış, klon geçer"
    assert_eq "$(grep -c rsync "$RSYNCLOG" | tr -d ' ')" "3" "[yeşil] klon: dosyalar kopyalandı"
fi

echo "-- yapısal: add'de pano kimliği başarısızlığı 'kimliksiz devam' kalıbı kalmadı --"
text="$(<"${REPO_ROOT}/lib/domain.sh")"
frag="${text#*'_domain_redis_ws_prepare "$domain"'}"
assert_not_contains "${frag:0:700}" 'redis_ws_pass=""' "[F-C] prepare sonrası redis_ws_pass=\"\" (kimliksiz devam) YOK"

# ═══════════════════════════════════════════════════════════════
# klon sınamaları için add taklidi (hedef iskeleti + .credentials)
# ═══════════════════════════════════════════════════════════════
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
mk_src() { mkdir -p "${WEB_ROOT}/$1/public_html" "${WEB_ROOT}/$1/private" "${WEB_ROOT}/$1/shared"; }
# shellcheck disable=SC2329
reset_logs() { : > "$LOG"; : > "$ACTLOG"; : > "$ADDLOG"; : > "$RSYNCLOG"; POST_RSYNC=""; }

# ═══════════════════════════════════════════════════════════════
echo "== 2. büyük/küçük harfe duyarsız anahtarlar (yorum önekli ve yorumsuz) =="
# ═══════════════════════════════════════════════════════════════
SRC2=kaynak-m.test; DST2=hedef-m.test
mk_src "$SRC2"
# şablonlar: @T@ => her satıra özgü belirteç. 0..N-1 silinecek kimlikler, sonrası hedefe çekilecek/önek
TPL=(
    'redis_password=@T@'
    'REDIS_Password = @T@'
    'export redis_password=@T@'
    'Cache.Redis.Password = @T@'
    'CACHE.redis.username=@T@'
    'Board.WS.RedisUser = @T@'
    'board.ws.REDISPASSWORD=@T@'
    'BOARD.WS.Secret = @T@'
    'redis_url=redis://u:@T@@127.0.0.1'
    'Redis_Username=@T@'
    "session.savePath = 'tcp://127.0.0.1:6379?AUTH[pass]=@T@'"
    'Session.SavePath = Auth[user]=@T@'
    'db_password=@T@'
    'Database.Default.Password = @T@'
    'db_username=@T@'
    'DATABASE.DEFAULT.USERNAME = @T@'
    'Db_Database=@T@'
    'database.default.DATABASE = @T@'
    'database_url="mysql://u:@T@@127.0.0.1:3306/d?serverVersion=8"'
    'Cache.Prefix = @T@:'
    'redis_prefix=@T@:'
    'Redis_PREFIX = @T@:'
)
PFXS=( "" "# " "#" "; " "// " "  " $'\t# ' )
: > "${WEB_ROOT}/${SRC2}/shared/.env"
ti=0
for t in "${TPL[@]}"; do
    pi=0
    for p in "${PFXS[@]}"; do
        tok="$(printf 'Tk%03d%dZ' "$ti" "$pi")"
        printf '%s%s\n' "$p" "${t//@T@/$tok}" >> "${WEB_ROOT}/${SRC2}/shared/.env"
        pi=$((pi + 1))
    done
    ti=$((ti + 1))
done
printf 'APP_NAME=Demo\n' >> "${WEB_ROOT}/${SRC2}/shared/.env"
reset_logs
( _domain_clone "$SRC2" "$DST2" ) >> "$LOG" 2>&1; rc=$?
assert_eq "$rc" "0" "büyük/küçük harf karışık .env: klon başarılı"
S2="$(cat "${WEB_ROOT}/${DST2}/shared/.env")"
ti=0
for t in "${TPL[@]}"; do
    leaked=""
    pi=0
    for p in "${PFXS[@]}"; do
        tok="$(printf 'Tk%03d%dZ' "$ti" "$pi")"
        [[ "$S2" == *"$tok"* ]] && leaked="${leaked} ${tok}"
        pi=$((pi + 1))
    done
    assert_eq "$leaked" "" "[harf] '${t%%@T@*}' tüm önek biçimlerinde (yorumlu/yorumsuz) kaynak değeri klonda YOK"
    ti=$((ti + 1))
done
assert_contains "$S2" "APP_NAME=Demo" "[harf] ilgisiz satır korundu"
assert_eq "$(grep -cE '^db_password=HedefDbSir99$' <<< "$S2" | tr -d ' ')" "1" "[harf] aktif db_password= hedef parolasına çekildi"
assert_eq "$(grep -cE '^Database\.Default\.Password = HedefDbSir99$' <<< "$S2" | tr -d ' ')" "1" "[harf] aktif Database.Default.Password hedef parolasına çekildi"
assert_eq "$(grep -cE '^db_username=usr_hedef$' <<< "$S2" | tr -d ' ')" "1" "[harf] aktif db_username= hedef kullanıcısına çekildi"
assert_eq "$(grep -cE '^DATABASE\.DEFAULT\.USERNAME = usr_hedef$' <<< "$S2" | tr -d ' ')" "1" "[harf] aktif DATABASE.DEFAULT.USERNAME hedef kullanıcısına çekildi"
assert_eq "$(grep -cE '^Db_Database=db_hedef_m_test$' <<< "$S2" | tr -d ' ')" "1" "[harf] aktif Db_Database= hedef DB adına çekildi"
assert_eq "$(grep -cE '^Cache\.Prefix = hedef_m_test:$' <<< "$S2" | tr -d ' ')" "1" "[harf] aktif Cache.Prefix hedef önekine çekildi"
assert_eq "$(grep -cE '^redis_prefix=hedef_m_test:$' <<< "$S2" | tr -d ' ')" "1" "[harf] aktif redis_prefix= hedef önekine çekildi"
assert_not_contains "$(cat "$LOG")" "Tk0" "[harf] klon çıktısında kaynak değeri yok"

# ═══════════════════════════════════════════════════════════════
echo "== 3. .env.* varyantları =="
# ═══════════════════════════════════════════════════════════════
# shellcheck disable=SC2329
mk_envfile() { # yol etiket
    mkdir -p "$(dirname "$1")"
    printf 'APP_NAME=Demo\nREDIS_PASSWORD=KaynakSir%sR\nDB_PASSWORD=KaynakSir%sD\ncache.redis.password = KaynakSir%sC\n# REDIS_URL=redis://u:KaynakSir%sU@h\nredis_password=KaynakSir%sL\n' \
        "$2" "$2" "$2" "$2" "$2" > "$1"
}
VARIANTS=(
    shared/.env.production shared/.env.local shared/.env.example shared/.env.staging shared/conf/.env
    public_html/.env.local public_html/sub/.env.staging
    private/.env private/.env.production private/deep/dir/.env.testing
)
SRC3=kaynak-v.test; DST3=hedef-v.test
mk_src "$SRC3"
vi=0
for v in "${VARIANTS[@]}"; do
    mk_envfile "${WEB_ROOT}/${SRC3}/${v}" "V${vi}x"
    vi=$((vi + 1))
done
reset_logs
( _domain_clone "$SRC3" "$DST3" ) >> "$LOG" 2>&1; rc=$?
assert_eq "$rc" "0" "varyantlı kaynak: klon başarılı"
for v in "${VARIANTS[@]}"; do
    f="${WEB_ROOT}/${DST3}/${v}"
    c="$(cat "$f" 2>/dev/null || true)"
    assert_contains "$c" "APP_NAME=Demo" "[env*] ${v}: hedefte var ve içerik korundu"
    assert_not_contains "$c" "KaynakSir" "[env*] ${v}: kaynak kimliği (REDIS_/DB_/cache.redis./redis_password/yorumlu) klonda YOK"
done
assert_eq "$(find "${WEB_ROOT}/${DST3}" -name '.env*' ! -type f | wc -l | tr -d ' ')" "0" "[env*] hedefte düz-olmayan .env* yok"
assert_eq "$(find "${WEB_ROOT}/${DST3}" -name '.env*' -type f -exec grep -l 'KaynakSir' {} + 2>/dev/null | wc -l | tr -d ' ')" "0" "[env*] hiçbir .env* dosyasında kaynak değeri kalmadı"
assert_eq "$(find "${WEB_ROOT}/${DST3}" -name '.env.*.*' | wc -l | tr -d ' ')" "0" "[env*] geçici dosya kalmadı"
assert_not_contains "$(cat "$LOG")" "KaynakSir" "[env*] klon çıktısında kaynak değeri yok"

echo "-- kaynakta bağ / FIFO / dizin (alt dizin dahil): klon RED, add çağrılmadan --"
VICTIM="${WORK}/kurban"; printf 'GIZLI-KURBAN\n' > "$VICTIM"
ci=0
for spec in link:shared/.env.production link:private/.env link:public_html/sub/.env.staging link:private/a/b/.env.local \
    link:public_html/.env.example fifo:shared/.env.local fifo:private/deep/.env dir:shared/.env.backup dir:private/.env.d; do
    kind="${spec%%:*}"; rel="${spec#*:}"
    s="kaynak-r${ci}.test"; d="hedef-r${ci}.test"
    mk_src "$s"
    mkdir -p "$(dirname "${WEB_ROOT}/${s}/${rel}")"
    case "$kind" in
        link) ln -s "$VICTIM" "${WEB_ROOT}/${s}/${rel}" ;;
        fifo) mkfifo "${WEB_ROOT}/${s}/${rel}" ;;
        dir)  mkdir "${WEB_ROOT}/${s}/${rel}" ;;
    esac
    reset_logs
    ( _domain_clone "$s" "$d" ) >> "$LOG" 2>&1; rc=$?
    assert_eq "$([[ $rc -ne 0 ]] && echo red || echo gecti)" "red" "[env*] kaynakta ${kind} ${rel} => klon RED"
    assert_eq "$(cat "$ADDLOG")" "" "[env*] ${kind} ${rel}: _domain_add çağrılmadı"
    assert_eq "$(wc -l < "$RSYNCLOG" | tr -d ' ')" "0" "[env*] ${kind} ${rel}: dosya kopyalanmadı"
    ci=$((ci + 1))
done
assert_eq "$(cat "$VICTIM")" "GIZLI-KURBAN" "bağ hedefi DEĞİŞMEDİ"

echo "-- kaynakta kök dizin (shared/public_html/private) sembolik bağ: klon RED, add çağrılmadan --"
ci=0
for root in shared public_html private; do
    s="kaynak-q${ci}.test"; d="hedef-q${ci}.test"
    mk_src "$s"
    mk_envfile "${WORK}/disarida${ci}/.env" "Q${ci}x"
    command rm -rf "${WEB_ROOT}/${s}/${root}"
    ln -s "${WORK}/disarida${ci}" "${WEB_ROOT}/${s}/${root}"
    reset_logs
    ( _domain_clone "$s" "$d" ) >> "$LOG" 2>&1; rc=$?
    assert_eq "$([[ $rc -ne 0 ]] && echo red || echo gecti)" "red" "[env*] kaynakta ${root} kökü bağ => klon RED"
    assert_eq "$(cat "$ADDLOG")" "" "[env*] ${root} kökü bağ: _domain_add çağrılmadı"
    ci=$((ci + 1))
done

echo "-- hedefte temizlenemeyen varyant: sıfır olmayan çıkış, başarı mesajı yok --"
SRC4=kaynak-h.test; DST4=hedef-h.test
mk_src "$SRC4"
mk_envfile "${WEB_ROOT}/${SRC4}/shared/.env.production" "H1x"
mk_envfile "${WEB_ROOT}/${SRC4}/public_html/sub/.env.staging" "H2x"
# shellcheck disable=SC2329
hook_link() {
    local f="${WEB_ROOT}/${DST4}/public_html/sub/.env.staging"
    [[ -f "$f" ]] || return 0
    command rm -f "$f"; ln -s "$VICTIM" "$f"
}
reset_logs; POST_RSYNC=hook_link
( _domain_clone "$SRC4" "$DST4" ) >> "$LOG" 2>&1; rc=$?
POST_RSYNC=""
assert_eq "$([[ $rc -ne 0 ]] && echo red || echo gecti)" "red" "[env*] hedefte .env.* bağ => klon sıfır olmayan çıkış"
assert_not_contains "$(cat "$LOG")" "SUCCESS: Tamamlandı" "[env*] hedefte bağ: başarı mesajı basılmadı"
assert_eq "$(cat "$VICTIM")" "GIZLI-KURBAN" "[env*] hedefte bağ: bağın hedefi DEĞİŞMEDİ"
if [[ "$(id -u)" != "0" ]]; then
    SRC5=kaynak-i.test; DST5=hedef-i.test
    mk_src "$SRC5"
    mk_envfile "${WEB_ROOT}/${SRC5}/private/.env.local" "I1x"
    # shellcheck disable=SC2329
    hook_perm() { [[ -f "${WEB_ROOT}/${DST5}/private/.env.local" ]] && command chmod 000 "${WEB_ROOT}/${DST5}/private/.env.local"; return 0; }
    reset_logs; POST_RSYNC=hook_perm
    ( _domain_clone "$SRC5" "$DST5" ) >> "$LOG" 2>&1; rc=$?
    POST_RSYNC=""
    command chmod 600 "${WEB_ROOT}/${DST5}/private/.env.local" 2>/dev/null
    assert_eq "$([[ $rc -ne 0 ]] && echo red || echo gecti)" "red" "[env*] hedefte düzenlenemeyen .env.* => klon sıfır olmayan çıkış"
    assert_not_contains "$(cat "$LOG")" "SUCCESS: Tamamlandı" "[env*] düzenleme hatası: başarı mesajı basılmadı"
    SRC7=kaynak-j.test; DST7=hedef-j.test
    mk_src "$SRC7"
    mk_envfile "${WEB_ROOT}/${SRC7}/private/gizli/.env" "J1x"
    # shellcheck disable=SC2329
    hook_dir() { [[ -d "${WEB_ROOT}/${DST7}/private/gizli" ]] && command chmod 000 "${WEB_ROOT}/${DST7}/private/gizli"; return 0; }
    reset_logs; POST_RSYNC=hook_dir
    ( _domain_clone "$SRC7" "$DST7" ) >> "$LOG" 2>&1; rc=$?
    POST_RSYNC=""
    command chmod 700 "${WEB_ROOT}/${DST7}/private/gizli" 2>/dev/null
    assert_eq "$([[ $rc -ne 0 ]] && echo red || echo gecti)" "red" "[env*] hedefte taranamayan dizin => klon sıfır olmayan çıkış (listeleme hatası yutulmaz)"
    assert_not_contains "$(cat "$LOG")" "SUCCESS: Tamamlandı" "[env*] taranamayan dizin: başarı mesajı basılmadı"
else
    echo "  SKIP: kök kimlik (chmod 000 okumayı engellemez)"
fi

# ═══════════════════════════════════════════════════════════════
echo "== 4. F-B: APP_KEY / APP_SECRET / encryption.key aynen kalır, yalnız uyarı =="
# ═══════════════════════════════════════════════════════════════
SRC6=kaynak-k.test; DST6=hedef-k.test
mk_src "$SRC6"
KEYS_TXT=$'APP_KEY=base64:KaynakAppKeyTok1=\nAPP_SECRET=KaynakAppSecretTok2\nencryption.key = hex2bin:KaynakEncKeyTok3'
printf 'APP_NAME=Demo\n%s\nREDIS_PASSWORD=KaynakSirK1R\n' "$KEYS_TXT" > "${WEB_ROOT}/${SRC6}/shared/.env"
printf 'APP_NAME=Prod\n%s\n' "$KEYS_TXT" > "${WEB_ROOT}/${SRC6}/shared/.env.production"
reset_logs
( _domain_clone "$SRC6" "$DST6" ) >> "$LOG" 2>&1; rc=$?
assert_eq "$rc" "0" "anahtarlı kaynak: klon başarılı"
for f in .env .env.production; do
    c="$(cat "${WEB_ROOT}/${DST6}/shared/${f}")"
    assert_eq "$(grep -cFx 'APP_KEY=base64:KaynakAppKeyTok1=' <<< "$c" | tr -d ' ')" "1" "[yeşil] ${f}: APP_KEY AYNEN kaldı"
    assert_eq "$(grep -cFx 'APP_SECRET=KaynakAppSecretTok2' <<< "$c" | tr -d ' ')" "1" "[yeşil] ${f}: APP_SECRET AYNEN kaldı"
    assert_eq "$(grep -cFx 'encryption.key = hex2bin:KaynakEncKeyTok3' <<< "$c" | tr -d ' ')" "1" "[yeşil] ${f}: encryption.key AYNEN kaldı"
done
assert_not_contains "$(cat "${WEB_ROOT}/${DST6}/shared/.env")" "KaynakSirK1R" "aynı dosyada Redis kimliği yine temizlendi"
assert_contains "$(cat "$LOG")" "APP_KEY" "[F-B] klon sonunda anahtar uyarısı basıldı (APP_KEY anılır)"
assert_contains "$(cat "$LOG")" "yenile" "[F-B] uyarı: farklı sahipse anahtarı yenileyin"
assert_contains "$(cat "$LOG")" "şifrele" "[F-B] uyarı: yeniden şifreleyin"
assert_eq "$([[ "$(grep -ciE 'app_key|app_secret|encryption|anahtar' "$ACTLOG")" -ge 1 ]] && echo var || echo yok)" "var" "[F-B] uyarı log_action'a düştü"
for tok in KaynakAppKeyTok1 KaynakAppSecretTok2 KaynakEncKeyTok3; do
    assert_not_contains "$(cat "$LOG")" "$tok" "[yeşil] anahtar değeri '${tok}' stdout/stderr/uyarıda YOK"
    assert_not_contains "$(cat "$ACTLOG")" "$tok" "[yeşil] anahtar değeri '${tok}' log_action'da YOK"
done

command rm -rf "$WORK"
test_summary
