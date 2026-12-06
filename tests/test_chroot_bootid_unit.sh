#!/bin/bash
# SEC-SV-02: boot_id kalıcılığı fstab ile DEĞİL, açılışta çalışan srvctl-chroot-bootid.service ile.
#   - şablon: oneshot, FPM'den önce sıralı (Before= paylaşılan php-fpm unit'leri; alan başına unit'te After=),
#     kendi mount namespace'i yok (bağ ana namespace'te görünür), alan adı/enjeksiyon yüzeyi yok
#   - init adımı: render + daemon-reload + enable + start (komut üretimi; systemctl taklit)
#   - 'domain bootid-restore' (_domain_bootid_restore): her alan için KORUMALI ensure; reddedilen alan diğerlerini
#     engellemez; geçersiz adlı dizin işlenmez
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/bootidunit.XXXXXX")"
export WEB_ROOT="${WORK}/www"
export SRVCTL_STATE_DIR="${WORK}/state"
export SRVCTL_SYSTEMD_DIR="${WORK}/systemd"
mkdir -p "$WEB_ROOT" "$SRVCTL_STATE_DIR" "$SRVCTL_SYSTEMD_DIR"
CALLS="${WORK}/cagrilar"; : > "$CALLS"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/lib.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/core.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/domain.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/init.sh"
SRVCTL_TEMPLATES="${REPO_ROOT}/templates"
SRVCTL_ROOT="/opt/srvctl-test"

# shellcheck disable=SC2329
log_action() { :; }
# shellcheck disable=SC2329
systemctl() { printf 'systemctl %s\n' "$*" >> "$CALLS"; [[ -z "${SYSTEMCTL_FAIL:-}" || "$1" != "$SYSTEMCTL_FAIL" ]]; }
# shellcheck disable=SC2329
_chroot_bootid_ensure() {
    printf 'ensure %s\n' "$1" >> "$CALLS"
    [[ "$1" != *"/red.test" ]]
}

UNIT="${SRVCTL_SYSTEMD_DIR}/srvctl-chroot-bootid.service"
_run() { "$@" >"${WORK}/cikti" 2>"${WORK}/hata"; echo $?; }

echo "== şablon =="
out="$(render_template "${REPO_ROOT}/templates/systemd/srvctl-chroot-bootid.service.tpl" SRVCTL_ROOT=/opt/x)"
assert_contains "$out" "Type=oneshot" "oneshot"
assert_contains "$out" "RemainAfterExit=yes" "RemainAfterExit"
assert_contains "$out" "ExecStart=/opt/x/bin/srvctl domain bootid-restore" "ExecStart: srvctl'in korumalı komutu"
assert_contains "$out" "WantedBy=multi-user.target" "açılışta etkin"
for v in 8.1 8.2 8.3 8.4; do
    assert_contains "$out" "php${v}-fpm.service" "Before= php${v}-fpm.service"
done
assert_contains "$(grep '^Before=' <<< "$out")" "Before=php8.1-fpm.service" "Before= satırı (FPM'den önce)"
assert_not_contains "$out" "{{" "artık token yok"
assert_not_contains "$(grep -v '^#' <<< "$out")" "fstab" "fstab yok (yorum satırları hariç)"
assert_not_contains "$(grep -v '^#' <<< "$out")" "ProtectSystem" "kendi mount namespace'i yok (ProtectSystem)"
assert_not_contains "$(grep -v '^#' <<< "$out")" "PrivateMounts" "kendi mount namespace'i yok (PrivateMounts)"
assert_not_contains "$(grep -v '^#' <<< "$out")" "MountFlags" "kendi mount namespace'i yok (MountFlags)"
assert_not_contains "$(grep -v '^#' <<< "$out")" "DOMAIN" "alan adı token'ı yok (enjeksiyon yüzeyi yok)"
fpm="$(render_template "${REPO_ROOT}/templates/systemd/srvctl-fpm.service.tpl" DOMAIN=a.test SAFE_NAME=a_test PHP_VERSION=8.3)"
assert_contains "$fpm" "After=network.target srvctl-chroot-bootid.service" "alan başına FPM unit'i bağ birimine After="

echo "== init adımı: komut üretimi =="
: > "$CALLS"
assert_eq "$(_run _init_step_chroot_bootid)" "0" "adım başarılı"
assert_contains "$(cat "$UNIT")" "ExecStart=${SRVCTL_ROOT}/bin/srvctl domain bootid-restore" "ExecStart gerçek SRVCTL_ROOT"
assert_eq "$(_stat_mode "$UNIT")" "644" "unit 0644"
assert_eq "$(tr '\n' '|' < "$CALLS")" "systemctl daemon-reload|systemctl enable srvctl-chroot-bootid.service|systemctl start srvctl-chroot-bootid.service|" "sıra: daemon-reload, enable, start"
: > "$CALLS"; SYSTEMCTL_FAIL=enable
assert_eq "$(_run _init_step_chroot_bootid)" "1" "enable başarısız: adım RED (marker yazılmaz, yeniden denenir)"
: > "$CALLS"; SYSTEMCTL_FAIL=start
assert_eq "$(_run _init_step_chroot_bootid)" "0" "start başarısız (harden edilmemiş alan): adım başarılı, uyarı"
assert_contains "$(cat "${WORK}/hata")" "journalctl -u srvctl-chroot-bootid" "uyarı journalctl'a yönlendirir"
unset SYSTEMCTL_FAIL
text="$(<"${REPO_ROOT}/lib/init.sh")"
assert_contains "$text" '"chroot_bootid" "Chroot boot_id açılış birimi..." _init_step_chroot_bootid' "cmd_init adımı çalıştırıyor"
assert_contains "$text" "local total=13" "adım sayısı 13"

echo "== bootid-restore: her alan için korumalı ensure =="
_mk() { mkdir -p "${WEB_ROOT}/$1"; : > "${WEB_ROOT}/$1/.credentials"; }
_mk a.test; _mk red.test; _mk z.test; _mk 'bad;name'; _mk '.gizli'
: > "$CALLS"
assert_eq "$(_run _domain_bootid_restore)" "1" "bir alan reddedildi: genel çıkış 1 (birim failed görünür)"
assert_eq "$(grep -c '^ensure' "$CALLS" | tr -d ' ')" "3" "üç geçerli alan denendi"
assert_contains "$(cat "$CALLS")" "ensure ${WEB_ROOT}/a.test" "a.test"
assert_contains "$(cat "$CALLS")" "ensure ${WEB_ROOT}/z.test" "red.test sonrası z.test de denendi (diğer alanlar engellenmez)"
assert_not_contains "$(cat "$CALLS")" "bad;name" "geçersiz adlı dizin işlenmedi (validate_domain)"
assert_not_contains "$(cat "$CALLS")" ".gizli" "noktayla başlayan ad işlenmedi"
rm -rf "${WEB_ROOT:?}/red.test"
: > "$CALLS"
assert_eq "$(_run _domain_bootid_restore)" "0" "hepsi başarılı: çıkış 0"

echo "== cmd_domain: bootid-restore komutu kablolu =="
dtext="$(<"${REPO_ROOT}/lib/domain.sh")"
assert_contains "$dtext" "bootid-restore) _domain_bootid_restore ;;" "cmd_domain bootid-restore"

command rm -rf "$WORK"
test_summary
