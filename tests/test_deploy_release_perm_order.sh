#!/bin/bash
# Adım B: _deploy_run adım 3 — kök, yeni release ağacı hâlâ KENDİSİNE aitken özyineler; 'chown -Rh <web>' EN SON gelir.
#  Sıra: chmod -R 750 -> setfacl -R -P -m -> setfacl -R -P -d -m -> chown -Rh. chown'dan sonra release ağacında kök özyinelemesi yok;
#  web kullanıcısına düşülen adımlar (privdrop) chown'dan SONRA gelir (release'e yazabilsinler).
# Kök yok: kimlik izleme tests/fix4_ident.sh (taklit chmod/chown/runuser/git ... + bu testte setfacl); çağrılar $IDENT_LOG'a yazılır.
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SRVCTL_RATE_PROFILES="${REPO_ROOT}/conf/rate-profiles.conf"
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/permorder.XXXXXX")"
WORK="$(cd "$WORK" && pwd -P)"
export WORK
export WEB_ROOT="${WORK}/www"
mkdir -p "$WEB_ROOT" "${WORK}/bin"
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
source "${REPO_ROOT}/lib/deploy.sh"
export DEPLOY_RUN_MIGRATIONS=false DEPLOY_KEEP_RELEASES=5
# shellcheck disable=SC2329
_deploy_lock() { :; }
# shellcheck disable=SC2329
_derive_php() { printf '8.3'; }
# shellcheck disable=SC2329
_deploy_chroot_active() { return 0; }
# shellcheck disable=SC2329
_deploy_read_framework() { echo ci4; }
# shellcheck disable=SC2329
_deploy_framework_declared() { return 1; }
# shellcheck disable=SC2329
_deploy_read_meta() { :; }
# shellcheck disable=SC2329
_require_owned_or_warn() { return 0; }
# shellcheck disable=SC2329
_deploy_reload_fpm() { :; }
# shellcheck disable=SC2329
_deploy_health_gate() { echo 200; }
# shellcheck disable=SC2329
_deploy_health_ok() { return 0; }
# shellcheck disable=SC2329
_deploy_restart_workers() { :; }
# shellcheck disable=SC2329
_deploy_notify() { :; }
ident_setup
cat > "${IDENT_STUBS}/setfacl" <<'EOF'
#!/bin/bash
. "${IDENT_STUBS}/_ortak"
_log setfacl "$@"
exit 0
EOF
/bin/chmod +x "${IDENT_STUBS}/setfacl"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/fix5_gnucp.sh"
printf '#!/bin/bash\nexit 0\n' > "${WORK}/bin/php8.3"
/bin/chmod +x "${WORK}/bin/php8.3"
export PATH="${WORK}/bin:${PATH}"

b="${WEB_ROOT}/ord.test"
mkdir -p "${b}/releases" "${b}/shared/writable" "${b}/tmp" "${b}/public_html"
command chmod 755 "$b"; command chmod 751 "${b}/releases"
printf 'https://example.invalid/r.git\n' > "${b}/.deploy-repo"
ident_reset
( set +u; _deploy_run ord.test --dry-run ) > "${WORK}/.cikti" 2>&1 <<< "https://example.invalid/r.git"; rc=$?

echo "== adım 3: kök özyinelemeli işler chown -Rh'den ÖNCE =="
assert_eq "$rc" "0" "dry-run deploy başarılı (akış kesilmedi)"
rel="${b}/releases/"
l_chmod="$(ident_line ROOT chmod "-R 750 ${rel}")"
l_acl_m="$(ident_line ROOT setfacl "-R -P -m u:www-data:rx ${rel}")"
l_acl_d="$(ident_line ROOT setfacl "-R -P -d -m u:www-data:rx ${rel}")"
l_chown="$(ident_line ROOT chown "-Rh web_ord_test:web_ord_test ${rel}")"
assert_eq "$([[ "$l_chmod" -ge 1 ]] && echo var || echo yok)" "var" "kök 'chmod -R 750 <release>' çağrıldı"
assert_eq "$([[ "$l_acl_m" -ge 1 ]] && echo var || echo yok)" "var" "kök 'setfacl -R -P -m u:www-data:rx <release>' çağrıldı"
assert_eq "$([[ "$l_acl_d" -ge 1 ]] && echo var || echo yok)" "var" "kök 'setfacl -R -P -d -m u:www-data:rx <release>' çağrıldı"
assert_eq "$([[ "$l_chown" -ge 1 ]] && echo var || echo yok)" "var" "kök 'chown -Rh web_ord_test:web_ord_test <release>' çağrıldı"
assert_eq "$([[ "$l_chmod" -lt "$l_chown" ]] && echo once || echo sonra)" "once" "chmod -R, chown -Rh'den ÖNCE (${l_chmod}<${l_chown})"
assert_eq "$([[ "$l_acl_m" -lt "$l_chown" ]] && echo once || echo sonra)" "once" "setfacl -R -P -m, chown -Rh'den ÖNCE (${l_acl_m}<${l_chown})"
assert_eq "$([[ "$l_acl_d" -lt "$l_chown" ]] && echo once || echo sonra)" "once" "setfacl -R -P -d -m, chown -Rh'den ÖNCE (${l_acl_d}<${l_chown})"
assert_eq "$([[ "$l_chmod" -lt "$l_acl_m" && "$l_acl_m" -lt "$l_acl_d" ]] && echo sira || echo bozuk)" "sira" "sıra: chmod -R < setfacl -m < setfacl -d -m"
assert_eq "$(ident_n ROOT setfacl "-R -m ")" "0" "bağ izleyen varsayılan 'setfacl -R -m' yok (-P zorunlu)"
assert_eq "$(ident_n ROOT setfacl "-R -d -m ")" "0" "bağ izleyen varsayılan 'setfacl -R -d -m' yok (-P zorunlu)"

late=0 i=0
while IFS= read -r line; do
    i=$((i + 1))
    [[ "$i" -gt "$l_chown" && "$line" == ROOT\|chmod\|*" ${rel}"* ]] && late=$((late + 1))
    [[ "$i" -gt "$l_chown" && "$line" == ROOT\|setfacl\|*" ${rel}"* ]] && late=$((late + 1))
    [[ "$i" -gt "$l_chown" && "$line" == ROOT\|chown\|*" ${rel}"* ]] && late=$((late + 1))
done < "$IDENT_LOG"
assert_eq "$late" "0" "chown -Rh'den sonra release ağacında kök chmod/setfacl/chown yok"
assert_eq "$(ident_n ROOT chown "-Rh web_ord_test:web_ord_test ${rel}")" "1" "release ağacına tek chown -Rh"

echo "== web kullanıcısına düşülen adımlar chown -Rh'den SONRA =="
first_w="$(ident_line ROOT runuser "-u web_ord_test --")"
assert_eq "$([[ "$first_w" -ge 1 ]] && echo var || echo yok)" "var" "web kullanıcısına düşülen adım koştu"
assert_eq "$([[ "$l_chown" -lt "$first_w" ]] && echo once || echo sonra)" "once" "ilk privdrop adımı chown -Rh'den SONRA (${l_chown}<${first_w})"
assert_eq "$(ident_n ROOT chmod "-R 770 ")" "0" "kök chmod -R 770 çağırmadı (shared/<alt> W kimliğiyle)"

command rm -rf "$WORK"
test_summary
