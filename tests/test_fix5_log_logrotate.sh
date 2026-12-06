#!/bin/bash
# fix5 kök günlükleri kiracı ağacının dışında: logrotate şablonu — kök stanza'sı (kök-yalnız dizin, su YOK, create 640 root W)
# ve W stanza'sı (tam iki açık dosya, su W W, betiksiz, glob yok).
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WEB_ROOT="$(mktemp -d)"
export WEB_ROOT
source "${REPO_ROOT}/tests/lib.sh"
source "${REPO_ROOT}/lib/core.sh"
SRVCTL_TEMPLATES="${REPO_ROOT}/templates"

OUT="$(render_template "${SRVCTL_TEMPLATES}/logrotate/domain.tpl" \
    DOMAIN=example.com WEB_ROOT=/var/www WEB_USER=web_example_com PHP_VERSION=8.4 SAFE_NAME=example_com)"
assert_not_contains "$OUT" "{{" "leftover token yok"

# Stanza'ları ayır: başlık ('<yollar> {') ve gövde.
ROOT_HEAD="" ROOT_BODY="" W_HEAD="" W_BODY="" n=0 cur=""
while IFS= read -r line; do
    if [[ "$line" == *"{" && "$line" == /* ]]; then
        n=$((n + 1)); cur="$n"
        [[ $n == 1 ]] && ROOT_HEAD="$line" || W_HEAD="$line"
    elif [[ "$line" == "}" ]]; then
        cur=""
    elif [[ -n "$cur" ]]; then
        [[ $cur == 1 ]] && ROOT_BODY+="${line}"$'\n' || W_BODY+="${line}"$'\n'
    fi
done <<< "$OUT"

assert_eq "$n" "2" "tam iki stanza"
echo "== kök stanza'sı =="
assert_eq "$ROOT_HEAD" "/var/log/srvctl/example.com/*.log {" "kök-yalnız dizindeki günlükler"
assert_not_contains "$ROOT_BODY" "su " "kök stanza'sında su yok"
assert_contains "$ROOT_BODY" "create 640 root web_example_com" "create 640 root web_<alan>"

echo "== W stanza'sı =="
assert_eq "$W_HEAD" "/var/www/example.com/logs/php-error.log /var/www/example.com/logs/php-mail.log {" "tam iki açık dosya"
assert_not_contains "$W_HEAD" "*" "glob yok"
assert_contains "$W_BODY" "su web_example_com web_example_com" "su W W"
assert_contains "$W_BODY" "create 640 web_example_com web_example_com" "create 640 W W"
for kw in postrotate prerotate firstaction lastaction endscript; do
    assert_not_contains "$W_BODY" "$kw" "W stanza'sında betik yok (${kw})"
done

echo "== logrotate -d =="
if command -v logrotate >/dev/null 2>&1; then
    CONF="$(mktemp)"
    printf '%s\n' "$OUT" > "$CONF"
    LD="$(logrotate -d "$CONF" 2>&1)"
    assert_not_contains "$LD" "error:" "logrotate -d hatasız"
    rm -f "$CONF"
else
    echo "  ATLANDI: logrotate bu makinede yok (canlıda ilk kez)"
fi

rm -rf "$WEB_ROOT"
test_summary
