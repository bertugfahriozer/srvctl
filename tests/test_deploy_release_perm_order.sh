#!/bin/bash
# Adım B: _deploy_run adım 3 — kök, yeni release ağacı hâlâ KENDİSİNE aitken özyineler; 'chown -Rh <web>' EN SON gelir.
#  Sıra: chmod -R 750 -> setfacl -R -P -m -> setfacl -R -P -d -m -> chown -Rh. chown'dan sonra release ağacında kök özyinelemesi yok;
#  web kullanıcısına düşülen adımlar (privdrop) chown'dan SONRA gelir (release'e yazabilsinler).
# Adım 1: release dizini 'mkdir -m 750' ile 'diğer'e kapalı doğar, 'chgrp -h' ile grubu web_user olur — git clone'dan ÖNCE; adım 3'ten önce
#  web kimliği release ağacını yalnız okur (grup biti yeter); mkdir/chgrp hatasında deploy durur ve yarım dizin kalmaz.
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

echo "== adım 1: release dizini 'diğer'e kapalı (750) doğar, grubu web_user olur — git clone'dan ÖNCE =="
# ident git taklidi + clone ANINDAKİ hedef dizin modu (git clone dizin modunu değiştirmez; ölçüm: clone öncesi mod).
cat > "${IDENT_STUBS}/git" <<'EOF'
#!/bin/bash
. "${IDENT_STUBS}/_ortak"
_log git "$@"
[[ "${1:-}" == clone ]] || exit 0
dest="${!#}"
{ stat -c '%a' "$dest" 2>/dev/null || stat -f '%Lp' "$dest"; } >> "${WORK}/clone-mode.log"
/bin/mkdir -p "${dest}/.git" "${dest}/public" "${dest}/writable/cache"
: > "${dest}/spark"
: > "${dest}/.git/config"
: > "${dest}/public/index.php"
: > "${dest}/writable/cache/x.txt"
EOF
/bin/chmod +x "${IDENT_STUBS}/git"
: > "${WORK}/clone-mode.log"
ident_reset
( set +u; _deploy_run ord.test --dry-run ) > "${WORK}/.cikti" 2>&1 <<< "https://example.invalid/r.git"; rc=$?
assert_eq "$rc" "0" "dry-run deploy başarılı (dry-run da aynı mkdir/chgrp yolunu kullanır)"
l_mkdir="$(ident_line ROOT mkdir "-m 750 -- ${rel}")"
l_chgrp="$(ident_line ROOT chgrp "-h -- web_ord_test ${rel}")"
l_clone="$(ident_line ROOT git "clone")"
assert_eq "$([[ "$l_mkdir" -ge 1 ]] && echo var || echo yok)" "var" "kök 'mkdir -m 750 -- <release>' çağrıldı"
assert_eq "$([[ "$l_chgrp" -ge 1 ]] && echo var || echo yok)" "var" "kök 'chgrp -h -- web_ord_test <release>' çağrıldı (bağ izlemeden)"
assert_eq "$([[ "$l_mkdir" -lt "$l_chgrp" && "$l_chgrp" -lt "$l_clone" ]] && echo sira || echo bozuk)" "sira" "sıra: mkdir -m 750 < chgrp -h < git clone (${l_mkdir}<${l_chgrp}<${l_clone})"
assert_eq "$(cat "${WORK}/clone-mode.log")" "750" "git clone anında hedef dizin modu 750 ('diğer' kapalı)"
assert_eq "$(ident_line ROOT mkdir "${rel}")" "$l_mkdir" "release yoluna ilk dokunan mkdir, '-m 750' çağrısı (umask'a bağlı modsuz mkdir yok)"
assert_eq "$(ident_n ROOT chown "-Rh web_ord_test:web_ord_test ${rel}")" "1" "adım 3 değişmedi: tek chown -Rh web:web"

echo "== adım 3'ten ÖNCE web kimliğine düşülen adımlar release ağacını YALNIZ okur =="
b2="${WEB_ROOT}/ord2.test"
mkdir -p "${b2}/releases" "${b2}/shared" "${b2}/tmp" "${b2}/public_html"
command chmod 755 "$b2"; command chmod 751 "${b2}/releases"
printf 'https://example.invalid/r.git\n' > "${b2}/.deploy-repo"
rel2="${b2}/releases/"
ident_reset
( set +u; _deploy_run ord2.test --dry-run ) > "${WORK}/.cikti" 2>&1 <<< "https://example.invalid/r.git"; rc=$?
assert_eq "$rc" "0" "shared/writable yokken dry-run başarılı (bootstrap kopyası yolu)"
l_chown2="$(ident_line ROOT chown "-Rh web_ord2_test:web_ord2_test ${rel2}")"
assert_eq "$([[ "$(ident_n W cp "-r -P -- ${rel2}")" -ge 1 ]] && echo var || echo yok)" "var" "web kimliği release'den shared/'a 'cp -r -P' ile OKUDU (grup biti yolu)"
pre_w=0 i=0
while IFS= read -r line; do
    i=$((i + 1))
    [[ "$i" -lt "$l_chown2" && "$line" == *"${rel2}"* ]] || continue
    case "$line" in W\|mkdir\|*|W\|rm\|*|W\|mv\|*|W\|ln\|*|W\|touch\|*|W\|chmod\|*) pre_w=$((pre_w + 1)) ;; esac
done < "$IDENT_LOG"
assert_eq "$pre_w" "0" "chown -Rh'den önce web kimliği release ağacında mkdir/rm/mv/ln/touch/chmod yapmadı (yalnız okuma)"

echo "== mkdir / chgrp hatasında deploy durur, yarım dizin kalmaz =="
cat > "${IDENT_STUBS}/chgrp" <<'EOF'
#!/bin/bash
. "${IDENT_STUBS}/_ortak"
_log chgrp "$@"
echo "chgrp: invalid group" >&2
exit 1
EOF
/bin/chmod +x "${IDENT_STUBS}/chgrp"
ident_reset
( set +u; _deploy_run ord.test --dry-run ) > "${WORK}/.cikti" 2>&1 <<< "https://example.invalid/r.git"; rc=$?
assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "chgrp başarısız: deploy sıfır olmayan çıkışla durdu"
assert_contains "$(cat "${WORK}/.cikti")" "Release dizininin grubu web_ord_test yapılamadı" "chgrp başarısız: açık ileti"
assert_contains "$(cat "${WORK}/.cikti")" "Başarısız release diskten kaldırıldı" "chgrp başarısız: EXIT tuzağı dizini kaldırdı"
assert_eq "$(tree_count "${b}/releases")" "0" "chgrp başarısız: releases/ altında yarım dizin kalmadı"
assert_eq "$(ident_n ROOT git "clone")" "0" "chgrp başarısız: git clone çalışmadı"
assert_eq "$(ident_n ROOT chown "-Rh ")" "0" "chgrp başarısız: adım 3'e geçilmedi"
cat > "${IDENT_STUBS}/mkdir" <<'EOF'
#!/bin/bash
. "${IDENT_STUBS}/_ortak"
_log mkdir "$@"
[[ "${1:-}" == -m && "${2:-}" == 750 ]] && { echo "mkdir: cannot create directory: File exists" >&2; exit 1; }
exec /bin/mkdir "$@"
EOF
/bin/chmod +x "${IDENT_STUBS}/mkdir"
ident_reset
( set +u; _deploy_run ord.test --dry-run ) > "${WORK}/.cikti" 2>&1 <<< "https://example.invalid/r.git"; rc=$?
assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "mkdir başarısız: deploy sıfır olmayan çıkışla durdu"
assert_contains "$(cat "${WORK}/.cikti")" "Release dizini oluşturulamadı" "mkdir başarısız: açık ileti"
assert_eq "$(tree_count "${b}/releases")" "0" "mkdir başarısız: releases/ altında dizin oluşmadı"
assert_eq "$(ident_n ROOT chgrp "")" "0" "mkdir başarısız: chgrp'ye geçilmedi"
assert_eq "$(ident_n ROOT git "clone")" "0" "mkdir başarısız: git clone çalışmadı"

command rm -rf "$WORK"
test_summary
