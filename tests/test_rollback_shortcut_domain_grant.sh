#!/bin/bash
# 'srvctl rollback <alan>' kısayolu DOMAINS= kapısı: 'deploy rollback' dalı require_domain_grant çağırıyordu, bin/srvctl'in
# üst düzey 'rollback' komutunun gittiği cmd_rollback çağırmıyordu; alan kısıtlı bir çağıran yetkisi olmayan alanı geri alabiliyordu.
# Kurallar: kapı _deploy_rollback'in işlediği hedefi ($1) denetler (argüman sırasıyla atlatılamaz), reddedilirse
# _deploy_rollback gövdesine ulaşılmaz, kısıtsız çağıran (boş DOMAINS, admin, doğrudan root) için davranış değişmez, alan
# argümanı yoksa kullanım hatası korunur, kısayol ile 'deploy rollback' aynı kararı verir. Bölüm 7 gerçek bin/srvctl'i
# (set -euo pipefail, case dağıtımı, _load_and_run) çalıştırır.
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WEB_ROOT="$(mktemp -d)"
SRVCTL_USERS_DIR="$(mktemp -d)"
E2E_DIR="$(mktemp -d)"
export WEB_ROOT SRVCTL_USERS_DIR
source "${REPO_ROOT}/tests/lib.sh"
source "${REPO_ROOT}/lib/core.sh"
log_action() { :; }
source "${REPO_ROOT}/lib/deploy.sh"
require_root() { :; }
REAL_ROLLBACK_BODY="$(declare -f _deploy_rollback)"
_deploy_rollback() { echo "GOVDE hedef=[${1:-}]"; }

printf 'ROLE=developer\nDOMAINS=a.example.com\n'               > "${SRVCTL_USERS_DIR}/kisitli.conf"
printf 'ROLE=developer\nDOMAINS=a.example.com,b.example.com\n' > "${SRVCTL_USERS_DIR}/ikili.conf"
printf 'ROLE=developer\nDOMAINS=\n'                            > "${SRVCTL_USERS_DIR}/tumu.conf"
printf 'ROLE=admin\nDOMAINS=a.example.com\n'                   > "${SRVCTL_USERS_DIR}/yonetici.conf"

as() { local u="$1"; shift; ( if [[ -n "$u" ]]; then export SUDO_USER="$u"; else unset SUDO_USER; fi; "$@" ) 2>&1; }
verdict() { [[ "$1" -ne 0 ]] && echo red || echo gecti; }

# <etiket> <kullanici> <beklenen-ileti> argümanlar…: reddedilir, gövdeye ulaşılmaz
denied() {
    local label="$1" user="$2" want="$3" out rc; shift 3
    out=$(as "$user" cmd_rollback "$@"); rc=$?
    assert_eq "$(verdict "$rc")" red "${label}: reddedildi (rc=${rc})"
    assert_contains "$out" "Yetki yok" "${label}: yetki reddi iletisi"
    assert_contains "$out" "$want" "${label}: iletide reddedilen hedef"
    assert_not_contains "$out" "GOVDE" "${label}: _deploy_rollback gövdesine ulaşılmadı"
}

# <etiket> <kullanici> <beklenen-hedef> argümanlar…: kapıdan geçer, gövde beklenen hedefle çalışır
allowed() {
    local label="$1" user="$2" want="$3" out rc; shift 3
    out=$(as "$user" cmd_rollback "$@"); rc=$?
    assert_eq "$(verdict "$rc")" gecti "${label}: rc=0"
    assert_contains "$out" "GOVDE hedef=[${want}]" "${label}: gövde '${want}' hedefiyle çalıştı"
    assert_not_contains "$out" "Yetki yok" "${label}: yetki reddi yok"
}

echo "== 1) alan kısıtlı çağıran + yetkisiz alan: reddedilir, gövdeye ulaşılmaz =="
denied "tek alan"                         kisitli b.example.com b.example.com
denied "başka yetkisiz alan"              kisitli c.example.com c.example.com
denied "iki alanlı çağıran, üçüncü alan"  ikili c.example.com c.example.com
denied "ilk argüman yetkisiz, ikincisi yetkili" kisitli b.example.com b.example.com a.example.com
denied "yetkisiz alan, fazladan argüman"  kisitli b.example.com b.example.com --keep=2
denied "seçenek biçimli ilk argüman"      kisitli -x -x b.example.com
denied "--all biçimli ilk argüman"        kisitli --all --all
denied "önek eşleşmesi yok"               kisitli a.example.co a.example.co
denied "sonek eşleşmesi yok"              kisitli a.example.com.evil.test a.example.com.evil.test
denied "büyük harfli alan"                kisitli A.example.com A.example.com

echo "== 2) alan kısıtlı çağıran + yetkili alan: kapıdan geçer, gövde yalnız ilk argümanla çalışır =="
allowed "tek yetkili alan"                kisitli a.example.com a.example.com
allowed "iki alanlı çağıran, ikinci alan" ikili b.example.com b.example.com
allowed "ilk argüman yetkili, ikincisi başka" kisitli a.example.com a.example.com b.example.com

echo "== 3) kısıtsız çağıran: davranış değişmez =="
allowed "boş DOMAINS (tümü)"              tumu b.example.com b.example.com
allowed "admin, listede olmayan alan"     yonetici c.example.com c.example.com
allowed "doğrudan root (SUDO_USER yok)"   "" c.example.com c.example.com
allowed "SUDO_USER=root"                  root c.example.com c.example.com

echo "== 4) alan argümanı yok ya da boş: kapı araya girmez, gövde kullanım hatasını verir =="
for u in kisitli ikili tumu yonetici ""; do
    out=$(as "$u" cmd_rollback)
    assert_contains "$out" "GOVDE hedef=[]" "alansız [${u:-root}]: gövdeye boş hedefle iletildi"
    assert_not_contains "$out" "Yetki yok" "alansız [${u:-root}]: yetki reddi değil"
    out=$(as "$u" cmd_rollback "" b.example.com)
    assert_contains "$out" "GOVDE hedef=[]" "boş ilk argüman [${u:-root}]: gövdeye boş hedefle iletildi"
    assert_not_contains "$out" "Yetki yok" "boş ilk argüman [${u:-root}]: yetki reddi değil"
done
# shellcheck disable=SC2016  # aranan metin kaynak kodun birebir kendisi
assert_contains "$REAL_ROLLBACK_BODY" '[[ -z "$domain" ]] && error "Kullanım: srvctl rollback <domain>"' "gerçek _deploy_rollback: boş hedef kullanım hatasıyla biter"

echo "== 5) 'deploy rollback' ile kısayol aynı kararı verir =="
parity() {
    local user="$1" short deploy rc1 rc2; shift
    short=$(as "$user" cmd_rollback "$@"); rc1=$?
    deploy=$(as "$user" cmd_deploy rollback "$@"); rc2=$?
    assert_eq "$short" "$deploy" "parite [${user:-root}] $*: çıktı aynı"
    assert_eq "$rc1" "$rc2" "parite [${user:-root}] $*: çıkış kodu aynı"
}
for u in kisitli ikili tumu yonetici ""; do
    parity "$u" a.example.com
    parity "$u" b.example.com
    parity "$u" c.example.com
    parity "$u" b.example.com a.example.com
    parity "$u" a.example.com b.example.com
    parity "$u" --all
    parity "$u" -x b.example.com
    parity "$u" a.example.com --keep=2
done

echo "== 6) kapının gördüğü hedef _deploy_rollback'in işlediği hedefle AYNI =="
# shellcheck disable=SC2016  # aranan metin kaynak kodun birebir kendisi
assert_contains "$REAL_ROLLBACK_BODY" 'local domain="${1:-}"' "_deploy_rollback hedefi yalnız ilk argümandan alır"
target_parity() {
    local via="$1" seen want; shift
    want=$'gate='"$1"$'\n''govde='"$1"
    if [[ "$via" == short ]]; then
        seen=$( require_domain_grant() { echo "gate=$1"; }; _deploy_rollback() { echo "govde=${1:-}"; }; cmd_rollback "$@" 2>/dev/null )
    else
        seen=$( require_domain_grant() { echo "gate=$1"; }; _deploy_rollback() { echo "govde=${1:-}"; }; cmd_deploy rollback "$@" 2>/dev/null )
    fi
    assert_eq "$seen" "$want" "hedef paritesi [${via}] $*"
}
for via in short deploy; do
    target_parity "$via" a.example.com
    target_parity "$via" a.example.com --keep=2
    target_parity "$via" a.example.com b.example.com
    target_parity "$via" --all a.example.com
    target_parity "$via" -x a.example.com
    target_parity "$via" 3 a.example.com
done
body="$(declare -f cmd_rollback)"
before_root="${body%%require_root*}"
before_gate="${body%%require_domain_grant*}"
before_call="${body%%_deploy_rollback*}"
assert_eq "$([[ ${#before_root} -lt ${#before_gate} ]] && echo once || echo sonra)" once "cmd_rollback: require_root kapıdan önce"
assert_eq "$([[ ${#before_gate} -lt ${#before_call} ]] && echo once || echo sonra)" once "cmd_rollback: kapı _deploy_rollback çağrısından önce"

echo "== 7) gerçek bin/srvctl (set -euo pipefail, case dağıtımı, _load_and_run) =="
eski_kok='SRVCTL_ROOT="/usr/local/srvctl"'
yeni_kok="SRVCTL_ROOT=\"${REPO_ROOT}\""
# shellcheck disable=SC2016  # aranan metin bin/srvctl'in birebir satırı
core_satiri='source "${SRVCTL_ROOT}/lib/core.sh"'
core_ek="${core_satiri}"$'\n'"SRVCTL_ROOT=\"${REPO_ROOT}\"; SRVCTL_LOG=\"${E2E_DIR}/srvctl.log\"; require_root() { :; }"
dispatcher="$(< "${REPO_ROOT}/bin/srvctl")"
dispatcher=${dispatcher//$eski_kok/$yeni_kok}
dispatcher=${dispatcher//$core_satiri/$core_ek}
printf '%s\n' "$dispatcher" > "${E2E_DIR}/srvctl"
assert_contains "$dispatcher" "set -euo pipefail" "bin/srvctl'in set -euo pipefail satırı korunuyor"
assert_contains "$dispatcher" "_load_and_run deploy cmd_rollback" "bin/srvctl 'rollback' komutunu cmd_rollback'e yönlendiriyor"
assert_contains "$dispatcher" "require_root() { :; }" "çalıştırılan kopyada yalnız kök kontrolü etkisiz"
assert_contains "$dispatcher" "$yeni_kok" "çalıştırılan kopya depodaki lib/'i yüklüyor"
e2e() { local u="$1"; shift; as "$u" bash "${E2E_DIR}/srvctl" "$@"; }

# <etiket> <kullanici> <beklenen-ileti> argümanlar…: reddedilir, gerçek gövdeye (domain_exists) ulaşılmaz
e2e_denied() {
    local label="$1" user="$2" want="$3" out rc; shift 3
    out=$(e2e "$user" "$@"); rc=$?
    assert_eq "$(verdict "$rc")" red "${label}: reddedildi (rc=${rc})"
    assert_contains "$out" "Yetki yok" "${label}: yetki reddi iletisi"
    assert_contains "$out" "$want" "${label}: iletide reddedilen hedef"
    assert_not_contains "$out" "Domain bulunamadı" "${label}: gerçek gövdeye ulaşılmadı"
}
# <etiket> <kullanici> <beklenen-hedef> argümanlar…: kapıdan geçer, gerçek gövde domain_exists'te durur
e2e_reaches() {
    local label="$1" user="$2" want="$3" out; shift 3
    out=$(e2e "$user" "$@")
    assert_contains "$out" "Domain bulunamadı: ${want}" "${label}: gerçek gövdeye ulaşıldı"
    assert_not_contains "$out" "Yetki yok" "${label}: yetki reddi yok"
}
e2e_denied "kısayol, kısıtlı + yetkisiz alan"          kisitli b.example.com rollback b.example.com
e2e_denied "deploy rollback, kısıtlı + yetkisiz alan"  kisitli b.example.com deploy rollback b.example.com
e2e_denied "kısayol, iki alanlı + üçüncü alan"         ikili c.example.com rollback c.example.com
e2e_denied "kısayol, ilk argüman yetkisiz"             kisitli b.example.com rollback b.example.com a.example.com
e2e_denied "kısayol, seçenek biçimli ilk argüman"      kisitli -x rollback -x b.example.com
e2e_reaches "kısayol, kısıtlı + yetkili alan"          kisitli a.example.com rollback a.example.com
e2e_reaches "deploy rollback, kısıtlı + yetkili alan"  kisitli a.example.com deploy rollback a.example.com
e2e_reaches "kısayol, iki alanlı + ikinci alan"        ikili b.example.com rollback b.example.com
e2e_reaches "kısayol, boş DOMAINS"                     tumu b.example.com rollback b.example.com
e2e_reaches "kısayol, admin + listede olmayan alan"    yonetici c.example.com rollback c.example.com
e2e_reaches "kısayol, doğrudan root"                   "" c.example.com rollback c.example.com
for u in kisitli tumu yonetici ""; do
    out=$(e2e "$u" rollback); rc=$?
    assert_eq "$(verdict "$rc")" red "alansız [${u:-root}]: rc!=0"
    assert_contains "$out" "Kullanım: srvctl rollback <domain>" "alansız [${u:-root}]: kullanım hatası korunur"
    assert_not_contains "$out" "Yetki yok" "alansız [${u:-root}]: yetki reddi değil"
    out=$(e2e "$u" rollback "")
    assert_contains "$out" "Kullanım: srvctl rollback <domain>" "boş argüman [${u:-root}]: kullanım hatası korunur"
done

rm -rf "$WEB_ROOT" "$SRVCTL_USERS_DIR" "$E2E_DIR"
test_summary
