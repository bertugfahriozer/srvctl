#!/bin/bash
# write_meta (PRE-W7A-05): kök, kiracının yazabildiği dizine yazmaz ve bağ izlemez.
#   - alan dizini kök-yalnız değilse (kiracı sahipli, grup/diğer yazılabilir, bağ) REDDET
#   - '.srvctl-meta' sembolik/sarkan bağ ise REDDET, hedef değişmez
#   - sarkan '.srvctl-meta.tmp' bağı kullanılmaz (içerik tahmin edilemez adlı geçici dosyaya)
#   - denetimden sonra bağa çevirme (yarış): hedef değişmez, rename bağın kendisini değiştirir
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WEB_ROOT="$(mktemp -d)"; export WEB_ROOT
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/lib.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/core.sh"
# shellcheck disable=SC2329
log_action() { :; }

VICTIM="${WEB_ROOT}/victim"
_victim_reset() { printf 'DOKUNULMAMALI\n' > "$VICTIM"; }
_mk() { mkdir -p "${WEB_ROOT}/$1"; chmod 751 "${WEB_ROOT}/$1"; }
_meta() { cat "${WEB_ROOT}/$1/.srvctl-meta" 2>/dev/null; }

echo "== normal yazma =="
_mk ok.test
write_meta ok.test RATE_PROFILE strict
assert_eq "$(_meta ok.test)" "RATE_PROFILE=strict" "yeni anahtar yazıldı"
write_meta ok.test RATE_PROFILE relaxed
write_meta ok.test FRAMEWORK ci4
assert_eq "$(grep -c '^RATE_PROFILE=' "${WEB_ROOT}/ok.test/.srvctl-meta")" "1" "güncelleme tekrar satır üretmedi"
assert_contains "$(_meta ok.test)" "FRAMEWORK=ci4" "ikinci anahtar korundu"
assert_eq "$(ls -A "${WEB_ROOT}/ok.test")" ".srvctl-meta" "geçici dosya artığı yok"
assert_eq "$(_stat_mode "${WEB_ROOT}/ok.test/.srvctl-meta")" "644" "meta modu 644"

echo "== .srvctl-meta sembolik bağ =="
_mk sl.test; _victim_reset
ln -s "$VICTIM" "${WEB_ROOT}/sl.test/.srvctl-meta"
write_meta sl.test FRAMEWORK ci4 2>/dev/null; rc=$?
assert_eq "$rc" "1" "sembolik bağ meta REDDEDİLDİ"
assert_eq "$(cat "$VICTIM")" "DOKUNULMAMALI" "bağ hedefi değişmedi"

echo "== .srvctl-meta sarkan bağ =="
_mk dg.test
ln -s "${WEB_ROOT}/hedef-yok" "${WEB_ROOT}/dg.test/.srvctl-meta"
write_meta dg.test FRAMEWORK ci4 2>/dev/null; rc=$?
assert_eq "$rc" "1" "sarkan bağ meta REDDEDİLDİ"
assert_eq "$([[ -e "${WEB_ROOT}/hedef-yok" ]] && echo var || echo yok)" "yok" "sarkan bağın hedefi YARATILMADI"

echo "== .srvctl-meta.tmp sarkan/bağ =="
_mk tmp.test; _victim_reset
printf 'FRAMEWORK=ci4\n' > "${WEB_ROOT}/tmp.test/.srvctl-meta"
ln -s "$VICTIM" "${WEB_ROOT}/tmp.test/.srvctl-meta.tmp"
write_meta tmp.test RATE_PROFILE strict
assert_eq "$(cat "$VICTIM")" "DOKUNULMAMALI" ".tmp bağı hedefi ezilmedi"
assert_contains "$(_meta tmp.test)" "RATE_PROFILE=strict" "yazma yine de başarılı"
_mk tmp2.test
ln -s "${WEB_ROOT}/tmp2-hedef-yok" "${WEB_ROOT}/tmp2.test/.srvctl-meta.tmp"
printf 'FRAMEWORK=ci4\n' > "${WEB_ROOT}/tmp2.test/.srvctl-meta"
write_meta tmp2.test RATE_PROFILE strict
assert_eq "$([[ -e "${WEB_ROOT}/tmp2-hedef-yok" ]] && echo var || echo yok)" "yok" "sarkan .tmp bağının hedefi YARATILMADI"

echo "== alan dizini kök-yalnız değil =="
_mk gw.test; chmod 770 "${WEB_ROOT}/gw.test"
write_meta gw.test FRAMEWORK ci4 2>/dev/null; rc=$?
assert_eq "$rc" "1" "grup yazılabilir alan dizini REDDEDİLDİ"
assert_eq "$([[ -e "${WEB_ROOT}/gw.test/.srvctl-meta" ]] && echo var || echo yok)" "yok" "meta oluşmadı (grup-yazılabilir)"
_mk ow.test; chmod 757 "${WEB_ROOT}/ow.test"
write_meta ow.test FRAMEWORK ci4 2>/dev/null; rc=$?
assert_eq "$rc" "1" "diğer yazılabilir alan dizini REDDEDİLDİ"

_mk tn.test
_real_stat_owner="$(declare -f _stat_owner)"
# shellcheck disable=SC2329
_stat_owner() { case "$1" in */tn.test) printf 'web_tn_test' ;; *) printf 'root' ;; esac; }
write_meta tn.test FRAMEWORK ci4 2>/dev/null; rc=$?
assert_eq "$rc" "1" "kiracı sahipli alan dizini REDDEDİLDİ"
assert_eq "$([[ -e "${WEB_ROOT}/tn.test/.srvctl-meta" ]] && echo var || echo yok)" "yok" "meta oluşmadı (kiracı sahipli)"
eval "$_real_stat_owner"

echo "== alan dizini sembolik bağ =="
mkdir -p "${WEB_ROOT}/dis"
ln -s "${WEB_ROOT}/dis" "${WEB_ROOT}/ld.test"
write_meta ld.test FRAMEWORK ci4 2>/dev/null; rc=$?
assert_eq "$rc" "1" "bağ olan alan dizini REDDEDİLDİ"
assert_eq "$([[ -e "${WEB_ROOT}/dis/.srvctl-meta" ]] && echo var || echo yok)" "yok" "bağ hedef dizinine meta yazılmadı"

echo "== yarış: denetimden sonra meta bağa çevrilir =="
_mk race.test; _victim_reset
printf 'FRAMEWORK=ci4\n' > "${WEB_ROOT}/race.test/.srvctl-meta"
# shellcheck disable=SC2329
mktemp() {
    ln -sf "$VICTIM" "${WEB_ROOT}/race.test/.srvctl-meta"
    command mktemp "$@"
}
write_meta race.test RATE_PROFILE strict 2>/dev/null
unset -f mktemp
assert_eq "$(cat "$VICTIM")" "DOKUNULMAMALI" "yarışta bağ hedefi değişmedi"
assert_eq "$([[ -L "${WEB_ROOT}/race.test/.srvctl-meta" ]] && echo bag || echo dosya)" "dosya" "rename bağın KENDİSİNİ düz dosyayla değiştirdi"

echo "== tüm yazıcılar write_meta üzerinden =="
others="$(command grep -nE '(>>?|tee( -a)?)[[:space:]]+"?[^ ]*\.srvctl-meta' "${REPO_ROOT}"/lib/*.sh | command grep -v '^\S*:[0-9]*:\s*#' || true)"
assert_eq "$others" "" "lib/*.sh içinde write_meta dışı '.srvctl-meta' yönlendirmesi yok"

command rm -rf "$WEB_ROOT"
test_summary
