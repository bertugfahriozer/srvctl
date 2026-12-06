#!/bin/bash
# 'srvctl deploy prune' DOMAINS= kapısı: alan kısıtlı bir çağıran yetkisi olmayan alanın release'lerini
# silemez. 'deploy rollback|health|list|<alan>' dalları zaten require_domain_grant çağırıyordu, 'prune)'
# çağırmıyordu; '--all' ise çağıranın alan listesine bakmadan her alanı budayabiliyordu.
# Kurallar: kısıtlı çağıranda --all REDDEDİLİR ('backup run'ın "(tüm domainler)" emsali), kapı hedefi
# _deploy_prune ile AYNI kuralla çözer (argüman sırasıyla atlatılamaz), kapı reddederse hiçbir release
# silinmez ve bildirim gitmez, alan argümanı yoksa kullanım hatası korunur, deploy sonundaki otomatik
# prune çağrısı kapıdan geçmez.
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WEB_ROOT="$(mktemp -d)"
SRVCTL_USERS_DIR="$(mktemp -d)"
export WEB_ROOT SRVCTL_USERS_DIR
NOTIFY_LOG="$(mktemp)"
source "${REPO_ROOT}/tests/lib.sh"
source "${REPO_ROOT}/lib/core.sh"
log_action() { :; }
source "${REPO_ROOT}/lib/deploy.sh"
require_root() { :; }
_deploy_notify() { printf '%s\n' "$1" >> "$NOTIFY_LOG"; }

printf 'ROLE=developer\nDOMAINS=a.example.com\n'               > "${SRVCTL_USERS_DIR}/kisitli.conf"
printf 'ROLE=developer\nDOMAINS=a.example.com,b.example.com\n' > "${SRVCTL_USERS_DIR}/ikili.conf"
printf 'ROLE=developer\nDOMAINS=\n'                            > "${SRVCTL_USERS_DIR}/tumu.conf"
printf 'ROLE=admin\nDOMAINS=a.example.com\n'                   > "${SRVCTL_USERS_DIR}/yonetici.conf"

DOMAINS_ALL="a.example.com b.example.com c.example.com"
IDS="20260101_000001 20260102_000002 20260103_000003 20260104_000004 20260105_000005"

mk_domain() {
    local base="${WEB_ROOT}/$1" id
    mkdir -p "${base}/releases"
    : > "${base}/.credentials"
    for id in $IDS; do mkdir -p "${base}/releases/${id}/public"; done
    ln -sfn "releases/20260105_000005/public" "${base}/public_html"
}
reset_fixture() { local d; for d in $DOMAINS_ALL; do mk_domain "$d"; done; : > "$NOTIFY_LOG"; }
count_of() { local n=0 p; for p in "${WEB_ROOT}/$1/releases"/*; do if [[ -e "$p" ]]; then n=$((n + 1)); fi; done; echo "$n"; }
survivors() { printf 'a:%s b:%s c:%s' "$(count_of a.example.com)" "$(count_of b.example.com)" "$(count_of c.example.com)"; }
as() { local u="$1"; shift; ( if [[ -n "$u" ]]; then export SUDO_USER="$u"; else unset SUDO_USER; fi; "$@" ) 2>&1; }
verdict() { [[ "$1" -ne 0 ]] && echo red || echo gecti; }

# <etiket> <kullanici> <beklenen-ileti> argümanlar…: reddedilir, silme yok, bildirim yok
denied() {
    local label="$1" user="$2" want="$3" out rc; shift 3
    reset_fixture
    out=$(as "$user" cmd_deploy prune "$@"); rc=$?
    assert_eq "$(verdict "$rc")" red "${label}: reddedildi (rc=${rc})"
    assert_contains "$out" "Yetki yok" "${label}: yetki reddi iletisi"
    assert_contains "$out" "$want" "${label}: iletide reddedilen hedef"
    assert_eq "$(survivors)" "a:5 b:5 c:5" "${label}: hiçbir release silinmedi"
    assert_eq "$(cat "$NOTIFY_LOG")" "" "${label}: bildirim gönderilmedi"
}

echo "== 1) alan kısıtlı çağıran + yetkisiz alan: reddedilir, argüman sırası fark etmez =="
denied "tek alan, --apply sonda"          kisitli b.example.com b.example.com --keep=2 --apply
denied "--apply alanın önünde"            kisitli b.example.com --apply b.example.com
denied "seçenekler alanın önünde"         kisitli b.example.com --keep=2 --apply b.example.com
denied "seçenekler alanın önünde 2"       kisitli b.example.com --include-bak --apply --keep=2 b.example.com
denied "seçenekler alanın arkasında"      kisitli b.example.com b.example.com --keep=2 --apply --include-bak
denied "konumsal keep"                    kisitli b.example.com b.example.com 2 --apply
denied "iç biçim 'apply' kelimesi"        kisitli b.example.com apply b.example.com
denied "bilinmeyen seçenek öne"           kisitli b.example.com --bilinmeyen b.example.com --apply
denied "dry-run (varsayılan)"             kisitli b.example.com b.example.com
denied "başka yetkisiz alan (c)"          kisitli c.example.com --keep=2 --apply c.example.com
denied "iki alanlı çağıran, üçüncü alan"  ikili c.example.com c.example.com --keep=2 --apply
denied "ilk konumsal alan yetkisiz"       kisitli b.example.com b.example.com a.example.com --keep=2 --apply
denied "boş argüman sonrası alan"         kisitli b.example.com "" b.example.com --keep=2 --apply

echo "== 2) alan kısıtlı çağıran + --all: reddedilir (hiçbir alan budanmaz) =="
denied "--all --apply"                    kisitli "(tüm domainler)" --all --apply --keep=2
denied "--apply --all"                    kisitli "(tüm domainler)" --apply --keep=2 --all
denied "--all dry-run"                    kisitli "(tüm domainler)" --all
denied "alan + --all (--all kazanır)"     kisitli "(tüm domainler)" a.example.com --all --apply --keep=2
denied "--all alanın önünde"              kisitli "(tüm domainler)" --all a.example.com --apply --keep=2
denied "iki alanlı çağıran + --all"       ikili "(tüm domainler)" --all --apply --keep=2

echo "== 3) alan kısıtlı çağıran + yetkili alan: geçer, yalnız o alan budanır =="
reset_fixture
out=$(as kisitli cmd_deploy prune a.example.com --keep=2 --apply); rc=$?
assert_eq "$(verdict "$rc")" gecti "yetkili alan: rc=0"
assert_eq "$(survivors)" "a:2 b:5 c:5" "yetkili alan: yalnız a budandı (keep=2)"
assert_eq "$(cat "$NOTIFY_LOG")" "srvctl: manuel prune çalıştırıldı" "yetkili alan: bildirim gönderildi"
assert_not_contains "$out" "Yetki yok" "yetkili alan: yetki iletisi yok"
reset_fixture
out=$(as kisitli cmd_deploy prune --apply --keep=2 a.example.com); rc=$?
assert_eq "$(verdict "$rc")" gecti "yetkili alan, seçenekler önde: rc=0"
assert_eq "$(survivors)" "a:2 b:5 c:5" "yetkili alan, seçenekler önde: yalnız a budandı"
reset_fixture
out=$(as kisitli cmd_deploy prune a.example.com --keep=2); rc=$?
assert_eq "$(verdict "$rc")" gecti "yetkili alan dry-run: rc=0"
assert_contains "$out" "silinecek" "yetkili alan dry-run: aday raporlandı"
assert_eq "$(survivors)" "a:5 b:5 c:5" "yetkili alan dry-run: hiçbir şey silinmedi"
reset_fixture
out=$(as ikili cmd_deploy prune b.example.com --keep=2 --apply); rc=$?
assert_eq "$(verdict "$rc")" gecti "iki alanlı çağıran, ikinci alan: rc=0"
assert_eq "$(survivors)" "a:5 b:2 c:5" "iki alanlı çağıran: yalnız b budandı"

echo "== 4) kısıtsız çağıran: davranış değişmez =="
reset_fixture
out=$(as tumu cmd_deploy prune b.example.com --keep=2 --apply); rc=$?
assert_eq "$(verdict "$rc")" gecti "boş DOMAINS (tümü), tek alan: rc=0"
assert_eq "$(survivors)" "a:5 b:2 c:5" "boş DOMAINS: yalnız b budandı"
reset_fixture
out=$(as tumu cmd_deploy prune --all --apply --keep=2); rc=$?
assert_eq "$(verdict "$rc")" gecti "boş DOMAINS, --all: rc=0"
assert_eq "$(survivors)" "a:2 b:2 c:2" "boş DOMAINS, --all: üç alan da budandı"
reset_fixture
out=$(as yonetici cmd_deploy prune --all --apply --keep=2); rc=$?
assert_eq "$(verdict "$rc")" gecti "admin (DOMAINS dolu olsa da), --all: rc=0"
assert_eq "$(survivors)" "a:2 b:2 c:2" "admin, --all: üç alan da budandı"
reset_fixture
out=$(as yonetici cmd_deploy prune c.example.com --keep=2 --apply); rc=$?
assert_eq "$(verdict "$rc")" gecti "admin, listede olmayan alan: rc=0"
assert_eq "$(survivors)" "a:5 b:5 c:2" "admin: yalnız c budandı"
reset_fixture
out=$(as "" cmd_deploy prune --all --apply --keep=2); rc=$?
assert_eq "$(verdict "$rc")" gecti "doğrudan root (SUDO_USER yok), --all: rc=0"
assert_eq "$(survivors)" "a:2 b:2 c:2" "doğrudan root, --all: üç alan da budandı (cron biçimi)"
reset_fixture
out=$(as "" cmd_deploy prune --all --keep=2); rc=$?
assert_eq "$(verdict "$rc")" gecti "doğrudan root, --all dry-run: rc=0"
assert_contains "$out" "silinecek" "doğrudan root dry-run: aday raporlandı"
assert_eq "$(survivors)" "a:5 b:5 c:5" "doğrudan root dry-run: hiçbir şey silinmedi"

echo "== 5) alan argümanı yok: kullanım hatası korunur, kapı araya girmez =="
reset_fixture
for args in "" "--apply" "--keep=2" "--include-bak --apply"; do
    # shellcheck disable=SC2086
    out=$(as kisitli cmd_deploy prune $args)
    assert_contains "$out" "Kullanım: srvctl deploy prune" "alansız '${args}': kullanım iletisi"
    assert_not_contains "$out" "Yetki yok" "alansız '${args}': yetki reddi değil"
    assert_eq "$(survivors)" "a:5 b:5 c:5" "alansız '${args}': hiçbir şey silinmedi"
done

echo "== 6) kapının gördüğü hedef _deploy_prune'un budadığı hedefle AYNI =="
# <argümanlar...>: _deploy_prune hangi hedefi budar (alan / hepsi / hiçbiri), kapı hangisini denetler
parity() {
    local seen gate want label="$*"
    seen=$( _deploy_prune_one() { echo "$1"; }; list_all_domains() { printf 'x.example.com\ny.example.com\n'; }
            _deploy_prune "$@" 2>/dev/null | paste -sd, - )
    gate=$( require_domain_grant() { echo "$1"; }; _deploy_prune_grant "$@" 2>/dev/null )
    case "$seen" in
        "")                          want="" ;;
        "x.example.com,y.example.com") want="(tüm domainler)" ;;
        *)                           want="$seen" ;;
    esac
    assert_eq "$gate" "$want" "hedef paritesi: [${label}] budanan='${seen}' kapı='${gate}'"
}
parity a.example.com
parity --apply a.example.com
parity a.example.com --apply
parity --keep=3 a.example.com
parity a.example.com --keep=3
parity a.example.com 3
parity --include-bak a.example.com --apply
parity apply a.example.com
parity a.example.com b.example.com
parity --bilinmeyen a.example.com
parity --all=1 a.example.com
parity -- a.example.com
parity 3 a.example.com
parity --all
parity a.example.com --all
parity --all a.example.com
parity --apply --all --keep=3
parity
parity --apply
parity --keep=3
seen=$( _deploy_prune_one() { echo "$1"; }; _deploy_prune "" b.example.com 2>/dev/null )
gate=$( require_domain_grant() { echo "$1"; }; _deploy_prune_grant "" b.example.com 2>/dev/null )
assert_eq "$gate" "$seen" "hedef paritesi: boş konumsal argümandan sonraki alan ('${seen}')"

echo "== 7) deploy sonundaki otomatik prune çağrısı kapıdan geçmez =="
run_body="$(declare -f _deploy_run)"
# shellcheck disable=SC2016  # aranan metin kaynak kodun birebir kendisi
assert_contains "$run_body" '_deploy_prune "$domain" "${DEPLOY_KEEP_RELEASES}" apply' "_deploy_run iç çağrısı aynen duruyor"
assert_not_contains "$run_body" "_deploy_prune_grant" "_deploy_run kapıyı çağırmıyor"
assert_not_contains "$(declare -f _deploy_prune)" "require_domain_grant" "_deploy_prune içinde kapı yok (iç çağrı etkilenmez)"
reset_fixture
out=$(as kisitli _deploy_prune a.example.com 2 apply); rc=$?
assert_eq "$(verdict "$rc")" gecti "iç biçim (<alan> <keep> apply): rc=0"
assert_eq "$(survivors)" "a:2 b:5 c:5" "iç biçim: a budandı"
# kapı, _deploy_prune çağrılmadan ÖNCE çalışır
body="$(declare -f cmd_deploy)"
before_gate="${body%%_deploy_prune_grant*}"
before_prune="${body%%_deploy_prune \"*}"
assert_eq "$([[ ${#before_gate} -lt ${#before_prune} ]] && echo once || echo sonra)" once "cmd_deploy: kapı _deploy_prune çağrısından önce"

rm -rf "$WEB_ROOT" "$SRVCTL_USERS_DIR" "$NOTIFY_LOG"
test_summary
