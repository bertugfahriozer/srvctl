#!/bin/bash
# K3: 'srvctl security audit' bin/srvctl'in 'set -euo pipefail' kabuğu altında YARIDA KESİLMEMELİ.
# Kök neden: _check_log_paths/_log_paths_scan içinde '<komut>; rc=$?' — komut sıfırdan farklı (1 = tarama TEMİZ,
# 2 = okunamadı) dönünce errexit betiği öldürüyordu; denetim "deploy kilit dizini güvenli" satırından sonra çıkış 1 ile bitiyordu.
# Neden kaçtı: tests/lib.sh ve diğer testler 'set -uo pipefail' (errexit YOK) ile koşar. Bu test ÇOCUK kabuğu errexit'li başlatır.
#   U  _check_log_paths tek başına, errexit'li kabukta: temiz / tarama-eşleşmesiz / kiracı yolu / okunamayan vhost
#   E  taşınmış (izole birimli) alan fixture'ıyla 'cmd_security audit' uçtan uca: PASS satırı + sonuç bölümü + çıkış kodu
#      (E3/E4: K2 slowlog × ptrace kontrolü aynı errexit'li akışta)
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "${REPO_ROOT}/tests/lib.sh"
W="$(mktemp -d)"
trap 'command rm -rf "$W"' EXIT
export REPO_ROOT W
export SRVCTL_RATE_PROFILES="${REPO_ROOT}/conf/rate-profiles.conf"
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
export WEB_ROOT="${W}/www" SRVCTL_STATE_DIR="${W}/state" SRVCTL_LOCK_DIR="${W}/lock"
export SITES_AVAILABLE="${W}/sites" SRVCTL_NGINX_CUSTOM_DIR="${W}/custom.d" SRVCTL_LOGROTATE_DIR="${W}/lr"
export SRVCTL_FPM_DIR="${W}/fpm" SRVCTL_SYSTEMD_DIR="${W}/systemd" SRVCTL_PHP_ETC="${W}/php"

D="example.com"; S="example_com"
VH="${SITES_AVAILABLE}/${D}.conf"; FPM="${SRVCTL_FPM_DIR}/${S}.conf"
mkdir -p "$WEB_ROOT/${D}" "$SRVCTL_STATE_DIR" "$SITES_AVAILABLE" "$SRVCTL_NGINX_CUSTOM_DIR" "$SRVCTL_LOGROTATE_DIR" \
    "$SRVCTL_FPM_DIR" "$SRVCTL_SYSTEMD_DIR" "${SRVCTL_PHP_ETC}/8.3/fpm/pool.d" \
    "${SRVCTL_LOCK_DIR}/locks/${S}"
printf 'PHP_VERSION=8.3\n' > "${WEB_ROOT}/${D}/.credentials"
: > "${SRVCTL_LOCK_DIR}/locks/${S}/deploy-${S}.lock"
: > "${SRVCTL_LOGROTATE_DIR}/srvctl-${S}"
: > "${SRVCTL_SYSTEMD_DIR}/srvctl-fpm-${S}.service"

_fixture_clean() {
    printf '    access_log /var/log/srvctl/%s/access.log security;\n' "$D" > "$VH"
    printf 'error_log = /var/log/srvctl/%s/php-fpm-master.log\n' "$D" > "$FPM"
}

# U: yalnız _check_log_paths, errexit'li çocuk kabuk
cat > "${W}/unit.sh" <<'CHILD'
set -euo pipefail
source "${REPO_ROOT}/lib/core.sh"
source "${REPO_ROOT}/lib/security.sh"
_p() { echo "PASS:$1"; }
_f() { echo "FAIL:$1"; }
_w() { echo "WARN:$1"; }
_check_log_paths _p _f _w example.com example_com 8.3
echo "ULASILDI"
CHILD

_unit() { OUT="$(bash "${W}/unit.sh" 2>&1)"; RC=$?; }

echo "== U1: temiz alan (her tarama dönüşü 1) — errexit'li kabukta sonuna kadar gider =="
_fixture_clean
_unit
assert_eq "$RC" "0" "U1: çıkış kodu 0"
assert_contains "$OUT" "PASS:example.com: kök günlükleri kiracı ağacının dışında" "U1: PASS satırı"
assert_contains "$OUT" "ULASILDI" "U1: işlev çağıranına döndü"

echo "== U2: yönerge satırı hiç yok (grep eşleşmesiz, dönüş 1) =="
: > "$VH"; : > "$FPM"
_unit
assert_eq "$RC" "0" "U2: çıkış kodu 0"
assert_contains "$OUT" "PASS:" "U2: PASS"
assert_contains "$OUT" "ULASILDI" "U2: işlev çağıranına döndü"

echo "== U3: vhost kiracı ağacını gösteriyor, FPM temiz =="
_fixture_clean
printf '    access_log %s/%s/logs/access.log security;\n' "$WEB_ROOT" "$D" > "$VH"
_unit
assert_eq "$RC" "0" "U3: çıkış kodu 0"
assert_contains "$OUT" "FAIL:example.com: kök günlükleri kiracı ağacını gösteriyor" "U3: FAIL satırı"
assert_contains "$OUT" "ULASILDI" "U3: işlev çağıranına döndü"

echo "== U4: vhost yok (okunamadı, dönüş 2) =="
_fixture_clean
command rm -f "$VH"
_unit
assert_eq "$RC" "0" "U4: çıkış kodu 0"
assert_contains "$OUT" "FAIL:example.com: kök günlük yolları denetlenemedi" "U4: okunamadı FAIL"
assert_contains "$OUT" "ULASILDI" "U4: işlev çağıranına döndü"

# E: cmd_security audit uçtan uca (bin/srvctl'deki 'set -euo pipefail' + _load_and_run akışının eşdeğeri).
# macOS taklidi: bash 3.2'de 'mapfile' yok; BSD stat '-c' bilmez — yalnız bu iki dikiş, üretim kodu aynen.
cat > "${W}/e2e.sh" <<'CHILD'
set -euo pipefail
source "${REPO_ROOT}/lib/core.sh"
source "${REPO_ROOT}/lib/security.sh"
require_root() { :; }
log_action() { :; }
if ! type -t mapfile >/dev/null 2>&1; then
    mapfile() {
        local _n="$2" _l _i=0
        eval "${_n}=()"
        while IFS= read -r _l; do eval "${_n}[${_i}]=\${_l}"; _i=$((_i + 1)); done
    }
fi
stat() {
    if [[ "${1:-}" == "-c" ]]; then
        case "${2:-}" in
            %a) echo 751; return 0 ;;
            %U) echo root; return 0 ;;
        esac
    fi
    command stat "$@"
}
systemctl() {
    case "${1:-}" in
        is-active) [[ "${*: -1}" == srvctl-fpm-*.service ]] ;;
        show) echo 0 ;;
        *) return 1 ;;
    esac
}
cmd_security audit
echo "AUDIT_BITTI"
CHILD

_e2e() { OUT="$(bash "${W}/e2e.sh" 2>&1)"; RC=$?; }

echo "== E1: taşınmış alan, kök günlükleri kiracı ağacı dışında — denetim sonuna kadar gider =="
_fixture_clean
_e2e
assert_contains "$OUT" "deploy kilit dizini güvenli" "E1: kilit dizini PASS satırı (olaydaki son satır)"
assert_contains "$OUT" "kök günlükleri kiracı ağacının dışında" "E1: kök günlük PASS satırı"
assert_contains "$OUT" "Güvenlik Skoru" "E1: sonuç bölümü basıldı"
assert_contains "$OUT" "AUDIT_BITTI" "E1: komut döndü (set -e ile ölmedi)"
assert_eq "$RC" "0" "E1: çıkış kodu 0"

echo "== E2: vhost kiracı ağacını gösteriyor — FAIL satırı + denetim yine sonuna kadar gider =="
printf '    access_log %s/%s/logs/access.log security;\n' "$WEB_ROOT" "$D" > "$VH"
_e2e
assert_contains "$OUT" "kök günlükleri kiracı ağacını gösteriyor" "E2: FAIL satırı"
assert_contains "$OUT" "Güvenlik Skoru" "E2: sonuç bölümü basıldı"
assert_eq "$RC" "0" "E2: çıkış kodu 0"

echo "== E3: slowlog açık (5s) + birim ptrace'i yasaklıyor — kontrol errexit'li kabukta FAIL basar =="
_fixture_clean
printf 'request_slowlog_timeout = 5s\n' >> "$FPM"
printf '[Service]\nSystemCallFilter=~reboot keyctl ptrace process_vm_readv\n' > "${SRVCTL_SYSTEMD_DIR}/srvctl-fpm-${S}.service"
_e2e
assert_contains "$OUT" "request_slowlog_timeout=5s ama FPM birimi ptrace'i yasaklıyor" "E3: slowlog × ptrace FAIL satırı"
assert_contains "$OUT" "Güvenlik Skoru" "E3: sonuç bölümü basıldı"
assert_eq "$RC" "0" "E3: çıkış kodu 0"

echo "== E4: slowlog kapalı (0) — aynı birimle PASS =="
_fixture_clean
printf 'request_slowlog_timeout = 0\n' >> "$FPM"
_e2e
assert_contains "$OUT" "FPM slowlog izleyicisi kapalı" "E4: slowlog PASS satırı"
assert_not_contains "$OUT" "ptrace'i yasaklıyor" "E4: FAIL satırı yok"
assert_eq "$RC" "0" "E4: çıkış kodu 0"

test_summary
