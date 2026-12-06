#!/bin/bash
# Test kapsama boşlukları (üretim kodu doğru; kontrol kalkarsa hiçbir test görmüyordu):
#  E6-E9 _deploy_assert_root_layout ileti sözcüğü: deploy yolunda 'deploy REDDEDİLDİ (<alan>)', rollback yolunda
#        'rollback REDDEDİLDİ (<alan>)'; iki ileti de (kök-yalnız değil / shared ya da releases bağlı) dört vakada;
#        yanlış sözcük (karışmış op) hiçbir vakada basılmaz.
#  F1    _deploy_link_shared: 4 argümanla çağrı sıfır olmayan çıkış verir (web_user zorunlu), release hedefi silinmez.
# Kök yok: kimlik ayrımı tests/fix4_ident.sh (taklit komutlar); kök-yalnız hedef $ROOTONLY_DIR.
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SRVCTL_RATE_PROFILES="${REPO_ROOT}/conf/rate-profiles.conf"
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/fix7bdep.XXXXXX")"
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
RID1=20260101_000001; RID2=20260102_000002
CALLS="${WORK}/calls.log"; : > "$CALLS"
# shellcheck disable=SC2329
_deploy_link_current() { echo "link $*" >> "$CALLS"; }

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
_mkrb() { # alan => iki release + public_html bağı
    _mkrun "$1"
    mkdir -p "${WEB_ROOT}/$1/releases/${RID1}/public" "${WEB_ROOT}/$1/releases/${RID2}/public"
    command rm -rf "${WEB_ROOT}/$1/public_html"
    ln -s "releases/${RID2}/public" "${WEB_ROOT}/$1/public_html"
}
# shellcheck disable=SC2329
_deploy_out() { # alan => çıktı (çıkış kodu .rc)
    ident_reset
    ( set +u; _deploy_run "$1" --dry-run ) > "${WORK}/.cikti" 2>&1 <<< "https://example.invalid/r.git"
    echo $? > "${WORK}/.rc"
    cat "${WORK}/.cikti"
}
# shellcheck disable=SC2329
_rollback_out() { # alan => çıktı (çıkış kodu .rc)
    ident_reset; : > "$CALLS"
    ( _deploy_rollback "$1" ) > "${WORK}/.cikti" 2>&1
    echo $? > "${WORK}/.rc"
    cat "${WORK}/.cikti"
}
# shellcheck disable=SC2329
_ret_durumu() { [[ "$(cat "${WORK}/.rc")" != 0 ]] && echo red || echo gecti; }
mkdir -p "${ROOTONLY_DIR}/hedef/shared" "${ROOTONLY_DIR}/hedef/releases"

echo "== deploy: alan dizini kök-yalnız değil (mod 775) => 'deploy REDDEDİLDİ (<alan>)' =="
_mkrun e6a.test; command chmod 775 "${WEB_ROOT}/e6a.test"
out="$(_deploy_out e6a.test)"
assert_eq "$(_ret_durumu)" "red" "deploy reddedildi (sıfır olmayan çıkış)"
assert_contains "$out" "deploy REDDEDİLDİ (e6a.test)" "ileti 'deploy REDDEDİLDİ (alan)'"
assert_not_contains "$out" "rollback REDDEDİLDİ" "deploy iletisinde 'rollback' sözcüğü yok"
assert_contains "$out" "harden-fs" "ileti harden-fs'e yönlendirir"

echo "== deploy: shared/ bağ => 'deploy REDDEDİLDİ (<alan>): shared/' =="
_mkrun e7a.test shared
ln -s "${ROOTONLY_DIR}/hedef/shared" "${WEB_ROOT}/e7a.test/shared"
out="$(_deploy_out e7a.test)"
assert_eq "$(_ret_durumu)" "red" "deploy reddedildi (sıfır olmayan çıkış)"
assert_contains "$out" "deploy REDDEDİLDİ (e7a.test): shared/" "ileti 'deploy REDDEDİLDİ (alan): shared/'"
assert_not_contains "$out" "rollback REDDEDİLDİ" "deploy iletisinde 'rollback' sözcüğü yok"
_mkrun e7b.test releases
ln -s "${ROOTONLY_DIR}/hedef/releases" "${WEB_ROOT}/e7b.test/releases"
out="$(_deploy_out e7b.test)"
assert_contains "$out" "deploy REDDEDİLDİ (e7b.test): releases/" "releases bağı: 'deploy REDDEDİLDİ (alan): releases/'"
assert_not_contains "$out" "rollback REDDEDİLDİ" "releases bağı: 'rollback' sözcüğü yok"

echo "== rollback: alan dizini kök-yalnız değil (mod 775) => 'rollback REDDEDİLDİ (<alan>)' =="
_mkrb e8a.test; command chmod 775 "${WEB_ROOT}/e8a.test"
out="$(_rollback_out e8a.test)"
assert_eq "$(_ret_durumu)" "red" "rollback reddedildi (sıfır olmayan çıkış)"
assert_contains "$out" "rollback REDDEDİLDİ (e8a.test)" "ileti 'rollback REDDEDİLDİ (alan)'"
assert_not_contains "$out" "deploy REDDEDİLDİ" "rollback iletisinde 'deploy' sözcüğü yok"
assert_eq "$(cat "$CALLS")" "" "bağ anahtarlama çağrılmadı"

echo "== rollback: shared/ ve releases/ bağ => 'rollback REDDEDİLDİ (<alan>): <ad>/' =="
_mkrb e9a.test
command rm -rf "${WEB_ROOT}/e9a.test/shared"; ln -s "${ROOTONLY_DIR}/hedef/shared" "${WEB_ROOT}/e9a.test/shared"
out="$(_rollback_out e9a.test)"
assert_eq "$(_ret_durumu)" "red" "shared bağı: rollback reddedildi"
assert_contains "$out" "rollback REDDEDİLDİ (e9a.test): shared/" "ileti 'rollback REDDEDİLDİ (alan): shared/'"
assert_not_contains "$out" "deploy REDDEDİLDİ" "shared bağı: 'deploy' sözcüğü yok"
_mkrb e9b.test
mv "${WEB_ROOT}/e9b.test/releases" "${WORK}/e9b-releases"; ln -s "${WORK}/e9b-releases" "${WEB_ROOT}/e9b.test/releases"
out="$(_rollback_out e9b.test)"
assert_eq "$(_ret_durumu)" "red" "releases bağı: rollback reddedildi"
assert_contains "$out" "rollback REDDEDİLDİ (e9b.test): releases/" "ileti 'rollback REDDEDİLDİ (alan): releases/'"
assert_not_contains "$out" "deploy REDDEDİLDİ" "releases bağı: 'deploy' sözcüğü yok"
echo "-- yeşil: temiz alanda rollback sürer"
_mkrb e9c.test
out="$(_rollback_out e9c.test)"
assert_eq "$(cat "${WORK}/.rc")" "0" "bağsız kök-yalnız alan: rollback 0"
assert_not_contains "$out" "REDDEDİLDİ" "ret iletisi yok"

echo "== F1 _deploy_link_shared: 4 argüman (web_user yok) => sıfır olmayan çıkış, release hedefi silinmez =="
b="${WEB_ROOT}/f1.test"; mkdir -p "${b}/shared/writable" "${b}/releases/${RID1}/writable"
: > "${b}/releases/${RID1}/writable/x.txt"
ident_reset
( _deploy_link_shared "${b}/releases/${RID1}" "${b}/shared" writable writable ) > /dev/null 2>&1; rc=$?
assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "4 argümanlı çağrı reddedildi"
assert_eq "$([[ -f "${b}/releases/${RID1}/writable/x.txt" ]] && echo var || echo yok)" "var" "release hedefi silinmedi"
assert_eq "$([[ -L "${b}/releases/${RID1}/writable" ]] && echo bag || echo dizin)" "dizin" "release hedefi bağa çevrilmedi"
echo "-- yeşil: 5 argümanla aynı çağrı başarılı"
ident_reset
( _deploy_link_shared "${b}/releases/${RID1}" "${b}/shared" writable writable web_x ) > /dev/null 2>&1; rc=$?
assert_eq "$rc" "0" "5 argümanlı çağrı başarılı"
assert_eq "$([[ -L "${b}/releases/${RID1}/writable" ]] && echo bag || echo dizin)" "bag" "release/writable shared'e bağlandı"

command rm -rf "$WORK"
test_summary
