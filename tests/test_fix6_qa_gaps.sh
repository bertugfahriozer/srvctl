#!/bin/bash
# fix6 QA boşlukları (mutantla bulundu): eski turlardan kalan üç kapı hiçbir testte kilitli değildi.
#  G1 _domain_deploy_link_ok: 'releases/' önekisiz çıplak sürüm kimliği hedefi reddedilir.
#  G2 _fs_revert_row: sembolik bağ satırı atlanır (chown/chmod çağrısı yok); düz dosyada çağrı var.
#  G3 _domain_log_dir_ensure: secure_dir sonrası dizinler kök-yalnız değilse (yarış) ret.
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SRVCTL_RATE_PROFILES="${REPO_ROOT}/conf/rate-profiles.conf"
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
WORK="$(mktemp -d)"
export WEB_ROOT="${WORK}/www" SRVCTL_STATE_DIR="${WORK}/state"
mkdir -p "$WEB_ROOT" "$SRVCTL_STATE_DIR"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/lib.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/core.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/domain.sh"

CALLS="${WORK}/calls.log"; : > "$CALLS"
# shellcheck disable=SC2329
security_event() { printf 'SEC %s\n' "$*" >> "$CALLS"; }
# shellcheck disable=SC2329
chown() { printf 'chown %s\n' "$*" >> "$CALLS"; }
# shellcheck disable=SC2329
runuser() { printf 'runuser %s\n' "$*" >> "$CALLS"; }

echo "== G1: _domain_deploy_link_ok çıplak sürüm kimliğini reddeder =="
mkdir -p "${WORK}/g1"
ln -s "20261201_120000" "${WORK}/g1/bare"
ln -s "releases/20261201_120000" "${WORK}/g1/rel"
ln -s "releases/20261201_120000/public" "${WORK}/g1/relpub"
_domain_deploy_link_ok "${WORK}/g1/bare"; assert_eq "$?" "1" "'releases/' önekisiz hedef: RED"
_domain_deploy_link_ok "${WORK}/g1/rel"; assert_eq "$?" "0" "releases/<id>: kabul"
_domain_deploy_link_ok "${WORK}/g1/relpub"; assert_eq "$?" "0" "releases/<id>/public: kabul"

echo "== G2: _fs_revert_row sembolik bağı atlar =="
mkdir -p "${WORK}/g2"
: > "${WORK}/g2/dosya"
ln -s dosya "${WORK}/g2/bag"
: > "$CALLS"
_fs_revert_row "${WORK}/g2/bag" root 755; assert_eq "$?" "0" "bağ satırı: atlandı (rc 0)"
assert_eq "$(grep -c '^chown\|^runuser' "$CALLS" | tr -d ' ')" "0" "bağda chown/runuser çağrısı yok"
assert_contains "$(cat "$CALLS")" "sembolik bağ" "bağ atlandığı güvenlik olayına yazılır"
: > "$CALLS"
_fs_revert_row "${WORK}/g2/dosya" root 600; assert_eq "$?" "0" "düz dosya: işlendi"
assert_contains "$(cat "$CALLS")" "chown -h root:root ${WORK}/g2/dosya" "düz dosyada chown çağrıldı"

echo "== G3: _domain_log_dir_ensure secure_dir sonrası kök-yalnız doğrulamasını yapar =="
# shellcheck disable=SC2329
secure_dir() { mkdir -p "$1"; command chmod 777 "$1"; return 0; }
SRVCTL_DOMAIN_LOG_ROOT="${WORK}/g3-yarisli"
_domain_log_dir_ensure q.test web_q_test >/dev/null 2>&1; assert_eq "$?" "1" "secure_dir sonrası dizinler yazılabilir: RED"
# shellcheck disable=SC2329
secure_dir() { mkdir -p "$1"; command chmod "$2" "$1"; return 0; }
SRVCTL_DOMAIN_LOG_ROOT="${WORK}/g3-temiz"
_domain_log_dir_ensure q.test web_q_test >/dev/null 2>&1; assert_eq "$?" "0" "secure_dir sonrası dizinler kök-yalnız: kabul"

test_summary
