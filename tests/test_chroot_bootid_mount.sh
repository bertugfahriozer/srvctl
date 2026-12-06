#!/bin/bash
# E4 N-1 (karar A): FPM chroot'una YALNIZ /proc/sys/kernel/random/boot_id dosyası salt okur bağlanır.
#   - sıra: 'mount --bind <kaynak> <hedef>' SONRA 'mount -o remount,bind,ro,nosuid,nodev,noexec <hedef>'
#     (bağ bağlamada ro bayrağı yok sayılır; ro yalnız ikinci adımla gelir) ve ro DOĞRULANIR
#   - /proc dizini bağlanmaz; yalnız proc/sys/kernel/random/boot_id zinciri ve tek dosya
#   - hedef zinciri _chroot_dir_ensure kapısından geçer (bağ değil, kök sahipli, g/o yazılamaz)
#   - kalıcılık: fstab YOK (SEC-SV-02: kiracı yolunu izleyen kalıcı kök bağı); açılış birimi srvctl-chroot-bootid.service
#     (tests/test_chroot_bootid_unit.sh)
#   - harden-fs: chown -R yalnız W yapraklarına; bağ çözülür (umount -l), sonra kurulur; kökü W'ye veren her yol önce release
# Taklitler: mount/umount (/proc/self/mountinfo dosyasını taklit eder), systemctl, chown, runuser.
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/bootid.XXXXXX")"
export WEB_ROOT="${WORK}/www"
export SRVCTL_STATE_DIR="${WORK}/state"
mkdir -p "$WEB_ROOT" "$SRVCTL_STATE_DIR"
export SRVCTL_MOUNTINFO="${WORK}/mountinfo"; : > "$SRVCTL_MOUNTINFO"
export SRVCTL_BOOTID_SRC="${WORK}/kaynak-boot-id"
printf '0a1b2c3d-0000-4000-8000-000000000001\n' > "$SRVCTL_BOOTID_SRC"
CALLS="${WORK}/cagrilar"; : > "$CALLS"
ERRF="${WORK}/hata.txt"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/lib.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/core.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/domain.sh"

# shellcheck disable=SC2329
log_action() { :; }
# shellcheck disable=SC2329
systemctl() { printf 'systemctl %s\n' "$*" >> "$CALLS"; }
# shellcheck disable=SC2329
chown() { printf 'chown %s\n' "$*" >> "$CALLS"; return 0; }
# shellcheck disable=SC2329
runuser() { printf 'runuser %s\n' "$*" >> "$CALLS"; shift 3; command "$@"; }
# shellcheck disable=SC2329
_mi_rewrite() {
    local from="$1" to="$2" line t="${SRVCTL_MOUNTINFO}.yeni"
    : > "$t"
    while IFS= read -r line; do
        printf '%s\n' "${line/${from}/${to}}" >> "$t"
    done < "$SRVCTL_MOUNTINFO"
    command mv -f "$t" "$SRVCTL_MOUNTINFO"
}
# shellcheck disable=SC2329
mount() {
    printf 'mount %s\n' "$*" >> "$CALLS"
    case "$1" in
        --bind)
            [[ -z "${MOUNT_FAIL_BIND:-}" ]] || return 32
            printf '36 1 0:5 /sys/kernel/random/boot_id %s rw,relatime shared:2 - proc proc rw\n' "$3" >> "$SRVCTL_MOUNTINFO" ;;
        -o)
            [[ -z "${MOUNT_FAIL_REMOUNT:-}" ]] || return 32
            [[ -z "${MOUNT_REMOUNT_NOOP:-}" ]] || return 0
            case ",$2," in *,ro,*) _mi_rewrite " $3 rw," " $3 ro,nosuid,nodev,noexec," ;; esac ;;
        *) return 2 ;;
    esac
}
# shellcheck disable=SC2329
umount() {
    printf 'umount %s\n' "$*" >> "$CALLS"
    [[ -z "${UMOUNT_FAIL:-}" ]] || return 32
    [[ "$1" != "-l" ]] || shift
    local line t="${SRVCTL_MOUNTINFO}.yeni"
    : > "$t"
    while IFS= read -r line; do
        [[ "$line" == *" $1 "* ]] || printf '%s\n' "$line" >> "$t"
    done < "$SRVCTL_MOUNTINFO"
    command mv -f "$t" "$SRVCTL_MOUNTINFO"
}

REL=/proc/sys/kernel/random/boot_id
_mkb() {
    local b="${WEB_ROOT}/$1"
    mkdir -p "$b"/{dev,etc,lib,lib64,usr,public_html,private/writable,logs,tmp,sessions,releases,shared}
    command chmod 751 "$b"
    printf '%s' "$b"
}
_reset() { : > "$CALLS"; : > "$SRVCTL_MOUNTINFO"; unset MOUNT_FAIL_BIND MOUNT_FAIL_REMOUNT MOUNT_REMOUNT_NOOP UMOUNT_FAIL; }
_run() { "$@" >"${WORK}/cikti" 2>"$ERRF"; echo $?; }
_ncall() { grep -c "$1" "$CALLS" | tr -d ' '; }

echo "== yeni alan: zincir + tek dosya + mount sırası =="
_reset; b="$(_mkb ana.test)"; T="${b}${REL}"
assert_eq "$(_run _chroot_bootid_ensure "$b")" "0" "ensure başarılı"
assert_eq "$([[ -f "$T" && ! -L "$T" ]] && echo evet || echo hayır)" "evet" "hedef düz dosya"
assert_eq "$(_stat_mode "$T")" "444" "hedef 0444"
assert_eq "$(_stat_owner "$T")" "$(command id -un)" "hedef kök (ya da çağıran) sahipli"
assert_eq "$(cd "${b}/proc" && find . | sort | tr '\n' ' ')" ". ./sys ./sys/kernel ./sys/kernel/random ./sys/kernel/random/boot_id " "chroot'ta /proc altında YALNIZ bu zincir + tek dosya"
assert_eq "$(_ncall '^mount')" "2" "tam iki mount çağrısı"
assert_eq "$(grep '^mount' "$CALLS" | head -n 1)" "mount --bind ${SRVCTL_BOOTID_SRC} ${T}" "1. çağrı: --bind <kaynak> <hedef>"
assert_eq "$(grep '^mount' "$CALLS" | tail -n 1)" "mount -o remount,bind,ro,nosuid,nodev,noexec ${T}" "2. çağrı: remount,bind,ro"
assert_not_contains "$(cat "$CALLS")" "mount --bind ${SRVCTL_BOOTID_SRC} ${b}/proc " "/proc dizini bağlanmadı"
assert_not_contains "$(cat "$CALLS")" " -t proc" "yeni proc dosya sistemi bağlanmadı"
assert_not_contains "$(cat "$CALLS")" "rbind" "özyinelemeli bağ yok"
assert_eq "$(_chroot_bootid_state "$T")" "ro" "bağ durumu ro"
assert_eq "$(_ncall '^systemctl')" "0" "ensure systemctl çağırmaz"

echo "== idempotent: ikinci çağrı hiçbir şey yapmaz =="
: > "$CALLS"
assert_eq "$(_run _chroot_bootid_ensure "$b")" "0" "ikinci ensure başarılı"
assert_eq "$(wc -c < "$CALLS" | tr -d ' ')" "0" "ek mount/umount/systemctl çağrısı YOK"

echo "== yeniden başlatma sonrası/onarım: bağ kayıp, dosya duruyor =="
: > "$SRVCTL_MOUNTINFO"; : > "$CALLS"
assert_eq "$(_run _chroot_bootid_ensure "$b")" "0" "repair yolu: ensure başarılı"
assert_eq "$(_ncall '^mount')" "2" "yeniden bağlandı (bind + remount)"
assert_eq "$(_chroot_bootid_state "$T")" "ro" "yeniden ro"

echo "== rw kalmış bağ: yalnız remount =="
_mi_rewrite " ${T} ro,nosuid,nodev,noexec," " ${T} rw,"
: > "$CALLS"
assert_eq "$(_run _chroot_bootid_ensure "$b")" "0" "rw bağ ro'ya çekildi"
assert_eq "$(_ncall 'mount --bind')" "0" "ikinci bağ YIĞILMADI"
assert_eq "$(_ncall 'remount,bind,ro')" "1" "yalnız remount"
assert_eq "$(_chroot_bootid_state "$T")" "ro" "durum ro"

echo "== mount hataları: fail-closed, kalıntı bağ yok =="
_reset; b="$(_mkb hata1.test)"; T="${b}${REL}"
MOUNT_FAIL_BIND=1
assert_eq "$(_run _chroot_bootid_ensure "$b")" "1" "bind başarısız: ensure RED"
assert_eq "$(_chroot_bootid_state "$T")" "none" "bağ yok"
_reset; b="$(_mkb hata2.test)"; T="${b}${REL}"
MOUNT_FAIL_REMOUNT=1
assert_eq "$(_run _chroot_bootid_ensure "$b")" "1" "ro remount başarısız: RED"
assert_eq "$(_chroot_bootid_state "$T")" "none" "rw kalan bağ ÇÖZÜLDÜ (rw bağ bırakılmaz)"
assert_contains "$(cat "$CALLS")" "umount -l ${T}" "umount -l çağrıldı"
echo "== her ret dalında bağ kalmaz =="
for dal in sembolik dizin yazilabilir; do
    _reset; b="$(_mkb ret-${dal}.test)"; T="${b}${REL}"; mkdir -p "${b}/proc/sys/kernel/random"
    case "$dal" in
        sembolik) ln -s "${WORK}/dis/hedef" "$T" ;;
        dizin) mkdir -p "$T" ;;
        yazilabilir) : > "$T"; command chmod 666 "$T" ;;
    esac
    assert_eq "$(_run _chroot_bootid_ensure "$b")" "1" "ret dalı '${dal}': RED"
    assert_eq "$(_chroot_bootid_state "$T")" "none" "ret dalı '${dal}': bağ kurulmadı"
    assert_eq "$(_ncall '^mount')" "0" "ret dalı '${dal}': mount çağrılmadı"
done
_reset; b="$(_mkb hata3.test)"; T="${b}${REL}"
MOUNT_REMOUNT_NOOP=1
assert_eq "$(_run _chroot_bootid_ensure "$b")" "1" "remount 0 döndü ama bağ rw kaldı: RED (ro DOĞRULANIR)"
assert_eq "$(_chroot_bootid_state "$T")" "none" "rw bağ çözüldü"

echo "== yeni chroot dizinleri operatör umask'ından bağımsız 0755 =="
_reset; b="$(_mkb umask.test)"
( umask 077; _chroot_dir_ensure "$b" /proc/sys/kernel ) >/dev/null 2>&1
assert_eq "$(_stat_mode "${b}/proc") $(_stat_mode "${b}/proc/sys") $(_stat_mode "${b}/proc/sys/kernel")" "755 755 755" "umask 077 altında bile her yeni ara dizin 0755 (FPM okuyabilir)"

echo "== hedef zinciri kapıları (bağ/kiracı/yazılabilir) =="
_reset; b="$(_mkb bagproc.test)"; mkdir -p "${WORK}/dis"
ln -s "${WORK}/dis" "${b}/proc"
assert_eq "$(_run _chroot_bootid_ensure "$b")" "1" "proc bağı REDDEDİLDİ"
assert_eq "$(find "${WORK}/dis" -mindepth 1 | wc -l | tr -d ' ')" "0" "bağ hedefine hiçbir şey yazılmadı"
assert_eq "$(_ncall '^mount')" "0" "mount çağrılmadı"
_reset; b="$(_mkb yaz.test)"; mkdir -p "${b}/proc/sys"; command chmod 777 "${b}/proc/sys"
assert_eq "$(_run _chroot_bootid_ensure "$b")" "1" "diğer-yazılabilir ara dizin REDDEDİLDİ"
assert_eq "$(_ncall '^mount')" "0" "mount çağrılmadı"
_reset; b="$(_mkb grup.test)"; mkdir -p "${b}/proc"; command chmod 770 "${b}/proc"
assert_eq "$(_run _chroot_bootid_ensure "$b")" "1" "grup-yazılabilir ara dizin REDDEDİLDİ"
_reset; b="$(_mkb kok.test)"; command chmod 770 "$b"
assert_eq "$(_run _chroot_bootid_ensure "$b")" "1" "grup-yazılabilir alan kökü REDDEDİLDİ"
assert_eq "$([[ -e "${b}/proc" ]] && echo var || echo yok)" "yok" "reddedilen kökte dizin yaratılmadı"
_reset; b="$(_mkb sahip.test)"; mkdir -p "${b}/proc/sys/kernel/random"
_real_owner="$(declare -f _stat_owner)"
# shellcheck disable=SC2329
_stat_owner() { case "$1" in */sahip.test/proc/sys) printf 'web_x' ;; *) printf '%s' "$(command id -un)" ;; esac; }
assert_eq "$(_run _chroot_bootid_ensure "$b")" "1" "kiracı sahipli ara dizin REDDEDİLDİ"
eval "$_real_owner"

echo "== hedef dosya kapıları =="
_reset; b="$(_mkb dosyabag.test)"; T="${b}${REL}"; mkdir -p "${b}/proc/sys/kernel/random"
ln -s "${WORK}/dis/hedef" "$T"
assert_eq "$(_run _chroot_bootid_ensure "$b")" "1" "hedef sembolik bağ REDDEDİLDİ"
assert_eq "$([[ -e "${WORK}/dis/hedef" ]] && echo var || echo yok)" "yok" "sarkan bağ hedefi YARATILMADI"
assert_eq "$(_ncall '^mount')" "0" "mount çağrılmadı"
_reset; b="$(_mkb dizin.test)"; T="${b}${REL}"; mkdir -p "$T"
assert_eq "$(_run _chroot_bootid_ensure "$b")" "1" "hedef dizin REDDEDİLDİ"
_reset; b="$(_mkb sert.test)"; T="${b}${REL}"; mkdir -p "${b}/proc/sys/kernel/random"
printf 'x\n' > "${WORK}/dis/sertkaynak"; command chmod 444 "${WORK}/dis/sertkaynak"; ln "${WORK}/dis/sertkaynak" "$T"
assert_eq "$(_run _chroot_bootid_ensure "$b")" "1" "sert bağlı hedef REDDEDİLDİ"
_reset; b="$(_mkb yazhedef.test)"; T="${b}${REL}"; mkdir -p "${b}/proc/sys/kernel/random"
: > "$T"; command chmod 666 "$T"
assert_eq "$(_run _chroot_bootid_ensure "$b")" "1" "yazılabilir hedef dosya REDDEDİLDİ"
_reset; b="$(_mkb sahiphedef.test)"; T="${b}${REL}"; mkdir -p "${b}/proc/sys/kernel/random"
: > "$T"; command chmod 444 "$T"
_real_owner="$(declare -f _stat_owner)"
# shellcheck disable=SC2329
_stat_owner() { case "$1" in *"${REL}") printf 'web_x' ;; *) printf '%s' "$(command id -un)" ;; esac; }
assert_eq "$(_run _chroot_bootid_ensure "$b")" "1" "kiracı sahipli hedef dosya REDDEDİLDİ"
eval "$_real_owner"
_reset; b="$(_mkb onceden.test)"; T="${b}${REL}"; mkdir -p "${b}/proc/sys/kernel/random"
: > "$T"; command chmod 444 "$T"
assert_eq "$(_run _chroot_bootid_ensure "$b")" "0" "önceden var, kök sahipli 0444 boş dosya KABUL"

echo "== _chroot_bootid_umount =="
_reset; b="$(_mkb um.test)"; T="${b}${REL}"
assert_eq "$(_run _chroot_bootid_umount "$b")" "0" "bağ yok: başarılı"
assert_eq "$(_ncall '^umount')" "0" "bağ yokken umount ÇAĞRILMADI"
_chroot_bootid_ensure "$b" >/dev/null 2>&1; : > "$CALLS"
assert_eq "$(_run _chroot_bootid_umount "$b")" "0" "bağ var: çözüldü"
assert_eq "$(grep '^umount' "$CALLS")" "umount -l ${T}" "SEC-SV-07: umount -l (açık tanıtıcı EBUSY ile engelleyemez)"
assert_eq "$(_chroot_bootid_state "$T")" "none" "durum none"
_chroot_bootid_ensure "$b" >/dev/null 2>&1
UMOUNT_FAIL=1
assert_eq "$(_run _chroot_bootid_umount "$b")" "1" "umount başarısız: RED"
assert_contains "$(cat "$ERRF")" "çözülemedi" "güvenlik olayı basıldı"
unset UMOUNT_FAIL

_reset
assert_eq "$(_run _chroot_bootid_umount "${WEB_ROOT}/yok.test")" "0" "var olmayan alan: sorunsuz"
assert_eq "$(declare -F _chroot_bootid_release >/dev/null && echo var || echo yok)" "yok" "tek ifadelik sarmalayıcı yok: çağıranlar doğrudan umount işlevini çağırır"

echo "== harden-fs: 'chown -R' öncesi bağ çözülür, sonra kurulur =="
_reset; b="$(_mkb hf.test)"
_chroot_bootid_ensure "$b" >/dev/null 2>&1; : > "$CALLS"
assert_eq "$(_run _domain_apply_fs_ownership "$b" web_hf_test)" "0" "apply_fs_ownership başarılı"
l_um="$(grep -n '^umount' "$CALLS" | head -n 1 | cut -d: -f1)"
l_ch="$(grep -n '^chown -R web_hf_test' "$CALLS" | head -n 1 | cut -d: -f1)"
assert_eq "$(grep '^chown -R web_hf_test' "$CALLS" | tr '\n' '|')" "chown -R web_hf_test:web_hf_test ${b}/public_html|chown -R web_hf_test:web_hf_test ${b}/private|chown -R web_hf_test:web_hf_test ${b}/logs|chown -R web_hf_test:web_hf_test ${b}/tmp|chown -R web_hf_test:web_hf_test ${b}/sessions|chown -R web_hf_test:web_hf_test ${b}/releases|chown -R web_hf_test:web_hf_test ${b}/shared|" "SEC-SV-02: chown -R YALNIZ W yapraklarına (alan kökü, proc ve sistem dizinleri W'ye geçmez)"
assert_eq "$(grep -c "web_hf_test:web_hf_test ${b}/proc" "$CALLS" | tr -d ' ')" "0" "proc hiç W'ye verilmedi"
l_bd="$(grep -n '^mount --bind' "$CALLS" | head -n 1 | cut -d: -f1)"
l_rm="$(grep -n '^mount -o remount' "$CALLS" | head -n 1 | cut -d: -f1)"
assert_eq "$(( l_um < l_ch && l_ch < l_bd && l_bd < l_rm ))" "1" "sıra: umount -> chown -R -> bind -> remount (satırlar ${l_um:-?}<${l_ch:-?}<${l_bd:-?}<${l_rm:-?})"
assert_eq "$(_chroot_bootid_state "${b}${REL}")" "ro" "iş sonunda bağ yeniden kuruldu (ro)"
assert_contains "$(cat "$CALLS")" "chown -R root:root ${b}/proc" "proc zinciri root'a döndürüldü (chroot iskeleti listesinde)"
_reset; b="$(_mkb hf2.test)"
assert_eq "$(_run _domain_apply_fs_ownership "$b" web_hf2_test)" "0" "bağsız alan: başarılı"
assert_eq "$(_ncall 'mount')" "0" "daha önce bağ yoktu: harden-fs bağ KURMAZ"
_reset; b="$(_mkb hf3.test)"; _chroot_bootid_ensure "$b" >/dev/null 2>&1
UMOUNT_FAIL=1; : > "$CALLS"
assert_eq "$(_run _domain_apply_fs_ownership "$b" web_hf3_test)" "1" "umount başarısız: harden-fs RED"
assert_eq "$(_ncall 'chown -R')" "0" "bağlıyken chown -R ÇALIŞMADI"
unset UMOUNT_FAIL
_reset; b="${WEB_ROOT}/hf4.test"
mkdir -p "$b"/{dev,etc,lib,lib64,usr,private/writable,logs,tmp,sessions,releases,shared}
ln -s "releases/20261130_101500_a1b2c3" "${b}/public_html"
assert_eq "$(_run _domain_apply_fs_ownership "$b" web_hf4_test)" "0" "deploy bağı public_html -> releases/<id>: harden-fs reddetmez (fix4 karar 6, fix5 karar 1)"
assert_contains "$(cat "$CALLS")" "chown -h web_hf4_test:web_hf4_test ${b}/public_html" "bağın KENDİSİNE chown -h W:W"
assert_eq "$(grep -c "chown -R .*${b}/public_html" "$CALLS" | tr -d ' ')" "0" "sembolik bağ yoluna chown -R çalışmadı"

echo "== SEC-SV-02/03: _fs_revert kökü W'ye vermeden önce bağı çözer, alan kökü EN SON, W kayıtlarında W kimliği =="
_reset; b="$(_mkb rv.test)"; _chroot_bootid_ensure "$b" >/dev/null 2>&1
rec="${WORK}/rv.rec"
printf '%s web_rv_test 751\n%s/public_html web_rv_test 750\n%s/proc web_rv_test 755\n%s/etc root 755\n' "$b" "$b" "$b" "$b" > "$rec"
mkdir -p "${b}/etc"; : > "$CALLS"
assert_eq "$(_run _fs_revert "$rec" rv.test)" "0" "revert başarılı"
assert_eq "$(_chroot_bootid_state "${b}${REL}")" "none" "revert bağı çözdü (kiracı proc ata dizinini yeniden adlandırıp bağ yönlendiremez)"
l_um="$(grep -n '^umount -l' "$CALLS" | head -n 1 | cut -d: -f1)"
l_c1="$(grep -n '^chown' "$CALLS" | head -n 1 | cut -d: -f1)"
assert_eq "$(( ${l_um:-99} < ${l_c1:-0} ))" "1" "umount -l ilk chown'dan ÖNCE (satırlar ${l_um:-?}<${l_c1:-?})"
assert_eq "$(grep '^chown' "$CALLS" | head -n 1)" "chown -h web_rv_test:web_rv_test ${b}/public_html" "ilk chown: alan içi girdi"
assert_eq "$(grep '^chown' "$CALLS" | tail -n 1)" "chown -h web_rv_test:web_rv_test ${b}" "alan kökünün chown'u EN SON"
assert_eq "$(grep '^runuser' "$CALLS" | head -n 1)" "runuser -u web_rv_test -- chmod 750 ${b}/public_html" "W kayıtlarında chmod W kimliğiyle (runuser -u <sahip> --)"
assert_eq "$(grep '^runuser' "$CALLS" | tail -n 1)" "runuser -u web_rv_test -- chmod 751 ${b}" "alan kökünün chmod'u da EN SON ve W kimliğiyle"
assert_eq "$(grep -c "^runuser.*${b}/etc" "$CALLS" | tr -d ' ')" "0" "kök sahipli kayıt runuser'a gitmez"
_reset; b="$(_mkb rv2.test)"; _chroot_bootid_ensure "$b" >/dev/null 2>&1
printf '%s web_rv2_test 751\n%s/public_html web_rv2_test 750\n' "$b" "$b" > "$rec"
UMOUNT_FAIL=1; : > "$CALLS"
assert_eq "$(_run _fs_revert "$rec" rv2.test)" "1" "bağ çözülemezse revert RED (fail-closed)"
assert_eq "$(grep -c '^chown' "$CALLS" | tr -d ' ')" "0" "bağlıyken HİÇBİR sahiplik değişmedi"
unset UMOUNT_FAIL

echo "== F1 (fix4 karar 2): alan dizini kök-yalnız değilken revert HER DURUMDA RED (kök satırı aranmaz) =="
_reset; b="$(_mkb rv3.test)"; _chroot_bootid_ensure "$b" >/dev/null 2>&1
printf '%s web_rv3_test 777\n%s/public_html web_rv3_test 750\n%s/etc root 755\n' "$b" "$b" "$b" > "$rec"
command chmod 777 "$b"; : > "$CALLS"
assert_eq "$(_run _fs_revert "$rec" rv3.test)" "1" "alan dizini W yazılabilir + kök satırı: revert RED"
assert_eq "$(grep -c -E '^(chown|runuser|umount)' "$CALLS" | tr -d ' ')" "0" "RED: hiçbir chown/chmod/umount çalışmadı"
assert_eq "$(_chroot_bootid_state "${b}${REL}")" "ro" "RED: boot_id bağı çözülmedi"
assert_eq "$(grep -c . "$rec" | tr -d ' ')" "3" "RED: kayıt silinmedi"
printf '%s web_rv3_test 777\n%s/public_html web_rv3_test 750\n' "$b" "$b" > "$rec"; : > "$CALLS"
assert_eq "$(_run _fs_revert "$rec" rv3.test)" "1" "yalnız W satırları (eski düzen): alan dizini yazılabilirse revert RED (kök satırı yok diye atlanmaz)"
assert_eq "$(grep -c -E '^(chown|runuser|umount)' "$CALLS" | tr -d ' ')" "0" "RED: hiçbir chown/chmod/umount çalışmadı (yalnız W satırları)"
command chmod 751 "$b"
printf '%s web_rv3_test 751\n%s/etc root 755\n' "$b" "$b" > "$rec"; : > "$CALLS"
assert_eq "$(_run _fs_revert "$rec" rv3.test)" "0" "alan dizini kök-yalnız + kök satırı: revert sürer"
text="$(<"${REPO_ROOT}/lib/security.sh")"
# shellcheck disable=SC2016
assert_contains "$text" '_fs_revert_gate "$rec" "$domain" || error' "harden-fs --revert: kapı işaretçi kaldırılmadan önce çağrılır"

echo "== kablolama (kaynak metin) =="
text="$(<"${REPO_ROOT}/lib/domain.sh")"
# shellcheck disable=SC2016
{
assert_contains "$text" '_chroot_bootid_ensure "${base}" \
        || warn "boot_id salt okur bağı kurulamadı (${domain})' "domain add: ensure çağrılır (kalıcı bağ)"
assert_contains "$text" 'if ! _chroot_bootid_ensure "${base}"; then
        repair_failed=true' "domain repair: ensure çağrılır, hata repair_failed"
assert_contains "$text" 'if ! _chroot_bootid_umount "$base"; then' "domain remove: umount çağrılır"
assert_contains "$text" '    elif [[ -e "$base" && ! -L "$base" ]]; then
        rm -rf -- "$base"' "release başarısızsa rm -rf ÇALIŞMAZ"
}
start=$'\n_chroot_bootid_ensure() {'
stop=$'\n}'
body="${text#*"$start"}"
body="${body%%"$stop"*}"
# shellcheck disable=SC2016
assert_contains "$body" 'mount --bind "$src" "$target"' "ensure: --bind"
assert_contains "$body" "remount,bind,ro,nosuid,nodev,noexec" "ensure: remount,bind,ro"
assert_not_contains "$body" "rbind" "ensure: rbind yok"
assert_not_contains "$body" " -t proc" "ensure: proc dosya sistemi yok"
assert_contains "$body" "_chroot_dir_ensure" "ensure: zincir kapısı"
assert_not_contains "$body" "fstab" "ensure: fstab yazımı yok (SEC-SV-02)"
assert_not_contains "$body" "daemon-reload" "ensure: daemon-reload yok"
# shellcheck disable=SC2016
assert_not_contains "$text" 'umount "$target"' "düz umount yok: her yerde umount -l"
# shellcheck disable=SC2016
assert_contains "$text" '[[ -e "$p" ]] || mkdir -m 0755 "$p" || return 1' "chroot ara dizinleri açık 0755 (operatör umask'ına bağlı değil)"
# shellcheck disable=SC2016
assert_contains "$text" 'mkdir -p -m 0755 "${base}"/{dev,etc,lib,lib64,usr,usr/lib,usr/share,usr/share/zoneinfo,etc/ssl,etc/ssl/certs}' "domain add: chroot dizinleri açık 0755"

echo "== şablonlar: open_basedir ve AppArmor =="
pool="$(<"${REPO_ROOT}/templates/php-fpm/pool.conf.tpl")"
assert_contains "$pool" "php_admin_value[open_basedir] = /public_html/:/private/:/tmp/:/sessions/:/releases/:/shared/:/proc/sys/kernel/random/boot_id
" "open_basedir YALNIZ boot_id dosyasını ekler (/proc/ dizini değil)"
assert_not_contains "$pool" ":/proc/:" "open_basedir'de /proc/ dizini yok"
assert_not_contains "$pool" ":/proc
" "open_basedir sonunda çıplak /proc yok"
bad=0; wide=0
while IFS= read -r line; do
    [[ "$line" =~ ^[[:space:]]*# ]] && continue
    [[ "$line" == *"/proc"* ]] && bad=$((bad + 1))
    if [[ "$line" =~ ^[[:space:]]*\{\{WEB_ROOT\}\}/\{\{DOMAIN\}\}/\*\* ]]; then
        [[ "$line" =~ ^[[:space:]]*\{\{WEB_ROOT\}\}/\{\{DOMAIN\}\}/\*\*[[:space:]]+r,[[:space:]]*$ ]] || wide=$((wide + 1))
    fi
done < "${REPO_ROOT}/templates/apparmor/profile.tpl"
assert_eq "$bad" "0" "AppArmor: ana host /proc için kural YOK"
assert_eq "$wide" "0" "AppArmor: alan kökü '**' kuralı yalnız 'r' (boot_id okunur, YAZMA izni verilmez)"
assert_contains "$(<"${REPO_ROOT}/templates/apparmor/profile.tpl")" "  {{WEB_ROOT}}/{{DOMAIN}}/** r," "AppArmor: chroot içi okuma kuralı var"
assert_eq "${_DOMAIN_FS_SYS_NAMES[*]}" "dev etc lib lib64 usr proc" "chroot iskeleti listesi (tek kaynak) proc içerir"
# shellcheck disable=SC2016
assert_contains "$(declare -f _domain_apply_fs_ownership)" '"${_DOMAIN_FS_SYS_NAMES[@]}"' "harden-fs chroot iskeleti listesini tek kaynaktan okur"

command rm -rf "$WORK"
test_summary
