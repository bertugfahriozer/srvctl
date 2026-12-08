#!/bin/bash
# releases/ 751 ile 'diğer' için geçilebilir olduğundan harden-fs releases altındaki DOĞRUDAN girdileri tarar (katman azalması telafisi):
#  - 'diğer' biti açık dizin: --apply yalnız o dizinin KENDİ modundan o-rwx düşer (özyinelemesiz, bağ izlenmeden, web kullanıcısı
#    kimliğiyle — kök kiracı sahipli yolda chmod yapmaz); kuru kip yalnız satır satır listeler
#  - dizin olmayan girdiler (bağ, dosya) her kipte yalnız bildirilir, dokunulmaz
#  - düşürme başarısızsa apply uyarır ve sürer (savunma katmanı)
# Kök yok: kimlik ayrımı tests/fix4_ident.sh (runuser taklidi W kimliğiyle çalıştırır, kök-yalnız dizine yazamaz).
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SRVCTL_RATE_PROFILES="${REPO_ROOT}/conf/rate-profiles.conf"
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/hfscan.XXXXXX")"
WORK="$(cd "$WORK" && pwd -P)"
export WORK
trap 'command rm -rf "$WORK"' EXIT
export WEB_ROOT="${WORK}/www"
export SRVCTL_STATE_DIR="${WORK}/state"
export SRVCTL_MOUNTINFO="${WORK}/mountinfo"
mkdir -p "$WEB_ROOT" "$SRVCTL_STATE_DIR"
: > "$SRVCTL_MOUNTINFO"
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
source "${REPO_ROOT}/lib/domain.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/security.sh"
# shellcheck disable=SC2329
_deploy_lock() { :; }
# shellcheck disable=SC2329
flock() { :; }
WEBFAIL=0
# Yetki düşürme taklidi: gerçek yardımcı id/uid ister; burada ident runuser taklidi (W kimliği) kullanılır. WEBFAIL=1 => düşürme yok.
# shellcheck disable=SC2329
_domain_run_as_web_user() { local u="$1"; shift; (( WEBFAIL == 0 )) || return 1; runuser -u "$u" -- "$@"; }
ident_setup
RID1=20260101_000001; RID2=20260102_000002; RID3=20260103_000003; RID4=20260104_000004

_mkdom() { # alan => releases altında karışık girdiler: 750 (temiz), 755/751/777 (açık), gizli 755, iç içe 755, bağ ×2, dosya
    local d="${WEB_ROOT}/$1" r="${WEB_ROOT}/$1/releases"
    mkdir -p "$d"/{public_html,private/writable,logs,tmp,sessions,dev,etc,lib,lib64,usr} "$d"/shared/writable/{cache,logs,session,uploads}
    : > "$d/shared/.env"; printf 'x\n' > "$d/.credentials"; printf 'FRAMEWORK=ci4\n' > "$d/.srvctl-meta"
    mkdir -p "$r/${RID1}" "$r/${RID2}/public" "$r/${RID3}" "$r/${RID4}" "$r/.gizli"
    command chmod 750 "$r/${RID1}"
    command chmod 755 "$r/${RID2}" "$r/${RID2}/public" "$r/.gizli"
    command chmod 751 "$r/${RID3}"
    command chmod 777 "$r/${RID4}"
    mkdir -p "${WORK}/disarida"; command chmod 755 "${WORK}/disarida"
    ln -s "${WORK}/disarida" "$r/dis-bag"; ln -s "$r/${RID1}" "$r/current-bag"
    printf 'x\n' > "$r/stray.txt"; command chmod 644 "$r/stray.txt"
    command chmod 751 "$d"; command chmod 751 "$r"
}
_modes() { # alan => releases girdilerinin modları (karşılaştırma için)
    local r="${WEB_ROOT}/$1/releases" e
    for e in "$r"/* "$r"/.gizli "$r/${RID2}/public"; do printf '%s=%s\n' "${e#"$r"/}" "$(_stat_mode "$e")"; done
}

echo "== kuru kip: açık dizinler ve dizin olmayan girdiler satır satır listelenir, hiçbir şey değişmez =="
_mkdom sc.test; b="${WEB_ROOT}/sc.test"; r="${b}/releases"
before="$(_modes sc.test)"; ident_reset
out="$(_harden_fs_dry sc.test 2>&1)"
for rid in "$RID2" "$RID3" "$RID4"; do
    assert_contains "$out" "${r}/${rid} -> diğer bitleri açık" "kuru: ${rid} listelendi"
done
assert_contains "$out" "${r}/.gizli -> diğer bitleri açık" "kuru: gizli dizin listelendi"
assert_contains "$out" "${r}/${RID2} -> diğer bitleri açık (755)" "kuru: mevcut mod yazılır"
assert_not_contains "$out" "${r}/${RID1} -> diğer bitleri açık" "kuru: 750 dizin listelenmedi"
assert_contains "$out" "${r}/dis-bag -> dizin değil (bağ/dosya): yalnız bildirim" "kuru: dış bağ bildirildi"
assert_contains "$out" "${r}/current-bag -> dizin değil (bağ/dosya): yalnız bildirim" "kuru: iç bağ bildirildi"
assert_contains "$out" "${r}/stray.txt -> dizin değil (bağ/dosya): yalnız bildirim" "kuru: dosya bildirildi"
assert_not_contains "$out" "${r}/${RID2}/public ->" "kuru: iç içe dizin taranmadı (özyinelemesiz)"
assert_eq "$(_modes sc.test)" "$before" "kuru: hiçbir mod değişmedi"
assert_eq "$(ident_n ROOT chmod "")" "0" "kuru: chmod çağrısı yok"
assert_eq "$(ident_n ROOT runuser "")" "0" "kuru: yetki düşürme çağrısı yok"

echo "== --apply: yalnız açık dizinlerin KENDİ modundan o-rwx düşer; web kimliğiyle; kök releases altında chmod yapmaz =="
before="$(_modes sc.test)"; ident_reset
( _harden_fs_apply sc.test ) > "${WORK}/.cikti" 2>&1; rc=$?
out="$(cat "${WORK}/.cikti")"
assert_eq "$rc" "0" "--apply başarılı"
assert_eq "$(_stat_mode "${r}/${RID1}")" "750" "750 dizin aynı"
assert_eq "$(_stat_mode "${r}/${RID2}")" "750" "755 -> 750"
assert_eq "$(_stat_mode "${r}/${RID3}")" "750" "751 -> 750"
assert_eq "$(_stat_mode "${r}/${RID4}")" "770" "777 -> 770 (yalnız o bitleri düştü, grup korundu)"
assert_eq "$(_stat_mode "${r}/.gizli")" "750" "gizli dizin 755 -> 750"
assert_eq "$(_stat_mode "${r}/${RID2}/public")" "755" "iç içe dizin DOKUNULMADI (özyinelemesiz)"
assert_eq "$(_stat_mode "${WORK}/disarida")" "755" "dış bağ hedefi DOKUNULMADI (bağ izlenmedi)"
assert_eq "$(_stat_mode "${r}/stray.txt")" "644" "dosya DOKUNULMADI"
assert_eq "$([[ -L "${r}/dis-bag" && -L "${r}/current-bag" ]] && echo bag || echo bozuk)" "bag" "bağlar yerinde (silinmedi/değişmedi)"
assert_eq "$(ident_n ROOT runuser "-u web_sc_test -- chmod o-rwx ${r}/")" "4" "dört dizin web kullanıcısı kimliğiyle düşürüldü"
assert_eq "$(ident_n W chmod "o-rwx ${r}/")" "4" "chmod W kimliğiyle çalıştı"
assert_eq "$(ident_n ROOT chmod "${r}/")" "0" "kök releases altında HİÇ chmod çağırmadı"
assert_eq "$(ident_n ROOT chown "${r}/")" "0" "kök releases altında HİÇ chown çağırmadı"
assert_eq "$(ident_n ROOT runuser "dis-bag")" "0" "bağ girdisi için düşürme çağrılmadı"
assert_eq "$(ident_n ROOT runuser "stray.txt")" "0" "dosya girdisi için düşürme çağrılmadı"
assert_contains "$out" "${r}/dis-bag -> dizin değil (bağ/dosya): yalnız bildirim" "apply: bağ yine bildirildi"
assert_contains "$out" "${r}/stray.txt -> dizin değil (bağ/dosya): yalnız bildirim" "apply: dosya yine bildirildi"
assert_eq "$(_stat_mode "$r")" "751" "releases düğümü 751"

echo "== ikinci --apply: açık dizin kalmadı, yeni düşürme yok =="
ident_reset
rm -f "${SRVCTL_STATE_DIR}/sc.test/hardened"
( _harden_fs_apply sc.test ) > "${WORK}/.cikti" 2>&1; rc=$?
assert_eq "$rc" "0" "ikinci --apply başarılı"
assert_eq "$(ident_n ROOT runuser "o-rwx")" "0" "açık dizin kalmadığından düşürme çağrısı yok"

echo "== düşürme başarısız: apply uyarır ve sürer, mod değişmez =="
_mkdom fl.test; rf="${WEB_ROOT}/fl.test/releases"; ident_reset; WEBFAIL=1
( _harden_fs_apply fl.test ) > "${WORK}/.cikti" 2>&1; rc=$?
WEBFAIL=0
assert_eq "$rc" "0" "apply başarılı (savunma katmanı apply'ı düşürmez)"
assert_contains "$(cat "${WORK}/.cikti")" "${rf}/${RID2} diğer bitleri kapatılamadı (755)" "kapatılamayan dizin için uyarı"
assert_eq "$(_stat_mode "${rf}/${RID2}")" "755" "mod değişmedi"
assert_eq "$([[ -f "${SRVCTL_STATE_DIR}/fl.test/hardened" ]] && echo var || echo yok)" "var" "hardened işareti yine yazıldı"

echo "== kiracı denetimli girdi adı iletiyi sahteleyemez (satır sonu, kaçış dizisi) =="
_mkdom ev.test; re="${WEB_ROOT}/ev.test/releases"
evil=$'sahte\nPASS: uygulandi\\n\033[31m'
mkdir "${re}/${evil}"; command chmod 755 "${re}/${evil}"
out="$(_harden_fs_dry ev.test 2>&1)"
assert_contains "$out" "${re}/sahte?PASS??uygulandi" "kuru: tehlikeli karakterler ? ile basıldı, girdi listelendi"
assert_not_contains "$out" $'\nPASS: uygulandi' "kuru: ad içindeki satır sonu yeni satır başlatmaz"
assert_not_contains "$out" $'\033[31m' "kuru: ad içindeki kaçış dizisi basılmadı"
( _harden_fs_apply ev.test ) > "${WORK}/.cikti" 2>&1
out="$(cat "${WORK}/.cikti")"
assert_contains "$out" "releases: ${re}/sahte?PASS??uygulandi" "apply: ileti güvenli adı basar"
assert_not_contains "$out" $'\nPASS: uygulandi' "apply: ad içindeki satır sonu/'\\n' yeni satır başlatmaz"
assert_not_contains "$out" $'\033[31m' "apply: ad içindeki kaçış dizisi basılmadı"
assert_eq "$(_stat_mode "${re}/${evil}")" "750" "tehlikeli adlı dizinin de o-rwx düştü"

echo "== releases sembolik bağ ise tarama atlanır (bağ izlenmez) =="
_mkdom ln.test; rl="${WEB_ROOT}/ln.test/releases"
mv "$rl" "${WORK}/gercek-releases"; ln -s "${WORK}/gercek-releases" "$rl"
ident_reset
out="$(_harden_fs_dry ln.test 2>&1)"
assert_not_contains "$out" "diğer bitleri açık" "kuru: bağ olan releases altı taranmadı"
assert_not_contains "$out" "dizin değil" "kuru: bağ olan releases altı taranmadı (dosya/bağ da yok)"
assert_eq "$(_stat_mode "${WORK}/gercek-releases/${RID2}")" "755" "hedefin altındaki dizin değişmedi"
assert_eq "$(ident_n ROOT runuser "")" "0" "yetki düşürme çağrısı yok"

echo "== releases yok: tarama sessiz =="
_mkdom nr.test; command rm -rf "${WEB_ROOT}/nr.test/releases"
out="$(_harden_fs_dry nr.test 2>&1)"
assert_not_contains "$out" "dizin değil" "releases yokken tarama çıktısı yok"

test_summary
