#!/bin/bash
# deploy composer evi: kök sahipli üst dizin altında (SRVCTL_COMPOSER_HOME_ROOT/<sname>), eski <alan>/tmp/composer yok.
#  A  _deploy_composer_home: izin/sahiplik kurulumu; sembolik bağ, dizin-olmayan, yabancı sahip ve gevşek mod reddi;
#     var olan dizin sessizce chown/chmod ile düzeltilmez.
#  B  _deploy_run bağlantısı: composer evi türetilen yoldur, eski yol hiçbir yerde yok, kurulamazsa composer ÇALIŞMADAN durur.
# Kök yok: chown çağrısı tests/fix4_ident.sh taklidiyle kaydedilir (gerçek sahiplik DEĞİŞMEZ); "yabancı sahip"
# _stat_owner taklidiyle üretilir. Ölçülmeyen: gerçek root:root / web_<sname> sahipliği, gerçek runuser ile composer.
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SRVCTL_RATE_PROFILES="${REPO_ROOT}/conf/rate-profiles.conf"
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/composerhome.XXXXXX")"
WORK="$(cd "$WORK" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT
export WORK
export WEB_ROOT="${WORK}/www"
mkdir -p "$WEB_ROOT" "${WORK}/bin"
CH="${WORK}/cache/composer"
export SRVCTL_COMPOSER_HOME_ROOT="$CH"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/lib.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/fix4_ident.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/core.sh"
CALLS="${WORK}/calls.log"; : > "$CALLS"
# shellcheck disable=SC2329
log_action() { :; }
# shellcheck disable=SC2329
id() { return 0; }
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/deploy.sh"
# shellcheck disable=SC2034  # _deploy_run okur
DEPLOY_RUN_MIGRATIONS=false
# shellcheck disable=SC2034
DEPLOY_KEEP_RELEASES=5
FAKE_OWN_PATH=""; FAKE_OWN_NAME=""
_real_stat_owner() { stat -c '%U' "$1" 2>/dev/null || stat -f '%Su' "$1"; }
# shellcheck disable=SC2329
_stat_owner() { [[ -n "$FAKE_OWN_PATH" && "$1" == "$FAKE_OWN_PATH" ]] && { printf '%s\n' "$FAKE_OWN_NAME"; return 0; }; _real_stat_owner "$1"; }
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
# shellcheck disable=SC2329
_deploy_composer_install() { printf '%s\n' "$6" >> "$CALLS"; }
ident_setup
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/fix5_gnucp.sh"
printf '#!/bin/bash\nexit 0\n' > "${WORK}/bin/php8.3"
/bin/chmod +x "${WORK}/bin/php8.3"
export PATH="${WORK}/bin:${PATH}"
# git taklidi: fix4 taklidine ek olarak depoya composer.json koyar (composer adımı çalışsın)
cat > "${IDENT_STUBS}/git" <<'EOF'
#!/bin/bash
. "${IDENT_STUBS}/_ortak"
_log git "$@"
[[ "${1:-}" == clone ]] || exit 0
dest="${!#}"
/bin/mkdir -p "${dest}/.git" "${dest}/public"
printf '{"name":"x/y"}\n' > "${dest}/composer.json"
: > "${dest}/spark"
: > "${dest}/public/index.php"
EOF
/bin/chmod +x "${IDENT_STUBS}/git"
me="$(command id -un)"

# shellcheck disable=SC2329
_try() { _deploy_composer_home "$1" "$2" > "${WORK}/.out" 2> "${WORK}/.err"; echo $?; }
# shellcheck disable=SC2329
_chown_n() { grep -c -x -F "ROOT|chown|$1" "$IDENT_LOG" || true; }
# shellcheck disable=SC2329
_verdict() { [[ "$1" != 0 ]] && echo red || echo gecti; }
# shellcheck disable=SC2329
_ex() { [[ -e "$1" || -L "$1" ]] && echo var || echo yok; }

echo "== A1 taban yol tek değişkenden gelir (varsayılan + yönlendirme) =="
# shellcheck disable=SC1091
assert_contains "$( ( unset SRVCTL_COMPOSER_HOME_ROOT; source "${REPO_ROOT}/lib/core.sh" >/dev/null 2>&1; printf '%s' "$SRVCTL_COMPOSER_HOME_ROOT" ) )" \
    "/var/cache/srvctl/composer" "varsayılan taban /var/cache/srvctl/composer"

echo "== A2 ilk kurulum: üst dizinler kök 711, alt dizin web_user 700 =="
ident_reset
rc="$(_try cw1_test "$me")"
assert_eq "$rc" "0" "kurulum başarılı"
assert_eq "$(cat "${WORK}/.out")" "${CH}/cw1_test" "stdout yalnız alt dizin yolu: <taban>/<sname>"
assert_eq "$(_stat_mode "${WORK}/cache")" "711" "üst-üst dizin (/var/cache/srvctl karşılığı) 711"
assert_eq "$(_stat_mode "$CH")" "711" "üst dizin (composer) 711"
assert_eq "$(_stat_mode "${CH}/cw1_test")" "700" "alt dizin 700"
assert_eq "$(_chown_n "-h root:root ${WORK}/cache")" "1" "üst-üst dizin root:root istendi"
assert_eq "$(_chown_n "-h root:root ${CH}")" "1" "üst dizin root:root istendi"
assert_eq "$(_chown_n "-h ${me}:${me} ${CH}/cw1_test")" "1" "alt dizin web_user:web_user istendi"

echo "== A3 ikinci çağrı: aynı yol, var olan alt dizin yeniden chown/chmod EDİLMEZ =="
ident_reset
rc="$(_try cw1_test "$me")"
assert_eq "$rc" "0" "var olan geçerli dizin kabul"
assert_eq "$(cat "${WORK}/.out")" "${CH}/cw1_test" "aynı yol"
assert_eq "$(_chown_n "-h ${me}:${me} ${CH}/cw1_test")" "0" "alt dizine chown çağrılmadı"

echo "== A4 alt dizin sembolik bağ => reddedilir, hedefe dokunulmaz =="
# Bağ denetimi olmasa da bağın kendi modu (700 değil) yüzünden ret gelirdi; A4 ret iletisinin sembolik bağ nedenini taşımasını sabitler.
real4="${WORK}/real4"; mkdir -p "$real4"; command chmod 700 "$real4"
ln -s "$real4" "${CH}/lnk4"
ident_reset
rc="$(_try lnk4 "$me")"
assert_eq "$(_verdict "$rc")" "red" "ret"
assert_eq "$(cat "${WORK}/.out")" "" "stdout boş"
assert_contains "$(cat "${WORK}/.err")" "sembolik bağ" "ileti sembolik bağı söyler"
assert_eq "$(_stat_mode "$real4")" "700" "hedef dizin modu değişmedi"
assert_eq "$(grep -c -F "$real4" "$IDENT_LOG" || true)" "0" "hedefe hiçbir chown/chmod/mkdir çağrılmadı"

echo "== A5 üst dizin (composer) sembolik bağ => reddedilir, hedefin içine yazılmaz =="
mkdir -p "${WORK}/a5" "${WORK}/real5"
ln -s "${WORK}/real5" "${WORK}/a5/composer"
SRVCTL_COMPOSER_HOME_ROOT="${WORK}/a5/composer"
rc="$(_try cw5_test "$me")"
assert_eq "$(_verdict "$rc")" "red" "ret"
assert_eq "$(tree_count "${WORK}/real5")" "0" "hedef dizinin içine hiçbir şey yazılmadı"

echo "== A6 üst-üst dizin (/var/cache/srvctl karşılığı) sembolik bağ => reddedilir =="
mkdir -p "${WORK}/real6"
ln -s "${WORK}/real6" "${WORK}/a6link"
SRVCTL_COMPOSER_HOME_ROOT="${WORK}/a6link/composer"
rc="$(_try cw6_test "$me")"
assert_eq "$(_verdict "$rc")" "red" "ret"
assert_eq "$(tree_count "${WORK}/real6")" "0" "hedef dizinin içine hiçbir şey yazılmadı"
SRVCTL_COMPOSER_HOME_ROOT="$CH"

echo "== A7 alt dizin yerine düz dosya => reddedilir =="
: > "${CH}/file7"
rc="$(_try file7 "$me")"
assert_eq "$(_verdict "$rc")" "red" "ret"
assert_contains "$(cat "${WORK}/.err")" "700 dizin değil" "ileti dizin olmadığını söyler"

echo "== A8 var olan alt dizinin sahibi beklenen web_user değil => reddedilir, chown ile DÜZELTİLMEZ =="
ident_reset
rc="$(_try cw1_test web_baska)"
assert_eq "$(_verdict "$rc")" "red" "farklı web_user: ret"
assert_contains "$(cat "${WORK}/.err")" "web_baska" "ileti beklenen kullanıcıyı söyler"
assert_eq "$(grep -c -F "web_baska" "$IDENT_LOG" || true)" "0" "web_baska için chown çağrılmadı (sessiz düzeltme yok)"
assert_eq "$(_stat_mode "${CH}/cw1_test")" "700" "alt dizin modu değişmedi"
FAKE_OWN_PATH="${CH}/cw1_test"; FAKE_OWN_NAME="mallory"
ident_reset
rc="$(_try cw1_test "$me")"
assert_eq "$(_verdict "$rc")" "red" "yabancı sahip (taklit): ret"
assert_eq "$(_chown_n "-h ${me}:${me} ${CH}/cw1_test")" "0" "yabancı sahipli dizine chown çağrılmadı"
FAKE_OWN_PATH=""; FAKE_OWN_NAME=""

echo "== A9 alt dizin modu 700 değil => reddedilir, chmod ile DÜZELTİLMEZ =="
rc="$(_try cw9_test "$me")"
command chmod 770 "${CH}/cw9_test"
rc="$(_try cw9_test "$me")"
assert_eq "$(_verdict "$rc")" "red" "mod 770: ret"
assert_eq "$(_stat_mode "${CH}/cw9_test")" "770" "mod olduğu gibi kaldı"

echo "== A10 üst dizin grup/diğer yazılabilir => reddedilir, mod DÜZELTİLMEZ, alt dizin açılmaz =="
SRVCTL_COMPOSER_HOME_ROOT="${WORK}/a10/composer"
rc="$(_try cw10_test "$me")"
command chmod 777 "${WORK}/a10/composer"
rc="$(_try cw10b_test "$me")"
assert_eq "$(_verdict "$rc")" "red" "composer dizini 777: ret"
assert_eq "$(_stat_mode "${WORK}/a10/composer")" "777" "mod olduğu gibi kaldı"
assert_eq "$(_ex "${WORK}/a10/composer/cw10b_test")" "yok" "alt dizin oluşturulmadı"
command chmod 777 "${WORK}/a10"; command chmod 711 "${WORK}/a10/composer"
rc="$(_try cw10b_test "$me")"
assert_eq "$(_verdict "$rc")" "red" "üst-üst dizin 777: ret"
assert_eq "$(_stat_mode "${WORK}/a10")" "777" "mod olduğu gibi kaldı"

echo "== A11 üst dizin yabancı sahipli => reddedilir, chown ile DÜZELTİLMEZ =="
SRVCTL_COMPOSER_HOME_ROOT="${WORK}/a11/composer"
rc="$(_try cw11_test "$me")"
FAKE_OWN_PATH="${WORK}/a11/composer"; FAKE_OWN_NAME="mallory"
ident_reset
rc="$(_try cw11b_test "$me")"
assert_eq "$(_verdict "$rc")" "red" "yabancı sahipli composer dizini: ret"
assert_eq "$(_chown_n "-h root:root ${WORK}/a11/composer")" "0" "yabancı sahipli dizine root:root chown çağrılmadı"
assert_eq "$(_ex "${WORK}/a11/composer/cw11b_test")" "yok" "alt dizin oluşturulmadı"
FAKE_OWN_PATH=""; FAKE_OWN_NAME=""
SRVCTL_COMPOSER_HOME_ROOT="$CH"

echo "== A12 ebeveyn (üst-üst dizinin ebeveyni, /var/cache karşılığı) grup/diğer yazılabilir => reddedilir, hiçbir dizin açılmaz =="
mkdir -p "${WORK}/a12"; command chmod 775 "${WORK}/a12"
SRVCTL_COMPOSER_HOME_ROOT="${WORK}/a12/srvctl/composer"
ident_reset
rc="$(_try cw12_test "$me")"
assert_eq "$(_verdict "$rc")" "red" "ebeveyn 775 (grup yazılabilir): ret"
assert_contains "$(cat "${WORK}/.err")" "ebeveyn" "ileti ebeveyn dizinini söyler"
assert_eq "$(cat "${WORK}/.out")" "" "stdout boş"
assert_eq "$(_stat_mode "${WORK}/a12")" "775" "ebeveyn modu değişmedi"
assert_eq "$(_ex "${WORK}/a12/srvctl")" "yok" "hiçbir dizin oluşturulmadı"
assert_eq "$(grep -c -F "${WORK}/a12" "$IDENT_LOG" || true)" "0" "ebeveyn altında mkdir/chmod/chown çağrılmadı"
command chmod 757 "${WORK}/a12"
ident_reset
rc="$(_try cw12_test "$me")"
assert_eq "$(_verdict "$rc")" "red" "ebeveyn 757 (diğer yazılabilir): ret"
assert_eq "$(_ex "${WORK}/a12/srvctl")" "yok" "hiçbir dizin oluşturulmadı"
command chmod 755 "${WORK}/a12"
ident_reset
rc="$(_try cw12_test "$me")"
assert_eq "$rc" "0" "ebeveyn kök-yalnız (755): kabul"
assert_eq "$(cat "${WORK}/.out")" "${WORK}/a12/srvctl/composer/cw12_test" "stdout alt dizin yolu"

echo "== A13 ebeveyn yok ya da taban tek bileşenli (ebeveyn boş) => reddedilir (fail-closed), hiçbir şey oluşturulmaz =="
SRVCTL_COMPOSER_HOME_ROOT="${WORK}/a13/srvctl/composer"
rc="$(_try cw13_test "$me")"
assert_eq "$(_verdict "$rc")" "red" "ebeveyn yok: ret"
assert_contains "$(cat "${WORK}/.err")" "ebeveyn" "ileti ebeveyn dizinini söyler"
assert_eq "$(_ex "${WORK}/a13")" "yok" "ebeveyn ve alt dizinler oluşturulmadı"
SRVCTL_COMPOSER_HOME_ROOT="/srvctl-k1-tek-bilesen"
rc="$(_try cw13_test "$me")"
assert_eq "$(_verdict "$rc")" "red" "tek bileşenli taban (ebeveyn boş dize): ret"
assert_contains "$(cat "${WORK}/.err")" "ebeveyn" "ileti ebeveyn dizinini söyler"
assert_eq "$(_ex "/srvctl-k1-tek-bilesen")" "yok" "kök dizinde hiçbir şey oluşturulmadı"
SRVCTL_COMPOSER_HOME_ROOT="$CH"

echo "== A14 alt dizin chown başarısız => rmdir ile geri alınır, ret, alt dizin kalmaz =="
SRVCTL_COMPOSER_HOME_ROOT="${WORK}/a14/composer"
leaf14="${WORK}/a14/composer/cw14_test"
# shellcheck disable=SC2329
chown() { printf 'ROOT|chown|%s\n' "$*" >> "$IDENT_LOG"; [[ "${!#}" != "$leaf14" ]]; }
ident_reset
rc="$(_try cw14_test "$me")"
unset -f chown
assert_eq "$(_verdict "$rc")" "red" "chown başarısız: ret"
assert_contains "$(cat "${WORK}/.err")" "KURULAMADI" "ileti kurulamadığını söyler"
assert_eq "$(cat "${WORK}/.out")" "" "stdout boş"
assert_eq "$(ident_n ROOT mkdir "-m 700 -- ${leaf14}")" "1" "alt dizin mkdir ile açıldı (geri alma dalı gerçekten koştu)"
assert_eq "$(_ex "$leaf14")" "yok" "alt dizin geri alındı (kalmadı)"
SRVCTL_COMPOSER_HOME_ROOT="$CH"

echo "== B _deploy_run bağlantısı =="
# shellcheck disable=SC2329
_mkrun() { # alan => kök-yalnız alan dizini + deploy iskeleti (.deploy-repo ile)
    local b="${WEB_ROOT}/$1"
    mkdir -p "${b}/releases" "${b}/shared" "${b}/tmp" "${b}/public_html"
    command chmod 755 "$b"
    printf 'https://example.invalid/r.git\n' > "${b}/.deploy-repo"
}
# shellcheck disable=SC2329
_run() { # alan => çıkış kodu (çıktı .cikti)
    ident_reset
    ( set +u; _deploy_run "$1" --dry-run ) > "${WORK}/.cikti" 2>&1 <<< "https://example.invalid/r.git"
    echo $?
}
_mkrun cw1.test
FAKE_OWN_PATH="${CH}/cw1_test"; FAKE_OWN_NAME="web_cw1_test"
: > "$CALLS"
rc="$(_run cw1.test)"
assert_eq "$rc" "0" "B1 dry-run deploy başarılı (composer.json'lu depo)"
assert_eq "$(cat "$CALLS")" "${CH}/cw1_test" "B1 composer evi = <taban>/<sname> (composer_home argümanı)"
assert_eq "$(_chown_n "-h web_cw1_test:web_cw1_test ${CH}/cw1_test")" "0" "B1 var olan geçerli alt dizin yeniden chown edilmedi"
assert_eq "$(_ex "${WEB_ROOT}/cw1.test/tmp/composer")" "yok" "B1 eski <alan>/tmp/composer oluşturulmadı"
FAKE_OWN_PATH=""; FAKE_OWN_NAME=""

_mkrun cw2.test
real2="${WORK}/real2"; mkdir -p "$real2"
ln -s "$real2" "${CH}/cw2_test"
: > "$CALLS"
rc="$(_run cw2.test)"
assert_eq "$(_verdict "$rc")" "red" "B2 composer evi kurulamazsa deploy sıfır olmayan çıkışla durur"
assert_eq "$(cat "$CALLS")" "" "B2 composer install ÇAĞRILMADI (adımdan önce durdu)"
assert_contains "$(cat "${WORK}/.cikti")" "composer ev dizini" "B2 ileti composer ev dizinini söyler"
assert_contains "$(cat "${WORK}/.cikti")" "REDDEDİLDİ" "B2 ileti REDDEDİLDİ"
assert_eq "$(tree_count "$real2")" "0" "B2 bağın hedefine hiçbir şey yazılmadı"

run_text="$(declare -f _deploy_run)"
assert_not_contains "$run_text" "tmp/composer" "B3 _deploy_run metninde eski tmp/composer yok"
before_home="${run_text%%_deploy_composer_home*}"
before_install="${run_text%%_deploy_composer_install*}"
assert_eq "$([[ "${#before_home}" -lt "${#before_install}" && "$run_text" == *_deploy_composer_home* ]] && echo once || echo sonra)" "once" \
    "B3 _deploy_composer_home, _deploy_composer_install'dan ÖNCE çağrılıyor"
assert_eq "$(grep -rF 'tmp/composer' "${REPO_ROOT}/lib" "${REPO_ROOT}/bin" "${REPO_ROOT}/templates" "${REPO_ROOT}/conf" | wc -l | tr -d ' ')" "0" \
    "B3 lib/bin/templates/conf altında eski tmp/composer yolu kalmadı"

test_summary
