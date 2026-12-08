#!/bin/bash
# fix5 karar 5 (I-1) + karar 6b: harden-fs --revert kapısı kayıttaki alanı doğrular.
#  - kaydın ilk satırı validate_domain'den geçmeli ve İSTENEN alanın (2. argüman) dizini olmalı; alan verilmezse ya da
#    uyuşmazsa RED, hiçbir chown/chmod/runuser yok, kayıt korunur.
#  - 6b: ilk satır WEB_ROOT DIŞINDA gerçek bir kök-yalnız dizinse RED.
# Taklitler: chown/chmod/runuser çağrıları kaydedilir (macOS'ta kök yok).
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/fix5revert.XXXXXX")"
WEB_ROOT="${WORK}/www"; export WEB_ROOT
SRVCTL_STATE_DIR="${WORK}/state"; export SRVCTL_STATE_DIR
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
mkdir -p "$WEB_ROOT" "$SRVCTL_STATE_DIR"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/lib.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/core.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/domain.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/security.sh"

CALLS="${WORK}/cagrilar"; : > "$CALLS"
export SRVCTL_MOUNTINFO="${WORK}/mountinfo"; : > "$SRVCTL_MOUNTINFO"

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

# shellcheck disable=SC2329
_mk_base() { mkdir -p "${WEB_ROOT}/$1/public_html"; command chmod 755 "${WEB_ROOT}/$1"; }
# shellcheck disable=SC2329
_head() { printf '%s root 755\n%s/public_html web_%s 750\n%s/.credentials root 600\n' "$1" "$1" "$2" "$1"; }
# shellcheck disable=SC2329
_run() { : > "$CALLS"; _fs_revert "$@" > "${WORK}/.cikti" 2>&1; echo $?; }

echo "== geçerli kayıt (kontrol): uygulanır =="
_mk_base a.test
mkdir -p "${SRVCTL_STATE_DIR}/a.test"
rec="${SRVCTL_STATE_DIR}/a.test/fs-before"
_head "${WEB_ROOT}/a.test" a_test > "$rec"
rc="$(_run "$rec" a.test)"
assert_eq "$rc" "0" "kendi alanının kaydı: revert başarılı"
assert_contains "$(cat "$CALLS")" "chown -h root:root ${WEB_ROOT}/a.test" "chown çağrıldı"

echo "== alan verilmezse RED: kayıt yolundan ('<durum>/<alan>/fs-before') alan türetilmez =="
before="$(cat "$rec")"
rc="$(_run "$rec")"
assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "geçerli kayıt + kanonik yol, alan argümanı yok: RED"
assert_eq "$(cat "$CALLS")" "" "hiçbir chown/chmod/runuser yok"
assert_eq "$(cat "$rec")" "$before" "kayıt korundu"
assert_contains "$(cat "${WORK}/.cikti")" "REDDEDİLDİ" "net ret iletisi"
assert_contains "$(cat "${WORK}/.cikti")" "alan verilmedi" "alan verilmediyse bunu söyler"
assert_not_contains "$(cat "${WORK}/.cikti")" "istenen alanın dizini değil" "alan verilmediyse 'dizini değil' yönlendirmesi YOK"

echo "== I-1: kayıttaki alan istenen alandan farklı => RED =="
_mk_base b.test
mkdir -p "${SRVCTL_STATE_DIR}/b.test"
rec="${SRVCTL_STATE_DIR}/b.test/fs-before"
_head "${WEB_ROOT}/a.test" a_test > "$rec"
before="$(cat "$rec")"
rc="$(_run "$rec" b.test)"
assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "b.test için, a.test alanının geçerli kaydı: RED"
assert_eq "$(cat "$CALLS")" "" "hiçbir chown/chmod/runuser yok"
assert_eq "$(cat "$rec")" "$before" "kayıt korundu"
assert_contains "$(cat "${WORK}/.cikti")" "REDDEDİLDİ" "net ret iletisi"
assert_contains "$(cat "${WORK}/.cikti")" "istenen alanın dizini değil" "uyuşmazlıkta ilk satır yönlendirmesi"

echo "== I-1: açık 2. argüman ile istenen alan =="
rec="${WORK}/herhangi.rec"
_head "${WEB_ROOT}/a.test" a_test > "$rec"
rc="$(_run "$rec" b.test)"
assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "istenen b.test, kayıt a.test: RED"
assert_eq "$(cat "$CALLS")" "" "hiçbir chown/chmod/runuser yok"
rc="$(_run "$rec" a.test)"
assert_eq "$rc" "0" "istenen a.test, kayıt a.test: başarılı"

echo "== I-1: _harden_fs_revert uçtan uca: başka alanın kaydı => hata, kayıt korunur =="
domain_exists() { [[ -d "${WEB_ROOT}/$1" ]]; }
rec="${SRVCTL_STATE_DIR}/b.test/fs-before"
_head "${WEB_ROOT}/a.test" a_test > "$rec"
: > "$CALLS"
( _harden_fs_revert b.test ) > "${WORK}/.cikti" 2>&1; rc=$?
assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "_harden_fs_revert sıfır olmayan çıkış"
assert_eq "$(cat "$CALLS")" "" "hiçbir chown/chmod/runuser yok"
assert_eq "$([[ -f "$rec" ]] && echo var || echo yok)" "var" "fs-before kaydı silinmedi"

echo "== I-1: ilk satırda geçersiz alan adı (validate_domain) => RED =="
# WEB_ROOT/.. kök-yalnız bir dizin (mktemp 700); eski kapı bunu geçiriyordu ('..' tek bileşen)
for bad in ".." "." "-x.test" "a..b" ".gizli"; do
    rec="${WORK}/bad.rec"
    printf '%s/%s root 755\n' "$WEB_ROOT" "$bad" > "$rec"
    rc="$(_run "$rec" "$bad")"
    assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "ilk satır '${bad}': RED"
    assert_eq "$(cat "$CALLS")" "" "ilk satır '${bad}': hiçbir chown/chmod/runuser yok"
done

echo "== 6b: ilk satır WEB_ROOT DIŞINDA gerçek kök-yalnız dizin => RED =="
OUT_DIR="${WORK}/disarida"
mkdir -p "$OUT_DIR/public_html"; command chmod 755 "$OUT_DIR"
assert_eq "$(_dir_root_only "$OUT_DIR" && echo evet || echo hayir)" "evet" "ön koşul: dış dizin gerçekten kök-yalnız sayılır"
rec="${WORK}/dis.rec"
printf '%s root 755\n%s/public_html root 750\n%s/.credentials root 600\n' "$OUT_DIR" "$OUT_DIR" "$OUT_DIR" > "$rec"
before="$(cat "$rec")"
rc="$(_run "$rec" disarida)"
assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "WEB_ROOT dışı kök-yalnız dizin: revert RED"
assert_eq "$(cat "$CALLS")" "" "hiçbir chown/chmod/runuser yok"
assert_eq "$(cat "$rec")" "$before" "kayıt korundu"
assert_contains "$(cat "${WORK}/.cikti")" "REDDEDİLDİ" "net ret iletisi"
# WEB_ROOT'un kardeşi (önek eşleşmesi): "${WEB_ROOT}x"
mkdir -p "${WEB_ROOT}x/a.test"; command chmod 755 "${WEB_ROOT}x" "${WEB_ROOT}x/a.test"
printf '%sx/a.test root 755\n' "$WEB_ROOT" > "$rec"
rc="$(_run "$rec" a.test)"
assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "WEB_ROOT önekli kardeş dizin: RED"
assert_eq "$(cat "$CALLS")" "" "hiçbir chown/chmod/runuser yok (kardeş)"
# iki bileşenli alan yolu
mkdir -p "${WEB_ROOT}/ust/alt"; command chmod 755 "${WEB_ROOT}/ust" "${WEB_ROOT}/ust/alt"
printf '%s/ust/alt root 755\n' "$WEB_ROOT" > "$rec"
rc="$(_run "$rec" ust)"
assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "WEB_ROOT altında iki bileşen: RED"
assert_eq "$(cat "$CALLS")" "" "hiçbir chown/chmod/runuser yok (iki bileşen)"

command rm -rf "$WORK" "${WEB_ROOT}x"
test_summary
