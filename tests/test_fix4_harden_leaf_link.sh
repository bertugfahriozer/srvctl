#!/bin/bash
# fix4 karar 6 + fix5 karar 1 (GUV3-01): 'harden-fs --apply' W yaprağı sembolik bağsa YALNIZ deploy'un
# 'public_html -> releases/<id>[/public]' (göreli, <id> release kimliği deseni) bağını kabul eder: bağın KENDİSİNE
# 'chown -h W:W' verilir, bağ izlenmez. Başka her bağ (başka yaprak, mutlak yol, '..', başka hedef) RED, değişiklik 0
# (önce TÜM yapraklar doğrulanır). Kök kontrol dosyaları/chroot dizinleri bağıysa ret SÜRER.
# Taklitler: chown kaydedilir (macOS'ta kök yok); 'runuser' çekirdeğin izin denetimini taklit eder (yalnız kendi ağacı).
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
OUTSIDE="${WEB_ROOT}/disarida"; mkdir -p "$OUTSIDE"
VICTIM_DIR="${OUTSIDE}/hedef-dizin"

# shellcheck disable=SC2329
log_action() { :; }
# shellcheck disable=SC2329
_deploy_lock() { :; }
# shellcheck disable=SC2329
flock() { :; }
# shellcheck disable=SC2329
chown() { printf 'chown %s\n' "$*" >> "$CALLS"; return 0; }
# shellcheck disable=SC2329
runuser() {
    local user="$2" tgt="${*: -1}"
    shift 3
    printf 'runuser %s %s\n' "$user" "$*" >> "$CALLS"
    [[ -L "$tgt" ]] && tgt="$(readlink "$tgt")"
    case "$tgt" in "${WEB_ROOT}/lk"*) ;; *) return 1 ;; esac
    command "$@"
}

# alan ağacına (WEB_ROOT) dokunan çağrılar; durum dizininin sıkılaştırması (secure_dir) sayılmaz
# shellcheck disable=SC2329
_web_calls() { grep -F "$WEB_ROOT" "$CALLS" || true; }
# shellcheck disable=SC2329
_victims_reset() { mkdir -p "$VICTIM_DIR/cache"; command chmod 700 "$VICTIM_DIR" "$VICTIM_DIR/cache"; : > "$CALLS"; }
# shellcheck disable=SC2329
_mk_domain() {
    local d="${WEB_ROOT}/$1"
    mkdir -p "$d"/{public_html,private/writable,logs,tmp,sessions,releases,dev,etc,lib,lib64,usr}
    mkdir -p "$d"/shared/writable/{cache,logs,session,uploads}
    : > "$d/shared/.env"
    printf 'x\n' > "$d/.credentials"
    printf 'FRAMEWORK=ci4\n' > "$d/.srvctl-meta"
}
# shellcheck disable=SC2329
_apply() { _harden_fs_apply "$1" >"${WEB_ROOT}/.cikti" 2>&1; echo $?; }
# shellcheck disable=SC2329
_marker() { [[ -f "${SRVCTL_STATE_DIR}/$1/hardened" ]] && echo var || echo yok; }

RID="20261130_101500_a1b2c3"
echo "== deploy düzeni: public_html -> releases/<id> (göreli bağ) =="
_victims_reset; _mk_domain lk0.test
b="${WEB_ROOT}/lk0.test"
mkdir -p "$b/releases/${RID}"; printf '<?php\n' > "$b/releases/${RID}/index.php"
rmdir "$b/public_html"; ln -s "releases/${RID}" "$b/public_html"
rc="$(_apply lk0.test)"
assert_eq "$rc" "0" "deploy edilmiş alan: harden-fs --apply BAŞARILI (ret yok)"
assert_eq "$(_marker lk0.test)" "var" "hardened işareti yazıldı"
assert_contains "$(cat "$CALLS")" "chown -h web_lk0_test:web_lk0_test ${b}/public_html" "bağın KENDİSİNE chown -h W:W"
assert_eq "$(grep -c "chown -R .*${b}/public_html" "$CALLS" | tr -d ' ')" "0" "bağ yoluna chown -R çağrılmadı"
assert_eq "$(grep -c "${b}/public_html/" "$CALLS" | tr -d ' ')" "0" "bağın altındaki hiçbir yola işlem yok"
assert_eq "$(grep -c "chown [^ ]* [^ ]* ${b}/releases/${RID}\$" "$CALLS" | tr -d ' ')" "0" "bağ hedefi (releases/<id>) bağ üzerinden DEĞİL, yalnız releases kökü üzerinden ele alınır"
assert_eq "$([[ -L "$b/public_html" ]] && echo bag || echo degil)" "bag" "public_html hâlâ bağ (silinmedi/değiştirilmedi)"
assert_eq "$(readlink "$b/public_html")" "releases/${RID}" "bağ hedefi aynı"

assert_eq "$(grep -c "chown -R .*${b}/releases" "$CALLS" | tr -d ' ')" "0" "releases W'ye özyinelemeli VERİLMEDİ (adım B: düğüm kök sahipli, release dizinlerine dokunulmaz)"
assert_contains "$(cat "$CALLS")" "chown -h root:root ${b}/releases" "releases düğümünün KENDİSİ root:root yapıldı"

echo "== deploy düzeni: public_html -> releases/<id>/public (göreli bağ) da kabul =="
_victims_reset; _mk_domain lk0b.test
b="${WEB_ROOT}/lk0b.test"
mkdir -p "$b/releases/${RID}/public"
rmdir "$b/public_html"; ln -s "releases/${RID}/public" "$b/public_html"
rc="$(_apply lk0b.test)"
assert_eq "$rc" "0" "releases/<id>/public: harden-fs --apply BAŞARILI"
assert_contains "$(cat "$CALLS")" "chown -h web_lk0b_test:web_lk0b_test ${b}/public_html" "bağın KENDİSİNE chown -h W:W"

echo "== her W yaprağı bağ (public_html -> releases/<id> dışında): RED, hiçbir değişiklik yok =="
i=0
for leaf in public_html private logs tmp sessions releases shared; do
    i=$((i + 1))
    d="lk${i}.test"
    _victims_reset; _mk_domain "$d"
    b="${WEB_ROOT}/${d}"
    command rm -rf "${b:?}/${leaf}"; ln -s "$VICTIM_DIR" "${b}/${leaf}"
    rc="$(_apply "$d")"
    assert_eq "$rc" "1" "[${leaf}] başka alana bağ: harden-fs REDDETTİ"
    assert_eq "$(_marker "$d")" "yok" "[${leaf}] hardened işareti YAZILMADI"
    assert_eq "$(_web_calls)" "" "[${leaf}] alan ağacında hiçbir chown/chmod/runuser çağrılmadı (değişiklik 0)"
    assert_eq "$(_stat_mode "$VICTIM_DIR")" "700" "[${leaf}] hedef dizin modu değişmedi"
    assert_eq "$(readlink "${b}/${leaf}")" "$VICTIM_DIR" "[${leaf}] bağ yerinde"
    assert_contains "$(cat "${WEB_ROOT}/.cikti")" "REDDEDİLDİ" "[${leaf}] net ret iletisi"
done

echo "== PoC GUV3-01: shared -> /başka/alan/shared (meşru public_html bağıyla birlikte) =="
_victims_reset; _mk_domain lk30.test
b="${WEB_ROOT}/lk30.test"
rmdir "$b/public_html"; ln -s "releases/${RID}" "$b/public_html"
command rm -rf "${b:?}/shared"; ln -s "${OUTSIDE}/baska-alan/shared" "$b/shared"
rc="$(_apply lk30.test)"
assert_eq "$rc" "1" "shared bağı: harden-fs RED"
assert_eq "$(_web_calls)" "" "meşru public_html bağına da chown yok: önce TÜM yapraklar doğrulanır (değişiklik 0)"
assert_eq "$(_marker lk30.test)" "yok" "hardened işareti YOK"

echo "== public_html bağı: yalnız göreli releases/<id>[/public] =="
BADLINKS=(
    "${OUTSIDE}/baska-alan/public_html"
    "/var/www/baska.test/releases/${RID}"
    "${b}/releases/${RID}"
    "releases/${RID}/../../../etc"
    "releases/../releases/${RID}"
    "../baska.test/releases/${RID}"
    "releases/${RID}/public/x"
    "releases/${RID}/public/public"
    "releases/${RID}/"
    "releases/${RID}/.."
    "releases//${RID}"
    "releases/x"
    "releases/20261130"
    "releases/99999999_999999_zzzzzz"
    "releases/${RID}x"
    "releases/"
    "releases"
    "./releases/${RID}"
    "current"
    "shared/${RID}"
)
n=40
for tgt in "${BADLINKS[@]}"; do
    n=$((n + 1))
    d="lk${n}.test"
    _victims_reset; _mk_domain "$d"
    b="${WEB_ROOT}/${d}"
    rmdir "$b/public_html"; ln -s "$tgt" "$b/public_html"
    rc="$(_apply "$d")"
    assert_eq "$rc" "1" "public_html -> '${tgt}': RED"
    assert_eq "$(_web_calls)" "" "public_html -> '${tgt}': değişiklik 0"
done
for tgt in "releases/${RID}" "releases/${RID}/public" "releases/20261130_235959" "releases/20261130_235959/public"; do
    n=$((n + 1))
    d="lk${n}.test"
    _victims_reset; _mk_domain "$d"
    b="${WEB_ROOT}/${d}"
    rmdir "$b/public_html"; ln -s "$tgt" "$b/public_html"
    rc="$(_apply "$d")"
    assert_eq "$rc" "0" "public_html -> '${tgt}': KABUL"
done

echo "== bağsız alan: davranış değişmedi (chown -R W:W yaprak, base root) =="
_victims_reset; _mk_domain lk20.test
b="${WEB_ROOT}/lk20.test"
rc="$(_apply lk20.test)"
assert_eq "$rc" "0" "bağsız alan başarılı"
assert_contains "$(cat "$CALLS")" "chown -R web_lk20_test:web_lk20_test ${b}/public_html" "gerçek dizin: chown -R W:W"
assert_contains "$(cat "$CALLS")" "chown root:root ${b}" "alan dizini root"

echo "== kök kontrol dosyası / chroot dizini bağı: ret SÜRER (karar 6 yalnız W yaprakları) =="
_victims_reset; _mk_domain lk21.test
b="${WEB_ROOT}/lk21.test"
rmdir "$b/lib"; ln -s "$VICTIM_DIR" "$b/lib"
rc="$(_apply lk21.test)"
assert_eq "$rc" "1" "chroot lib bağı: REDDEDİLDİ"
assert_eq "$(_marker lk21.test)" "yok" "hardened işareti YAZILMADI"
assert_eq "$(_stat_mode "$VICTIM_DIR")" "700" "hedef dizin modu değişmedi"
_victims_reset; _mk_domain lk22.test
b="${WEB_ROOT}/lk22.test"
command rm -f "$b/.credentials"; ln -s "${OUTSIDE}/yok-dosya" "$b/.credentials"
rc="$(_apply lk22.test)"
assert_eq "$rc" "1" ".credentials bağı: REDDEDİLDİ"
assert_eq "$([[ -e "${OUTSIDE}/yok-dosya" ]] && echo var || echo yok)" "yok" "sarkan hedef yaratılmadı"

command rm -rf "$WEB_ROOT" "$SRVCTL_STATE_DIR"
test_summary
