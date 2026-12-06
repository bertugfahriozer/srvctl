#!/bin/bash
# fix5 karar 1 (savunma katmanı) + karar 2: deploy, kök olarak depodan/kiracıdan gelen bağları izlemez.
#  F1 _deploy_run/_deploy_rollback/_deploy_prune_one: shared/ ya da releases/ bağ ya da dizin-değilse REDDEDİLİR, hiçbir şey yazılmaz/silinmez.
#  F2 _deploy_env_link: release/.env repodan gelen bağsa kök hedefi ezmez (cp --remove-destination); _deploy_run uçtan uca.
#  F3 _deploy_link_shared: release_dir ile hedefin üst dizini arasında bağ varsa (Symfony var -> /hedef) kök hedefe silme/yazma yapmaz.
#  F4 release kimliği deseni TEK KAYNAK: _DEPLOY_RELEASE_ID_RE, deploy'un ürettiği kimliği kabul eder, _deploy_is_release_id aynı sabiti kullanır.
# Kök yok: kimlik ayrımı tests/fix4_ident.sh (taklit komutlar); kök-yalnız hedef $ROOTONLY_DIR.
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SRVCTL_RATE_PROFILES="${REPO_ROOT}/conf/rate-profiles.conf"
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/fix5deploy.XXXXXX")"
WORK="$(cd "$WORK" && pwd -P)"
export WORK
export WEB_ROOT="${WORK}/www"
mkdir -p "$WEB_ROOT" "${WORK}/bin"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/lib.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/fix4_ident.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/core.sh"
# shellcheck disable=SC2329
log_action() { :; }
# shellcheck disable=SC2329
id() { return 0; }
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/deploy.sh"
DEPLOY_RUN_MIGRATIONS=false; DEPLOY_KEEP_RELEASES=5
# shellcheck disable=SC2329
_deploy_lock() { :; }
# shellcheck disable=SC2329
_derive_php() { printf '8.3'; }
# shellcheck disable=SC2329
_deploy_chroot_active() { return 0; }
# shellcheck disable=SC2329
_deploy_read_framework() { echo ci4; }
# shellcheck disable=SC2329
_deploy_framework_declared() { return 1; }
# shellcheck disable=SC2329
_deploy_read_meta() { :; }
# shellcheck disable=SC2329
_require_owned_or_warn() { return 0; }
# shellcheck disable=SC2329
_deploy_reload_fpm() { :; }
# shellcheck disable=SC2329
_deploy_health_gate() { echo 200; }
# shellcheck disable=SC2329
_deploy_health_ok() { return 0; }
# shellcheck disable=SC2329
_deploy_restart_workers() { :; }
# shellcheck disable=SC2329
_deploy_notify() { :; }
ident_setup
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/fix5_gnucp.sh"
cat > "${WORK}/bin/php8.3" <<'EOF'
#!/bin/bash
for a in "$@"; do
    case "$a" in
        --working-dir=*) /bin/mkdir -p "${a#--working-dir=}/vendor"; : > "${a#--working-dir=}/vendor/autoload.php" ;;
    esac
done
exit 0
EOF
/bin/chmod +x "${WORK}/bin/php8.3"
export PATH="${WORK}/bin:${PATH}"
RID1=20260101_000001; RID2=20260102_000002

# shellcheck disable=SC2329
_mkrun() { # alan [shared|releases ...: atlanacak dizinler] => kök-yalnız alan dizini + deploy iskeleti
    local b="${WEB_ROOT}/$1"
    mkdir -p "$b" "${b}/tmp" "${b}/public_html"
    [[ " ${*:2} " == *" releases "* ]] || mkdir -p "${b}/releases"
    [[ " ${*:2} " == *" shared "* ]] || mkdir -p "${b}/shared"
    command chmod 755 "$b"
    printf 'https://example.invalid/r.git\n' > "${b}/.deploy-repo"
}
# shellcheck disable=SC2329
_run() { # alan => çıkış kodu (çıktı .cikti)
    ident_reset
    ( set +u; _deploy_run "$1" --dry-run ) > "${WORK}/.cikti" 2>&1 <<< "https://example.invalid/r.git"
    echo $?
}
# shellcheck disable=SC2329
_ge1() { [[ "$1" -ge 1 ]] && echo var || echo yok; }

echo "== F1 _deploy_run: shared/ ya da releases/ bağ/dizin-değil => REDDEDİLİR, hiçbir şey yazılmaz =="
mkdir -p "${ROOTONLY_DIR}/dest1/releases/${RID1}" "${ROOTONLY_DIR}/dest1/shared"
: > "${ROOTONLY_DIR}/dest1/shared/.env"
# shellcheck disable=SC2329
_gate_run() { # etiket alan bozuk-ad
    local label="$1" d="$2" leaf="$3" before after rc out n0
    before="$(find "${WEB_ROOT}/${d}/" | sort)"; n0="$(tree_count "$ROOTONLY_DIR")"
    rc="$(_run "$d")"
    after="$(find "${WEB_ROOT}/${d}/" | sort)"
    out="$(cat "${WORK}/.cikti")"
    assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "${label}: deploy sıfır olmayan çıkış"
    assert_eq "$(ident_n ROOT git "")" "0" "${label}: git clone çağrılmadı"
    assert_eq "$([[ "$after" == "$before" ]] && echo ayni || echo degisti)" "ayni" "${label}: alan dizininde hiçbir şey oluşmadı"
    assert_eq "$(tree_count "$ROOTONLY_DIR")" "$n0" "${label}: bağın hedefine hiçbir şey yazılmadı"
    assert_contains "$out" "REDDEDİLDİ" "${label}: ileti 'REDDEDİLDİ'"
    assert_contains "$out" "${leaf}/" "${label}: ileti bozuk adı (${leaf}) söyler"
}
_mkrun f1a.test shared
ln -s "${ROOTONLY_DIR}/dest1/shared" "${WEB_ROOT}/f1a.test/shared"
_gate_run "shared -> başka/shared" f1a.test shared
_mkrun f1b.test releases
ln -s "${ROOTONLY_DIR}/dest1/releases" "${WEB_ROOT}/f1b.test/releases"
_gate_run "releases -> başka" f1b.test releases
_mkrun f1c.test shared
: > "${WEB_ROOT}/f1c.test/shared"
_gate_run "shared düz dosya" f1c.test shared
_mkrun f1d.test shared
ln -s "${WORK}/yok-hedef" "${WEB_ROOT}/f1d.test/shared"
_gate_run "shared sarkan bağ" f1d.test shared
echo "-- yeşil: shared/releases gerçek dizin (ya da yok) => deploy sürer"
_mkrun f1p.test
rc="$(_run f1p.test)"
assert_eq "$rc" "0" "bağsız alan: dry-run deploy başarılı"
assert_eq "$(ident_n ROOT git "clone")" "1" "git clone çalıştı"
_mkrun f1q.test shared releases
rc="$(_run f1q.test)"
assert_eq "$rc" "0" "shared/releases hiç yok (ilk deploy): dry-run deploy başarılı"

echo "== F1 _deploy_rollback: shared/releases bağ => REDDEDİLİR, bağ anahtarlanmaz =="
CALLS="${WORK}/calls.log"; : > "$CALLS"
# shellcheck disable=SC2329
_deploy_link_current() { echo "link $*" >> "$CALLS"; }
# shellcheck disable=SC2329
_mkrb() { # alan => iki release + public_html
    _mkrun "$1"
    mkdir -p "${WEB_ROOT}/$1/releases/${RID1}/public" "${WEB_ROOT}/$1/releases/${RID2}/public"
    command rm -rf "${WEB_ROOT}/$1/public_html"
    ln -s "releases/${RID2}/public" "${WEB_ROOT}/$1/public_html"
}
_mkrb rb1.test
command rm -rf "${WEB_ROOT}/rb1.test/shared"; ln -s "${ROOTONLY_DIR}/dest1/shared" "${WEB_ROOT}/rb1.test/shared"
: > "$CALLS"; ident_reset
out="$( ( _deploy_rollback rb1.test ) 2>&1 )"; rc=$?
assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "shared bağı: rollback sıfır olmayan çıkış"
assert_eq "$(cat "$CALLS")" "" "shared bağı: bağ anahtarlama çağrılmadı"
assert_contains "$out" "REDDEDİLDİ" "shared bağı: ileti 'REDDEDİLDİ'"
_mkrb rb2.test
mv "${WEB_ROOT}/rb2.test/releases" "${WORK}/rb2-releases"; ln -s "${WORK}/rb2-releases" "${WEB_ROOT}/rb2.test/releases"
: > "$CALLS"; ident_reset
out="$( ( _deploy_rollback rb2.test ) 2>&1 )"; rc=$?
assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "releases bağı: rollback sıfır olmayan çıkış"
assert_eq "$(cat "$CALLS")" "" "releases bağı: bağ anahtarlama çağrılmadı"
assert_contains "$out" "REDDEDİLDİ" "releases bağı: ileti 'REDDEDİLDİ'"
_mkrb rb3.test
: > "$CALLS"
( _deploy_rollback rb3.test ) > /dev/null 2>&1; rc=$?
assert_eq "$rc" "0" "YEŞİL: bağsız alanda rollback sürer"

echo "== F1 _deploy_prune_one: shared/releases bağ => apply REDDEDİLİR, hiçbir release silinmez =="
# shellcheck disable=SC2329
_mkpr() { # alan
    _mkrun "$1"
    local i
    for i in 1 2 3 4 5 6; do mkdir -p "${WEB_ROOT}/$1/releases/2026010${i}_00000${i}/public"; done
    command rm -rf "${WEB_ROOT}/$1/public_html"
    ln -s "releases/20260106_000006/public" "${WEB_ROOT}/$1/public_html"
}
_mkpr pr1.test
command rm -rf "${WEB_ROOT}/pr1.test/shared"; ln -s "${ROOTONLY_DIR}/dest1/shared" "${WEB_ROOT}/pr1.test/shared"
ident_reset
out="$( _deploy_prune_one pr1.test 2 apply false 2>&1 )"
assert_eq "$(find "${WEB_ROOT}/pr1.test/releases" -mindepth 1 -maxdepth 1 -type d | wc -l | tr -d ' ')" "6" "shared bağı: hiçbir release silinmedi"
assert_contains "$out" "REDDEDİLDİ" "shared bağı: ileti 'REDDEDİLDİ'"
_mkpr pr2.test
( _deploy_prune_one pr2.test 2 apply false ) > /dev/null 2>&1
assert_eq "$(find "${WEB_ROOT}/pr2.test/releases" -mindepth 1 -maxdepth 1 -type d | wc -l | tr -d ' ')" "2" "YEŞİL: bağsız alanda prune keep=2 siler"

echo "== F2 _deploy_env_link: release/.env repodan gelen bağsa kök hedefi ezmez =="
b="${WEB_ROOT}/e1.test"; mkdir -p "${b}/shared" "${b}/releases/${RID1}"
printf 'APP_X=1\n' > "${b}/shared/.env"
printf 'KOK-HEDEF-ORIJINAL\n' > "${ROOTONLY_DIR}/hedef-env"
ln -s "${ROOTONLY_DIR}/hedef-env" "${b}/releases/${RID1}/.env"
ident_reset
( _deploy_env_link "${b}/shared" "${b}/releases/${RID1}" ) > /dev/null 2>&1; rc=$?
assert_eq "$(cat "${ROOTONLY_DIR}/hedef-env")" "KOK-HEDEF-ORIJINAL" "bağın hedefi ezilmedi"
assert_eq "$([[ -L "${b}/releases/${RID1}/.env" ]] && echo bag || echo dosya)" "dosya" "release/.env artık düz dosya (bağ değiştirildi)"
assert_eq "$(cat "${b}/releases/${RID1}/.env")" "APP_X=1" "release/.env shared/.env içeriğini taşıyor"
assert_eq "$rc" "0" "kopya başarılı"
echo "-- depo '.env -> DİZİN' bağı getirir (GNU cp -T'siz hedefi dizin sayıp içine yazar): kurban dizinin .env'i ezilmez"
mkdir -p "${b}/releases/${RID2}" "${ROOTONLY_DIR}/kurban-dizin"
printf 'KURBAN-ORIJINAL\n' > "${ROOTONLY_DIR}/kurban-dizin/.env"
ln -s "${ROOTONLY_DIR}/kurban-dizin" "${b}/releases/${RID2}/.env"
ident_reset
( _deploy_env_link "${b}/shared" "${b}/releases/${RID2}" ) > /dev/null 2>&1; rc=$?
assert_eq "$(cat "${ROOTONLY_DIR}/kurban-dizin/.env")" "KURBAN-ORIJINAL" "kurban dizindeki .env ezilmedi"
assert_eq "$([[ -L "${b}/releases/${RID2}/.env" ]] && echo bag || echo dosya)" "dosya" "release/.env düz dosya oldu (bağ kaldı değil)"
assert_eq "$(cat "${b}/releases/${RID2}/.env")" "APP_X=1" "release/.env shared/.env içeriğini taşıyor"
assert_eq "$rc" "0" "kopya başarılı (dizin bağı)"
echo "-- uçtan uca: depo '.env -> kök hedef' bağı getirir; deploy hedefi ezmez"
cat > "${IDENT_STUBS}/git" <<'EOF'
#!/bin/bash
. "${IDENT_STUBS}/_ortak"
_log git "$@"
[[ "${1:-}" == clone ]] || exit 0
dest="${!#}"
/bin/mkdir -p "${dest}/public" "${dest}/writable/cache"
: > "${dest}/spark"; : > "${dest}/public/index.php"
/bin/ln -s "${HEDEF_ENV}" "${dest}/.env"
EOF
/bin/chmod +x "${IDENT_STUBS}/git"
_mkrun e2.test
printf 'APP_Y=2\n' > "${WEB_ROOT}/e2.test/shared/.env"
printf 'KOK-HEDEF-E2\n' > "${ROOTONLY_DIR}/hedef-e2"
export HEDEF_ENV="${ROOTONLY_DIR}/hedef-e2"
rc="$(_run e2.test)"
assert_eq "$rc" "0" "dry-run deploy tamamlandı"
assert_eq "$(cat "${ROOTONLY_DIR}/hedef-e2")" "KOK-HEDEF-E2" "kök hedef dosya ezilmedi"
_mkrun e3.test
printf 'APP_Z=3\n' > "${WEB_ROOT}/e3.test/shared/.env"
mkdir -p "${ROOTONLY_DIR}/kurban-e3"; printf 'KURBAN-E3\n' > "${ROOTONLY_DIR}/kurban-e3/.env"
export HEDEF_ENV="${ROOTONLY_DIR}/kurban-e3"
rc="$(_run e3.test)"
assert_eq "$rc" "0" "dizin bağlı depo: dry-run deploy tamamlandı"
assert_eq "$(cat "${ROOTONLY_DIR}/kurban-e3/.env")" "KURBAN-E3" "dizin bağlı depo: kurban dizindeki .env ezilmedi"

echo "== F3 _deploy_link_shared: üst bileşen bağ => kök hedefe silme/yazma yok =="
rid="${RID1}"
b="${WEB_ROOT}/s1.test"; mkdir -p "${b}/shared/var-log" "${b}/releases/${rid}"
: > "${b}/shared/var-log/s.log"
mkdir -p "${ROOTONLY_DIR}/vv/log"; : > "${ROOTONLY_DIR}/vv/log/dev.log"; : > "${ROOTONLY_DIR}/vv/keep.txt"
ln -s "${ROOTONLY_DIR}/vv" "${b}/releases/${rid}/var"
n0="$(tree_count "$ROOTONLY_DIR")"
ident_reset
( _deploy_link_shared "${b}/releases/${rid}" "${b}/shared" var/log var-log web_x ) > /dev/null 2>&1; rc=$?
assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "üst bileşen bağı: reddedildi"
assert_eq "$(tree_count "$ROOTONLY_DIR")" "$n0" "bağın hedefindeki dosya/dizinler duruyor"
assert_eq "$([[ -f "${ROOTONLY_DIR}/vv/log/dev.log" ]] && echo var || echo yok)" "var" "hedefteki var/log/dev.log duruyor"
assert_eq "$(ident_n ROOT rm "var/log")" "0" "kök var/log yoluna rm çağırmadı"
assert_eq "$([[ -L "${ROOTONLY_DIR}/vv/log" ]] && echo bag || echo dizin)" "dizin" "hedefteki var/log bağa çevrilmedi"
echo "-- yeşil: bağsız var/ ile Symfony paylaşımı sürer"
b="${WEB_ROOT}/s2.test"; mkdir -p "${b}/shared/var-log" "${b}/releases/${rid}/var/log"
: > "${b}/releases/${rid}/var/log/x.log"
ident_reset
( _deploy_link_shared "${b}/releases/${rid}" "${b}/shared" var/log var-log web_x ) > /dev/null 2>&1; rc=$?
assert_eq "$rc" "0" "başarılı"
assert_eq "$(readlink "${b}/releases/${rid}/var/log")" "../../../shared/var-log" "release/var/log shared'e bağlandı"
echo "-- yeşil: tek bileşenli yol (writable) bağsız"
b="${WEB_ROOT}/s3.test"; mkdir -p "${b}/shared/writable" "${b}/releases/${rid}/writable"
ident_reset
( _deploy_link_shared "${b}/releases/${rid}" "${b}/shared" writable writable web_x ) > /dev/null 2>&1; rc=$?
assert_eq "$rc" "0" "başarılı"

echo "== F4 release kimliği deseni: tek kaynak =="
assert_eq "$(_ge1 "${#_DEPLOY_RELEASE_ID_RE}")" "var" "_DEPLOY_RELEASE_ID_RE tanımlı"
ok=0
for _ in 1 2 3 4 5 6 7 8; do
    gid="$(date +%Y%m%d_%H%M%S)_$(_deploy_rand_suffix)"
    [[ "$gid" =~ $_DEPLOY_RELEASE_ID_RE ]] && ok=$((ok + 1))
done
assert_eq "$ok" "8" "deploy'un ürettiği 8 kimlik de sabite uyuyor"
neg=0
for bad in "../x" "${RID1}/.." "abc" "20260101_00000" "20260101_000001_zzzzzz" "20260101_000001_abc" "x20260101_000001" "20260101_000001 "; do
    [[ "$bad" =~ $_DEPLOY_RELEASE_ID_RE ]] || neg=$((neg + 1))
done
assert_eq "$neg" "8" "sahte/biçimsiz 8 kimlik sabite UYMUYOR"
assert_eq "$(_deploy_is_release_id "$RID1" && echo kabul || echo ret)" "kabul" "_deploy_is_release_id geçerli kimliği kabul eder"
assert_eq "$(_deploy_is_release_id "../x" && echo kabul || echo ret)" "ret" "_deploy_is_release_id sahte kimliği reddeder"
ro="$(readonly -p 2>/dev/null | grep -c '_DEPLOY_RELEASE_ID_RE')"
assert_eq "$(_ge1 "$ro")" "var" "sabit salt-okunur"

command rm -rf "$WORK"
test_summary
