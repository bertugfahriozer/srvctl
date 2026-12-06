#!/bin/bash
# fix4 karar 4 (GUV2-04): kök, kiracının yazabildiği alan dizininde '.credentials' yazmaz.
#  - _domain_write_credentials / _domain_ensure_credentials alan dizini kök-yalnız değilse (W sahipli, grup/diğer yazılabilir,
#    sembolik bağ) hiçbir dosya yazmadan 1 döner ve neden + "harden-fs <alan> --apply" yönlendirmesi basar.
#  - 'harden-fpm --apply' sertleştirilmemiş alanda HİÇBİR şey yazmadan (unit/config/.credentials) net iletiyle reddeder.
#  - Meşru çağıranlar (kök-yalnız alan dizini: add'in yeni açtığı dizin, repair, harden edilmiş alan) etkilenmez.
# Test ortamında kök yok: "kök-yalnız" = sahibi root ya da çalıştıran kullanıcı, grup/diğer yazamaz; kiracı sahipliği
# _stat_owner taklidiyle (web_<sname>) üretilir.
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SRVCTL_RATE_PROFILES="${REPO_ROOT}/conf/rate-profiles.conf"
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/fix4credgate.XXXXXX")"
export WEB_ROOT="${WORK}/www"
export SRVCTL_STATE_DIR="${WORK}/state"
export SRVCTL_FPM_DIR="${WORK}/fpm"
export SRVCTL_SYSTEMD_DIR="${WORK}/systemd"
export SRVCTL_PHP_POOL_DIR="${WORK}/pool"
mkdir -p "$WEB_ROOT" "$SRVCTL_STATE_DIR" "$SRVCTL_FPM_DIR" "$SRVCTL_SYSTEMD_DIR" "$SRVCTL_PHP_POOL_DIR"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/lib.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/core.sh"
SRVCTL_TEMPLATES="${REPO_ROOT}/templates"
CALLS="${WORK}/calls.log"; : > "$CALLS"
FAKE_W_BASE=""; FAKE_W_SNAME=""
# shellcheck disable=SC2329
log_action() { :; }
# shellcheck disable=SC2329
id() { return 0; }
# shellcheck disable=SC2329
systemctl() { echo "systemctl $*" >> "$CALLS"; }
# shellcheck disable=SC2329
mysql() { echo "mysql" >> "$CALLS"; }
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/domain.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/security.sh"
# shellcheck disable=SC2329
_domain_detect_installed_php() { printf '8.3'; }
# shellcheck disable=SC2329
_derive_php() { printf '8.3'; }
# shellcheck disable=SC2329
_domain_render_fpm_unit() { echo "render $*" >> "$CALLS"; : > "${SRVCTL_FPM_DIR}/$(safe_name "$1").conf"; }
# shellcheck disable=SC2329
_domain_activate_fpm_unit() { echo "activate $*" >> "$CALLS"; return 0; }
# shellcheck disable=SC2329
_security_load_domain_lib() { return 0; }
_real_stat_owner() { stat -c '%U' "$1" 2>/dev/null || stat -f '%Su' "$1"; }
# shellcheck disable=SC2329
_stat_owner() { [[ -n "$FAKE_W_BASE" && "$1" == "$FAKE_W_BASE" ]] && { printf 'web_%s\n' "$FAKE_W_SNAME"; return 0; }; _real_stat_owner "$1"; }

# shellcheck disable=SC2329
_mk() { # alan => alan dizini + public_html
    mkdir -p "${WEB_ROOT}/$1/public_html"
}
# shellcheck disable=SC2329
_wcred() { # alan => _domain_write_credentials çağrısı (çıktı .cikti'ya), çıkış kodu
    local d="$1" sn; sn="$(safe_name "$1")"
    _domain_write_credentials "$d" "${WEB_ROOT}/${d}" "web_${sn}" "8.3" "db_${sn}" "usr_${sn}" "dbpass1234" \
        "redis_${sn}" "redispass1234" "${sn}:" > "${WORK}/.cikti" 2>&1
    echo $?
}
# shellcheck disable=SC2329
_no_files() { find "${WEB_ROOT}/$1" -maxdepth 1 -name '.credentials*' | wc -l | tr -d ' '; }

echo "== PoC GUV2-04: W sahipli alan dizini => _domain_write_credentials hiçbir dosya yazmaz =="
_mk w1.test
FAKE_W_BASE="${WEB_ROOT}/w1.test"; FAKE_W_SNAME="w1_test"
rc="$(_wcred w1.test)"
assert_eq "$rc" "1" "W alan dizini: _domain_write_credentials 1 döner"
assert_eq "$(_no_files w1.test)" "0" "hiçbir .credentials / geçici dosya yazılmadı"
assert_contains "$(cat "${WORK}/.cikti")" "harden-fs" "ileti harden-fs'e yönlendirir"
assert_contains "$(cat "${WORK}/.cikti")" "--apply" "ileti '--apply' der"
assert_contains "$(cat "${WORK}/.cikti")" "w1.test" "ileti alan adını söyler"

echo "== mevcut .credentials korunur (W alan dizini) =="
_mk w2.test
printf 'DB_PASS=Eski12345\n' > "${WEB_ROOT}/w2.test/.credentials"
FAKE_W_BASE="${WEB_ROOT}/w2.test"; FAKE_W_SNAME="w2_test"
rc="$(_wcred w2.test)"
assert_eq "$rc" "1" "mevcut dosyalı W alan dizini: 1"
assert_eq "$(cat "${WEB_ROOT}/w2.test/.credentials")" "DB_PASS=Eski12345" "mevcut .credentials DEĞİŞMEDİ"
assert_eq "$(_no_files w2.test)" "1" "geçici dosya kalmadı"

echo "== grup/diğer yazılabilir alan dizini =="
FAKE_W_BASE=""
for mode in 775 757 777 770; do
    _mk "g${mode}.test"
    command chmod "$mode" "${WEB_ROOT}/g${mode}.test"
    rc="$(_wcred "g${mode}.test")"
    assert_eq "$rc" "1" "mod ${mode}: reddedildi"
    assert_eq "$(_no_files "g${mode}.test")" "0" "mod ${mode}: hiçbir dosya yazılmadı"
done

echo "== alan dizini sembolik bağ =="
mkdir -p "${WORK}/bag-hedef"
ln -s "${WORK}/bag-hedef" "${WEB_ROOT}/bag.test"
rc="$(_wcred bag.test)"
assert_eq "$rc" "1" "bağ alan dizini: reddedildi"
assert_eq "$(find "${WORK}/bag-hedef" -mindepth 1 | wc -l | tr -d ' ')" "0" "bağın hedefine hiçbir dosya yazılmadı"

echo "== _domain_ensure_credentials: W sahipli alan dizininde yeniden üretmez =="
_mk w3.test
FAKE_W_BASE="${WEB_ROOT}/w3.test"; FAKE_W_SNAME="w3_test"
_domain_ensure_credentials w3.test >/dev/null 2>&1
assert_eq "$(_no_files w3.test)" "0" "ensure: .credentials üretilmedi"

echo "== harden-fpm --apply: W sahipli alan dizini (.credentials eksik) => hiçbir şey yazılmaz, net ret =="
_mk f1.test
FAKE_W_BASE="${WEB_ROOT}/f1.test"; FAKE_W_SNAME="f1_test"
: > "$CALLS"
out="$( ( _security_harden_fpm f1.test --apply ) 2>&1 )"; rc=$?
assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "harden-fpm --apply sıfır olmayan çıkış"
assert_eq "$(cat "$CALLS")" "" "unit render/activate/systemctl/mysql çağrısı YOK"
assert_eq "$(_no_files f1.test)" "0" "alan dizininde hiçbir .credentials yazılmadı"
assert_eq "$(find "$SRVCTL_FPM_DIR" -type f | wc -l | tr -d ' ')" "0" "FPM yapılandırma dizinine dosya yazılmadı"
assert_contains "$out" "harden-fs f1.test --apply" "ileti 'harden-fs f1.test --apply' yönlendirmesi"

echo "== harden-fpm --apply: W sahipli alan dizini (.credentials mevcut) => reddedilir =="
_mk f2.test
printf 'DOMAIN=f2.test\nPHP_VERSION=8.3\n' > "${WEB_ROOT}/f2.test/.credentials"
FAKE_W_BASE="${WEB_ROOT}/f2.test"; FAKE_W_SNAME="f2_test"
: > "$CALLS"
out="$( ( _security_harden_fpm f2.test --apply ) 2>&1 )"; rc=$?
assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "mevcut .credentials ile de reddedildi"
assert_eq "$(cat "$CALLS")" "" "render/activate/systemctl çağrısı YOK"
assert_contains "$out" "harden-fs f2.test --apply" "ileti 'harden-fs f2.test --apply' yönlendirmesi"

echo "== harden-fpm --apply --all: reddedilen alan listelenir, çıkış 1 =="
list_all_domains() { printf 'f1.test\n'; }
FAKE_W_BASE="${WEB_ROOT}/f1.test"; FAKE_W_SNAME="f1_test"
: > "$CALLS"
out="$( ( _security_harden_fpm --all --apply ) 2>&1 )"; rc=$?
assert_eq "$rc" "1" "--all: reddedilen alan => 1"
assert_eq "$(cat "$CALLS")" "" "--all: hiçbir işlem yok"
assert_contains "$out" "f1.test" "--all: reddedilen alan raporlandı"

echo "== YEŞİL (meşru çağıranlar etkilenmez): kök-yalnız alan dizini =="
FAKE_W_BASE=""
_mk ok.test
rc="$(_wcred ok.test)"
assert_eq "$rc" "0" "kök-yalnız alan dizini: _domain_write_credentials başarılı (add/repair yolu)"
assert_contains "$(cat "${WEB_ROOT}/ok.test/.credentials")" "REDIS_PREFIX=ok_test:" "içerik yazıldı"
assert_eq "$(_stat_mode "${WEB_ROOT}/ok.test/.credentials")" "600" "mod 0600"
_mk ok2.test
_domain_ensure_credentials ok2.test >/dev/null 2>&1
assert_eq "$([[ -f "${WEB_ROOT}/ok2.test/.credentials" ]] && echo var || echo yok)" "var" "ensure: kök-yalnız alan dizininde eksik .credentials yeniden üretildi"
_mk ok3.test
: > "$CALLS"
( _security_harden_fpm ok3.test --apply ) >/dev/null 2>&1; rc=$?
assert_eq "$rc" "0" "harden-fpm --apply kök-yalnız alanda başarılı"
assert_contains "$(cat "$CALLS")" "render ok3.test" "unit üretildi"
assert_contains "$(cat "$CALLS")" "activate ok3.test" "unit etkinleştirildi"
assert_eq "$([[ -f "${WEB_ROOT}/ok3.test/.credentials" ]] && echo var || echo yok)" "var" "eksik .credentials kök-yalnız alanda üretildi"

command rm -rf "$WORK"
test_summary
