#!/bin/bash
# _apply_chroot_php_deps (SEC-W7B3-01 / SEC-W7B4-01): 'domain add/repair/php-switch' içindeki
# chroot kopyası kök yetkisiyle yapılır; hedef zincirinde bağ, sert bağ ya da kiracının
# yazabildiği/kök olmayan dizin varsa REDDEDİLİR ve hiçbir şey dışarı yazılmaz.
# Taklitler: 'php<ver> -i' (eklenti dizini) ve 'ldd' (bağımlılık listesi); /usr/sbin/php-fpm yok sayılır.
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WEB_ROOT="$(mktemp -d)"; export WEB_ROOT
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/lib.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/core.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/domain.sh"
# shellcheck disable=SC2329
log_action() { :; }

SRC="${WEB_ROOT}/kaynak"
EXT="${SRC}/ext"
LIBF="${SRC}/lib/libdep.so.1"
OUTSIDE="${WEB_ROOT}/disarida"
FIRST="${EXT#/}"; FIRST="${FIRST%%/*}"
mkdir -p "$EXT" "${SRC}/lib" "$OUTSIDE"
printf 'EXT\n' > "${EXT}/x.so"
printf 'LIB\n' > "$LIBF"

# BSD cp'de '-u', '-T', '--remove-destination' yok (Linux'ta GNU cp): çağrı kaydedilir, bayraklar atılıp aynı semantik
# taklit edilir (-T: hedef dizinse kopya YOK; --remove-destination: hedef bağı izlenmez, önce kaldırılır).
# Hedef FIFO ise gerçek cp sonsuza bekler: taklit işaretler ve dönmez.
CPLOG="${WEB_ROOT}/.cp-cagrilari"; : > "$CPLOG"
# shellcheck disable=SC2329
cp() {
    local -a args=() flags=()
    local a
    for a in "$@"; do
        case "$a" in -u|-T|--remove-destination) flags+=("$a") ;; *) args+=("$a") ;; esac
    done
    printf 'cp %s\n' "$*" >> "$CPLOG"
    if [[ -p "${args[1]}" ]]; then printf 'FIFO-BEKLEME\n' >> "$CPLOG"; return 1; fi
    if [[ " ${flags[*]-} " == *" -T "* && -d "${args[1]}" ]]; then return 1; fi
    if [[ " ${flags[*]-} " == *" --remove-destination "* && -L "${args[1]}" ]]; then command rm -f "${args[1]}"; fi
    command cp "${args[@]}"
}
# shellcheck disable=SC2329
php8.3() { printf 'extension_dir => %s => %s\n' "$EXT" "$EXT"; }
# shellcheck disable=SC2329
ldd() { printf '\tlibdep.so.1 => %s (0x0000)\n' "$LIBF"; }

_victims_reset() {
    printf 'DOKUNULMAMALI\n' > "${OUTSIDE}/hedef-dosya"
    touch -t 200001010000 "${OUTSIDE}/hedef-dosya"
    mkdir -p "${OUTSIDE}/hedef-dizin"
}
_mk_base() {
    local b="${WEB_ROOT}/$1"
    mkdir -p "${b}"/{lib,lib64,usr}; chmod 751 "$b"
    printf '%s' "$b"
}
_run() { _apply_chroot_php_deps "$1" 8.3 >"${WEB_ROOT}/.cikti" 2>&1; echo $?; }
_victim() { cat "${OUTSIDE}/hedef-dosya"; }
_listing() { find "${OUTSIDE}/hedef-dizin" -mindepth 1 | wc -l | tr -d ' '; }

echo "== normal kopya =="
_victims_reset; b="$(_mk_base ok)"
rc="$(_run "$b")"
assert_eq "$rc" "0" "bağsız/kök-yalnız zincir: kopya başarılı"
assert_eq "$(cat "${b}${EXT}/x.so")" "EXT" "eklenti chroot'a kopyalandı"
assert_eq "$(cat "${b}${LIBF}")" "LIB" "bağımlı kütüphane chroot'a kopyalandı"

echo "== hedef dosya sembolik bağ (cp -u hedefi izler) =="
_victims_reset; b="$(_mk_base dosyabag)"
mkdir -p "${b}${EXT}"; ln -s "${OUTSIDE}/hedef-dosya" "${b}${EXT}/x.so"
rc="$(_run "$b")"
assert_eq "$rc" "1" "dosya bağı REDDEDİLDİ"
assert_eq "$(_victim)" "DOKUNULMAMALI" "bağ hedefi ezilmedi"

echo "== hedef dosya sarkan bağ =="
_victims_reset; b="$(_mk_base sarkan)"
mkdir -p "${b}${EXT}"; ln -s "${OUTSIDE}/yok-dosya" "${b}${EXT}/x.so"
rc="$(_run "$b")"
assert_eq "$rc" "1" "sarkan dosya bağı REDDEDİLDİ"
assert_eq "$([[ -e "${OUTSIDE}/yok-dosya" ]] && echo var || echo yok)" "yok" "sarkan hedef YARATILMADI"

echo "== hedef dosya sert bağ =="
_victims_reset; b="$(_mk_base sert)"
mkdir -p "${b}${EXT}"; ln "${OUTSIDE}/hedef-dosya" "${b}${EXT}/x.so"
rc="$(_run "$b")"
assert_eq "$rc" "1" "sert bağlı hedef REDDEDİLDİ"
assert_eq "$(_victim)" "DOKUNULMAMALI" "sert bağ hedefi ezilmedi"

echo "== zincirde dizin bağı (mkdir -p + cp dışarı yazar) =="
_victims_reset; b="$(_mk_base dizinbag)"
ln -s "${OUTSIDE}/hedef-dizin" "${b}/${FIRST}"
rc="$(_run "$b")"
assert_eq "$rc" "1" "zincir dizin bağı REDDEDİLDİ"
assert_eq "$(_listing)" "0" "bağ hedef dizinine hiçbir şey yazılmadı"

echo "== zincirde kiracının yazabildiği dizin (grup/diğer yazılabilir) =="
_victims_reset; b="$(_mk_base yazilabilir)"
mkdir -p "${b}/${FIRST}"; chmod 777 "${b}/${FIRST}"
rc="$(_run "$b")"
assert_eq "$rc" "1" "diğer-yazılabilir ara dizin REDDEDİLDİ"
assert_eq "$([[ -e "${b}${EXT}/x.so" ]] && echo var || echo yok)" "yok" "reddedilen zincire kopya yazılmadı"
_victims_reset; b="$(_mk_base grupyaz)"
mkdir -p "${b}/${FIRST}"; chmod 770 "${b}/${FIRST}"
rc="$(_run "$b")"
assert_eq "$rc" "1" "grup-yazılabilir (ACL maskesi) ara dizin REDDEDİLDİ"

echo "== zincirde kiracı sahipli dizin =="
_victims_reset; b="$(_mk_base kiracisahip)"
mkdir -p "${b}/${FIRST}"
_real_stat_owner="$(declare -f _stat_owner)"
# shellcheck disable=SC2329
_stat_owner() { case "$1" in */kiracisahip/"${FIRST}") printf 'web_x' ;; *) printf 'root' ;; esac; }
rc="$(_run "$b")"
eval "$_real_stat_owner"
assert_eq "$rc" "1" "kiracı sahipli ara dizin REDDEDİLDİ"

echo "== alan kökü kök-yalnız değil =="
_victims_reset; b="$(_mk_base kokyaz)"; chmod 770 "$b"
rc="$(_run "$b")"
assert_eq "$rc" "1" "grup-yazılabilir alan kökü REDDEDİLDİ"
assert_eq "$(find "$b" -type f | wc -l | tr -d ' ')" "0" "hiçbir dosya kopyalanmadı"

echo "== alan kökü sembolik bağ =="
_victims_reset
ln -s "${OUTSIDE}/hedef-dizin" "${WEB_ROOT}/kokbag"
rc="$(_run "${WEB_ROOT}/kokbag")"
assert_eq "$rc" "1" "bağ olan alan kökü REDDEDİLDİ"
assert_eq "$(_listing)" "0" "bağ hedef dizinine hiçbir şey yazılmadı"

echo "== NSS hedef dizini bağ =="
_victims_reset; b="$(_mk_base nssbag)"
mkdir -p "${b}/lib"; ln -s "${OUTSIDE}/hedef-dizin" "${b}/lib/x86_64-linux-gnu"
rc="$(_run "$b")"
assert_eq "$rc" "1" "lib/x86_64-linux-gnu bağı REDDEDİLDİ"
assert_eq "$(_listing)" "0" "NSS bağ hedefine yazılmadı"

echo "== SEC-SV-01: hedef DİZİN (içinde dışarıya bağ) =="
_victims_reset; b="$(_mk_base hedefdizin)"
mkdir -p "${b}${LIBF}"; ln -s "${OUTSIDE}/hedef-dosya" "${b}${LIBF}/libdep.so.1"
rc="$(_run "$b")"
assert_eq "$rc" "1" "hedef dizin REDDEDİLDİ"
assert_eq "$(_victim)" "DOKUNULMAMALI" "dizin içindeki bağın hedefi ezilmedi (cp dizinin içine yazmadı)"
_victims_reset; b="$(_mk_base hedefdizin2)"
mkdir -p "${b}${LIBF}"
rc="$(_run "$b")"
assert_eq "$rc" "1" "içi boş hedef dizin de REDDEDİLDİ"
assert_eq "$(find "${b}${LIBF}" -mindepth 1 | wc -l | tr -d ' ')" "0" "hedef dizinin içine dosya konmadı"

echo "== SEC-SV-01: hedef FIFO (cp takılmaz) =="
_victims_reset; b="$(_mk_base fifo)"
mkdir -p "${b}${EXT}"; mkfifo "${b}${EXT}/x.so"
: > "$CPLOG"
rc="$(_run "$b")"
assert_eq "$rc" "1" "FIFO hedef REDDEDİLDİ"
assert_not_contains "$(cat "$CPLOG")" "FIFO-BEKLEME" "cp FIFO'ya hiç çağrılmadı (önce düz-dosya denetimi)"
assert_eq "$([[ -p "${b}${EXT}/x.so" ]] && echo fifo || echo degisti)" "fifo" "FIFO yerinde"

echo "== SEC-SV-01: kopya GNU güvenli yerleştirme bayraklarıyla (-u -T --remove-destination) =="
_victims_reset; b="$(_mk_base bayrak)"
: > "$CPLOG"
rc="$(_run "$b")"
assert_eq "$rc" "0" "normal kopya yine başarılı"
assert_contains "$(cat "$CPLOG")" "cp -u -T --remove-destination ${LIBF} ${b}${LIBF}" "cp -u -T --remove-destination <kaynak> <hedef>"
assert_not_contains "$(cat "$CPLOG")" "cp -u ${LIBF}" "bayraksız eski biçim çağrılmadı"

echo "== yapısal: ham 'mkdir -p \${base}' ve izleyen cp kalmadı =="
text="$(<"${REPO_ROOT}/lib/domain.sh")"
start=$'\n_apply_chroot_php_deps() {'
stop=$'\n}'
body="${text#*"$start"}"
body="${body%%"$stop"*}"
# shellcheck disable=SC2016  # '${base}' BİLEREK literal (kaynak metin taraması)
assert_contains "$body" "_chroot_copy_in" "gövde ortak yardımcıyı kullanıyor (dedektör kör değil)"
# shellcheck disable=SC2016
assert_not_contains "$body" 'mkdir -p "${base}' "_apply_chroot_php_deps ham mkdir -p kullanmıyor"
# shellcheck disable=SC2016
assert_not_contains "$body" 'cp -u "$lib" "${base}' "kütüphane kopyası ortak yardımcıdan"
# shellcheck disable=SC2016
assert_not_contains "$body" 'cp -u "$ext" "${base}' "eklenti kopyası ortak yardımcıdan"
# shellcheck disable=SC2016
assert_contains "$body" '_chroot_copy_in "$base" "$nss"' "NSS/resolv dosyaları tek tek ortak yardımcıdan (SEC-SV-01)"
assert_not_contains "$body" 'cp -u /lib/x86_64-linux-gnu' "NSS toplu cp kalmadı"

command rm -rf "$WEB_ROOT"
test_summary
