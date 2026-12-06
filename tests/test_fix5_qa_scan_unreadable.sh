#!/bin/bash
# fix5 qaFinal: 'domain clone' kaynak taraması — taramayı yapan grep HATA verirse (rc 2: okunamayan dizin, G/Ç hatası)
# klon REDDEDİLİR. Taranamayan alt ağaç gizli değer saklayabilir; kök rsync'i onu yine kopyalardı (fail-open olurdu).
# Hedef oluşmaz. grep, yalnız tarama çağrısında (-rlF) rc 2 veren bir sarmalayıcıyla taklit edilir.
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SRVCTL_RATE_PROFILES="${REPO_ROOT}/conf/rate-profiles.conf"
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/fix5qaunr.XXXXXX")"
export WEB_ROOT="${WORK}/www"
export SRVCTL_STATE_DIR="${WORK}/state"
mkdir -p "$WEB_ROOT" "$SRVCTL_STATE_DIR" "${WORK}/bin"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/lib.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/core.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/domain.sh"

LOG="${WORK}/out.log"; ADDLOG="${WORK}/add.log"; HATA="${WORK}/grep-hata"
REAL_GREP="$(command -v grep)"
printf '#!/bin/bash\nif [[ -e "%s" && "$*" == *-rlF* ]]; then echo "grep: okunamadi: Permission denied" >&2; exit 2; fi\nexec "%s" "$@"\n' "$HATA" "$REAL_GREP" > "${WORK}/bin/grep"
command chmod 755 "${WORK}/bin/grep"
export PATH="${WORK}/bin:${PATH}"
# shellcheck disable=SC2329
log_action() { :; }
# shellcheck disable=SC2329
header() { :; }
# shellcheck disable=SC2329
step() { :; }
# shellcheck disable=SC2329
success() { :; }
# shellcheck disable=SC2329
warn() { echo "WARN: $*" >> "$LOG"; }
# shellcheck disable=SC2329
error() { echo "ERROR: $*" >> "$LOG"; exit 1; }
# shellcheck disable=SC2329
chown() { :; }
# shellcheck disable=SC2329
mysql() { return 1; }
# shellcheck disable=SC2329
domain_exists() { [[ -d "${WEB_ROOT}/$1/public_html" ]]; }
# shellcheck disable=SC2329
_derive_php() { printf '8.3'; }
# shellcheck disable=SC2329
_domain_clone_conf_files() { :; }
# shellcheck disable=SC2329
_domain_add() {
    local d="$1" sn
    sn="$(safe_name "$d")"
    echo "add $d" >> "$ADDLOG"
    mkdir -p "${WEB_ROOT}/${d}/public_html" "${WEB_ROOT}/${d}/private" "${WEB_ROOT}/${d}/shared"
    printf 'CI_ENVIRONMENT = production\ncache.prefix = %s:\n' "$sn" > "${WEB_ROOT}/${d}/shared/.env"
    printf 'DB_NAME=db_%s\nDB_USER=usr_hedef\nDB_PASS=HedefDbSir99\n' "$sn" > "${WEB_ROOT}/${d}/.credentials"
}
# shellcheck disable=SC2329
runuser() { shift 3; "$@"; }

d=s1.test
mkdir -p "${WEB_ROOT}/${d}/public_html" "${WEB_ROOT}/${d}/private" "${WEB_ROOT}/${d}/shared"
command chmod 755 "${WEB_ROOT}/${d}"
printf 'DOMAIN=%s\nSAFE_NAME=s1_test\nWEB_USER=web_s1_test\nPHP_VERSION=8.3\nDB_NAME=db_s1_test\nDB_USER=usr_kaynak\nDB_PASS=SrcDbPw7Kq\n' "$d" > "${WEB_ROOT}/${d}/.credentials"

echo "== tarama grep'i hata verir (rc 2) => klon RED, hedef oluşmaz =="
: > "$LOG"; : > "$ADDLOG"; : > "$HATA"
( _domain_clone "$d" d1.test >> "$LOG" 2>&1 ); rc=$?
assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "grep hatası: klon RED"
assert_eq "$(cat "$ADDLOG")" "" "hedef alan oluşturulmadı (_domain_add çağrılmadı)"
assert_contains "$(cat "$LOG")" "taranamadı" "ileti: kaynak ağaç taranamadı"

echo "== yeşil: grep hatasız => klon geçer =="
command rm -f "$HATA"
: > "$LOG"; : > "$ADDLOG"
( _domain_clone "$d" d2.test >> "$LOG" 2>&1 ); rc=$?
assert_eq "$rc" "0" "tarama temiz: klon geçer"

command rm -rf "$WORK"
test_summary
