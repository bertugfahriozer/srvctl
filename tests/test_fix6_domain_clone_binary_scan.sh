#!/bin/bash
# fix6 karar 1: 'domain clone' kaynak taraması ikili (NUL içeren) dosyaları da tarar (grep'te -I yok; -l yalnız yol basar).
# Kaynağın gizli değeri NUL içeren bir dosyada geçerse klon, hedef oluşmadan RED; stdout/stderr/log/runuser/grep argv'de değer YOK.
# Taklitler: _domain_add, mysql, runuser (macOS'ta yok).
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SRVCTL_RATE_PROFILES="${REPO_ROOT}/conf/rate-profiles.conf"
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
WORK="$(mktemp -d)"
export WEB_ROOT="${WORK}/www"
export SRVCTL_STATE_DIR="${WORK}/state"
mkdir -p "$WEB_ROOT" "$SRVCTL_STATE_DIR" "${WORK}/bin"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/lib.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/core.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/domain.sh"

LOG="${WORK}/out.log"; RUNLOG="${WORK}/runuser.log"; ACTLOG="${WORK}/action.log"; ADDLOG="${WORK}/add.log"; ARGLOG="${WORK}/grep-argv.log"
REAL_GREP="$(command -v grep)"
printf '#!/bin/bash\nprintf "%%s\\n" "$*" >> "%s"\nexec "%s" "$@"\n' "$ARGLOG" "$REAL_GREP" > "${WORK}/bin/grep"
command chmod 755 "${WORK}/bin/grep"
export PATH="${WORK}/bin:${PATH}"

# shellcheck disable=SC2329
log_action() { echo "$*" >> "$ACTLOG"; }
# shellcheck disable=SC2329
header() { :; }
# shellcheck disable=SC2329
step() { :; }
# shellcheck disable=SC2329
success() { echo "SUCCESS: $*" >> "$LOG"; }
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
runuser() { echo "runuser $1 $2 $3 :: $*" >> "$RUNLOG"; shift 3; "$@"; }

SRC_DBP='SrcDbPw7Kq'
SRC_RDP='SrcRdPw8Lm'
SRC_WSP='Wsp+Q/9xZ=='
# shellcheck disable=SC2329
mk_src() {
    local d="$1"
    mkdir -p "${WEB_ROOT}/${d}/public_html" "${WEB_ROOT}/${d}/private" "${WEB_ROOT}/${d}/shared"
    command chmod 755 "${WEB_ROOT}/${d}"
    printf 'DOMAIN=%s\nSAFE_NAME=%s\nWEB_USER=web_%s\nPHP_VERSION=8.3\nDB_NAME=db_%s\nDB_USER=usr_kaynak\nDB_PASS=%s\nREDIS_USER=redis_kaynak\nREDIS_PASS=%s\nREDIS_PREFIX=%s:\nREDIS_WS_PASS=%s\n' \
        "$d" "$(safe_name "$d")" "$(safe_name "$d")" "$(safe_name "$d")" "$SRC_DBP" "$SRC_RDP" "$(safe_name "$d")" "$SRC_WSP" \
        > "${WEB_ROOT}/${d}/.credentials"
}
# shellcheck disable=SC2329
clone() { : > "$LOG"; : > "$RUNLOG"; : > "$ACTLOG"; : > "$ADDLOG"; : > "$ARGLOG"; ( _domain_clone "$1" "$2" >> "$LOG" 2>&1 ); echo $?; }
# shellcheck disable=SC2329
channels() { cat "$LOG" "$RUNLOG" "$ACTLOG" "$ARGLOG"; }

echo "== NUL içeren dosyada kaynağın gizli değeri => klon hedef oluşmadan RED =="
for kind in db redis ws; do
    d="bin-${kind}.test"
    mk_src "$d"
    case "$kind" in db) v="$SRC_DBP" ;; redis) v="$SRC_RDP" ;; ws) v="$SRC_WSP" ;; esac
    printf 'ELF\0\0hdr\0%s\0tail\0' "$v" > "${WEB_ROOT}/${d}/public_html/blob.bin"
    rc="$(clone "$d" "t-${kind}.test")"
    assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "[${kind}] ikili dosyada gizli değer: klon RED"
    assert_eq "$(cat "$ADDLOG")" "" "[${kind}] hedef alan oluşturulmadı (_domain_add çağrılmadı)"
    assert_eq "$([[ -e "${WEB_ROOT}/t-${kind}.test" ]] && echo var || echo yok)" "yok" "[${kind}] hedef dizin yok"
    assert_contains "$(cat "$LOG")" "${WEB_ROOT}/${d}/public_html/blob.bin" "[${kind}] ikili dosyanın yolu listelendi"
    assert_not_contains "$(channels)" "$v" "[${kind}] değer stdout/stderr/log/runuser/grep argv'de YOK"
done

echo "== grep -I kullanılmaz =="
assert_not_contains "$(cat "$ARGLOG")" "-rIlF" "grep argv'de -I yok"
assert_contains "$(cat "$ARGLOG")" "-rlF" "grep -rlF (yalnız dosya yolu)"
assert_eq "$(printf '%s' "$(declare -f _domain_clone_src_secret_scan)" | grep -c 'grep -rIlF')" "0" "işlev gövdesinde grep -I yok"

echo "== kontrol: gizli değer içermeyen ikili dosya klonu ENGELLEMEZ =="
mk_src temiz.test
printf 'ELF\0\0hdr\0baska-bir-sey\0' > "${WEB_ROOT}/temiz.test/public_html/blob.bin"
rc="$(clone temiz.test t-temiz.test)"
assert_eq "$rc" "0" "ikili dosyada gizli değer yok: klon geçer"
assert_eq "$(cat "$ADDLOG")" "add t-temiz.test" "hedef oluşturuldu"

test_summary
