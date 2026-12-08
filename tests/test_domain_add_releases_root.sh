#!/bin/bash
# Adım B: yeni alan (domain add) releases/ dizinini baştan root:root 751 alır — web kullanıcısına verilmez.
# Gerçek _domain_apply_fs_ownership + _domain_fs_plan koşar (add'in kendi iskele adımları); chown PATH'te taklit (yalnız kaydedilir).
# Add, nginx_test'te durdurulur (canlı adım); durum o anda ölçülür (add'in EXIT-trap geri alması alan ağacını siler).
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/fm_env.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/domconf.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/domain.sh"
set +e
export SRVCTL_MOUNTINFO="${FM_STUBS}/mountinfo"; : > "$SRVCTL_MOUNTINFO"
OUTF="${FM_STUBS}/out.txt"; CH="${FM_STUBS}/chown.log"; SNAP="${FM_STUBS}/anlik.txt"; : > "$CH"
D=relsite.com
b="${WEB_ROOT}/${D}"
php_version_exists() { return 0; }
_domain_capacity_check() { :; }
mysql() { return 0; }
certbot() { return 1; }
groupadd() { :; }; useradd() { :; }; usermod() { :; }; mknod() { :; }; setfacl() { :; }
_apply_chroot_php_deps() { :; }
_chroot_bootid_ensure() { :; }
chown() { echo "chown $*" >> "$CH"; return 0; }
runuser() { shift 3; command "$@"; }
_domain_fpm_purge_ghost_pools() { :; }; _domain_add_bootstrap_shared_fpm() { return 0; }
render_template() { :; }; aa-disable() { :; }; userdel() { :; }; groupdel() { :; }
_domain_write_vhost() { printf 'server {\n    include /etc/nginx/custom.d/%s/*.conf;\n}\n' "$(safe_name "$1")" > "${SITES_AVAILABLE}/$1.conf"; }
_domconf_fm_root_provision() { return 0; }
nginx_test() { { _stat_mode "${b}/releases"; [[ -d "${b}/releases" && ! -L "${b}/releases" ]] && echo dizin || echo yok; } > "$SNAP"; exit 42; }
ln() {
    local a hit=false
    for a in "$@"; do [[ "$a" == */etc/nginx/sites-enabled/* ]] && hit=true; done
    $hit && return 0
    command ln "$@"
}
( _domain_add "$D" --no-ssl ) > "$OUTF" 2>&1; rc=$?

echo "== domain add: releases/ baştan root:root 751 =="
assert_eq "$rc" "42" "add canlı adıma (nginx_test) ulaştı"
assert_eq "$(head -n 1 "$SNAP")" "751" "releases modu 751"
assert_eq "$(tail -n 1 "$SNAP")" "dizin" "releases gerçek dizin"
assert_contains "$(cat "$CH")" "chown -h root:root ${b}/releases" "_domain_apply_fs_ownership: releases düğümü root:root"
assert_eq "$(grep -F "${b}/releases" "$CH" | tail -n 1)" "chown root:root ${b}/releases" "plan döngüsü: releases'e verilen SON sahip root:root (web kullanıcısına verilmedi)"
assert_eq "$(grep -cF "web_relsite_com:web_relsite_com ${b}/releases" "$CH" | tr -d ' ')" "0" "D-1b: releases'e HİÇBİR anda web sahipliği verilmedi (özyinelemeli ya da düğüm)"
assert_contains "$(cat "$CH")" "chown -R web_relsite_com:web_relsite_com ${b}/shared" "öbür web yaprakları (shared) hâlâ web'e verilir"
assert_eq "$(grep -cF "${b}/releases/" "$CH" | tr -d ' ')" "0" "releases'in altındaki hiçbir yola chown çağrılmadı"

test_summary
