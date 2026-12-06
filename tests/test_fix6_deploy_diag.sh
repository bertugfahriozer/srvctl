#!/bin/bash
# fix6 karar 2 + karar 3: deploy'un tanı okumaları kök olarak kiracının yazabildiği bağı izlemez.
#  D1 _deploy_env_check_duplicates: shared/.env bağsa/düz değilse hiç okunmaz; düz dosya W kimliğiyle okunur.
#  D2 yinelenmiş DATABASE_URL / database_url değeri hiçbir çıktıda basılmaz; gizli olmayan anahtar uyarısı sürer.
#  D3 _deploy_env_key_is_secret büyük/küçük harfe duyarsız ve *_URL'i kapsar.
#  D4 _deploy_run: yinelenmiş anahtar tanısı yalnız _deploy_env_link başarılıysa, web kullanıcısıyla çalışır.
#  D5 _deploy_composer_php_constraint: composer.json bağsa okunmaz; düz dosya W kimliğiyle okunur.
#  D6 _deploy_symfony_detect_poisoned_shared_var: shared/var ya da shared/var/cache bağsa taranmaz; düz dizin W kimliğiyle taranır.
#  D7 _deploy_composer_install: composer günlüğü bağsa kök grep yapmaz.
# Kimlik izleyici: cat/grep/sed taklitleri her çağrıyı "R|" (kök) ya da "W|" (taklit privdrop içinde) olarak $CALLS'a yazar.
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SRVCTL_RATE_PROFILES="${REPO_ROOT}/conf/rate-profiles.conf"
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/fix6diag.XXXXXX")"
WORK="$(cd "$WORK" && pwd -P)"
export WORK
export WEB_ROOT="${WORK}/www"
mkdir -p "$WEB_ROOT" "${WORK}/bin"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/lib.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/fix4_ident.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/core.sh"
# shellcheck disable=SC2329
log_action() { :; }
# shellcheck disable=SC2329
id() { return 0; }
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/deploy.sh"
DEPLOY_RUN_MIGRATIONS=false; DEPLOY_KEEP_RELEASES=5
# shellcheck disable=SC2329
_deploy_lock() { :; }
# shellcheck disable=SC2329
_derive_php() { printf '8.3'; }
# shellcheck disable=SC2329
_deploy_chroot_active() { return 0; }
# shellcheck disable=SC2329
_deploy_read_framework() { echo ci4; }
# shellcheck disable=SC2329
_deploy_framework_declared() { return 1; }
# shellcheck disable=SC2329
_deploy_read_meta() { :; }
# shellcheck disable=SC2329
_require_owned_or_warn() { return 0; }
# shellcheck disable=SC2329
_deploy_reload_fpm() { :; }
# shellcheck disable=SC2329
_deploy_health_gate() { echo 200; }
# shellcheck disable=SC2329
_deploy_health_ok() { return 0; }
# shellcheck disable=SC2329
_deploy_restart_workers() { :; }
# shellcheck disable=SC2329
_deploy_notify() { :; }
ident_setup
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/fix5_gnucp.sh"
REAL_PRIVDROP="$(declare -f _deploy_privdrop)"

CALLS="${WORK}/calls.log"
: > "$CALLS"
# shellcheck disable=SC2329
_note() { printf '%s|%s %s\n' "${IN_W:-R}" "$1" "${*:2}" >> "$CALLS"; }
_mocks_on() {
    # shellcheck disable=SC2329
    cat() { _note cat "$@"; command cat "$@"; }
    # shellcheck disable=SC2329
    grep() { _note grep "$@"; command grep "$@"; }
    # shellcheck disable=SC2329
    sed() { _note sed "$@"; command sed "$@"; }
    # shellcheck disable=SC2329
    _deploy_privdrop() {
        local _u="$1"; shift
        if [[ "${1:-}" == mktemp && -n "${LOG_LINK_TARGET:-}" ]]; then
            local last p
            for last in "$@"; do p="$last"; done
            p="${p%XXXXXX}abcdef"
            command ln -s "$LOG_LINK_TARGET" "$p"
            printf '%s\n' "$p"
            return 0
        fi
        IN_W=W "$@"
    }
}
_mocks_off() {
    unset -f cat grep sed
    eval "$REAL_PRIVDROP"
}
# _n <önek> <yol>: $CALLS içinde "<önek>|" ile başlayıp yolu içeren satır sayısı
_n() {
    local n=0 l
    while IFS= read -r l; do
        [[ "$l" == "$1|"* && "$l" == *"$2"* ]] && n=$((n + 1))
    done < "$CALLS"
    echo "$n"
}

VICTIM_URL='mysql://usr_kurban:KURBAN-PAROLA-77@db/kurban'

echo "== D1 _deploy_env_check_duplicates: bağ/düz-olmayan dosya hiç okunmaz =="
d1="${WORK}/d1"; mkdir -p "$d1"
printf 'LEAK_FLAG=bir\nLEAK_FLAG=HEDEF-DEGER-91\nDATABASE_URL=%s\nDATABASE_URL=%s\n' "$VICTIM_URL" "$VICTIM_URL" > "${d1}/hedef.env"
ln -s "${d1}/hedef.env" "${d1}/.env"
: > "$CALLS"
_mocks_on
out="$(_deploy_env_check_duplicates "${d1}/.env" web_x 2>&1)"
_mocks_off
assert_not_contains "$out" "HEDEF-DEGER-91" "bağ: hedefin gizli olmayan yinelenmiş değeri çıktıda yok"
assert_not_contains "$out" "KURBAN-PAROLA-77" "bağ: hedefin gizli değeri çıktıda yok"
assert_eq "$(_n R "${d1}/.env")" "0" "bağ: kök okuma sayısı 0"
assert_eq "$(_n W "${d1}/.env")" "0" "bağ: W okuma sayısı da 0 (sessizce atlandı)"
assert_eq "$out" "" "bağ: çıktı boş"
mkdir -p "${d1}/dizin.env"
: > "$CALLS"
_mocks_on
out="$(_deploy_env_check_duplicates "${d1}/dizin.env" web_x 2>&1)"
_mocks_off
assert_eq "$(_n W "${d1}/dizin.env")" "0" "dizin: okunmadı"

echo "== D2 yinelenmiş DATABASE_URL/database_url değeri basılmaz; gizli olmayan uyarı sürer =="
d2="${WORK}/d2"; mkdir -p "$d2"
printf 'APP_ENV=dev\nAPP_ENV=prod\nDATABASE_URL=%s\nDATABASE_URL=%s\ndatabase_url=%s\ndatabase_url=%s\nredis_url=redis://:RDS-PAROLA-5@r\nredis_url=redis://:RDS-PAROLA-5@r\n' "$VICTIM_URL" "$VICTIM_URL" "$VICTIM_URL" "$VICTIM_URL" > "${d2}/.env"
: > "$CALLS"
_mocks_on
out="$(_deploy_env_check_duplicates "${d2}/.env" web_x 2>&1)"
_mocks_off
assert_not_contains "$out" "KURBAN-PAROLA-77" "DATABASE_URL / database_url değeri çıktıda yok"
assert_not_contains "$out" "RDS-PAROLA-5" "redis_url değeri çıktıda yok"
assert_contains "$out" "'DATABASE_URL'" "DATABASE_URL yinelemesi yine bildirilir"
assert_contains "$out" "'database_url'" "database_url yinelemesi yine bildirilir"
assert_contains "$out" "APP_ENV=prod" "gizli olmayan APP_ENV son değeri eskisi gibi gösterilir"
assert_eq "$(_n R "${d2}/.env")" "0" "düz dosya: kök okuma sayısı 0"
assert_eq "$(_n W "cat -- ${d2}/.env")" "1" "düz dosya: W kimliğiyle bir okuma"

echo "== D3 _deploy_env_key_is_secret =="
for k in DATABASE_URL database_url Redis_Url password db_pass Api_Token APP_SECRET; do
    assert_ok _deploy_env_key_is_secret "$k"
done
for k in APP_ENV app_env APP_DEBUG APP_NAME; do
    assert_fail _deploy_env_key_is_secret "$k"
done

echo "== D5 _deploy_composer_php_constraint: bağ okunmaz, düz dosya W ile okunur =="
d5="${WORK}/d5"; mkdir -p "$d5"
printf '{"require": {"php": ">=8.4.1"}}\n' > "${d5}/gercek.json"
ln -s "${d5}/gercek.json" "${d5}/composer.json"
: > "$CALLS"
_mocks_on
c1="$(_deploy_composer_php_constraint "${d5}/composer.json" web_x 2>&1)"
_mocks_off
assert_eq "$c1" "" "bağ: kısıt okunmadı"
assert_eq "$(_n R "${d5}/composer.json")" "0" "bağ: kök okuma 0"
assert_eq "$(_n W "${d5}/composer.json")" "0" "bağ: W okuma da 0"
: > "$CALLS"
_mocks_on
c2="$(_deploy_composer_php_constraint "${d5}/gercek.json" web_x 2>&1)"
_mocks_off
assert_eq "$c2" ">=8.4.1" "düz dosya: kısıt okunur"
assert_eq "$(_n R "${d5}/gercek.json")" "0" "düz dosya: kök okuma 0"
assert_eq "$(_n W "cat -- ${d5}/gercek.json")" "1" "düz dosya: W kimliğiyle bir okuma"

echo "== D6 _deploy_symfony_detect_poisoned_shared_var: bağ taranmaz, düz dizin W ile taranır =="
d6="${WORK}/d6"; mkdir -p "${d6}/hedef/cache" "${d6}/a/var" "${d6}/b" "${d6}/c/var/cache"
printf '/srv/releases/x\n' > "${d6}/hedef/cache/z.php"
printf '/srv/releases/x\n' > "${d6}/c/var/cache/z.php"
ln -s "${d6}/hedef/cache" "${d6}/a/var/cache"
ln -s "${d6}/hedef" "${d6}/b/var"
: > "$CALLS"
_mocks_on
o_a="$(_deploy_symfony_detect_poisoned_shared_var "${d6}/a" web_x 2>&1)"
o_b="$(_deploy_symfony_detect_poisoned_shared_var "${d6}/b" web_x 2>&1)"
_mocks_off
assert_eq "$o_a" "" "shared/var/cache bağ: tarama yok, çıktı boş"
assert_eq "$o_b" "" "shared/var bağ: tarama yok, çıktı boş"
assert_eq "$(_n R "${d6}")" "0" "bağlı dizinlerde kök grep 0"
assert_eq "$(_n W "${d6}")" "0" "bağlı dizinlerde W grep da 0"
: > "$CALLS"
_mocks_on
o_c="$(_deploy_symfony_detect_poisoned_shared_var "${d6}/c" web_x 2>&1)"
_mocks_off
assert_contains "$o_c" "z.php" "düz dizin: zehirli yol raporlanır"
assert_eq "$(_n R "${d6}/c")" "0" "düz dizin: kök grep 0"
assert_eq "$(_n W "grep -rl releases/ -- ${d6}/c/var/cache")" "1" "düz dizin: W kimliğiyle bir grep"

echo "== D7 _deploy_composer_install: composer günlüğü bağsa kök grep yapmaz =="
FAKE_PHP="${WORK}/bin/fake-php-signature"
cat > "$FAKE_PHP" <<'EOF'
#!/bin/bash
shift
wd=""
for a in "$@"; do
    case "$a" in --working-dir=*) wd="${a#--working-dir=}" ;; esac
done
/bin/mkdir -p "${wd}/vendor"
printf '<?php\n' > "${wd}/vendor/autoload.php"
echo "Your requirements could not be resolved to an installable set of packages."
exit 0
EOF
/bin/chmod +x "$FAKE_PHP"
FAKE_COMPOSER="${WORK}/bin/fake-composer-phar"
printf '#!/usr/bin/env php\n<?php // sahte\n' > "$FAKE_COMPOSER"
/bin/chmod +x "$FAKE_COMPOSER"
# shellcheck disable=SC2329
command() {
    if [[ "${1:-}" == "-v" && "${2:-}" == "composer" ]]; then echo "$FAKE_COMPOSER"; return 0; fi
    builtin command "$@"
}
rel7="${WEB_ROOT}/d7/releases/20260101_000001"; mkdir -p "$rel7"
printf '{"require": {"php": ">=8.1"}}\n' > "${rel7}/composer.json"
export LOG_LINK_TARGET="${WORK}/d7-gunluk-hedef"
: > "$LOG_LINK_TARGET"
: > "$CALLS"
_mocks_on
( _deploy_composer_install "$rel7" web_x "$FAKE_PHP" 8.3 d7.test "${WEB_ROOT}/d7/tmp/composer" "" ) > "${WORK}/d7.cikti" 2>&1
rc7=$?
_mocks_off
unset LOG_LINK_TARGET
unset -f command
assert_eq "$(_n R ".composer-log.")" "0" "bağ: günlüğe kök grep 0"
assert_eq "$(_n W "grep -q")" "0" "bağ: günlüğe W grep da 0 (bağ okunmaz)"
assert_eq "$rc7" "0" "bağ: günlük okunmadığı için imza aranmadı, kurulum tamamlandı"

echo "== D4 _deploy_run: tanı yalnız _deploy_env_link başarılıysa, web kullanıcısıyla çalışır =="
GATE_LOG="${WORK}/gate.log"
# shellcheck disable=SC2329
_deploy_env_check_duplicates() { printf '%s\n' "$*" >> "$GATE_LOG"; }
# shellcheck disable=SC2329
_mkrun() {
    local b="${WEB_ROOT}/$1"
    mkdir -p "$b" "${b}/tmp" "${b}/public_html" "${b}/releases" "${b}/shared"
    command chmod 755 "$b"
    printf 'https://example.invalid/r.git\n' > "${b}/.deploy-repo"
}
# shellcheck disable=SC2329
_run() {
    ident_reset
    ( set +u; _deploy_run "$1" --dry-run ) > "${WORK}/.cikti" 2>&1 <<< "https://example.invalid/r.git"
    echo $?
}
cat > "${WORK}/bin/php8.3" <<'EOF'
#!/bin/bash
for a in "$@"; do
    case "$a" in
        --working-dir=*) /bin/mkdir -p "${a#--working-dir=}/vendor"; : > "${a#--working-dir=}/vendor/autoload.php" ;;
    esac
done
exit 0
EOF
/bin/chmod +x "${WORK}/bin/php8.3"
export PATH="${WORK}/bin:${PATH}"
_mkrun g1.test
printf 'KOK-HEDEF-G1\n' > "${ROOTONLY_DIR}/hedef-g1"
ln -s "${ROOTONLY_DIR}/hedef-g1" "${WEB_ROOT}/g1.test/shared/.env"
: > "$GATE_LOG"
rc="$(_run g1.test)"
assert_eq "$rc" "0" "bağlı shared/.env: dry-run deploy tamamlandı"
assert_eq "$(command wc -l < "$GATE_LOG" | tr -d ' ')" "0" "bağlı shared/.env: yinelenmiş anahtar tanısı çalışmadı"
_mkrun g2.test
printf 'APP_X=1\n' > "${WEB_ROOT}/g2.test/shared/.env"
: > "$GATE_LOG"
rc="$(_run g2.test)"
assert_eq "$rc" "0" "düz shared/.env: dry-run deploy tamamlandı"
assert_eq "$(command wc -l < "$GATE_LOG" | tr -d ' ')" "1" "düz shared/.env: tanı bir kez çalıştı"
assert_contains "$(command cat "$GATE_LOG")" "g2.test/shared/.env web_" "tanıya web kullanıcısı verildi"
_mkrun g3.test
: > "$GATE_LOG"
rc="$(_run g3.test)"
assert_eq "$(command wc -l < "$GATE_LOG" | tr -d ' ')" "0" "shared/.env yok: tanı çalışmadı"

command rm -rf "$WORK"
test_summary
