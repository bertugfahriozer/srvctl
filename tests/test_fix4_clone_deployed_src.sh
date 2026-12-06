#!/bin/bash
# fix4 karar 7 (KULLANICI KARARI: "Açık iletiyle reddet"): deploy edilmiş alanın klonu.
#  Kaynak deploy düzenindeyse (bağlı public_html ya da bağlı .env/.env.*) klon, _domain_add'den ve rsync'ten ÖNCE reddedilir;
#  ileti eyleme dönüktür: neden (deploy düzeninde bağlı dosyalar; kök bağ izlemez) + ne yapılmalı (yeni alan aç, depoyu oraya
#  deploy et). Deploy edilmemiş (bağsız) kaynakların klonu çalışmaya devam eder.
# Taklitler: _domain_add (hedef iskeleti + .credentials), rsync, mysql, runuser (macOS'ta yok), sistem komutları.
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SRVCTL_RATE_PROFILES="${REPO_ROOT}/conf/rate-profiles.conf"
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/fix4k7.XXXXXX")"
export WEB_ROOT="${WORK}/www"
export SRVCTL_STATE_DIR="${WORK}/state"
mkdir -p "$WEB_ROOT" "$SRVCTL_STATE_DIR"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/lib.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/core.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/domain.sh"

LOG="${WORK}/out.log"; ADDLOG="${WORK}/add.log"; RSYNCLOG="${WORK}/rsync.log"; CONFLOG="${WORK}/conf.log"
# shellcheck disable=SC2329
log_action() { :; }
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
_domain_clone_conf_files() { echo "conf $*" >> "$CONFLOG"; }
# shellcheck disable=SC2329
runuser() { shift 3; "$@"; }
# shellcheck disable=SC2329
_domain_add() {
    local d="$1" sn
    sn="$(safe_name "$d")"
    echo "add $d" >> "$ADDLOG"
    mkdir -p "${WEB_ROOT}/${d}/public_html" "${WEB_ROOT}/${d}/private" "${WEB_ROOT}/${d}/shared"
    printf 'DB_NAME=db_%s\nDB_USER=usr_hedef\nDB_PASS=HedefDbSir99\n' "$sn" > "${WEB_ROOT}/${d}/.credentials"
}
# shellcheck disable=SC2329
rsync() {
    local a src="" dst=""
    local -a pos=()
    echo "rsync" >> "$RSYNCLOG"
    for a in "$@"; do [[ "$a" == -* ]] || pos+=("$a"); done
    src="${pos[${#pos[@]}-2]}"; dst="${pos[${#pos[@]}-1]}"
    mkdir -p "$dst"
    command cp -Rp "${src}/." "$dst/"
}
# shellcheck disable=SC2329
reset_logs() { : > "$LOG"; : > "$ADDLOG"; : > "$RSYNCLOG"; : > "$CONFLOG"; }
# shellcheck disable=SC2329
mk_src() { mkdir -p "${WEB_ROOT}/$1/public_html" "${WEB_ROOT}/$1/private" "${WEB_ROOT}/$1/shared"; }
# shellcheck disable=SC2329
low() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }
VICTIM="${WORK}/kurban"; printf 'GIZLI-KURBAN\n' > "$VICTIM"

# shellcheck disable=SC2329
expect_reject() { # kaynak hedef etiket
    local s="$1" d="$2" label="$3" msg
    reset_logs
    ( _domain_clone "$s" "$d" ) >> "$LOG" 2>&1; local rc=$?
    assert_eq "$([[ $rc -ne 0 ]] && echo red || echo gecti)" "red" "[${label}] klon REDDEDİLDİ"
    assert_eq "$(cat "$ADDLOG")" "" "[${label}] _domain_add ÇAĞRILMADI"
    assert_eq "$(wc -l < "$RSYNCLOG" | tr -d ' ')" "0" "[${label}] rsync ÇAĞRILMADI"
    assert_eq "$(cat "$CONFLOG")" "" "[${label}] konfig kopyası başlamadı"
    assert_eq "$([[ -e "${WEB_ROOT}/${d}" ]] && echo var || echo yok)" "yok" "[${label}] hedef alan dizini oluşmadı"
    msg="$(low "$(cat "$LOG")")"
    assert_contains "$msg" "deploy" "[${label}] ileti NEDENİ söyler (deploy düzeni)"
    assert_contains "$msg" "yeni" "[${label}] ileti NE YAPILACAĞINI söyler (yeni alan aç, depoyu oraya deploy et)"
    assert_not_contains "$(cat "$LOG")" "GIZLI-KURBAN" "[${label}] kurban içeriği çıktıda yok"
}

echo "== bağlı public_html (deploy: public_html -> releases/<id>) => klon RED =="
mk_src dp-a.test
mkdir -p "${WEB_ROOT}/dp-a.test/releases/20261130"
printf '<?php\n' > "${WEB_ROOT}/dp-a.test/releases/20261130/index.php"
command rm -rf "${WEB_ROOT}/dp-a.test/public_html"
ln -s releases/20261130 "${WEB_ROOT}/dp-a.test/public_html"
expect_reject dp-a.test dp-a-hedef.test "göreli public_html bağı"

mk_src dp-b.test
mkdir -p "${WEB_ROOT}/dp-b.test/releases/r1"
command rm -rf "${WEB_ROOT}/dp-b.test/public_html"
ln -s "${WEB_ROOT}/dp-b.test/releases/r1" "${WEB_ROOT}/dp-b.test/public_html"
expect_reject dp-b.test dp-b-hedef.test "mutlak public_html bağı"

echo "== bağlı .env / .env.* (deploy: shared/.env bağları) => klon RED =="
mk_src dp-c.test
printf 'APP_NAME=Demo\n' > "${WEB_ROOT}/dp-c.test/shared/.env"
ln -s ../shared/.env "${WEB_ROOT}/dp-c.test/public_html/.env"
expect_reject dp-c.test dp-c-hedef.test "public_html/.env -> ../shared/.env"

mk_src dp-d.test
ln -s "$VICTIM" "${WEB_ROOT}/dp-d.test/shared/.env"
expect_reject dp-d.test dp-d-hedef.test "shared/.env dış dosyaya bağ"

mk_src dp-e.test
ln -s ../shared/.env.production "${WEB_ROOT}/dp-e.test/private/.env.production"
expect_reject dp-e.test dp-e-hedef.test "sarkan .env.production bağı"

mk_src dp-f.test
mkdir -p "${WEB_ROOT}/dp-f.test/public_html/sub/deep"
ln -s "$VICTIM" "${WEB_ROOT}/dp-f.test/public_html/sub/deep/.env.local"
expect_reject dp-f.test dp-f-hedef.test "alt dizindeki .env.local bağı"
assert_eq "$(cat "$VICTIM")" "GIZLI-KURBAN" "bağ hedefi hiçbir klon denemesinde değişmedi"

echo "== kaynak kökü (shared/private) bağı: yine reddedilir, _domain_add'den önce =="
mk_src dp-g.test
mkdir -p "${WORK}/disarida"
command rm -rf "${WEB_ROOT}/dp-g.test/shared"; ln -s "${WORK}/disarida" "${WEB_ROOT}/dp-g.test/shared"
reset_logs
( _domain_clone dp-g.test dp-g-hedef.test ) >> "$LOG" 2>&1; rc=$?
assert_eq "$([[ $rc -ne 0 ]] && echo red || echo gecti)" "red" "shared kökü bağ: klon REDDEDİLDİ"
assert_eq "$(cat "$ADDLOG")" "" "shared kökü bağ: _domain_add çağrılmadı"
assert_eq "$(wc -l < "$RSYNCLOG" | tr -d ' ')" "0" "shared kökü bağ: rsync çağrılmadı"
assert_contains "$(low "$(cat "$LOG")")" "yeni" "shared kökü bağ: ileti yönlendirici (yeni alan)"

echo "== YEŞİL: deploy edilmemiş kaynak (bağsız) klonu çalışır =="
mk_src dp-h.test
printf 'APP_NAME=Demo\n' > "${WEB_ROOT}/dp-h.test/shared/.env"
printf 'APP_NAME=Demo\n' > "${WEB_ROOT}/dp-h.test/public_html/.env"
printf '<?php\n' > "${WEB_ROOT}/dp-h.test/public_html/index.php"
reset_logs
( _domain_clone dp-h.test dp-h-hedef.test ) >> "$LOG" 2>&1; rc=$?
assert_eq "$rc" "0" "bağsız kaynak: klon başarılı"
assert_eq "$(cat "$ADDLOG")" "add dp-h-hedef.test" "_domain_add çağrıldı"
assert_eq "$(wc -l < "$RSYNCLOG" | tr -d ' ')" "3" "dosyalar kopyalandı (public_html, private, shared)"
assert_eq "$([[ -f "${WEB_ROOT}/dp-h-hedef.test/public_html/index.php" ]] && echo var || echo yok)" "var" "içerik hedefte"
assert_not_contains "$(low "$(cat "$LOG")")" "deploy düzen" "başarılı klonda ret iletisi yok"

echo "== YEŞİL: .env'siz, bağsız kaynak (releases/ dizini gerçek dizin) klonu çalışır =="
mk_src dp-i.test
mkdir -p "${WEB_ROOT}/dp-i.test/releases/r0"
printf '<?php\n' > "${WEB_ROOT}/dp-i.test/public_html/index.php"
reset_logs
( _domain_clone dp-i.test dp-i-hedef.test ) >> "$LOG" 2>&1; rc=$?
assert_eq "$rc" "0" "bağsız (releases/ var, bağ yok) kaynak: klon başarılı"
assert_eq "$(cat "$ADDLOG")" "add dp-i-hedef.test" "_domain_add çağrıldı"

command rm -rf "$WORK"
test_summary
