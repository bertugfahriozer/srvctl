#!/bin/bash
# fix4 karar 5 (GUV2-05, B1+B2): 'domain suspend' kiracının yazabildiği yola kök olarak yazmaz.
#  - maintenance.html web kullanıcısı (W) kimliğiyle geçici dosya + yeniden adlandırma ile yazılır, mod 0644;
#    hedefteki sembolik bağ (dosya/sarkan/dizin) izlenmez, kök-yalnız yola hiçbir şey yazılmaz.
#  - suspend başında alan dizini kök-yalnız değilse REDDEDİLİR: hiçbir dosya yazılmaz, touch yok, W çağrısı yok.
#  - unsuspend '.suspended' silmesi kök kalır (bağı izlemez, W kimliği yok).
# Kök yok: "kök-yalnız" = sahibi root ya da çalıştıran kullanıcı, grup/diğer yazamaz; kiracı sahipliği _stat_owner
# taklidiyle, W kimliği tests/fix4_ident.sh'ın runuser taklidiyle üretilir.
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SRVCTL_RATE_PROFILES="${REPO_ROOT}/conf/rate-profiles.conf"
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/fix4suspend.XXXXXX")"
WORK="$(cd "$WORK" && pwd -P)"
export WORK
export WEB_ROOT="${WORK}/www"
export SRVCTL_STATE_DIR="${WORK}/state"
SA="${WORK}/sites-available"
mkdir -p "$WEB_ROOT" "$SRVCTL_STATE_DIR" "$SA"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/lib.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/fix4_ident.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/core.sh"
SRVCTL_TEMPLATES="${REPO_ROOT}/templates"
FAKE_W_BASE=""; FAKE_W_SNAME=""
# shellcheck disable=SC2329
log_action() { :; }
# shellcheck disable=SC2329
id() { return 0; }
# shellcheck disable=SC2329
nginx_test() { return 0; }
# shellcheck disable=SC2329
systemctl() { :; }
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/domain.sh"
_real_stat_owner() { stat -c '%U' "$1" 2>/dev/null || stat -f '%Su' "$1"; }
# shellcheck disable=SC2329
_stat_owner() { [[ -n "$FAKE_W_BASE" && "$1" == "$FAKE_W_BASE" ]] && { printf 'web_%s\n' "$FAKE_W_SNAME"; return 0; }; _real_stat_owner "$1"; }
# vhost yolu betikte sabit (/etc/nginx/sites-available): test dizinine yönlendirilir
_body="$(declare -f _domain_suspend)"
eval "${_body//\/etc\/nginx\/sites-available/$SA}"
ident_setup

# shellcheck disable=SC2329
_mkdom() { # alan => alan dizini (kök-yalnız) + public_html + vhost
    local d="$1"
    mkdir -p "${WEB_ROOT}/${d}/public_html"
    command chmod 755 "${WEB_ROOT}/${d}"
    printf 'server {\n    server_name %s;\n}\n' "$d" > "${SA}/${d}.conf"
}
# shellcheck disable=SC2329
_suspend() { # alan => çıkış kodu (çıktı .cikti)
    ident_reset
    ( _domain_suspend "$1" ) > "${WORK}/.cikti" 2>&1
    echo $?
}
# shellcheck disable=SC2329
_ge1() { [[ "$1" -ge 1 ]] && echo var || echo yok; }
# shellcheck disable=SC2329
_kind() { if [[ -L "$1" ]]; then echo bag; elif [[ -f "$1" ]]; then echo dosya; else echo yok; fi; }

echo "== PoC GUV2-05: maintenance.html -> hedef dosya (bağ): kök bağ üzerinden yazmaz, hedef değişmez =="
_mkdom p1.test
printf 'ORIJINAL\n' > "${WORK}/victim1"
ln -s "${WORK}/victim1" "${WEB_ROOT}/p1.test/public_html/maintenance.html"
rc="$(_suspend p1.test)"
mh="${WEB_ROOT}/p1.test/public_html/maintenance.html"
assert_eq "$rc" "0" "suspend başarılı"
assert_eq "$(head -c 8 "${WORK}/victim1")" "ORIJINAL" "bağın hedef dosyası DEĞİŞMEDİ"
assert_eq "$(_kind "$mh")" "dosya" "maintenance.html artık bağ değil, düz dosya (rename bağı değiştirdi)"
assert_contains "$(cat "$mh")" "p1.test" "içerik alan adıyla render edildi"
assert_eq "$(_stat_mode "$mh")" "644" "mod 0644"
assert_eq "$(_ge1 "$(ident_n ROOT runuser "-u web_p1_test --")")" "var" "yazma web_p1_test (W) kimliğiyle yapıldı"
assert_eq "$(_kind "${WEB_ROOT}/p1.test/.suspended")" "dosya" ".suspended işareti yazıldı"
assert_eq "$(find "${WEB_ROOT}/p1.test/public_html" -mindepth 1 | wc -l | tr -d ' ')" "1" "public_html'de artık geçici dosya kalmadı"

echo "== PoC: sarkan bağ kök-yalnız dizine işaret eder: kök dosya YARATMAZ =="
_mkdom p2.test
ln -s "${ROOTONLY_DIR}/yeni-dosya" "${WEB_ROOT}/p2.test/public_html/maintenance.html"
_suspend p2.test > /dev/null
assert_eq "$(tree_count "$ROOTONLY_DIR")" "0" "kök-yalnız dizinde hiçbir dosya yaratılmadı"
assert_eq "$(_kind "${WEB_ROOT}/p2.test/public_html/maintenance.html")" "dosya" "maintenance.html düz dosya olarak yazıldı"

echo "== PoC: public_html bağı kök-yalnız dizine işaret eder: kök bağ üzerinden yazmaz =="
_mkdom p3.test
mkdir -p "${ROOTONLY_DIR}/pub"
command rm -rf "${WEB_ROOT}/p3.test/public_html"
ln -s "${ROOTONLY_DIR}/pub" "${WEB_ROOT}/p3.test/public_html"
_suspend p3.test > /dev/null
assert_eq "$(tree_count "${ROOTONLY_DIR}/pub")" "0" "bağın hedef dizinine kök hiçbir şey yazmadı"
assert_eq "$(ident_n ROOT cp "pub")" "0" "kök cp ile de yazmadı"

echo "== deploy düzeni: public_html -> releases/<id>/public (W'nin yazabildiği hedef): W kimliğiyle yazılır =="
_mkdom d1.test
mkdir -p "${WEB_ROOT}/d1.test/releases/r1/public"
command rm -rf "${WEB_ROOT}/d1.test/public_html"
ln -s "releases/r1/public" "${WEB_ROOT}/d1.test/public_html"
rc="$(_suspend d1.test)"
dmh="${WEB_ROOT}/d1.test/releases/r1/public/maintenance.html"
assert_eq "$rc" "0" "suspend başarılı"
assert_eq "$(_kind "$dmh")" "dosya" "maintenance.html bağlı public_html'in hedefine yazıldı"
assert_eq "$(_stat_mode "$dmh")" "644" "mod 0644"
assert_eq "$(_ge1 "$(ident_n ROOT runuser "-u web_d1_test --")")" "var" "W kimliğiyle"

echo "== sıradan alan: geçici dosya yok, eski içerik yenisiyle değişir =="
_mkdom n1.test
printf 'ESKI\n' > "${WEB_ROOT}/n1.test/public_html/maintenance.html"
rc="$(_suspend n1.test)"
assert_eq "$rc" "0" "suspend başarılı"
assert_contains "$(cat "${WEB_ROOT}/n1.test/public_html/maintenance.html")" "n1.test" "içerik yenilendi"
assert_eq "$(find "${WEB_ROOT}/n1.test/public_html" -mindepth 1 | wc -l | tr -d ' ')" "1" "yalnız maintenance.html var"

echo "== GUV2-05/B2: alan dizini kök-yalnız değil => suspend REDDEDİLİR, hiçbir şey yazılmaz =="
# shellcheck disable=SC2329
_gate_case() { # etiket alan
    local label="$1" d="$2" before after vh_before
    before="$(find "${WEB_ROOT}/${d}/" | sort)"
    vh_before="$(cat "${SA}/${d}.conf")"
    local rc; rc="$(_suspend "$d")"
    after="$(find "${WEB_ROOT}/${d}/" | sort)"
    local out; out="$(cat "${WORK}/.cikti")"
    assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "${label}: suspend sıfır olmayan çıkış"
    assert_eq "$([[ "$after" == "$before" ]] && echo ayni || echo degisti)" "ayni" "${label}: alan dizininde hiçbir dosya yazılmadı/oluşmadı (.suspended, maintenance.html yok)"
    assert_eq "$([[ "$(cat "${SA}/${d}.conf")" == "$vh_before" ]] && echo ayni || echo degisti)" "ayni" "${label}: vhost değişmedi"
    assert_eq "$(ident_n ROOT runuser "")" "0" "${label}: W kimliğiyle de hiçbir çağrı yok"
    assert_eq "$(ident_n ROOT touch "")" "0" "${label}: kök touch yok"
    assert_contains "$out" "REDDEDİLDİ" "${label}: ileti 'REDDEDİLDİ'"
    assert_contains "$out" "harden-fs" "${label}: ileti harden-fs'e yönlendirir"
    assert_contains "$out" "--apply" "${label}: ileti '--apply' der"
    assert_contains "$out" "$d" "${label}: ileti alan adını söyler"
}
_mkdom g1.test
FAKE_W_BASE="${WEB_ROOT}/g1.test"; FAKE_W_SNAME="g1_test"
_gate_case "W sahipli alan dizini" g1.test
FAKE_W_BASE=""
for mode in 775 757 777 770; do
    _mkdom "g${mode}.test"
    command chmod "$mode" "${WEB_ROOT}/g${mode}.test"
    _gate_case "mod ${mode}" "g${mode}.test"
done
mkdir -p "${WORK}/bag-hedef/public_html"
ln -s "${WORK}/bag-hedef" "${WEB_ROOT}/bag.test"
printf 'server {\n    server_name bag.test;\n}\n' > "${SA}/bag.test.conf"
_gate_case "alan dizini sembolik bağ" bag.test
assert_eq "$(find "${WORK}/bag-hedef" -mindepth 1 | wc -l | tr -d ' ')" "1" "bağın hedefine (bag-hedef) hiçbir dosya yazılmadı"

echo "== YEŞİL: kök-yalnız alan dizininde suspend sürer =="
_mkdom ok.test
rc="$(_suspend ok.test)"
assert_eq "$rc" "0" "kök-yalnız alan dizini: suspend başarılı"

echo "== unsuspend: '.suspended' silmesi kök kalır, bağı izlemez =="
_mkdom u1.test
: > "${WEB_ROOT}/u1.test/.suspended"
ident_reset
( _domain_unsuspend u1.test ) > "${WORK}/.cikti" 2>&1; rc=$?
assert_eq "$rc" "0" "unsuspend başarılı"
assert_eq "$(_kind "${WEB_ROOT}/u1.test/.suspended")" "yok" ".suspended silindi"
assert_eq "$(ident_n ROOT runuser "")" "0" "silme W kimliğiyle değil (kök)"
_mkdom u2.test
printf 'KORUNMALI\n' > "${WORK}/victim2"
ln -s "${WORK}/victim2" "${WEB_ROOT}/u2.test/.suspended"
ident_reset
( _domain_unsuspend u2.test ) > "${WORK}/.cikti" 2>&1; rc=$?
assert_eq "$(_kind "${WEB_ROOT}/u2.test/.suspended")" "yok" "bağ kendisi silindi"
assert_eq "$(cat "${WORK}/victim2")" "KORUNMALI" "bağın hedef dosyası silinmedi/değişmedi"

echo "== suspend -> unsuspend gidiş-dönüş =="
_suspend ok.test > /dev/null
( _domain_unsuspend ok.test ) > "${WORK}/.cikti" 2>&1
assert_eq "$(_kind "${WEB_ROOT}/ok.test/.suspended")" "yok" "gidiş-dönüş sonrası .suspended yok"

command rm -rf "$WORK"
test_summary
