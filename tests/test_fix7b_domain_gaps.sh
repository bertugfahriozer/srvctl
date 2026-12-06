#!/bin/bash
# Test kapsama boşlukları (üretim kodu doğru; kontrol kalkarsa hiçbir test görmüyordu):
#  A1 _domain_clone_env_edit: DİZİNE giden sembolik bağ reddedilir (rc=1), runuser çağrılmaz, hedefteki .env DEĞİŞMEZ.
#  D2 _domain_fs_path_has_symlink: taban (release_dir) kendisi bağsa 0 (bağ var); gerçek dizinde 1.
#  G13 _chroot_bootid_umount: umount 0 döner ama mountinfo bağı hâlâ gösterir => rc=1 + güvenlik olayı.
# Taklitler: runuser (macOS'ta yok), mount/umount (/proc/self/mountinfo dosyasını taklit eder), security_event/log_action.
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SRVCTL_RATE_PROFILES="${REPO_ROOT}/conf/rate-profiles.conf"
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/fix7bdom.XXXXXX")"
WORK="$(cd "$WORK" && pwd -P)"
export WEB_ROOT="${WORK}/www"
export SRVCTL_STATE_DIR="${WORK}/state"
mkdir -p "$WEB_ROOT" "$SRVCTL_STATE_DIR"
export SRVCTL_MOUNTINFO="${WORK}/mountinfo"; : > "$SRVCTL_MOUNTINFO"
RUNLOG="${WORK}/runuser.log"; : > "$RUNLOG"
SECLOG="${WORK}/guvenlik.log"; : > "$SECLOG"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/lib.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/core.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/domain.sh"

# shellcheck disable=SC2329
log_action() { :; }
# shellcheck disable=SC2329
warn() { :; }
# shellcheck disable=SC2329
security_event() { echo "$*" >> "$SECLOG"; }
# shellcheck disable=SC2329
runuser() { echo "runuser $1 $2 $3 :: $*" >> "$RUNLOG"; shift 3; "$@"; }
# shellcheck disable=SC2329
umount() {
    [[ -z "${UMOUNT_NOOP:-}" ]] || return 0
    [[ "$1" != "-l" ]] || shift
    local line t="${SRVCTL_MOUNTINFO}.yeni"
    : > "$t"
    while IFS= read -r line; do
        [[ "$line" == *" $1 "* ]] || printf '%s\n' "$line" >> "$t"
    done < "$SRVCTL_MOUNTINFO"
    command mv -f "$t" "$SRVCTL_MOUNTINFO"
}

echo "== A1 _domain_clone_env_edit: dizine giden bağ => rc=1, düzenleme başlamaz, hedef .env değişmez =="
D="${WORK}/d"; mkdir -p "$D" "${WORK}/gercek-dizin"
printf 'REDIS_PASSWORD=Sir\napp=1\n' > "${WORK}/gercek-dizin/.env"
ln -s "${WORK}/gercek-dizin" "${D}/dizinbag"
: > "$RUNLOG"; : > "$SECLOG"
_domain_clone_env_edit "${D}/dizinbag" web_x a b b_ db usr pw 2>/dev/null; rc=$?
assert_eq "$rc" "1" "dizine giden bağ => 1"
assert_eq "$(cat "$RUNLOG")" "" "bağda runuser (düzenleme) başlamadı"
assert_eq "$(cat "${WORK}/gercek-dizin/.env")" $'REDIS_PASSWORD=Sir\napp=1' "bağın hedefindeki .env DEĞİŞMEDİ"
assert_contains "$(cat "$SECLOG")" "KLON .env REDDEDİLDİ" "güvenlik olayı kaydedildi"
echo "-- yeşil: aynı dizin bağsız verilince düzenleme sürer"
: > "$RUNLOG"
_domain_clone_env_edit "${WORK}/gercek-dizin" web_x a b b_ db usr pw 2>/dev/null; rc=$?
assert_eq "$rc" "0" "bağsız gerçek dizin => 0"
assert_contains "$(cat "$RUNLOG")" "runuser -u web_x --" "düzenleme W kimliğiyle başladı"

echo "== D2 _domain_fs_path_has_symlink: taban (release_dir) bağsa 0 =="
mkdir -p "${WORK}/rel/sub"
ln -s "${WORK}/rel" "${WORK}/rellink"
_domain_fs_path_has_symlink "${WORK}/rellink" "${WORK}/rellink/sub"; assert_eq "$?" "0" "taban bağ, yol altında => 0 (bağ var)"
_domain_fs_path_has_symlink "${WORK}/rellink" "${WORK}/rellink"; assert_eq "$?" "0" "taban bağ, yol=taban => 0 (bağ var)"
_domain_fs_path_has_symlink "${WORK}/rel" "${WORK}/rel/sub"; assert_eq "$?" "1" "taban gerçek dizin, bağsız yol => 1"
_domain_fs_path_has_symlink "${WORK}/rel" "${WORK}/rel"; assert_eq "$?" "1" "taban gerçek dizin, yol=taban => 1"
ln -s "${WORK}/rel" "${WORK}/rel/ara"
_domain_fs_path_has_symlink "${WORK}/rel" "${WORK}/rel/ara/x"; assert_eq "$?" "0" "ara bileşen bağ => 0 (kontrol)"

echo "== G13 _chroot_bootid_umount: umount 0 ama mountinfo bağı hâlâ gösteriyor => rc=1 + güvenlik olayı =="
B="${WEB_ROOT}/ana.test"; mkdir -p "$B"
T="${B}${_CHROOT_BOOTID_REL}"
printf '36 1 0:5 /sys/kernel/random/boot_id %s ro,nosuid,nodev,noexec,relatime shared:2 - proc proc rw\n' "$T" > "$SRVCTL_MOUNTINFO"
assert_eq "$(_chroot_bootid_state "$T")" "ro" "ön koşul: bağ görünüyor"
: > "$SECLOG"
UMOUNT_NOOP=1 _chroot_bootid_umount "$B"; rc=$?
assert_eq "$rc" "1" "umount 0 döndü ama bağ duruyor => 1"
assert_contains "$(cat "$SECLOG")" "boot_id bağı çözülemedi" "güvenlik olayı: bağ çözülemedi"
assert_eq "$(_chroot_bootid_state "$T")" "ro" "bağ hâlâ görünüyor (taklit doğru kuruldu)"
echo "-- yeşil: umount bağı gerçekten kaldırınca 0, olay yok"
: > "$SECLOG"
_chroot_bootid_umount "$B"; rc=$?
assert_eq "$rc" "0" "bağ kalktı => 0"
assert_eq "$(_chroot_bootid_state "$T")" "none" "bağ durumu none"
assert_eq "$(cat "$SECLOG")" "" "güvenlik olayı yok"

command rm -rf "$WORK"
test_summary
