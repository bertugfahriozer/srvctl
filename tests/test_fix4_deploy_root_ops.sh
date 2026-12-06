#!/bin/bash
# fix4 karar 5 (B3..B9): deploy, kök olarak kiracının yazabildiği yolları izlemez/oralara yazmaz.
#  B3/B4 _deploy_build laravel/symfony cache silmesi W kimliğiyle, bağ üzerinden kök silmez.
#  B5    _deploy_link_shared kopyası (denetim sonrası hedef bağ takası) kök-yalnız yola yazmaz.
#  B6    shared/<alt> 'chmod -R': önce chown -Rh, sonra W kimliği; kök bağ üzerinden chmod -R yapmaz.
#  B7    _deploy_env_link: shared/.env bağa dönerse kök-dosya içeriği release/.env'e kopyalanmaz.
#  B8    _deploy_composer_install: composer_home mkdir/mktemp W kimliğiyle, bağ üzerinden kök yazmaz.
#  B9    _deploy_run/_deploy_rollback/_deploy_prune_one: alan dizini kök-yalnız değilse REDDEDİLİR, hiçbir şey yapılmaz.
# Kök yok: kimlik ayrımı tests/fix4_ident.sh (taklit rm/cp/mv/mkdir/mktemp/chmod/chown/ln/touch/runuser/git);
# "kök-yalnız" = sahibi root ya da çalıştıran kullanıcı; kiracı sahipliği _stat_owner taklidiyle.
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SRVCTL_RATE_PROFILES="${REPO_ROOT}/conf/rate-profiles.conf"
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/fix4deploy.XXXXXX")"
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
FAKE_W_BASE=""; FAKE_W_SNAME=""
CALLS="${WORK}/calls.log"; : > "$CALLS"
# shellcheck disable=SC2329
log_action() { :; }
# shellcheck disable=SC2329
id() { return 0; }
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/deploy.sh"
DEPLOY_RUN_MIGRATIONS=false; DEPLOY_KEEP_RELEASES=5
_real_stat_owner() { stat -c '%U' "$1" 2>/dev/null || stat -f '%Su' "$1"; }
# shellcheck disable=SC2329
_stat_owner() { [[ -n "$FAKE_W_BASE" && "$1" == "$FAKE_W_BASE" ]] && { printf 'web_%s\n' "$FAKE_W_SNAME"; return 0; }; _real_stat_owner "$1"; }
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
printf '#!/usr/bin/env php\n' > "${WORK}/bin/composer"
/bin/chmod +x "${WORK}/bin/php8.3" "${WORK}/bin/composer"
export PATH="${WORK}/bin:${PATH}"
FAKE_PHP="${WORK}/bin/php8.3"
RID1=20260101_000001; RID2=20260102_000002

# shellcheck disable=SC2329
_kurban() { # ad => ROOTONLY altında <ad>/cache/{b.php,index.php,sub/y.php}
    mkdir -p "${ROOTONLY_DIR}/$1/cache/sub"
    : > "${ROOTONLY_DIR}/$1/cache/b.php"; : > "${ROOTONLY_DIR}/$1/cache/index.php"; : > "${ROOTONLY_DIR}/$1/cache/sub/y.php"
}
# shellcheck disable=SC2329
_ge1() { [[ "$1" -ge 1 ]] && echo var || echo yok; }

echo "== B3 laravel: bootstrap bağı kök-yalnız dizine => kök bağ üzerinden silmez =="
rel="${WEB_ROOT}/b3a.test/releases/${RID1}"; mkdir -p "$rel"; : > "${rel}/artisan"
_kurban bs3a
ln -s "${ROOTONLY_DIR}/bs3a" "${rel}/bootstrap"
n0="$(tree_count "$ROOTONLY_DIR")"
ident_reset
( _deploy_build laravel "$rel" web_x "$FAKE_PHP" true ) > /dev/null 2>&1
assert_eq "$(tree_count "$ROOTONLY_DIR")" "$n0" "bağın hedefindeki dosyalar duruyor (ata bağı)"
assert_eq "$(ident_n ROOT rm "bootstrap/cache")" "0" "kök, bootstrap/cache yoluna rm çağırmadı (ata bağı)"
rel="${WEB_ROOT}/b3b.test/releases/${RID1}"; mkdir -p "${rel}/bootstrap"; : > "${rel}/artisan"
_kurban cache3b
ln -s "${ROOTONLY_DIR}/cache3b/cache" "${rel}/bootstrap/cache"
n0="$(tree_count "$ROOTONLY_DIR")"
ident_reset
( _deploy_build laravel "$rel" web_x "$FAKE_PHP" true ) > /dev/null 2>&1
assert_eq "$(tree_count "$ROOTONLY_DIR")" "$n0" "bağın hedefindeki dosyalar duruyor (yaprak bağı)"
assert_eq "$(ident_n ROOT rm "bootstrap/cache")" "0" "kök rm çağırmadı (yaprak bağı)"
echo "-- yeşil: bağsız release'de temizlik W kimliğiyle sürer"
rel="${WEB_ROOT}/b3p.test/releases/${RID1}"; mkdir -p "${rel}/bootstrap/cache"; : > "${rel}/artisan"
: > "${rel}/bootstrap/cache/a.php"; : > "${rel}/bootstrap/cache/b.php"; : > "${rel}/bootstrap/cache/keep.txt"
ident_reset
( _deploy_build laravel "$rel" web_x "$FAKE_PHP" true ) > /dev/null 2>&1
assert_eq "$(find "${rel}/bootstrap/cache" -name '*.php' | wc -l | tr -d ' ')" "0" "bootstrap/cache/*.php silindi"
assert_eq "$([[ -f "${rel}/bootstrap/cache/keep.txt" ]] && echo var || echo yok)" "var" "php olmayan dosya durur"
assert_eq "$(_ge1 "$(ident_n W rm "bootstrap/cache")")" "var" "silme W kimliğiyle"
assert_eq "$(ident_n ROOT rm "bootstrap/cache")" "0" "kök silmedi"

echo "== B4 symfony: var/cache/prod bağı kök-yalnız dizine => kök bağ üzerinden silmez =="
rel="${WEB_ROOT}/b4a.test/releases/${RID1}"; mkdir -p "${rel}/bin"; : > "${rel}/bin/console"
mkdir -p "${ROOTONLY_DIR}/v4a/cache/prod/sub"; : > "${ROOTONLY_DIR}/v4a/cache/prod/x.php"; : > "${ROOTONLY_DIR}/v4a/cache/prod/sub/y.php"
ln -s "${ROOTONLY_DIR}/v4a" "${rel}/var"
n0="$(tree_count "$ROOTONLY_DIR")"
ident_reset
( _deploy_build symfony "$rel" web_x "$FAKE_PHP" true ) > /dev/null 2>&1
assert_eq "$(tree_count "$ROOTONLY_DIR")" "$n0" "bağın hedefindeki dosya/dizinler duruyor (ata bağı)"
assert_eq "$(ident_n ROOT rm "var/cache/prod")" "0" "kök, var/cache/prod yoluna rm çağırmadı (ata bağı)"
rel="${WEB_ROOT}/b4b.test/releases/${RID1}"; mkdir -p "${rel}/bin" "${rel}/var/cache"; : > "${rel}/bin/console"
mkdir -p "${ROOTONLY_DIR}/p4b/sub"; : > "${ROOTONLY_DIR}/p4b/x.php"; : > "${ROOTONLY_DIR}/p4b/sub/y.php"
ln -s "${ROOTONLY_DIR}/p4b" "${rel}/var/cache/prod"
n0="$(tree_count "$ROOTONLY_DIR")"
ident_reset
( _deploy_build symfony "$rel" web_x "$FAKE_PHP" true ) > /dev/null 2>&1
assert_eq "$(tree_count "$ROOTONLY_DIR")" "$n0" "bağın hedefindeki dosya/dizinler duruyor (yaprak bağı)"
assert_eq "$(ident_n ROOT rm "var/cache/prod")" "0" "kök rm çağırmadı (yaprak bağı)"
echo "-- yeşil: bağsız release'de temizlik W kimliğiyle sürer"
rel="${WEB_ROOT}/b4p.test/releases/${RID1}"; mkdir -p "${rel}/bin" "${rel}/var/cache/prod/sub"; : > "${rel}/bin/console"
: > "${rel}/var/cache/prod/x.php"; : > "${rel}/var/cache/prod/sub/y.php"
ident_reset
( _deploy_build symfony "$rel" web_x "$FAKE_PHP" true ) > /dev/null 2>&1
assert_eq "$(find "${rel}/var/cache/prod" -mindepth 1 | wc -l | tr -d ' ')" "0" "var/cache/prod/* silindi"
assert_eq "$([[ -d "${rel}/var/cache/prod" ]] && echo var || echo yok)" "var" "prod dizininin kendisi durur"
assert_eq "$(_ge1 "$(ident_n W rm "var/cache/prod")")" "var" "silme W kimliğiyle"
assert_eq "$(ident_n ROOT rm "var/cache/prod")" "0" "kök silmedi"

echo "== B5 _deploy_link_shared: denetimden sonra shared/<alt> bağa dönerse kök-yalnız dizine yazılmaz =="
b5="${WEB_ROOT}/b5.test"; mkdir -p "${b5}/shared" "${b5}/releases/${RID1}/writable/cache"
: > "${b5}/releases/${RID1}/writable/cache/x.txt"
mkdir -p "${ROOTONLY_DIR}/dest5"
n0="$(tree_count "$ROOTONLY_DIR")"
ident_reset
export SWAP_ON=cp SWAP_PATH="${b5}/shared/writable" SWAP_TO="${ROOTONLY_DIR}/dest5"
( _deploy_link_shared "${b5}/releases/${RID1}" "${b5}/shared" writable writable web_x ) > /dev/null 2>&1
assert_eq "$(tree_count "$ROOTONLY_DIR")" "$n0" "kök-yalnız hedef dizine hiçbir şey kopyalanmadı"
echo "-- yeşil: yarışsız ilk deploy kopyası sürer"
b5="${WEB_ROOT}/b5p.test"; mkdir -p "${b5}/shared" "${b5}/releases/${RID1}/writable/cache"
: > "${b5}/releases/${RID1}/writable/cache/x.txt"
ident_reset
( _deploy_link_shared "${b5}/releases/${RID1}" "${b5}/shared" writable writable web_x ) > /dev/null 2>&1; rc=$?
assert_eq "$rc" "0" "başarılı"
assert_eq "$([[ -f "${b5}/shared/writable/cache/x.txt" ]] && echo var || echo yok)" "var" "içerik shared'e kopyalandı"
assert_eq "$(readlink "${b5}/releases/${RID1}/writable")" "../../shared/writable" "release/writable shared'e bağlandı"
echo "-- shared/<alt> baştan sembolik bağ: reddedilir, hedefe dokunulmaz (mevcut davranış)"
b5="${WEB_ROOT}/b5l.test"; mkdir -p "${b5}/shared" "${b5}/releases/${RID1}/writable"
ln -s "${ROOTONLY_DIR}/dest5" "${b5}/shared/writable"
n0="$(tree_count "$ROOTONLY_DIR")"
( _deploy_link_shared "${b5}/releases/${RID1}" "${b5}/shared" writable writable web_x ) > /dev/null 2>&1; rc=$?
assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "bağlı shared/<alt> reddedildi"
assert_eq "$(tree_count "$ROOTONLY_DIR")" "$n0" "hedefe dokunulmadı"

echo "== B7 _deploy_env_link: shared/.env denetimden sonra bağa dönerse kök-dosya içeriği kopyalanmaz =="
b7="${WEB_ROOT}/b7.test"; mkdir -p "${b7}/shared" "${b7}/releases/${RID1}"
printf 'APP_X=1\n' > "${b7}/shared/.env"
printf 'SIR-DEGER-7\n' > "${ROOTONLY_DIR}/secret7"
ident_reset
export SWAP_ON=cp SWAP_PATH="${b7}/shared/.env" SWAP_TO="${ROOTONLY_DIR}/secret7"
( _deploy_env_link "${b7}/shared" "${b7}/releases/${RID1}" ) > /dev/null 2>&1
if [[ -f "${b7}/releases/${RID1}/.env" && ! -L "${b7}/releases/${RID1}/.env" ]]; then
    leak="$(grep -c 'SIR-DEGER-7' "${b7}/releases/${RID1}/.env")"
else
    leak=0
fi
assert_eq "$leak" "0" "release/.env düz dosya olarak kök-dosya içeriğini taşımıyor"
echo "-- yeşil: bağsız shared/.env kopyalanır"
b7="${WEB_ROOT}/b7p.test"; mkdir -p "${b7}/shared" "${b7}/releases/${RID1}"
printf 'APP_X=1\n' > "${b7}/shared/.env"
ident_reset
( _deploy_env_link "${b7}/shared" "${b7}/releases/${RID1}" ) > /dev/null 2>&1; rc=$?
assert_eq "$rc" "0" "başarılı"
assert_eq "$(cat "${b7}/releases/${RID1}/.env")" "APP_X=1" "içerik kopyalandı"
assert_eq "$([[ -L "${b7}/releases/${RID1}/.env" ]] && echo bag || echo dosya)" "dosya" "release/.env düz dosya"

echo "== B8 _deploy_composer_install: composer_home mkdir/mktemp W kimliğiyle, bağ üzerinden kök yazmaz =="
b8="${WEB_ROOT}/c8.test"; mkdir -p "${b8}/tmp" "${b8}/releases/${RID1}"
printf '{"name":"x/y"}\n' > "${b8}/releases/${RID1}/composer.json"
mkdir -p "${ROOTONLY_DIR}/home8"
ln -s "${ROOTONLY_DIR}/home8" "${b8}/tmp/composer"
n0="$(tree_count "$ROOTONLY_DIR")"
ident_reset
( _deploy_composer_install "${b8}/releases/${RID1}" web_x "$FAKE_PHP" 8.3 c8.test "${b8}/tmp/composer" "" ) > /dev/null 2>&1
assert_eq "$(tree_count "$ROOTONLY_DIR")" "$n0" "bağlı composer_home: kök-yalnız hedefe cache/log/shim yazılmadı"
assert_eq "$(ident_n ROOT mkdir "composer")" "0" "kök composer_home altında mkdir çağırmadı"
assert_eq "$(ident_n ROOT mktemp "composer")" "0" "kök composer_home altında mktemp çağırmadı"
echo "-- yeşil: bağsız composer_home"
b8="${WEB_ROOT}/c8p.test"; mkdir -p "${b8}/tmp" "${b8}/releases/${RID1}"
printf '{"name":"x/y"}\n' > "${b8}/releases/${RID1}/composer.json"
ident_reset
( _deploy_composer_install "${b8}/releases/${RID1}" web_x "$FAKE_PHP" 8.3 c8p.test "${b8}/tmp/composer" "" ) > /dev/null 2>&1; rc=$?
assert_eq "$rc" "0" "composer install başarılı"
assert_eq "$([[ -d "${b8}/tmp/composer/cache" ]] && echo var || echo yok)" "var" "composer_home/cache oluştu"
assert_eq "$(find "${b8}/tmp/composer" -name '.composer-log.*' | wc -l | tr -d ' ')" "0" "geçici composer günlüğü kalmadı"
assert_eq "$(_ge1 "$(ident_n W mkdir "composer/cache")")" "var" "composer_home/cache W kimliğiyle açıldı"
assert_eq "$(_ge1 "$(ident_n W mktemp ".composer-log")")" "var" "geçici günlük W kimliğiyle açıldı"
assert_eq "$(ident_n ROOT mkdir "composer")" "0" "kök mkdir çağırmadı"
assert_eq "$(ident_n ROOT mktemp "composer")" "0" "kök mktemp çağırmadı"

# ── _deploy_run: tam akış (--dry-run) ──
# shellcheck disable=SC2329
_mkrun() { # alan => kök-yalnız alan dizini + deploy iskeleti (.deploy-repo ile)
    local b="${WEB_ROOT}/$1"
    mkdir -p "${b}/releases" "${b}/shared" "${b}/tmp" "${b}/public_html"
    command chmod 755 "$b"
    printf 'https://example.invalid/r.git\n' > "${b}/.deploy-repo"
}
# shellcheck disable=SC2329
_run() { # alan => çıkış kodu (çıktı .cikti)
    ident_reset
    ( set +u; _deploy_run "$1" --dry-run ) > "${WORK}/.cikti" 2>&1 <<< "https://example.invalid/r.git"
    echo $?
}

echo "== B6 _deploy_run: shared/<alt> 'chmod -R' önce chown -Rh, sonra W kimliği =="
_mkrun r1.test
mkdir -p "${WEB_ROOT}/r1.test/shared/writable"; : > "${WEB_ROOT}/r1.test/shared/writable/f.txt"
rc="$(_run r1.test)"
assert_eq "$rc" "0" "kök-yalnız alan dizininde dry-run deploy başarılı (kapı meşru akışı kesmedi)"
assert_eq "$(ident_n ROOT git "clone")" "1" "git clone çalıştı"
assert_eq "$(_ge1 "$(ident_n ROOT runuser "-u web_r1_test --")")" "var" "build adımları web_r1_test (W) kimliğiyle"
b="${WEB_ROOT}/r1.test"
l_chown="$(ident_line ROOT chown "-Rh web_r1_test:web_r1_test ${b}/shared/writable")"
l_chmod="$(ident_line W chmod "-R 770 ${b}/shared/writable")"
assert_eq "$(_ge1 "$l_chown")" "var" "shared/writable üzerinde chown -Rh çağrıldı"
assert_eq "$(_ge1 "$l_chmod")" "var" "chmod -R 770 W kimliğiyle çağrıldı"
assert_eq "$([[ "$l_chown" -ge 1 && "$l_chown" -lt "$l_chmod" ]] && echo once || echo sonra)" "once" "chown -Rh, chmod -R'den ÖNCE"
assert_eq "$(ident_n ROOT chmod "-R 770")" "0" "kök chmod -R 770 çağırmadı"
assert_eq "$(_stat_mode "${b}/shared/writable")" "770" "shared/writable modu 770"
echo "-- shared/<alt> denetimden sonra bağa döndü (kök-yalnız dizine): kök chmod -R ile izlemez"
_mkrun r2.test
mkdir -p "${ROOTONLY_DIR}/w6"; : > "${ROOTONLY_DIR}/w6/f.txt"
command chmod 755 "${ROOTONLY_DIR}/w6"; command chmod 644 "${ROOTONLY_DIR}/w6/f.txt"
ln -s "${ROOTONLY_DIR}/w6" "${WEB_ROOT}/r2.test/shared/writable"
_orig_assert="$(declare -f _deploy_assert_safe_shared)"
# shellcheck disable=SC2329
_deploy_assert_safe_shared() { return 0; }
_run r2.test > /dev/null
eval "$_orig_assert"
assert_eq "$(_stat_mode "${ROOTONLY_DIR}/w6")" "755" "bağın hedef dizininin modu değişmedi"
assert_eq "$(_stat_mode "${ROOTONLY_DIR}/w6/f.txt")" "644" "bağın hedefindeki dosyanın modu değişmedi"
assert_eq "$(ident_n ROOT chmod "-R 770")" "0" "kök chmod -R 770 çağırmadı"

echo "== B9 _deploy_run: alan dizini kök-yalnız değil => REDDEDİLİR, hiçbir şey yapılmaz =="
# shellcheck disable=SC2329
_gate_run() { # etiket alan
    local label="$1" d="$2" before after rc out
    before="$(find "${WEB_ROOT}/${d}/" | sort)"
    rc="$(_run "$d")"
    after="$(find "${WEB_ROOT}/${d}/" | sort)"
    out="$(cat "${WORK}/.cikti")"
    assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "${label}: deploy sıfır olmayan çıkış"
    assert_eq "$(ident_n ROOT git "")" "0" "${label}: git clone çağrılmadı"
    assert_eq "$([[ "$after" == "$before" ]] && echo ayni || echo degisti)" "ayni" "${label}: alan dizininde hiçbir dosya/dizin oluşmadı (releases/, .deploy-repo, shared, vb.)"
    assert_contains "$out" "REDDEDİLDİ" "${label}: ileti 'REDDEDİLDİ'"
    assert_contains "$out" "harden-fs" "${label}: ileti harden-fs'e yönlendirir"
    assert_contains "$out" "$d" "${label}: ileti alan adını söyler"
}
_mkrun g1.test
FAKE_W_BASE="${WEB_ROOT}/g1.test"; FAKE_W_SNAME="g1_test"
_gate_run "W sahipli alan dizini" g1.test
FAKE_W_BASE=""
_mkrun g775.test; command chmod 775 "${WEB_ROOT}/g775.test"
_gate_run "mod 775" g775.test
mkdir -p "${WEB_ROOT}/g2.test"; command chmod 755 "${WEB_ROOT}/g2.test"
FAKE_W_BASE="${WEB_ROOT}/g2.test"; FAKE_W_SNAME="g2_test"
_gate_run ".deploy-repo yok (W sahipli): kök .deploy-repo yazmaz" g2.test
assert_eq "$([[ -e "${WEB_ROOT}/g2.test/.deploy-repo" || -L "${WEB_ROOT}/g2.test/.deploy-repo" ]] && echo var || echo yok)" "yok" ".deploy-repo oluşturulmadı"
FAKE_W_BASE=""
mkdir -p "${WEB_ROOT}/g3.test"; command chmod 755 "${WEB_ROOT}/g3.test"
mkdir -p "${ROOTONLY_DIR}/rp3"
ln -s "${ROOTONLY_DIR}/rp3/hedef" "${WEB_ROOT}/g3.test/.deploy-repo"
FAKE_W_BASE="${WEB_ROOT}/g3.test"; FAKE_W_SNAME="g3_test"
n0="$(tree_count "$ROOTONLY_DIR")"
_gate_run "sarkan .deploy-repo bağı (W sahipli)" g3.test
assert_eq "$(tree_count "$ROOTONLY_DIR")" "$n0" "bağın hedef dizinine hiçbir şey yazılmadı"
FAKE_W_BASE=""
mkdir -p "${WORK}/bag-hedef"
_mkrun bagdizin; command rm -rf "${WORK}/bag-hedef"; mv "${WEB_ROOT}/bagdizin" "${WORK}/bag-hedef"
ln -s "${WORK}/bag-hedef" "${WEB_ROOT}/bag.test"
_gate_run "alan dizini sembolik bağ" bag.test

echo "== B9 _deploy_rollback: alan dizini kök-yalnız değil => REDDEDİLİR =="
# shellcheck disable=SC2329
_deploy_link_current() { echo "link $*" >> "$CALLS"; }
# shellcheck disable=SC2329
_mkrb() { # alan
    _mkrun "$1"
    mkdir -p "${WEB_ROOT}/$1/releases/${RID1}/public" "${WEB_ROOT}/$1/releases/${RID2}/public"
    command rm -rf "${WEB_ROOT}/$1/public_html"
    ln -s "releases/${RID2}/public" "${WEB_ROOT}/$1/public_html"
}
_mkrb rb1.test
FAKE_W_BASE="${WEB_ROOT}/rb1.test"; FAKE_W_SNAME="rb1_test"
: > "$CALLS"; ident_reset
out="$( ( _deploy_rollback rb1.test ) 2>&1 )"; rc=$?
assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "W sahipli alan dizini: rollback sıfır olmayan çıkış"
assert_eq "$(cat "$CALLS")" "" "bağ anahtarlama (link) çağrılmadı"
assert_eq "$(readlink "${WEB_ROOT}/rb1.test/public_html")" "releases/${RID2}/public" "public_html bağı değişmedi"
assert_contains "$out" "REDDEDİLDİ" "ileti 'REDDEDİLDİ'"
assert_contains "$out" "harden-fs" "ileti harden-fs'e yönlendirir"
assert_contains "$out" "rb1.test" "ileti alan adını söyler"
FAKE_W_BASE=""
_mkrb rb2.test
: > "$CALLS"
( _deploy_rollback rb2.test ) > /dev/null 2>&1; rc=$?
assert_eq "$rc" "0" "YEŞİL: kök-yalnız alan dizininde rollback sürer"
assert_contains "$(cat "$CALLS")" " releases/${RID1}/public" "önceki release'e bağ anahtarlandı"

echo "== B9 _deploy_prune_one: alan dizini kök-yalnız değil => apply REDDEDİLİR, hiçbir release silinmez =="
# shellcheck disable=SC2329
_mkpr() { # alan
    _mkrun "$1"
    local i
    for i in 1 2 3 4 5 6; do mkdir -p "${WEB_ROOT}/$1/releases/2026010${i}_00000${i}/public"; done
    command rm -rf "${WEB_ROOT}/$1/public_html"
    ln -s "releases/20260106_000006/public" "${WEB_ROOT}/$1/public_html"
}
_mkpr pr1.test
FAKE_W_BASE="${WEB_ROOT}/pr1.test"; FAKE_W_SNAME="pr1_test"
ident_reset
out="$( _deploy_prune_one pr1.test 2 apply false 2>&1 )"
assert_eq "$(find "${WEB_ROOT}/pr1.test/releases" -mindepth 1 -maxdepth 1 -type d | wc -l | tr -d ' ')" "6" "hiçbir release silinmedi"
assert_eq "$(ident_n ROOT rm "pr1.test")" "0" "kök rm çağırmadı"
assert_contains "$out" "REDDEDİLDİ" "ileti 'REDDEDİLDİ'"
assert_contains "$out" "harden-fs" "ileti harden-fs'e yönlendirir"
assert_contains "$out" "pr1.test" "ileti alan adını söyler"
FAKE_W_BASE=""
_mkpr pr2.test
( _deploy_prune_one pr2.test 2 apply false ) > /dev/null 2>&1
assert_eq "$(find "${WEB_ROOT}/pr2.test/releases" -mindepth 1 -maxdepth 1 -type d | wc -l | tr -d ' ')" "2" "YEŞİL: kök-yalnız alan dizininde prune eski release'leri siler (keep=2)"

command rm -rf "$WORK"
test_summary
