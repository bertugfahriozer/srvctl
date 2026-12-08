#!/bin/bash
# fix4 karar 1 (GUV2-01): geri-alma kaydı satır enjeksiyonu.
#  - _fs_record_before glob yerine SABİT ad listesini kaydeder (adı satır sonu içeren dosya kayda sahte satır eklemez).
#  - _fs_revert HİÇBİR chown/chmod yapmadan önce kaydın TÜM satırlarını doğrular; tek geçersiz satırda revert bütünüyle
#    REDDEDİLİR, kayıt korunur. Geçerli satır: yol tam "$base" ya da "$base/<ad>" (ad sabit listede); sahip root ya da
#    bu alanın web_<sname>'i; mod ^0?[0-7]{3}$ (setuid/setgid/sticky YOK). Eski (glob ile yazılmış) kayıtlar da aynı kapıdan geçer.
# Taklitler: chown/chmod/runuser çağrıları kaydedilir (macOS'ta kök yok), hiçbiri gerçek dosyaya dokunmaz.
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
VICTIM="${WEB_ROOT}/hedef-dosya"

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

FIXED_NAMES=(dev etc lib lib64 usr proc public_html private logs tmp sessions releases shared .credentials .srvctl-meta .deploy-repo)

# shellcheck disable=SC2329
_mk_base() { # alan adı => ağaç (tüm sabit adlar mevcut)
    local b="${WEB_ROOT}/$1" n
    mkdir -p "$b"
    for n in dev etc lib lib64 usr proc public_html private logs tmp sessions releases shared; do mkdir -p "$b/$n"; done
    for n in .credentials .srvctl-meta .deploy-repo; do printf 'x\n' > "$b/$n"; done
}
# shellcheck disable=SC2329
_valid_head() { # base sname => geçerli kayıt başı
    printf '%s root 755\n%s/public_html web_%s 750\n%s/.credentials root 600\n' "$1" "$1" "$2" "$1"
}
# shellcheck disable=SC2329
_valid_tail() { printf '%s/shared web_%s 750\n' "$1" "$2"; }
# shellcheck disable=SC2329
_run_revert() { # kayıt => çıkış kodu (çıktı .cikti'ya); istenen alan kaydın ilk satırındaki dizin adıdır
    local first
    : > "$CALLS"
    read -r first _ < "$1"
    _fs_revert "$1" "${first##*/}" > "${WEB_ROOT}/.cikti" 2>&1
    echo $?
}

echo "== PoC GUV2-01: adında satır sonu olan dosya kayda sahte satır eklemez =="
_mk_base poc.test
b="${WEB_ROOT}/poc.test"
evil=$'x root 4755\nz'
printf 'x\n' > "${b}/${evil}"
printf 'x\n' > "${b}/x"
printf 'x\n' > "$b/index.php"
printf 'x\n' > "$b/.hidden"
printf 'x\n' > "$b/a b"
rec="${WEB_ROOT}/poc.rec"
_fs_record_before "$b" "$rec"
assert_not_contains "$(cat "$rec")" "x root 4755" "kayıtta sahte 'x root 4755' satırı YOK (adı satır sonu içeren dosya)"
assert_eq "$(grep -c "^${b}/x " "$rec" | tr -d ' ')" "0" "kayıtta '<alan>/x' satırı hiç yok (sabit listede değil)"
assert_not_contains "$(cat "$rec")" "index.php" "sabit listede olmayan dosya kaydedilmedi"
assert_not_contains "$(cat "$rec")" ".hidden" "sabit listede olmayan gizli dosya kaydedilmedi"
assert_not_contains "$(cat "$rec")" "${b}/a b" "boşluklu ad kaydedilmedi"
assert_eq "$(wc -l < "$rec" | tr -d ' ')" "$(( ${#FIXED_NAMES[@]} + 1 ))" "kayıt = alan dizini + 16 sabit ad (hepsi mevcut)"
assert_eq "$(sed -n '1p' "$rec" | cut -d' ' -f1)" "$b" "ilk satır alan dizininin kendisi"
for n in "${FIXED_NAMES[@]}"; do
    assert_contains "$(cat "$rec")" "${b}/${n} " "sabit ad kaydedildi: ${n}"
done
bad=0
while IFS= read -r line; do
    # shellcheck disable=SC2086  # satır alanlara kasıtlı bölünür
    set -- $line
    [[ $# -eq 3 ]] || bad=$((bad + 1))
done < "$rec"
assert_eq "$bad" "0" "her kayıt satırı tam 3 alan"

echo "== PoC GUV2-01: eski (glob) biçimiyle yazılmış sahte satırlı kayıt => revert RED, hiçbir chown/chmod yok =="
old="${WEB_ROOT}/poc-eski.rec"
{
    printf '%s root 755\n' "$b"
    printf '%s/public_html web_poc_test 750\n' "$b"
    printf '%s/x root 4755\nz me 755\n' "$b"
    printf '%s/shared web_poc_test 750\n' "$b"
} > "$old"
before="$(cat "$old")"
rc="$(_run_revert "$old")"
assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "sahte satırlı eski kayıt: revert REDDEDİLDİ"
assert_eq "$(cat "$CALLS")" "" "hiçbir chown/chmod/runuser çağrılmadı (geçerli satırlara da dokunulmadı)"
assert_not_contains "$(cat "$CALLS")" "4755" "setuid modu hiçbir çağrıda yok"
assert_eq "$(cat "$old")" "$before" "kayıt korundu"
assert_contains "$(cat "${WEB_ROOT}/.cikti")" "REDDEDİLDİ" "net ret iletisi"

echo "== geçersiz satırlar: tek satır bile geçersizse revert BÜTÜNÜYLE reddedilir =="
_mk_base kg.test
b="${WEB_ROOT}/kg.test"
BAD=(
    "/etc/passwd root 644"
    "${VICTIM} root 777"
    "${b}/../hedef-dosya root 777"
    "${b}/public_html/../../hedef-dosya root 777"
    "${b}/. root 755"
    "${b}/.. root 755"
    "${b}/evil root 755"
    "${b}/index.php root 644"
    "${b}/public_html/alt root 755"
    "${b}x root 755"
    "${b}/ root 755"
    "${b}//public_html root 755"
    "${b}/pub* root 755"
    "${b}/public_html web_baska_test 755"
    "${b}/public_html nobody 755"
    "${b}/public_html root:root 755"
    "${b}/public_html root 4755"
    "${b}/public_html root 2755"
    "${b}/public_html root 1777"
    "${b}/public_html root 04755"
    "${b}/public_html root 7777"
    "${b}/public_html root 0o755"
    "${b}/public_html root 75"
    "${b}/public_html root 888"
    "${b}/public_html root rwx"
    "${b}/public_html root 755 fazla"
    "${b}/public_html root"
    "${b}/public_html"
    ""
    "${b}/lib root +x"
)
n=0
for row in "${BAD[@]}"; do
    n=$((n + 1))
    rec="${WEB_ROOT}/kg-${n}.rec"
    { _valid_head "$b" kg_test; printf '%s\n' "$row"; _valid_tail "$b" kg_test; } > "$rec"
    before="$(cat "$rec")"
    rc="$(_run_revert "$rec")"
    assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "geçersiz satır #${n} '${row}': revert RED"
    assert_eq "$(cat "$CALLS")" "" "geçersiz satır #${n}: hiçbir chown/chmod/runuser yok (geçerli satırlar da uygulanmadı)"
    assert_eq "$(cat "$rec")" "$before" "geçersiz satır #${n}: kayıt korundu"
done

echo "== eski glob kaydı: sabit listede olmayan ad içeriyorsa RED =="
rec="${WEB_ROOT}/kg-eski.rec"
{ _valid_head "$b" kg_test; printf '%s/README root 644\n' "$b"; } > "$rec"
rc="$(_run_revert "$rec")"
assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "eski kayıttaki sabit-dışı ad: RED"
assert_eq "$(cat "$CALLS")" "" "eski kayıt reddinde hiçbir işlem yok"

echo "== geçerli kayıt: uygulanır (sabit listenin TÜM adları, mod biçimleri) =="
_mk_base ok.test
b="${WEB_ROOT}/ok.test"
rec="${WEB_ROOT}/ok.rec"
{
    printf '%s root 0755\n' "$b"
    for n in "${FIXED_NAMES[@]}"; do
        case "$n" in
            public_html|private|logs|tmp|sessions|releases|shared) printf '%s/%s web_ok_test 770\n' "$b" "$n" ;;
            *) printf '%s/%s root 640\n' "$b" "$n" ;;
        esac
    done
} > "$rec"
rc="$(_run_revert "$rec")"
assert_eq "$rc" "0" "tamamen geçerli kayıt: revert başarılı"
assert_eq "$(grep -c '^chown' "$CALLS" | tr -d ' ')" "$(( ${#FIXED_NAMES[@]} + 1 ))" "her satır için chown -h çağrıldı"
assert_eq "$(grep '^chown' "$CALLS" | tail -n 1)" "chown -h root:root ${b}" "alan dizini EN SON"
assert_eq "$([[ -f "$rec" ]] && echo var || echo yok)" "var" "kayıt dosyası revert işlevince silinmez (silme çağıranda)"

echo "== kaydedilen kayıt (_fs_record_before) kendi doğrulamasından geçer (gidiş-dönüş) =="
_mk_base gd.test
b="${WEB_ROOT}/gd.test"
printf 'x\n' > "$b/index.php"
rec="${WEB_ROOT}/gd.rec"
# shellcheck disable=SC2329
rc="$( _stat_owner() { printf 'root\n'; }; _fs_record_before "$b" "$rec"; _run_revert "$rec" )"
assert_eq "$rc" "0" "gerçek sahipliklerle (root) kaydedilen kayıt geri alınır"

echo "== _harden_fs_revert uçtan uca: geçersiz kayıt => hata, kayıt dosyası KORUNUR =="
_mk_base ue.test
b="${WEB_ROOT}/ue.test"
mkdir -p "${SRVCTL_STATE_DIR}/ue.test"
rec="${SRVCTL_STATE_DIR}/ue.test/fs-before"
{ _valid_head "$b" ue_test; printf '%s root 777\n' "$VICTIM"; } > "$rec"
before="$(cat "$rec")"
: > "$CALLS"
( _harden_fs_revert ue.test ) > "${WEB_ROOT}/.cikti" 2>&1; rc=$?
assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "_harden_fs_revert sıfır olmayan çıkış"
assert_eq "$(cat "$CALLS")" "" "hiçbir chown/chmod/runuser yok"
assert_eq "$(cat "$rec")" "$before" "fs-before kaydı silinmedi/değişmedi"

command rm -rf "$WEB_ROOT" "$SRVCTL_STATE_DIR"
test_summary
