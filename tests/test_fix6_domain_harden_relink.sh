#!/bin/bash
# fix6 karar 4: 'harden-fs --apply' bağ doğrulaması, alan dizini kök-yalnız yapıldıktan (adım 2) SONRA bir kez daha koşar.
# Adım 0 ile 2 arasında kiracı bir W yaprağını bağa çevirirse (burada chown taklidi adım 2'de bağı koyar):
# ret, security_event, sertleştirme işareti YOK, adım 3+ (chroot dizinleri) çalışmaz, bağın hedefi değişmez.
# Taklitler: chown kaydedilir (macOS'ta kök yok); runuser yalnız kaydeder.
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WEB_ROOT="$(mktemp -d)"; export WEB_ROOT
SRVCTL_STATE_DIR="$(mktemp -d)"; export SRVCTL_STATE_DIR
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/lib.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/core.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/domain.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/security.sh"

CALLS="${WEB_ROOT}/.cagrilar"; : > "$CALLS"
export SRVCTL_MOUNTINFO="${WEB_ROOT}/.mountinfo"; : > "$SRVCTL_MOUNTINFO"
VICTIM="${WEB_ROOT}/disarida/hedef-dizin"
mkdir -p "$VICTIM"; command chmod 700 "$VICTIM"
RELINK_BASE=""; RELINK_LEAF=""

# shellcheck disable=SC2329
log_action() { :; }
# shellcheck disable=SC2329
_deploy_lock() { :; }
# shellcheck disable=SC2329
flock() { :; }
# shellcheck disable=SC2329
runuser() { printf 'runuser %s\n' "$*" >> "$CALLS"; return 0; }
# shellcheck disable=SC2329
chown() {
    printf 'chown %s\n' "$*" >> "$CALLS"
    if [[ -n "$RELINK_BASE" && "$1" == "root:root" && "${2:-}" == "$RELINK_BASE" ]]; then
        ln -s "$VICTIM" "${RELINK_BASE}/${RELINK_LEAF}"
    fi
    return 0
}
# shellcheck disable=SC2329
_mk_domain() { # alan [bağ konacak yaprak: baştan hiç oluşturulmaz, silme gerekmez]
    local d="${WEB_ROOT}/$1" skip="${2:-}" l
    mkdir -p "$d"
    for l in public_html private logs tmp sessions releases shared dev etc lib lib64 usr; do
        [[ "$l" != "$skip" ]] || continue
        mkdir -p "$d/$l"
    done
    [[ "$skip" == private ]] || mkdir -p "$d/private/writable"
    [[ "$skip" == shared ]] || { mkdir -p "$d"/shared/writable/{cache,logs,session,uploads}; : > "$d/shared/.env"; }
    printf 'x\n' > "$d/.credentials"
    printf 'FRAMEWORK=ci4\n' > "$d/.srvctl-meta"
}
# shellcheck disable=SC2329
_apply() { _harden_fs_apply "$1" >"${WEB_ROOT}/.cikti" 2>&1; echo $?; }
# shellcheck disable=SC2329
_marker() { [[ -f "${SRVCTL_STATE_DIR}/$1/hardened" ]] && echo var || echo yok; }

echo "== kontrol: yarış yok => başarılı, işaret yazıldı =="
: > "$CALLS"; RELINK_BASE=""
_mk_domain rl0.test
rc="$(_apply rl0.test)"
assert_eq "$rc" "0" "bağsız alan: harden-fs --apply başarılı"
assert_eq "$(_marker rl0.test)" "var" "bağsız alan: işaret yazıldı"

echo "== adım 2'den sonra yaprak bağa çevrilir => RED =="
for leaf in private tmp sessions logs shared releases; do
    d="rl-${leaf}.test"
    _mk_domain "$d" "$leaf"
    : > "$CALLS"
    RELINK_BASE="${WEB_ROOT}/${d}"; RELINK_LEAF="$leaf"
    rc="$(_apply "$d")"
    RELINK_BASE=""
    assert_eq "$rc" "1" "[${leaf}] adım 2'den sonra bağlanan yaprak: harden-fs REDDETTİ"
    assert_eq "$(_marker "$d")" "yok" "[${leaf}] sertleştirme işareti YAZILMADI"
    assert_contains "$(cat "${WEB_ROOT}/.cikti")" "REDDEDİLDİ" "[${leaf}] net ret iletisi"
    assert_contains "$(cat "${WEB_ROOT}/.cikti")" "${WEB_ROOT}/${d}/${leaf}" "[${leaf}] ileti bağın yolunu yazar"
    assert_eq "$(grep -c "chown -R root:root" "$CALLS" | tr -d ' ')" "0" "[${leaf}] adım 3 (chroot dizinleri) çalışmadı"
    assert_eq "$(_stat_mode "$VICTIM")" "700" "[${leaf}] bağın hedefi değişmedi"
    assert_eq "$([[ -L "${WEB_ROOT}/${d}/${leaf}" ]] && echo bag || echo degil)" "bag" "[${leaf}] bağ yerinde"
done

echo "== yapısal: doğrulama adım 2'den sonra da çağrılır =="
BODY="$(declare -f _domain_apply_fs_ownership)"
assert_eq "$(printf '%s' "$BODY" | grep -c '_domain_fs_web_links_ok')" "2" "bağ doğrulaması iki yerde çağrılır"
pre="${BODY%%chmod 751*}"
post="${BODY#*chmod 751}"
assert_contains "$pre" "_domain_fs_web_links_ok" "adım 2'den önce doğrulama var"
assert_contains "${post%%chmod -R go-w*}" "_domain_fs_web_links_ok" "adım 2'den sonra (adım 3'ten önce) doğrulama var"

test_summary
