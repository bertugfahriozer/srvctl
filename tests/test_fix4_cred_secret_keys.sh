#!/bin/bash
# fix4 karar 3 + fix5 karar 7: klonun gizli değer listesi TEK dizi sabiti (_DOMAIN_CRED_SECRET_KEYS); metin ayrıştırması yok.
# Bu test sabitin gerçekten yazılan '.credentials' dosyasındaki *_PASS anahtarlarıyla birebir aynı olduğunu kilitler:
# şablona sabit-dışı gizli anahtar eklenirse ya da sabitten biri çıkarılırsa KIRMIZI; klonun gizli değer okuması
# sabitteki her anahtarı kapsar.
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SRVCTL_RATE_PROFILES="${REPO_ROOT}/conf/rate-profiles.conf"
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/fix4credkeys.XXXXXX")"
export WEB_ROOT="${WORK}/www"
export SRVCTL_STATE_DIR="${WORK}/state"
mkdir -p "${WEB_ROOT}/k.test/public_html" "$SRVCTL_STATE_DIR"
command chmod 755 "${WEB_ROOT}/k.test"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/lib.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/core.sh"
SRVCTL_TEMPLATES="${REPO_ROOT}/templates"
# shellcheck disable=SC2329
log_action() { :; }
# shellcheck disable=SC2329
id() { return 0; }
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/domain.sh"

_domain_write_credentials k.test "${WEB_ROOT}/k.test" web_k_test 8.3 db_k usr_k dbpass1234 redis_k redispass1234 "k_test:" wspass5678 > /dev/null 2>&1
cred="${WEB_ROOT}/k.test/.credentials"
assert_eq "$([[ -f "$cred" ]] && echo var || echo yok)" "var" ".credentials gerçek şablonla yazıldı"

# shellcheck disable=SC2329
_dosya_anahtarlari() {
    local l
    while IFS= read -r l; do
        [[ "$l" =~ ^([A-Z][A-Z0-9_]*_PASS)= ]] && printf '%s\n' "${BASH_REMATCH[1]}"
    done < "$cred"
    return 0
}
beklenen="$(_dosya_anahtarlari | sort)"
alinan="$(printf '%s\n' "${_DOMAIN_CRED_SECRET_KEYS[@]}" | sort)"
assert_eq "$([[ -n "$beklenen" ]] && echo dolu || echo bos)" "dolu" "yazılan dosyada *_PASS anahtarları var"
assert_eq "$alinan" "$beklenen" "_DOMAIN_CRED_SECRET_KEYS, yazılan dosyadaki *_PASS anahtarlarıyla birebir aynı"
assert_contains "$alinan" "DB_PASS" "DB_PASS sabitte"
assert_contains "$alinan" "REDIS_PASS" "REDIS_PASS sabitte"
assert_contains "$alinan" "REDIS_WS_PASS" "REDIS_WS_PASS sabitte"
assert_eq "$(printf '%s\n' "${_DOMAIN_CRED_SECRET_KEYS[@]}" | sort | uniq -d | wc -l | tr -d ' ')" "0" "sabitte yinelenen anahtar yok"

echo "== klon gizli değer okuması sabitteki HER anahtarı kapsar =="
sec="$(_domain_clone_src_secrets k.test 2>/dev/null)"
assert_eq "$(grep -c '' <<< "$sec" | tr -d ' ')" "${#_DOMAIN_CRED_SECRET_KEYS[@]}" "dosyadaki her gizli değer döndü (sabit boyutu kadar satır)"
assert_contains "$sec" "dbpass1234" "DB_PASS değeri"
assert_contains "$sec" "redispass1234" "REDIS_PASS değeri"
assert_contains "$sec" "wspass5678" "REDIS_WS_PASS değeri"

echo "== yapısal: metin ayrıştırması yok =="
body="$(declare -f _domain_clone_src_secrets)"
assert_contains "$body" "_DOMAIN_CRED_SECRET_KEYS" "klon okuması sabiti kullanır"
assert_eq "$(declare -F _domain_cred_secret_keys | wc -l | tr -d ' ')" "0" "_domain_cred_secret_keys (declare -f ayrıştırması) kalktı"
assert_eq "$(grep -c 'declare -f' "${REPO_ROOT}/lib/domain.sh" | tr -d ' ')" "0" "domain.sh'ta 'declare -f' ayrıştırması yok"

command rm -rf "$WORK"
test_summary
