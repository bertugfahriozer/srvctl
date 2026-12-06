#!/bin/bash
# fix6: _check_log_paths custom.d dizinini de denetler; vhost/custom.d/FPM konfigi okunamazsa PASS verilmez (fail-closed).
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export WEB_ROOT="/var/www"
W="$(mktemp -d)"
export SITES_AVAILABLE="${W}/sites"
export SRVCTL_NGINX_CUSTOM_DIR="${W}/custom.d"
export SRVCTL_FPM_DIR="${W}/fpm"
export SRVCTL_PHP_ETC="${W}/php"
export SRVCTL_LOGROTATE_DIR="${W}/lr"
mkdir -p "$SITES_AVAILABLE" "$SRVCTL_NGINX_CUSTOM_DIR" "$SRVCTL_FPM_DIR" "${SRVCTL_PHP_ETC}/8.4/fpm/pool.d" "$SRVCTL_LOGROTATE_DIR"
source "${REPO_ROOT}/tests/lib.sh"
source "${REPO_ROOT}/lib/core.sh"
source "${REPO_ROOT}/lib/security.sh"

D="example.com"; S="example_com"
RES=""
_p() { RES+="PASS:$1"$'\n'; }
_f() { RES+="FAIL:$1"$'\n'; }
_w() { RES+="WARN:$1"$'\n'; }
_run() { RES=""; _check_log_paths _p _f _w "$D" "$S" 8.4; }
VH="${SITES_AVAILABLE}/${D}.conf"
FPM="${SRVCTL_FPM_DIR}/${S}.conf"
N=0
_reset() {
    chmod 644 "$VH" "$FPM" 2>/dev/null || true
    N=$((N + 1))
    export SRVCTL_NGINX_CUSTOM_DIR="${W}/custom.d${N}"
    CD="${SRVCTL_NGINX_CUSTOM_DIR}/${S}"
    : > "$VH"; : > "$FPM"; : > "${SRVCTL_LOGROTATE_DIR}/srvctl-${S}"
    mkdir -p "$CD"
    : > "${CD}/00-ok.conf"
    printf '    access_log /var/log/srvctl/%s/access.log security;\n' "$D" > "$VH"
    printf 'error_log = /var/log/srvctl/%s/php-fpm-master.log\n' "$D" > "$FPM"
}

echo "== sağlam alan (vhost + custom.d + FPM temiz): PASS =="
_reset
printf 'access_log /var/log/srvctl/%s/extra.log;\n' "$D" > "${CD}/00-ok.conf"
_run
assert_contains "$RES" "PASS:" "sağlam: PASS"
assert_not_contains "$RES" "FAIL:" "sağlam: FAIL yok"

echo "== custom.d yok: PASS (isteğe bağlı dizin) =="
_reset
export SRVCTL_NGINX_CUSTOM_DIR="${W}/custom-yok"
_run
assert_contains "$RES" "PASS:" "custom.d yok: PASS"

echo "== custom.d'de eski yol (access_log / error_log): FAIL =="
for key in access_log error_log; do
    _reset
    printf '%s %s/%s/logs/extra.log;\n' "$key" "$WEB_ROOT" "$D" > "${CD}/00-custom.conf"
    _run
    assert_contains "$RES" "FAIL:" "custom.d ${key} kiracı ağacında: FAIL"
    assert_not_contains "$RES" "PASS:" "custom.d ${key}: PASS yok"
    assert_contains "$RES" "srvctl domain repair ${D}" "custom.d ${key}: repair önerisi"
done

echo "== custom.d alt dizininde eski yol: FAIL =="
_reset
mkdir -p "${CD}/alt"
printf 'access_log %s/%s/logs/a.log;\n' "$WEB_ROOT" "$D" > "${CD}/alt/10.conf"
_run
assert_contains "$RES" "FAIL:" "custom.d alt dizin: FAIL"

echo "== custom.d'de günlük olmayan satırda eski yol geçmesi FAIL değil =="
_reset
printf 'root %s/%s/public;\n' "$WEB_ROOT" "$D" > "${CD}/00-root.conf"
_run
assert_contains "$RES" "PASS:" "root yönergesi günlük değil: PASS"

echo "== okunamayan/eksik vhost: PASS değil, FAIL =="
_reset
export SITES_AVAILABLE="${W}/sites-yok"
_run
assert_contains "$RES" "FAIL:" "vhost yok: FAIL"
assert_not_contains "$RES" "PASS:" "vhost yok: PASS yok"
assert_contains "$RES" "${W}/sites-yok/${D}.conf" "vhost yok: okunamayan yol yazılır"
export SITES_AVAILABLE="${W}/sites"
_reset

if [[ "$(id -u)" != 0 ]]; then
    echo "== izinsiz vhost (000): PASS değil =="
    _reset; chmod 000 "$VH"
    _run
    assert_contains "$RES" "FAIL:" "izinsiz vhost: FAIL"
    assert_not_contains "$RES" "PASS:" "izinsiz vhost: PASS yok"
    chmod 644 "$VH"

    echo "== izinsiz FPM konfigi (000): PASS değil =="
    _reset; chmod 000 "$FPM"
    _run
    assert_contains "$RES" "FAIL:" "izinsiz FPM: FAIL"
    assert_not_contains "$RES" "PASS:" "izinsiz FPM: PASS yok"
    chmod 644 "$FPM"

    echo "== izinsiz custom.d (000): PASS değil =="
    _reset; chmod 000 "$CD"
    _run
    assert_contains "$RES" "FAIL:" "izinsiz custom.d: FAIL"
    assert_not_contains "$RES" "PASS:" "izinsiz custom.d: PASS yok"
    chmod 755 "$CD"
fi

echo "== hiçbir FPM konfigi yok: PASS değil =="
_reset
SAVE_FPM="$SRVCTL_FPM_DIR"; export SRVCTL_FPM_DIR="${W}/fpm-yok"
_run
assert_contains "$RES" "FAIL:" "FPM konfigi yok: FAIL"
assert_not_contains "$RES" "PASS:" "FPM konfigi yok: PASS yok"
export SRVCTL_FPM_DIR="$SAVE_FPM"

echo "== kırık sembolik bağ custom.d: PASS değil =="
_reset
export SRVCTL_NGINX_CUSTOM_DIR="${W}/custom-bag"
mkdir -p "$SRVCTL_NGINX_CUSTOM_DIR"
ln -s "${W}/yok-hedef" "${SRVCTL_NGINX_CUSTOM_DIR}/${S}"
_run
assert_contains "$RES" "FAIL:" "kırık bağ: FAIL"
assert_not_contains "$RES" "PASS:" "kırık bağ: PASS yok"

echo "== iç iş kimliği iletide yok =="
_reset
printf 'error_log %s/%s/logs/e.log;\n' "$WEB_ROOT" "$D" > "${CD}/00-custom.conf"
_run
assert_not_contains "$RES" "GUV" "FAIL iletisinde iç kimlik yok"

echo "== statik: üretim kodunda iç iş kimliği yok =="
assert_not_contains "$(declare -f _check_log_paths _log_paths_scan)" "GUV" "_check_log_paths gövdesinde iç kimlik yok"
assert_not_contains "$(grep -n 'GUV[0-9]-[0-9]' "${REPO_ROOT}/lib/security.sh" || true)" "GUV" "lib/security.sh'de iç kimlik yok"

test_summary
