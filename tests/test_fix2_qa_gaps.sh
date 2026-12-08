#!/bin/bash
# fix2 QA: mutantla ölçülen test boşlukları (üretim koduna dokunmaz).
#  G2: _domain_clone — hedef DB kimliği .credentials'ta yoksa klon DURUR ve kaynak .env HEDEFE KOPYALANMAZ
#  G3: _harden_fs_revert (security.sh) — kapı RED verince hardened işaretçisi ve geri alma kaydı KORUNUR, hiçbir sahiplik değişmez
#  G4: _domain_add_rollback — acl_snap kopyası domain/base korumalı erken dönüşlerden ÖNCE silinir (davranış, yapısal değil)
#  G5: _domain_repair — kök-yalnız değil kapısı kimlik üretimi/okuma gibi kök işlemlerden ÖNCE (konum kilidi)
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SRVCTL_RATE_PROFILES="${REPO_ROOT}/conf/rate-profiles.conf"
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/fix2qa.XXXXXX")"
export WEB_ROOT="${WORK}/www"
export SRVCTL_STATE_DIR="${WORK}/state"
mkdir -p "$WEB_ROOT" "$SRVCTL_STATE_DIR"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/lib.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/core.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/domain.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/security.sh" 2>/dev/null || true
CALLS="${WORK}/calls.log"; : > "$CALLS"
# shellcheck disable=SC2329
log_action() { :; }
# shellcheck disable=SC2329
_deploy_lock() { :; }
# shellcheck disable=SC2329
header() { :; }
# shellcheck disable=SC2329
step() { :; }
# shellcheck disable=SC2329
success() { :; }
# shellcheck disable=SC2329
warn() { echo "WARN: $*" >> "$CALLS"; }
# shellcheck disable=SC2329
error() { echo "ERROR: $*" >> "$CALLS"; exit 1; }

echo "== G2: hedef DB kimliği .credentials'ta yok => klon durur, kaynak .env kopyalanmaz =="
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
    mkdir -p "${WEB_ROOT}/$1/public_html" "${WEB_ROOT}/$1/private" "${WEB_ROOT}/$1/shared"
    printf 'DB_NAME=db_x\nDB_USER=\nDB_PASS=\n' > "${WEB_ROOT}/$1/.credentials"
}
# shellcheck disable=SC2329
rsync() { printf 'rsync %s\n' "$*" >> "$CALLS"; }
# shellcheck disable=SC2329
runuser() { printf 'runuser %s\n' "$*" >> "$CALLS"; }
SRC=kaynak-q.test; DST=hedef-q.test
mkdir -p "${WEB_ROOT}/${SRC}/public_html" "${WEB_ROOT}/${SRC}/shared"
printf 'REDIS_PASSWORD=KaynakQaSir1\n' > "${WEB_ROOT}/${SRC}/shared/.env"
: > "$CALLS"
( _domain_clone "$SRC" "$DST" >/dev/null 2>&1 ); rc=$?
assert_eq "$([[ $rc -ne 0 ]] && echo red || echo gecti)" "red" "boş hedef DB kimliği => klon sıfır olmayan çıkış"
assert_contains "$(cat "$CALLS")" "Hedef DB kimliği .credentials'ta yok" "neden söylenir"
assert_eq "$(grep -c '^rsync' "$CALLS" | tr -d ' ')" "0" "rsync ÇALIŞMADI (kaynak dosyalar hedefe kopyalanmadı)"
assert_eq "$(grep -c '^runuser' "$CALLS" | tr -d ' ')" "0" "düzenleme başlamadı"

echo "== G3: _harden_fs_revert kapı RED => işaretçi ve kayıt KORUNUR =="
d=rv-q.test; base="${WEB_ROOT}/${d}"; sd="${SRVCTL_STATE_DIR}/${d}"
mkdir -p "${base}/etc" "$sd"
command chmod 777 "$base"
printf '%s web_rvq 777\n%s/etc root 755\n' "$base" "$base" > "${sd}/fs-before"
: > "${sd}/hardened"
# shellcheck disable=SC2329
domain_exists() { return 0; }
# shellcheck disable=SC2329
_fs_revert_row() { printf 'row %s\n' "$*" >> "$CALLS"; }
# shellcheck disable=SC2329
_chroot_bootid_umount() { printf 'release %s\n' "$1" >> "$CALLS"; }
: > "$CALLS"
( _harden_fs_revert "$d" >/dev/null 2>&1 ); rc=$?
assert_eq "$([[ $rc -ne 0 ]] && echo red || echo gecti)" "red" "alan dizini W yazılabilir + kök satırı: harden-fs --revert RED"
assert_eq "$([[ -f "${sd}/hardened" ]] && echo var || echo yok)" "var" "hardened işaretçisi KORUNDU"
assert_eq "$([[ -f "${sd}/fs-before" ]] && echo var || echo yok)" "var" "geri alma kaydı KORUNDU"
assert_eq "$(grep -c -E '^(row|release)' "$CALLS" | tr -d ' ')" "0" "hiçbir sahiplik/bağ işlemi çalışmadı"
assert_contains "$(cat "$CALLS")" "REDDEDİLDİ" "neden söylenir"

echo "== G4: _domain_add_rollback acl_snap kopyasını silmeden ÖNCE domain/base korumalarında DÖNMEZ =="
text="$(<"${REPO_ROOT}/lib/domain.sh")"
start=$'\n    _domain_add_rollback() {'
stop=$'\n    }'
rb="${text#*"$start"}"
rb="${rb%%"$stop"*}"
eval "_qa_rollback() {${rb}"$'\n}'
# shellcheck disable=SC2329
_domain_purge_resources() { :; }
snap="${SRVCTL_STATE_DIR}/.users.acl.qa"; printf 'user redis_x on >Sir\n' > "$snap"
(
    _DOMAIN_ADD_ROLLBACK_DONE=0; acl_snap="$snap"; domain=""; base=""; sname=""
    _qa_rollback
) >/dev/null 2>&1
assert_eq "$([[ -e "$snap" ]] && echo var || echo yok)" "yok" "domain/base boşken bile rollback kopyayı sildi"
printf 'x\n' > "$snap"
(
    _DOMAIN_ADD_ROLLBACK_DONE=0; acl_snap=""; domain=""; base=""; sname=""
    _qa_rollback
) >/dev/null 2>&1
assert_eq "$([[ -e "$snap" ]] && echo var || echo yok)" "var" "acl_snap boşken rollback başka dosyaya dokunmadı"

echo "== G5: domain repair kapısı kök işlem (.credentials üretimi vb.) başlamadan ÖNCE =="
d=rp-q.test; base="${WEB_ROOT}/${d}"
mkdir -p "$base"; command chmod 777 "$base"
# shellcheck disable=SC2329
domain_exists() { return 0; }
# shellcheck disable=SC2329
_domain_repair_is_ghost() { return 1; }
# shellcheck disable=SC2329
_domain_ensure_credentials() { printf 'ensure_credentials\n' >> "$CALLS"; }
# shellcheck disable=SC2329
read_credentials() { printf 'read_credentials\n' >> "$CALLS"; }
: > "$CALLS"
( _domain_repair "$d" >/dev/null 2>&1 ); rc=$?
assert_eq "$([[ $rc -ne 0 ]] && echo red || echo gecti)" "red" "alan dizini W yazılabilir: repair RED"
assert_eq "$(grep -c -E '^(ensure_credentials|read_credentials)' "$CALLS" | tr -d ' ')" "0" "kök işlemlerden (kimlik üretimi/okuma) ÖNCE reddedildi"

command rm -rf "$WORK"
test_summary
