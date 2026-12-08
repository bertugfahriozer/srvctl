#!/bin/bash
# fix4 karar 2 (GUV2-02): revert HER DURUMDA alan dizininin kök-yalnız olmasına (_dir_root_only) bağlıdır.
# Kayıtta kök sahipli satır aranmaz (eski kapı: kök satırı yoksa ya da büyük kayıtta grep -q + pipefail SIGPIPE ile atlanırdı).
# Alan dizini kök-yalnız değilse: hiçbir chown/chmod yok, kayıt korunur, ileti "önce harden-fs <alan> --apply" der.
# Test ortamında kök yok: "kök-yalnız" = sahibi root ya da çalıştıran kullanıcı, grup/diğer yazamaz; kiracı sahipliği
# _stat_owner taklidiyle (web_<sname>) üretilir.
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WEB_ROOT="$(mktemp -d)"; export WEB_ROOT
SRVCTL_STATE_DIR="$(mktemp -d)"; export SRVCTL_STATE_DIR
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/lib.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/core.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/domain.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/security.sh"

CALLS="${WEB_ROOT}/.cagrilar"; : > "$CALLS"
export SRVCTL_MOUNTINFO="${WEB_ROOT}/.mountinfo"; : > "$SRVCTL_MOUNTINFO"
FAKE_W_BASE=""

# shellcheck disable=SC2329
log_action() { :; }
# shellcheck disable=SC2329
_deploy_lock() { :; }
# shellcheck disable=SC2329
chown() { printf 'chown %s\n' "$*" >> "$CALLS"; return 0; }
# shellcheck disable=SC2329
chmod() { printf 'chmod %s\n' "$*" >> "$CALLS"; return 0; }
# shellcheck disable=SC2329
runuser() { local user="$2"; shift 3; printf 'runuser %s %s\n' "$user" "$*" >> "$CALLS"; return 0; }
_real_stat_owner() { stat -c '%U' "$1" 2>/dev/null || stat -f '%Su' "$1"; }
# shellcheck disable=SC2329
_stat_owner() { [[ -n "$FAKE_W_BASE" && "$1" == "$FAKE_W_BASE" ]] && { printf 'web_%s\n' "$FAKE_W_SNAME"; return 0; }; _real_stat_owner "$1"; }

# shellcheck disable=SC2329
_mk_base() {
    local b="${WEB_ROOT}/$1" n
    mkdir -p "$b"
    for n in public_html private logs tmp sessions releases shared lib; do mkdir -p "$b/$n"; done
    printf 'x\n' > "$b/.credentials"
}
# shellcheck disable=SC2329
_w_rows() { # base sname => yalnız W sahipli satırlar (kök satırı YOK)
    printf '%s web_%s 755\n%s/public_html web_%s 750\n%s/private web_%s 750\n%s/shared web_%s 750\n' \
        "$1" "$2" "$1" "$2" "$1" "$2" "$1" "$2"
}
# shellcheck disable=SC2329
_run_revert() { # kayıt => çıkış kodu; istenen alan kaydın ilk satırındaki dizin adıdır
    local first; : > "$CALLS"; read -r first _ < "$1"
    _fs_revert "$1" "${first##*/}" > "${WEB_ROOT}/.cikti" 2>&1; echo $?
}
# shellcheck disable=SC2329
_red_ok() { # etiket rc kayıt-önce kayıt
    assert_eq "$([[ "$2" != 0 ]] && echo red || echo gecti)" "red" "$1: revert REDDEDİLDİ"
    assert_eq "$(cat "$CALLS")" "" "$1: hiçbir chown/chmod/runuser çağrılmadı"
    assert_eq "$(cat "$4")" "$3" "$1: kayıt korundu"
}

echo "== PoC GUV2-02: alan dizini W sahipli, kayıtta kök sahipli satır YOK => revert RED =="
_mk_base w1.test
b="${WEB_ROOT}/w1.test"; FAKE_W_BASE="$b"; FAKE_W_SNAME="w1_test"
rec="${WEB_ROOT}/w1.rec"; _w_rows "$b" w1_test > "$rec"
before="$(cat "$rec")"
rc="$(_run_revert "$rec")"
_red_ok "W alan dizini, kök satırı yok" "$rc" "$before" "$rec"
assert_contains "$(cat "${WEB_ROOT}/.cikti")" "harden-fs" "ileti harden-fs'e yönlendirir"
assert_contains "$(cat "${WEB_ROOT}/.cikti")" "--apply" "ileti '--apply' der"
assert_contains "$(cat "${WEB_ROOT}/.cikti")" "w1.test" "ileti alan adını söyler"

echo "== alan dizini grup/diğer yazılabilir (kök sahipli kayıt satırı olsa da olmasa da) =="
FAKE_W_BASE=""
for mode in 775 757 777 770; do
    _mk_base "m${mode}.test"
    b="${WEB_ROOT}/m${mode}.test"
    command chmod "$mode" "$b"
    rec="${WEB_ROOT}/m${mode}.rec"; _w_rows "$b" "m${mode}_test" > "$rec"
    before="$(cat "$rec")"
    rc="$(_run_revert "$rec")"
    _red_ok "mod ${mode}, kök satırı yok" "$rc" "$before" "$rec"
    rec="${WEB_ROOT}/m${mode}k.rec"; { _w_rows "$b" "m${mode}_test"; printf '%s/.credentials root 600\n' "$b"; } > "$rec"
    before="$(cat "$rec")"
    rc="$(_run_revert "$rec")"
    _red_ok "mod ${mode}, kök satırı var" "$rc" "$before" "$rec"
done

echo "== alan dizini sembolik bağ => RED =="
_mk_base bag-hedef.test
ln -s "${WEB_ROOT}/bag-hedef.test" "${WEB_ROOT}/bag.test"
b="${WEB_ROOT}/bag.test"
rec="${WEB_ROOT}/bag.rec"; _w_rows "$b" bag_test > "$rec"
before="$(cat "$rec")"
rc="$(_run_revert "$rec")"
_red_ok "bağ alan dizini" "$rc" "$before" "$rec"

echo "== BÜYÜK kayıt: kök satırı başta, W satırları binlerce (eski kapıda grep -q + pipefail SIGPIPE ile atlanırdı) =="
_mk_base big.test
b="${WEB_ROOT}/big.test"; FAKE_W_BASE="$b"; FAKE_W_SNAME="big_test"
rec="${WEB_ROOT}/big.rec"
{
    printf '%s web_big_test 755\n%s/.credentials root 600\n' "$b" "$b"
    i=0
    while [[ $i -lt 6000 ]]; do printf '%s/public_html web_big_test 750\n' "$b"; i=$((i + 1)); done
} > "$rec"
before="$(shasum -a 256 "$rec")"
rc="$(_run_revert "$rec")"
assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "büyük kayıt + W alan dizini: revert REDDEDİLDİ"
assert_eq "$(cat "$CALLS")" "" "büyük kayıt: hiçbir chown/chmod/runuser çağrılmadı"
assert_eq "$(shasum -a 256 "$rec")" "$before" "büyük kayıt korundu"

echo "== _harden_fs_revert uçtan uca: W alan dizini => hata, kayıt dosyası korunur =="
_mk_base e2e.test
b="${WEB_ROOT}/e2e.test"; FAKE_W_BASE="$b"; FAKE_W_SNAME="e2e_test"
mkdir -p "${SRVCTL_STATE_DIR}/e2e.test"
rec="${SRVCTL_STATE_DIR}/e2e.test/fs-before"; _w_rows "$b" e2e_test > "$rec"
before="$(cat "$rec")"
: > "$CALLS"
( _harden_fs_revert e2e.test ) > "${WEB_ROOT}/.cikti" 2>&1; rc=$?
_red_ok "uçtan uca" "$rc" "$before" "$rec"
assert_contains "$(cat "${WEB_ROOT}/.cikti")" "harden-fs" "uçtan uca ileti harden-fs'e yönlendirir"

echo "== yeşil: kök-yalnız alan dizini + yalnız W satırları (kök satırı olmadan) => revert uygulanır =="
_mk_base ok.test
b="${WEB_ROOT}/ok.test"; FAKE_W_BASE=""
rec="${WEB_ROOT}/ok.rec"; _w_rows "$b" ok_test > "$rec"
rc="$(_run_revert "$rec")"
assert_eq "$rc" "0" "kök-yalnız alan dizini: revert başarılı (kök satırı gerekmez)"
assert_eq "$(grep -c '^chown' "$CALLS" | tr -d ' ')" "4" "dört satırın dördü geri yüklendi"
assert_eq "$(grep '^chown' "$CALLS" | tail -n 1)" "chown -h web_ok_test:web_ok_test ${b}" "alan dizini EN SON"

command rm -rf "$WEB_ROOT" "$SRVCTL_STATE_DIR"
test_summary
