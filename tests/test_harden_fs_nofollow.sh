#!/bin/bash
# harden-fs --apply / --revert (SEC-W7B-01): kök, kiracının bağlarını İZLEMEZ.
#   Vektörler: bağ satırı (shared/.env), sarkan bağ (.credentials), kontrol dosyası
#   bağı (.srvctl-meta), chroot dizin bağı (lib), ara dizin bağı (shared/writable),
#   plan satırı yarışı (kontrol sonrası bağa çevirme), chroot içi kiracı yazılabilir dizin.
# Taklitler: chown kaydedilir (macOS'ta kök yok); 'runuser' çekirdeğin izin denetimini taklit eder
# (web kullanıcısı yalnız kendi ağacındaki dosyayı değiştirebilir, dış hedef EPERM).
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
VICTIM="${OUTSIDE}/hedef-dosya"
VICTIM_DIR="${OUTSIDE}/hedef-dizin"
RACE_PATH=""

# shellcheck disable=SC2329
log_action() { :; }
# shellcheck disable=SC2329
_deploy_lock() { :; }
# shellcheck disable=SC2329
flock() { :; }
# shellcheck disable=SC2329
chown() { printf 'chown %s\n' "$*" >> "$CALLS"; _race_swap "${*: -1}"; return 0; }
# shellcheck disable=SC2329
chmod() { _race_swap "${*: -1}"; command chmod "$@"; }
# shellcheck disable=SC2329
_race_swap() {
    [[ -n "$RACE_PATH" && "$1" == "$RACE_PATH" ]] || return 0
    ln -sf "$VICTIM" "$RACE_PATH"
    RACE_PATH=""
}
# shellcheck disable=SC2329
runuser() {
    local user="$2" last="${*: -1}" tgt="${*: -1}"
    shift 3
    printf 'runuser %s %s\n' "$user" "$*" >> "$CALLS"
    _race_swap "$last"
    [[ -L "$tgt" ]] && tgt="$(readlink "$tgt")"
    case "$tgt" in "${WEB_ROOT}/ana.test/"*) ;; *) return 1 ;; esac
    command "$@"
}

_victims_reset() {
    mkdir -p "$VICTIM_DIR/cache"
    printf 'DOKUNULMAMALI\n' > "$VICTIM"
    chmod 600 "$VICTIM"; command chmod 700 "$VICTIM_DIR" "$VICTIM_DIR/cache"
    : > "$CALLS"
}

_mk_domain() {
    local d="${WEB_ROOT}/$1"
    mkdir -p "$d"/{public_html,private/writable,logs,tmp,sessions,releases,dev,etc,lib,lib64,usr}
    mkdir -p "$d"/shared/writable/{cache,logs,session,uploads}
    : > "$d/shared/.env"
    printf 'x\n' > "$d/.credentials"
    printf 'FRAMEWORK=ci4\n' > "$d/.srvctl-meta"
}

_apply() { _harden_fs_apply "$1" >"${WEB_ROOT}/.cikti" 2>&1; echo $?; }
_mode() { _stat_mode "$1"; }
_marker() { [[ -f "${SRVCTL_STATE_DIR}/$1/hardened" ]] && echo var || echo yok; }

echo "== normal alan: uygulanır =="
_victims_reset; _mk_domain ana.test
rc="$(_apply ana.test)"
assert_eq "$rc" "0" "bağsız alan harden-fs başarılı"
assert_eq "$(_marker ana.test)" "var" "hardened işareti yazıldı"
assert_eq "$(_mode "${WEB_ROOT}/ana.test/shared/.env")" "640" "shared/.env 640"
assert_eq "$(_mode "${WEB_ROOT}/ana.test/private/writable")" "770" "private/writable 770"
assert_contains "$(cat "$CALLS")" "runuser web_ana_test chmod 640 ${WEB_ROOT}/ana.test/shared/.env" "web satırı web kullanıcısı kimliğiyle"

echo "== SEC-W7B-01: shared/.env -> dış dosya =="
_victims_reset; _mk_domain bag.test
ln -sf "$VICTIM" "${WEB_ROOT}/bag.test/shared/.env"
rc="$(_apply bag.test)"
assert_eq "$(_mode "$VICTIM")" "600" "bağ hedefinin modu değişmedi"
assert_not_contains "$(cat "$CALLS")" "$VICTIM" "hiçbir chown/chmod hedefe gitmedi"
assert_contains "$(cat "${WEB_ROOT}/.cikti")" "sembolik bağ var" "güvenlik olayı basıldı"

echo "== sarkan bağ: .credentials -> yok =="
_victims_reset; _mk_domain dg.test
ln -sf "${OUTSIDE}/yok-dosya" "${WEB_ROOT}/dg.test/.credentials"
rc="$(_apply dg.test)"
assert_eq "$rc" "1" "kontrol dosyası bağı: harden-fs REDDEDER"
assert_eq "$(_marker dg.test)" "yok" "hardened işareti YAZILMADI"
assert_eq "$([[ -e "${OUTSIDE}/yok-dosya" ]] && echo var || echo yok)" "yok" "sarkan hedef yaratılmadı"

echo "== .srvctl-meta -> dış dosya =="
_victims_reset; _mk_domain meta.test
ln -sf "$VICTIM" "${WEB_ROOT}/meta.test/.srvctl-meta"
rc="$(_apply meta.test)"
assert_eq "$rc" "1" ".srvctl-meta bağı REDDEDİLDİ"
assert_eq "$(cat "$VICTIM")" "DOKUNULMAMALI" "bağ hedefi truncate/yeniden yazılmadı"
assert_eq "$(_mode "$VICTIM")" "600" "bağ hedefi modu değişmedi"
out="$(_meta_rewrite_whitelist "${WEB_ROOT}/meta.test/.srvctl-meta")"
assert_eq "$out" "0 0" "whitelist yeniden yazımı bağı işlemez"
assert_eq "$(cat "$VICTIM")" "DOKUNULMAMALI" "whitelist hedefi ezmedi"

echo "== chroot dizin bağı: lib -> dış dizin =="
_victims_reset; _mk_domain lib.test
rmdir "${WEB_ROOT}/lib.test/lib"; ln -s "$VICTIM_DIR" "${WEB_ROOT}/lib.test/lib"
rc="$(_apply lib.test)"
assert_eq "$rc" "1" "lib bağı REDDEDİLDİ"
assert_eq "$(_mode "$VICTIM_DIR")" "700" "bağ hedef dizin modu değişmedi (755 olmadı)"
assert_eq "$(_mode "$VICTIM_DIR/cache")" "700" "hedef alt dizin modu değişmedi"

echo "== public_html -> dış dizin (fix5 karar 1: deploy düzeni dışı bağ RED, değişiklik yok) =="
_victims_reset; _mk_domain ph.test
rmdir "${WEB_ROOT}/ph.test/public_html"; ln -s "$VICTIM_DIR" "${WEB_ROOT}/ph.test/public_html"
rc="$(_apply ph.test)"
assert_eq "$rc" "1" "dış dizine bağ: harden-fs REDDETTİ"
assert_eq "$(_marker ph.test)" "yok" "hardened işareti YAZILMADI"
assert_not_contains "$(cat "$CALLS")" "chown -h web_ph_test:web_ph_test" "bağın kendisine de chown yok"
assert_eq "$(_mode "$VICTIM_DIR")" "700" "public_html bağ hedefi 750 olmadı"
assert_eq "$(_mode "$VICTIM_DIR/cache")" "700" "bağ hedefinin alt dizini değişmedi"
assert_not_contains "$(cat "$CALLS")" "$VICTIM_DIR" "hedefe chown/chmod yok"

echo "== public_html -> releases/<id> (deploy düzeni: bağın KENDİSİ W'ye verilir, bağ izlenmez) =="
_victims_reset; _mk_domain ph2.test
rmdir "${WEB_ROOT}/ph2.test/public_html"; ln -s "releases/20261130_101500_a1b2c3" "${WEB_ROOT}/ph2.test/public_html"
rc="$(_apply ph2.test)"
assert_eq "$rc" "0" "deploy bağı: harden-fs reddetmez"
assert_eq "$(_marker ph2.test)" "var" "hardened işareti yazıldı"
assert_contains "$(cat "$CALLS")" "chown -h web_ph2_test:web_ph2_test ${WEB_ROOT}/ph2.test/public_html" "bağın KENDİSİNE chown -h W:W"
assert_eq "$(grep -c "chown -R .*${WEB_ROOT}/ph2.test/public_html" "$CALLS" | tr -d ' ')" "0" "bağ yoluna chown -R ÇAĞRILMADI"

echo "== ara dizin bağı: shared/writable -> dış dizin =="
_victims_reset; _mk_domain ara.test
rmdir "${WEB_ROOT}"/ara.test/shared/writable/*; rmdir "${WEB_ROOT}/ara.test/shared/writable"
ln -s "$VICTIM_DIR" "${WEB_ROOT}/ara.test/shared/writable"
rc="$(_apply ara.test)"
assert_eq "$(_mode "$VICTIM_DIR/cache")" "700" "ara dizin bağı altındaki hedef değişmedi"
assert_not_contains "$(cat "$CALLS")" "$VICTIM_DIR" "hedef dizine chown/chmod yok"

echo "== yarış: kontrol sonrası shared/.env bağa çevrilir =="
_victims_reset; _mk_domain race.test
RACE_PATH="${WEB_ROOT}/race.test/shared/.env"
rc="$(_apply race.test)"
assert_eq "$(_mode "$VICTIM")" "600" "yarışta bağ hedefinin modu değişmedi"
RACE_PATH=""

echo "== chroot içi kiracı yazılabilir dizin/ACL bitleri temizlenir =="
_victims_reset; _mk_domain cw.test
mkdir -p "${WEB_ROOT}/cw.test/lib/x86_64-linux-gnu" "${WEB_ROOT}/cw.test/usr/lib/php"
command chmod 777 "${WEB_ROOT}/cw.test/lib/x86_64-linux-gnu" "${WEB_ROOT}/cw.test/usr/lib/php" "${WEB_ROOT}/cw.test/lib"
rc="$(_apply cw.test)"
assert_eq "$(_mode "${WEB_ROOT}/cw.test/lib/x86_64-linux-gnu")" "755" "lib/x86_64-linux-gnu go-w"
assert_eq "$(_mode "${WEB_ROOT}/cw.test/usr/lib/php")" "755" "usr/lib/php go-w"
assert_eq "$(_mode "${WEB_ROOT}/cw.test/lib")" "755" "lib 755"

echo "== dev/null 0666 korunur =="
_victims_reset; _mk_domain dv.test
: > "${WEB_ROOT}/dv.test/dev/null"; command chmod 666 "${WEB_ROOT}/dv.test/dev/null"
rc="$(_apply dv.test)"
assert_eq "$(_mode "${WEB_ROOT}/dv.test/dev/null")" "666" "chroot dev aygıt modu değişmedi"

echo "== --revert bağı izlemez =="
_victims_reset; _mk_domain rv.test
rmdir "${WEB_ROOT}/rv.test/public_html"; ln -s "$VICTIM" "${WEB_ROOT}/rv.test/public_html"
rec="${WEB_ROOT}/rv.rec"
printf '%s root 755\n%s web_rv_test 777\n' "${WEB_ROOT}/rv.test" "${WEB_ROOT}/rv.test/public_html" > "$rec"
_fs_revert "$rec" rv.test 2>/dev/null
assert_eq "$(_mode "$VICTIM")" "600" "revert bağ hedefinin modunu değiştirmedi"
assert_not_contains "$(cat "$CALLS")" "$VICTIM" "revert hedefe chown yapmadı"

echo "== SEC-SV-03: revert yarışı — kayıt girdisi chown sonrası bağa çevrilir =="
_victims_reset; _mk_domain rvr.test
b="${WEB_ROOT}/rvr.test"; rec="${WEB_ROOT}/rvr.rec"
printf '%s web_rvr_test 755\n%s/.credentials web_rvr_test 777\n%s/shared web_rvr_test 770\n' "$b" "$b" "$b" > "$rec"
RACE_PATH="${b}/.credentials"
_fs_revert "$rec" rvr.test >/dev/null 2>&1
RACE_PATH=""
assert_eq "$(_mode "$VICTIM")" "600" "yarışta bağ hedefinin modu 777 olmadı (chmod W kimliğiyle, çekirdek reddeder)"
assert_eq "$(grep '^chown' "$CALLS" | head -n 1)" "chown -h web_rvr_test:web_rvr_test ${b}/.credentials" "ilk chown alan içi girdi (alan kökü ilk DEĞİL)"
assert_eq "$(grep '^chown' "$CALLS" | tail -n 1)" "chown -h web_rvr_test:web_rvr_test ${b}" "alan kökünün chown'u EN SON"
assert_eq "$(grep -c '^runuser web_rvr_test chmod 770 ' "$CALLS" | tr -d ' ')" "1" "W kayıtlarında chmod runuser ile (W kimliği)"
assert_eq "$(grep '^runuser' "$CALLS" | tail -n 1)" "runuser web_rvr_test chmod 755 ${b}" "alan kökü modu da EN SON ve W kimliğiyle"

echo "== dry-run bağı gösterir =="
_victims_reset; _mk_domain dr.test
ln -sf "$VICTIM" "${WEB_ROOT}/dr.test/shared/.env"
out="$(_harden_fs_dry dr.test 2>&1)"
assert_contains "$out" "ATLANIR" "dry-run bağlı satırı ATLANIR diye işaretler"

command rm -rf "$WEB_ROOT" "$SRVCTL_STATE_DIR"
test_summary
