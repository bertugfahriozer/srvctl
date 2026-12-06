#!/bin/bash
# CI4 özel worker komutu — 'srvctl domain worker <domain> command ...'.
#
# ci4'ün varsayılan worker komutu yoktu (_domain_worker_cmd yalnız laravel/
# symfony). Komut artık root-sahipli '.srvctl-meta'ya (WORKER_COMMAND) yazılır
# ve systemd ExecStart= satırına gömülür; systemd '$' ile '%' genişlettiği için
# dilbilgisi dar tutulur (core.sh: validate_worker_command) ve DÖRT yerde aynı
# doğrulayıcıdan geçer: yazma, okuma/render, harden-fs yeniden yazımı.
#
# Bu test şunları kilitler:
#   1) Doğrulayıcı: geçerli biçimler kabul, enjeksiyon/biçim ihlalleri RED.
#   2) Yazma yolu: geçersiz değerde '.srvctl-meta' DEĞİŞMEZ; laravel/symfony
#      domain'e yazılamaz; --show/--clear çalışır; tırnaksız komut reddedilir.
#   3) Render: ExecStart/User/AppArmorProfile/Restart/WorkingDirectory; ci4'te
#      Restart=always, laravel/symfony 'on-failure' (DEĞİŞMEZ); beyan yoksa
#      render REDDEDİLİR; meta'ya elle yazılmış bozuk değer (tamper) render'da
#      fail-closed reddedilir ve birim dosyası ÜRETİLMEZ.
#   4) StartLimit/RestartSec: çöken komut döngüsü SINIRLI (sonsuz döngü yok),
#      tek çökme sınırı tüketmez.
#   5) harden-fs beyaz listesi WORKER_COMMAND'i korur, bozuk değeri atar.
#   6) _deploy_restart_workers framework'ten bağımsız: ci4 worker instance'ı da
#      deploy/rollback sonrası yeniden başlatılır. systemctl taklidi glob'u
#      uygular: çoklu instance + scheduler evet; başka alan adı ve fpm hayır.
#   7) '-cli' AppArmor profili ve worker birimi TCP dinlemeyi engellemiyor
#      (sıkılaştırma TCP dinleyen worker'ı sessizce öldürür — kilit; pano Unix
#      soketinin dar kuralı tests/test_apparmor_ws_socket.sh'te).
#   8) Help/completions/README güncel.
#
#   9) L4: WORKER_COMMAND okuması hardened OLSUN OLMASIN kök sahipli meta ister
#      (alan dizini + meta: root, grup/diğer yazılamaz, sembolik bağ değil).
#
# Test-seam: WEB_ROOT / SRVCTL_STATE_DIR / SRVCTL_SYSTEMD_DIR. '/usr/bin/php<ver>'
# mutlak yolu macOS'ta olmadığından YALNIZ _domain_unit_common_ctx'in PHP varlık
# denetimi stub'lanır (framework yine gerçek _domain_read_framework'ten okunur).
# Sahiplik: macOS'ta fixture'lar root sahipli olamaz; '_stat_owner' taklidi her yolu
# 'root' sayar, WEB_OWNED listesindeki yolları web kullanıcısı sayar (mod gerçek stat'tan).
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SRVCTL_RATE_PROFILES="${REPO_ROOT}/conf/rate-profiles.conf"
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
WEB_ROOT="$(mktemp -d)"; export WEB_ROOT
SRVCTL_STATE_DIR="$(mktemp -d)"; export SRVCTL_STATE_DIR
SYSD_ROOT="$(mktemp -d)"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/lib.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/core.sh"
export SRVCTL_TEMPLATES="${REPO_ROOT}/templates"
WEB_OWNED=""
# shellcheck disable=SC2329
_stat_owner() { case " ${WEB_OWNED} " in *" $1 "*) printf 'web_x' ;; *) printf 'root' ;; esac; }
# shellcheck disable=SC2329
log_action() { :; }
# shellcheck disable=SC2329
systemctl() { return 0; }
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/domain.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/security.sh"

# shellcheck disable=SC2329
_domain_unit_common_ctx() {
    local d="$1" s
    s=$(safe_name "$d")
    printf '%s %s %s %s\n' "$s" "web_${s}" "/usr/bin/php8.3" "$(_domain_read_framework "$d")"
}

_run() { ( "$@" ); }

_mk_domain() {
    mkdir -p "${WEB_ROOT}/$1"
    printf 'FRAMEWORK=%s\n' "$2" > "${WEB_ROOT}/$1/.srvctl-meta"
}

_meta() { cat "${WEB_ROOT}/$1/.srvctl-meta" 2>/dev/null; }

_long() { printf "%0${1}d" 0 | tr 0 a; }

# Reddedilmesi GEREKEN yükler (newline'lı olanlar yalnız doğrulayıcı/yazıcıda anlamlı).
# shellcheck disable=SC2016  # '$(' ve '$HOME' BİLEREK literal (enjeksiyon yükleri)
bad_payloads=(
    ''
    'spark'
    'spark request:board-socket;id'
    'spark x $(id)'
    'spark x `id`'
    'spark x --a=b c'
    'spark x --a=$HOME'
    'spark x --a=%n'
    'spark x --a=b;c'
    'spark x --a=b|c'
    'spark x --a=b&c'
    'spark x --a="b"'
    "spark x --a='b'"
    'spark x --a=b\c'
    'spark x --a=b>c'
    'spark x --a=b<c'
    'spark x --a=(b)'
    'spark ../x'
    'spark /etc/passwd'
    'spark x --a=..'
    'spark x --a=a..b'
    'spark Request:board'
    'spark x --A=1'
    'spark x -a'
    'php spark x'
    'spark x  --a'
    ' spark x'
    'spark x '
    'spark x --a --b --c --d --e'
    "spark $(_long 65)"
    "spark x --$(_long 33)"
    "spark x --a=$(_long 65)"
    $'spark x\n--a'
    $'spark x --a=b\nspark y'
    $'spark\tx'
    $'spark x\r'
    'spark x --a=é'
)

echo "== 1) validate_worker_command =="

assert_ok validate_worker_command 'spark request:board-socket'
assert_ok validate_worker_command 'spark request:board-socket --port=8090'
assert_ok validate_worker_command 'spark a --a --b=1 --c=x.y --d=a:b'
assert_ok validate_worker_command "spark $(_long 64)"
assert_ok validate_worker_command "spark x --$(_long 32)=$(_long 64)"
for p in "${bad_payloads[@]}"; do
    assert_fail validate_worker_command "$p"
done

echo ""
echo "== 2) yazma yolu: domain worker <d> command =="

dc="ci4-wcmd.test"; _mk_domain "$dc" ci4
good='spark request:board-socket --port=8090'

_domain_worker "$dc" command "$good" >/dev/null 2>&1
assert_contains "$(_meta "$dc")" "WORKER_COMMAND=${good}" "geçerli komut .srvctl-meta'ya yazıldı"
assert_contains "$(_meta "$dc")" "FRAMEWORK=ci4" "mevcut FRAMEWORK anahtarı KORUNDU"
assert_contains "$(_domain_worker "$dc" command --show 2>&1)" "$good" "--show komutu gösteriyor"

before="$(_meta "$dc")"
for p in "${bad_payloads[@]}"; do
    assert_fail _run _domain_worker "$dc" command "$p"
    assert_eq "$(_meta "$dc")" "$before" "[KRİTİK] reddedilen yük meta'yı DEĞİŞTİRMEDİ: $(printf '%q' "$p")"
done

assert_fail _run _domain_worker "$dc" command spark request:board-socket
assert_fail _run _domain_worker "$dc" command
assert_fail _run _domain_worker "$dc" command "$good" extra
assert_eq "$(_meta "$dc")" "$before" "tırnaksız/eksik/fazla argüman meta'yı DEĞİŞTİRMEDİ"

dl="laravel-wcmd.test"; _mk_domain "$dl" laravel
assert_fail _run _domain_worker "$dl" command "$good"
assert_not_contains "$(_meta "$dl")" "WORKER_COMMAND" "laravel domain'e özel komut YAZILMADI"
assert_fail _run _domain_worker "yok-boyle.test" command "$good"

# command dışındaki eylemlerde instance doğrulaması aynen çalışıyor
assert_fail _run _domain_worker "$dc" status 'a;b'
assert_ok   _run _domain_worker "$dc" status default

_domain_worker "$dc" command --clear >/dev/null 2>&1
assert_contains "$(_meta "$dc")" "WORKER_COMMAND=" "--clear anahtarı boşalttı"
assert_not_contains "$(_meta "$dc")" "$good" "--clear sonrası komut metni meta'da YOK"
assert_contains "$(_meta "$dc")" "FRAMEWORK=ci4" "--clear FRAMEWORK'ü KORUDU"
assert_contains "$(_domain_worker "$dc" command --show 2>&1)" "beyan edilmemiş" "--show temizlenmiş durumu söylüyor"

echo ""
echo "== 3) render: ExecStart/User/AppArmor/Restart + fail-closed =="

_unit() { printf '%s/srvctl-worker-%s@.service' "$1" "$(safe_name "$2")"; }
_directive() { grep -E "^$2=" "$1" | head -1; }

d1="${SYSD_ROOT}/ci4-ok"
_domain_worker "$dc" command "$good" >/dev/null 2>&1
SRVCTL_SYSTEMD_DIR="$d1" _domain_render_worker_unit "$dc" >/dev/null 2>&1
u1="$(_unit "$d1" "$dc")"
sn="$(safe_name "$dc")"
assert_eq "$(_directive "$u1" ExecStart)" "ExecStart=/usr/bin/php8.3 ${good}" "ci4 ExecStart = php + beyan edilen komut"
assert_eq "$(_directive "$u1" User)" "User=web_${sn}" "User=web_<sname>"
assert_eq "$(_directive "$u1" AppArmorProfile)" "AppArmorProfile=srvctl-${sn}-cli" "AppArmorProfile=srvctl-<sname>-cli"
assert_eq "$(_directive "$u1" Restart)" "Restart=always" "ci4: Restart=always"
assert_eq "$(_directive "$u1" RestartSec)" "RestartSec=5" "RestartSec=5"
assert_eq "$(_directive "$u1" WorkingDirectory)" "WorkingDirectory=${WEB_ROOT}/${dc}/current" "WorkingDirectory=<web_root>/<domain>/current"
assert_eq "$(grep -c '^ExecStart=' "$u1")" "1" "birimde TEK ExecStart satırı"
assert_not_contains "$(cat "$u1")" "{{" "birimde işlenmemiş token YOK"

d2="${SYSD_ROOT}/lv"
SRVCTL_SYSTEMD_DIR="$d2" _domain_render_worker_unit "$dl" >/dev/null 2>&1
u2="$(_unit "$d2" "$dl")"
assert_eq "$(_directive "$u2" ExecStart)" "ExecStart=/usr/bin/php8.3 artisan queue:work --sleep=3 --tries=3" "laravel ExecStart DEĞİŞMEDİ"
assert_eq "$(_directive "$u2" Restart)" "Restart=on-failure" "[KRİTİK] laravel Restart=on-failure DEĞİŞMEDİ"

ds="symfony-wcmd.test"; _mk_domain "$ds" symfony
d3="${SYSD_ROOT}/sy"
SRVCTL_SYSTEMD_DIR="$d3" _domain_render_worker_unit "$ds" >/dev/null 2>&1
u3="$(_unit "$d3" "$ds")"
assert_eq "$(_directive "$u3" ExecStart)" "ExecStart=/usr/bin/php8.3 bin/console messenger:consume async" "symfony ExecStart DEĞİŞMEDİ"
assert_eq "$(_directive "$u3" Restart)" "Restart=on-failure" "[KRİTİK] symfony Restart=on-failure DEĞİŞMEDİ"

# Beyan yok → bugünkü davranış: uyarı + render reddi + birim ÜRETİLMEZ
dn="ci4-nodecl.test"; _mk_domain "$dn" ci4
d4="${SYSD_ROOT}/nodecl"
out_nd="$(SRVCTL_SYSTEMD_DIR="$d4" _domain_render_worker_unit "$dn" 2>&1)"; rc_nd=$?
assert_eq "$rc_nd" "1" "beyan yokken ci4 render 1 döner"
assert_contains "$out_nd" "varsayılan worker komutu tanımlı değil" "beyan yokken bugünkü uyarı basılıyor"
assert_eq "$([[ -e "$(_unit "$d4" "$dn")" ]] && echo var || echo yok)" "yok" "beyan yokken birim dosyası ÜRETİLMEDİ"
out_cmd="$(_domain_worker_cmd ci4 /usr/bin/php8.3 2>/dev/null)"; rc_cmd=$?
assert_eq "${rc_cmd}:${out_cmd}" "1:" "_domain_worker_cmd ci4 (3. argümansız): 1 + boş stdout"

# Tamper: meta'ya (yazıcıyı atlayarak) elle yazılmış bozuk değer render'da REDDEDİLİR
n=0
for p in "${bad_payloads[@]}"; do
    [[ "$p" == *$'\n'* ]] && continue   # newline tek meta satırına sığmaz (read_kv_file ilk satırı okur)
    n=$((n + 1))
    dt="ci4-tamper${n}.test"; mkdir -p "${WEB_ROOT}/${dt}"
    printf 'FRAMEWORK=ci4\nWORKER_COMMAND=%s\n' "$p" > "${WEB_ROOT}/${dt}/.srvctl-meta"
    dd="${SYSD_ROOT}/tamper${n}"
    SRVCTL_SYSTEMD_DIR="$dd" _domain_render_worker_unit "$dt" >/dev/null 2>&1; rc_t=$?
    assert_eq "${rc_t}:$([[ -e "$(_unit "$dd" "$dt")" ]] && echo var || echo yok)" "1:yok" \
        "[KRİTİK] meta'dan okunan bozuk değer render'da REDDEDİLDİ, birim üretilmedi: $(printf '%q' "$p")"
done

# Hardened domain + root-owned olmayan meta = tamper → okuma error
dh="ci4-hardened.test"; _mk_domain "$dh" ci4
printf 'WORKER_COMMAND=%s\n' "$good" >> "${WEB_ROOT}/${dh}/.srvctl-meta"
mkdir -p "${SRVCTL_STATE_DIR}/${dh}"; : > "${SRVCTL_STATE_DIR}/${dh}/hardened"
WEB_OWNED="${WEB_ROOT}/${dh}/.srvctl-meta"
assert_fail _run _domain_read_worker_command "$dh"
assert_contains "$(_run _domain_read_worker_command "$dh" 2>&1)" "root-owned değil (tamper)" "hardened + root-owned olmayan meta: tamper mesajıyla reddedildi"
assert_fail _run _domain_worker "$dh" command --show
assert_fail _run _domain_worker "$dh" command --clear
assert_fail _run _domain_worker "$dh" command "$good"
WEB_OWNED=""

echo ""
echo "== 4) StartLimit / RestartSec: döngü sınırlı =="

interval="$(_directive "$u1" StartLimitIntervalSec)"; interval="${interval#*=}"
burst="$(_directive "$u1" StartLimitBurst)"; burst="${burst#*=}"
rsec="$(_directive "$u1" RestartSec)"; rsec="${rsec#*=}"
assert_eq "$(( (burst - 1) * rsec < interval ? 1 : 0 ))" "1" \
    "çöken komut döngüsü SINIRLI: (${burst}-1)*${rsec}s < ${interval}s ⇒ start-limit-hit, sonsuz döngü yok"
assert_eq "$(( rsec >= 1 && burst >= 2 ? 1 : 0 ))" "1" \
    "tek çökme sınırı tüketmez (burst>=2, RestartSec>=1)"

echo ""
echo "== 5) harden-fs beyaz listesi WORKER_COMMAND'i koruyor =="

assert_contains "$(_meta_known_keys)" "WORKER_COMMAND" "_meta_known_keys WORKER_COMMAND içeriyor"
assert_ok   _meta_validate_value WORKER_COMMAND "$good"
assert_ok   _meta_validate_value WORKER_COMMAND ""
assert_fail _meta_validate_value WORKER_COMMAND 'spark x;id'
assert_fail _meta_validate_value WORKER_COMMAND 'php spark x'
mf="${WEB_ROOT}/rewrite.meta"
printf 'FRAMEWORK=ci4\nWORKER_COMMAND=%s\nWORKER_COMMAND=spark x;id\n WORKER_COMMAND=spark y\n' "$good" > "$mf"
assert_eq "$(_meta_rewrite_whitelist "$mf")" "2 2" "yeniden yazım: 2 geçerli satır korundu, 2 bozuk satır atıldı"
assert_eq "$(cat "$mf")" "$(printf 'FRAMEWORK=ci4\nWORKER_COMMAND=%s' "$good")" "yeniden yazılan dosya yalnız geçerli satırları içeriyor"

echo ""
echo "== 6) deploy/rollback sonrası yeniden başlatma framework'ten bağımsız =="

# shellcheck disable=SC2016  # '\$domain' grep desenindeki LİTERAL metindir
assert_eq "$(grep -c '^        _deploy_restart_workers "\$domain"$' "${REPO_ROOT}/lib/deploy.sh")" "2" \
    "_deploy_restart_workers iki çağrı yerinde (sağlık OK + manuel rollback sağlık OK)"
(
    # 'shellcheck -x' deploy.sh'ın domain.sh/domconf.sh zincirini bu alt kabuğun içine izler; oradaki
    # genel WEB_ROOT/sn atamaları alt kabuk değişikliği sayılıp aşağıdaki kullanımlara SC2031 verirdi.
    # shellcheck source=/dev/null
    source "${REPO_ROOT}/lib/deploy.sh"
    body="$(declare -f _deploy_restart_workers)"
    [[ "$body" != *framework* ]] && echo "FW_BAGIMSIZ" || echo "FW_BAGIMLI"
    SYSLOG="${SYSD_ROOT}/systemctl.log"; : > "$SYSLOG"
    UNITS=(
        "srvctl-worker-${sn}@default.service"
        "srvctl-worker-${sn}@board.service"
        "srvctl-scheduler-${sn}.service"
        "srvctl-worker-${sn}2@default.service"
        "srvctl-worker-ci4_x2@default.service"
        "srvctl-fpm-${sn}.service"
    )
    # list-units desenleri GERÇEKTEN uygular ('case'); sabit liste glob daraltan mutantı yakalayamaz
    # shellcheck disable=SC2329
    systemctl() {
        if [[ "$1" == "list-units" ]]; then
            shift
            local u a
            for u in "${UNITS[@]}"; do
                for a in "$@"; do
                    case "$a" in --*) continue ;; esac
                    # shellcheck disable=SC2254  # desen BİLEREK glob olarak uygulanır
                    case "$u" in $a) printf '%s loaded active running srvctl\n' "$u"; break ;; esac
                done
            done
            return 0
        fi
        echo "$*" >> "$SYSLOG"
    }
    _deploy_restart_workers "$dc" >/dev/null 2>&1
    grep -q -- "^restart -- srvctl-worker-${sn}@default.service$" "$SYSLOG" && echo "RESTART_OK" || echo "RESTART_YOK"
) > "${SYSD_ROOT}/restart.out"
assert_contains "$(cat "${SYSD_ROOT}/restart.out")" "FW_BAGIMSIZ" "_deploy_restart_workers gövdesi framework'e bakmıyor"
assert_contains "$(cat "${SYSD_ROOT}/restart.out")" "RESTART_OK" "ci4 worker instance'ı 'restart --' ile yeniden başlatıldı"
restarted="$(cat "${SYSD_ROOT}/systemctl.log")"
assert_contains "$restarted" "restart -- srvctl-worker-${sn}@board.service" "çoklu instance: @board da yeniden başlatıldı (glob '@*')"
assert_contains "$restarted" "restart -- srvctl-scheduler-${sn}.service" "scheduler yeniden başlatıldı"
assert_not_contains "$restarted" "srvctl-worker-${sn}2@" "önek kardeşi alan adı (<sname>2) yeniden başlatılmadı"
assert_not_contains "$restarted" "ci4_x2" "başka alan adı yeniden başlatılmadı"
assert_not_contains "$restarted" "srvctl-fpm-" "fpm birimi yeniden başlatılmadı"
assert_eq "$(grep -c '^restart -- ' "${SYSD_ROOT}/systemctl.log")" "3" "tam 3 birim yeniden başlatıldı (@default + @board + scheduler)"
# shellcheck disable=SC2254
assert_eq "$([[ "srvctl-worker-${sn}@default.service" == srvctl-worker-${sn}@*.service ]] && echo eslesti)" "eslesti" \
    "render edilen şablon adı deploy glob'una (srvctl-worker-<sname>@*.service) uyuyor"

echo ""
echo "== 7) TCP dinleyen worker için AppArmor/systemd ağ kuralı kısıtlanmamış (kilit; pano Unix soketi: test_apparmor_ws_socket.sh) =="

# '-cli' profili 'network inet stream,' ile bind/listen/accept dahil TÜM inet stream
# izinlerini verir; adres kısıtı AppArmor'da yok. Birim de ağı kısıtlamıyor. Biri
# bunlardan birini sıkılaştırırsa TCP dinleyen worker SESSİZCE ölür — bu yüzden kilit.
assert_eq "$(grep -cE '^[[:space:]]*network inet stream,$' "${REPO_ROOT}/templates/apparmor/profile-cli.tpl")" "1" \
    "profile-cli.tpl: 'network inet stream,' (izin listesiz = bind/listen/accept dahil) mevcut"
assert_eq "$(grep -cE '^[[:space:]]*(audit )?deny[[:space:]]+network' "${REPO_ROOT}/templates/apparmor/profile-cli.tpl")" "0" \
    "profile-cli.tpl: 'deny network' kuralı YOK"
assert_eq "$(grep -cE '^(PrivateNetwork|RestrictAddressFamilies|IPAddressDeny|IPAddressAllow|SocketBindDeny|SocketBindAllow)=' "${REPO_ROOT}/templates/systemd/srvctl-worker.service.tpl")" "0" \
    "srvctl-worker.service.tpl: ağı kısıtlayan systemd yönergesi YOK"

echo ""
echo "== 8) help / completions / README =="

assert_eq "$(grep -c 'echo "    worker <domain> command' "${REPO_ROOT}/lib/domain.sh")" "1" "help metni command'ı içeriyor"
assert_contains "$(cat "${REPO_ROOT}/completions/srvctl.bash")" "start stop status enable disable command" "bash completion worker eylemleri"
assert_contains "$(cat "${REPO_ROOT}/completions/srvctl.zsh")" "'command:ci4 özel worker komutunu beyan et" "zsh completion worker command"
assert_contains "$(cat "${REPO_ROOT}/README.md")" 'srvctl domain worker <domain> command "spark' "README komut tablosu"
assert_contains "$(grep 'domain worker' "${REPO_ROOT}/bin/srvctl")" "enable/disable/command)" "bin/srvctl help worker satırı command'ı içeriyor"

echo ""
echo "== 9) L4: WORKER_COMMAND hardened'dan BAĞIMSIZ kök sahipli meta ister =="

# shellcheck disable=SC2329
require_root() { :; }
_l4_domain() {
    mkdir -p "${WEB_ROOT}/$1"
    printf 'FRAMEWORK=ci4\nWORKER_COMMAND=%s\n' "$good" > "${WEB_ROOT}/$1/.srvctl-meta"
}
_l4_enable() { ( SRVCTL_SYSTEMD_DIR="${SYSD_ROOT}/l4-$1" _domain_worker "$1" enable ) >/dev/null 2>&1; echo $?; }
_l4_unit() { [[ -e "$(_unit "${SYSD_ROOT}/l4-$1" "$1")" ]] && echo var || echo yok; }

# a) hardened DEĞİL + alan dizini ve meta kök sahipli = KABUL
dw="l4-ok.test"; _l4_domain "$dw"
assert_eq "$(_domain_read_worker_command "$dw")" "$good" "[L4] hardened değil + kök sahipli dizin/meta: komut okundu"
assert_eq "$(_l4_enable "$dw")" "0" "[L4] hardened değil + kök sahipli: worker enable BAŞARILI"
assert_eq "$(_directive "$(_unit "${SYSD_ROOT}/l4-${dw}" "$dw")" ExecStart)" "ExecStart=/usr/bin/php8.3 ${good}" "[L4] kök sahipli meta komutu ExecStart'a girdi"
assert_eq "$(_domain_worker "$dw" command --show 2>&1 | grep -c "$good")" "1" "[L4] kök sahipli: --show çalışıyor"

# b) hardened DEĞİL + meta web kullanıcısı sahipli = RED; komut ExecStart'a GİRMEZ
dw="l4-web.test"; _l4_domain "$dw"
meta_w="${WEB_ROOT}/${dw}/.srvctl-meta"; before_w="$(cat "$meta_w")"
WEB_OWNED="$meta_w"
assert_fail _run _domain_read_worker_command "$dw"
assert_contains "$(_run _domain_read_worker_command "$dw" 2>&1)" "root-owned değil (tamper)" "[L4] hardened değil + web sahipli meta: tamper mesajıyla reddedildi"
assert_eq "$(_run _domain_read_worker_command "$dw" 2>/dev/null)" "" "[L4] reddedilen meta'dan komut STDOUT'a sızmadı"
SRVCTL_SYSTEMD_DIR="${SYSD_ROOT}/l4-direct" _domain_render_worker_unit "$dw" >/dev/null 2>&1; rc_w=$?
assert_eq "${rc_w}:$([[ -e "$(_unit "${SYSD_ROOT}/l4-direct" "$dw")" ]] && echo var || echo yok)" "1:yok" "[L4][KRİTİK] web sahipli meta: render REDDEDİLDİ, birim ÜRETİLMEDİ"
assert_eq "$(_l4_enable "$dw")" "1" "[L4] web sahipli meta: worker enable REDDEDİLDİ"
assert_eq "$(_l4_unit "$dw")" "yok" "[L4][KRİTİK] web sahipli meta: worker enable birim dosyası ÜRETMEDİ"
assert_fail _run _domain_worker "$dw" command --show
assert_fail _run _domain_worker "$dw" command --clear
assert_fail _run _domain_worker "$dw" command "spark baska:komut"
assert_eq "$(cat "$meta_w")" "$before_w" "[L4] reddedilen --clear/komut yazımı meta'yı DEĞİŞTİRMEDİ"
WEB_OWNED=""

# c) meta kök sahipli AMA alan dizini web sahipli (dizin sahibi dosyayı silip yerine koyabilir) = RED
dw="l4-dir.test"; _l4_domain "$dw"
WEB_OWNED="${WEB_ROOT}/${dw}"
assert_fail _run _domain_read_worker_command "$dw"
assert_eq "$(_l4_enable "$dw"):$(_l4_unit "$dw")" "1:yok" "[L4] web sahipli alan dizini: worker enable reddedildi, birim yok"
WEB_OWNED=""

# d) meta yok + alan dizini web sahipli = RED (sarkan bağ / yeni dosya yerleştirme yolu); dizin kök sahipli = boş KABUL
dw="l4-nometa.test"; mkdir -p "${WEB_ROOT}/${dw}"
assert_eq "$(_domain_read_worker_command "$dw")" "" "[L4] meta yok + kök sahipli dizin: boş (beyan yok) KABUL"
WEB_OWNED="${WEB_ROOT}/${dw}"
assert_fail _run _domain_read_worker_command "$dw"
assert_fail _run _domain_worker "$dw" command "$good"
assert_eq "$([[ -e "${WEB_ROOT}/${dw}/.srvctl-meta" ]] && echo var || echo yok)" "yok" "[L4] web sahipli dizinde komut yazımı meta DOSYASI ÜRETMEDİ"
WEB_OWNED=""

# e) sembolik bağ meta (gerçek, kök sahipli dosyaya) ve sarkan sembolik bağ = RED
dw="l4-sym.test"; mkdir -p "${WEB_ROOT}/${dw}"
printf 'FRAMEWORK=ci4\nWORKER_COMMAND=%s\n' "$good" > "${WEB_ROOT}/l4-sym-real"
ln -s "${WEB_ROOT}/l4-sym-real" "${WEB_ROOT}/${dw}/.srvctl-meta"
assert_fail _run _domain_read_worker_command "$dw"
assert_eq "$(_l4_enable "$dw"):$(_l4_unit "$dw")" "1:yok" "[L4] sembolik bağ meta: worker enable reddedildi, birim yok"
dw="l4-dangling.test"; mkdir -p "${WEB_ROOT}/${dw}"
ln -s "${WEB_ROOT}/l4-yok-hedef" "${WEB_ROOT}/${dw}/.srvctl-meta"
assert_fail _run _domain_read_worker_command "$dw"
assert_fail _run _domain_worker "$dw" command "$good"
assert_eq "$([[ -e "${WEB_ROOT}/l4-yok-hedef" ]] && echo var || echo yok)" "yok" "[L4] sarkan sembolik bağın hedefi komut yazımıyla YARATILMADI"

# f) grup/diğer-yazılabilir meta ya da alan dizini (sahip kök olsa bile) = RED
dw="l4-mode.test"; _l4_domain "$dw"
for m in 666 664 646 622; do
    chmod "$m" "${WEB_ROOT}/${dw}/.srvctl-meta"
    assert_fail _run _domain_read_worker_command "$dw"
done
chmod 644 "${WEB_ROOT}/${dw}/.srvctl-meta"
assert_eq "$(_domain_read_worker_command "$dw")" "$good" "[L4] 644 meta KABUL (mod kapısı yalnız yazılabilir bitlere tepki verir)"
for m in 775 757 777; do
    chmod "$m" "${WEB_ROOT}/${dw}"
    assert_fail _run _domain_read_worker_command "$dw"
done
chmod 755 "${WEB_ROOT}/${dw}"
assert_eq "$(_domain_read_worker_command "$dw")" "$good" "[L4] 755 alan dizini KABUL"

echo "== 10) hardened olmayan ci4 alan, beyan yok: ci4ms statik worker çalışır; kapı yalnız beyan okunurken =="
# shellcheck disable=SC2329
_domain_ci4_has_command() { [[ "$2" == "ci4ms:worker" ]]; }
_render_rc() { SRVCTL_SYSTEMD_DIR="${SYSD_ROOT}/m-$1" _domain_render_worker_unit "$1" >/dev/null 2>&1; echo $?; }

dw="m-nodecl.test"; mkdir -p "${WEB_ROOT}/${dw}"
printf 'FRAMEWORK=ci4\n' > "${WEB_ROOT}/${dw}/.srvctl-meta"
WEB_OWNED="${WEB_ROOT}/${dw} ${WEB_ROOT}/${dw}/.srvctl-meta"
assert_eq "$(_render_rc "$dw")" "0" "[M] web sahipli dizin+meta, beyan yok: render BAŞARILI"
assert_eq "$(_directive "$(_unit "${SYSD_ROOT}/m-${dw}" "$dw")" ExecStart)" "ExecStart=/usr/bin/php8.3 spark ci4ms:worker" "[M] ExecStart ci4ms statik worker"
assert_eq "$(_directive "$(_unit "${SYSD_ROOT}/m-${dw}" "$dw")" Restart)" "Restart=on-failure" "[M] Restart=on-failure"

dw="m-cleared.test"; mkdir -p "${WEB_ROOT}/${dw}"
printf 'FRAMEWORK=ci4\nWORKER_COMMAND=\n' > "${WEB_ROOT}/${dw}/.srvctl-meta"
WEB_OWNED="${WEB_ROOT}/${dw} ${WEB_ROOT}/${dw}/.srvctl-meta"
assert_eq "$(_render_rc "$dw")" "0" "[M] --clear sonrası boş beyan, web sahipli: render BAŞARILI"

dw="m-decl.test"; mkdir -p "${WEB_ROOT}/${dw}"
printf 'FRAMEWORK=ci4\nWORKER_COMMAND=%s\n' "$good" > "${WEB_ROOT}/${dw}/.srvctl-meta"
WEB_OWNED="${WEB_ROOT}/${dw} ${WEB_ROOT}/${dw}/.srvctl-meta"
assert_eq "$(_render_rc "$dw"):$([[ -e "$(_unit "${SYSD_ROOT}/m-${dw}" "$dw")" ]] && echo var || echo yok)" "1:yok" "[M][KRİTİK] beyan VAR + web sahipli: kapı aynen, render reddedildi, ci4ms yedeğine DÜŞÜLMEDİ"
WEB_OWNED=""

rm -rf "$WEB_ROOT" "$SRVCTL_STATE_DIR" "$SYSD_ROOT"
test_summary
