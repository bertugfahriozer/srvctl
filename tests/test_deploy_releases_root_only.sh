#!/bin/bash
# Adım B: releases/ kök sahipli 751 — kök, deploy sırasında kiracının değiştirebildiği bir dizinde oluşturmaz/yeniden adlandırmaz.
#  A  _domain_fs_plan: 'releases' satırı root 751, diğer satırlar değişmedi; harden-fs kuru çıktısı
#  B  _domain_apply_fs_ownership / _harden_fs_apply: releases düğümü root:root 751 ve HİÇBİR anda web'e verilmez (özyinelemeli chown
#     yok); alan dizini kök-yalnız olduktan SONRA düğüm kök olur; altındaki release'ler (sahip/mod/ACL) dokunulmaz
#  C  harden-fs --revert: kayıttaki önceki sahip/izin geri verilir, kayıt biçimi root sahipli releases satırını reddetmez
#  D  _deploy_assert_root_layout (deploy + rollback) ve _deploy_prune_one (apply): releases web sahipli ya da grup/diğer yazılabilir
#     => RED, hiçbir şey yapılmaz, sessiz düzeltme yok; 'diğer' x biti yoksa (750/700) RED; 751/755 KABUL; releases yokken ilk deploy
#     sürer ve releases 751 doğar (umask'tan bağımsız; var olan dizinin modu değişmez)
#  E  kilit SONRASI kapı: kilit beklenirken releases bozulduysa (sahip/mod) deploy ve rollback yine RED
# Kök yok: kimlik ayrımı tests/fix4_ident.sh; sahiplik _stat_owner taklidiyle (FAKE_OWNERS), chown PATH taklidiyle yalnız KAYDEDİLİR.
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SRVCTL_RATE_PROFILES="${REPO_ROOT}/conf/rate-profiles.conf"
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/relroot.XXXXXX")"
WORK="$(cd "$WORK" && pwd -P)"
export WORK
export WEB_ROOT="${WORK}/www"
export SRVCTL_STATE_DIR="${WORK}/state"
export SRVCTL_MOUNTINFO="${WORK}/mountinfo"
mkdir -p "$WEB_ROOT" "$SRVCTL_STATE_DIR" "${WORK}/bin"
: > "$SRVCTL_MOUNTINFO"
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
source "${REPO_ROOT}/lib/domain.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/security.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/deploy.sh"
export DEPLOY_RUN_MIGRATIONS=false DEPLOY_KEEP_RELEASES=5
FAKE_OWNERS=""
_real_stat_owner() { stat -c '%U' "$1" 2>/dev/null || stat -f '%Su' "$1"; }
# shellcheck disable=SC2329
_stat_owner() {
    local e
    for e in $FAKE_OWNERS; do [[ "${e%%=*}" == "$1" ]] && { printf '%s\n' "${e#*=}"; return 0; }; done
    _real_stat_owner "$1"
}
# Kilit taklidi: çağrıyı kaydeder; LOCK_FAKE_OWNERS / LOCK_REL_MODE doluysa kilit "alınırken" releases'i bozar (kilit beklemesi taklidi)
# shellcheck disable=SC2329
_deploy_lock() {
    printf '%s\n' "$1" >> "${WORK}/lock.log"
    [[ -z "${LOCK_FAKE_OWNERS:-}" ]] || FAKE_OWNERS="$LOCK_FAKE_OWNERS"
    [[ -z "${LOCK_REL_MODE:-}" ]] || /bin/chmod "$LOCK_REL_MODE" "${WEB_ROOT}/$1/releases"
}
# shellcheck disable=SC2329
flock() { :; }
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
CALLS="${WORK}/calls.log"; : > "$CALLS"
# shellcheck disable=SC2329
_deploy_link_current() { echo "link $*" >> "$CALLS"; }
ident_setup
cat > "${IDENT_STUBS}/setfacl" <<'EOF'
#!/bin/bash
. "${IDENT_STUBS}/_ortak"
_log setfacl "$@"
exit 0
EOF
/bin/chmod +x "${IDENT_STUBS}/setfacl"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/fix5_gnucp.sh"
cat > "${WORK}/bin/php8.3" <<'EOF'
#!/bin/bash
exit 0
EOF
/bin/chmod +x "${WORK}/bin/php8.3"
export PATH="${WORK}/bin:${PATH}"
RID1=20260101_000001; RID2=20260102_000002

# ── A: plan ──
echo "== A _domain_fs_plan: releases satırı root 751, diğer satırlar değişmedi =="
b="${WEB_ROOT}/plan.test"; wun=web_plan_test
for fw in ci4 laravel symfony; do
    plan="$(_domain_fs_plan "$b" "$wun" "$fw")"
    assert_eq "$(grep -c "^${b}/releases|" <<< "$plan")" "1" "${fw}: tek releases satırı"
    assert_contains "$plan" "${b}/releases|root|751" "${fw}: releases root 751"
    assert_not_contains "$plan" "${b}/releases|${wun}" "${fw}: releases web kullanıcısına verilmez"
done
expected="${b}|root|751
${b}/dev|root|755
${b}/etc|root|755
${b}/lib|root|755
${b}/lib64|root|755
${b}/usr|root|755
${b}/.credentials|root|600
${b}/.srvctl-meta|root|644
${b}/.deploy-repo|root|600
${b}/public_html|${wun}|750
${b}/private|${wun}|750
${b}/private/writable|${wun}|770
${b}/logs|${wun}|750
${b}/tmp|${wun}|770
${b}/sessions|${wun}|770
${b}/releases|root|751
${b}/shared|${wun}|750
${b}/shared/.env|${wun}|640
${b}/shared/writable|${wun}|770
${b}/shared/writable/cache|${wun}|770
${b}/shared/writable/logs|${wun}|770
${b}/shared/writable/session|${wun}|770
${b}/shared/writable/uploads|${wun}|770"
assert_eq "$(_domain_fs_plan "$b" "$wun" ci4)" "$expected" "ci4 planının TAMAMI: releases dışındaki satırlar aynı"

_mkdom() { # alan => alan iskeleti (alan dizini kök-yalnız, web yaprakları + chroot dizinleri)
    local d="${WEB_ROOT}/$1"
    mkdir -p "$d"/{public_html,private/writable,logs,tmp,sessions,releases,dev,etc,lib,lib64,usr}
    mkdir -p "$d"/shared/writable/{cache,logs,session,uploads}
    : > "$d/shared/.env"; printf 'x\n' > "$d/.credentials"; printf 'FRAMEWORK=ci4\n' > "$d/.srvctl-meta"
    command chmod 751 "$d"
}
_dom_owners() { # alan web_adı => alan ağacının yaşayan durumu: kök yalnız taban/chroot/kontrol, web yapraklar (releases dahil) web
    local d="${WEB_ROOT}/$1" n o=""
    o="${d}=root"
    for n in dev etc lib lib64 usr .credentials .srvctl-meta; do o+=" ${d}/${n}=root"; done
    for n in public_html private logs tmp sessions releases shared; do o+=" ${d}/${n}=$2"; done
    printf '%s' "$o"
}
_exact_line() { grep -Fxn "ROOT|$1|$2" "$IDENT_LOG" | head -n 1 | cut -d: -f1; } # komut argümanlar => TAM eşleşen ilk günlük satır no

echo "== A harden-fs kuru çıktısı =="
_mkdom dry.test
out="$(_harden_fs_dry dry.test)"
assert_contains "$out" "${WEB_ROOT}/dry.test/releases -> root:root 751" "kuru çıktı: releases root:root 751"
assert_not_contains "$out" "releases -> web_" "kuru çıktı: releases web kullanıcısına verilmiyor"
assert_contains "$out" "${WEB_ROOT}/dry.test/shared -> web_dry_test:web_dry_test 750" "kuru çıktı: shared hâlâ web 750"

# ── B: _domain_apply_fs_ownership ──
echo "== B _domain_apply_fs_ownership: releases düğümü root:root 751, çocuklar web'de kalır =="
_mkdom ap.test
b="${WEB_ROOT}/ap.test"
mkdir -p "${b}/releases/${RID1}/public" "${b}/releases/${RID2}/public"
: > "${b}/releases/${RID1}/public/index.php"
command chmod 750 "${b}/releases/${RID1}" "${b}/releases/${RID2}"
command chmod 640 "${b}/releases/${RID1}/public/index.php"
command chmod 750 "${b}/releases"
ident_reset
( _domain_apply_fs_ownership "$b" web_ap_test ) > "${WORK}/.cikti" 2>&1; rc=$?
assert_eq "$rc" "0" "apply_fs_ownership başarılı"
l_base="$(_exact_line chown "root:root ${b}")"
l_rel="$(_exact_line chown "-h root:root ${b}/releases")"
assert_eq "$([[ -n "$l_rel" ]] && echo var || echo yok)" "var" "releases düğümüne chown -h root:root çağrıldı"
assert_eq "$(grep -c "web_ap_test:web_ap_test ${b}/releases" "$IDENT_LOG" | tr -d ' ')" "0" "D-1b: releases'e HİÇBİR anda web sahipliği verilmedi (özyinelemeli ya da düğüm)"
assert_eq "$(ident_n ROOT chown "-R web_ap_test:web_ap_test ${b}/shared")" "1" "D-1b: öbür web yaprakları (shared) hâlâ özyinelemeli verilir"
assert_eq "$(ident_n ROOT chown "-R web_ap_test:web_ap_test ${b}/public_html")" "1" "D-1b: öbür web yaprakları (public_html) hâlâ özyinelemeli verilir"
assert_eq "$([[ -n "$l_base" && -n "$l_rel" && "$l_base" -lt "$l_rel" ]] && echo sira || echo bozuk)" "sira" "sıra: alan dizini root (${l_base}) < releases düğümü root (${l_rel})"
assert_eq "$(_stat_mode "${b}/releases")" "751" "releases modu 751"
assert_eq "$(ident_n ROOT chown "${b}/releases/")" "0" "kök, releases'in altındaki hiçbir yola chown çağırmadı (çocuklar web'de kalır)"
assert_eq "$(ident_n ROOT chmod "${b}/releases/")" "0" "kök, releases'in altındaki hiçbir yola chmod çağırmadı"
assert_eq "$(ident_n ROOT setfacl "${b}/releases")" "0" "releases/ACL'lerine dokunulmadı"
assert_eq "$(_stat_mode "${b}/releases/${RID1}")" "750" "release dizini modu aynı"
assert_eq "$(_stat_mode "${b}/releases/${RID1}/public/index.php")" "640" "release içindeki dosyanın modu aynı"
assert_eq "$(ident_n ROOT chown "-R root:root ${b}/releases")" "0" "releases üzerinde özyinelemeli root chown yok"

echo "== B releases bağ ise _domain_apply_fs_ownership reddeder (bağ izlenmez) =="
_mkdom aplink.test
b="${WEB_ROOT}/aplink.test"
mkdir -p "${WORK}/baska"; command chmod 700 "${WORK}/baska"
command rm -rf "${b}/releases"; ln -s "${WORK}/baska" "${b}/releases"
ident_reset
( _domain_apply_fs_ownership "$b" web_aplink_test ) > "${WORK}/.cikti" 2>&1; rc=$?
assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "releases bağı: harden reddedildi"
assert_eq "$(ident_n ROOT chown "root:root ${b}/releases")" "0" "bağa root chown uygulanmadı"
assert_eq "$(_stat_mode "${WORK}/baska")" "700" "bağın hedef dizininin modu değişmedi"

# ── B: harden-fs --apply uçtan uca ──
echo "== B harden-fs --apply: önceki durum kaydedilir, releases root 751 olur =="
_mkdom hf.test
b="${WEB_ROOT}/hf.test"; wu=web_hf_test
mkdir -p "${b}/releases/${RID1}/public"; command chmod 750 "${b}/releases/${RID1}" "${b}/releases"
FAKE_OWNERS="$(_dom_owners hf.test "$wu")"
ident_reset
( _harden_fs_apply hf.test ) > "${WORK}/.cikti" 2>&1; rc=$?
assert_eq "$rc" "0" "harden-fs --apply başarılı"
assert_eq "$(grep -c "^${b}/releases " "${SRVCTL_STATE_DIR}/hf.test/fs-before" | tr -d ' ')" "1" "fs-before kaydında releases satırı var"
assert_eq "$(grep "^${b}/releases " "${SRVCTL_STATE_DIR}/hf.test/fs-before")" "${b}/releases ${wu} 750" "kayıt, uygulamadan ÖNCEKİ durumu (web 750) tutar"
assert_eq "$(_stat_mode "${b}/releases")" "751" "uygulama sonrası releases modu 751"
assert_eq "$([[ "$(ident_n ROOT chown "-h root:root ${b}/releases")" -ge 1 ]] && echo var || echo yok)" "var" "releases'e root chown istendi"
assert_eq "$(grep -c "web_hf_test:web_hf_test ${b}/releases" "$IDENT_LOG" | tr -d ' ')" "0" "D-1b: harden-fs --apply releases'e web sahipliği VERMEDİ"
assert_eq "$(ident_n ROOT chown "${b}/releases/")" "0" "kök, releases çocuklarına chown çağırmadı"
assert_eq "$(_stat_mode "${b}/releases/${RID1}")" "750" "release dizini modu aynı"

# ── C: revert ──
echo "== C harden-fs --revert: releases önceki sahip/izne döner; root sahipli satır reddedilmez =="
rec="${SRVCTL_STATE_DIR}/hf.test/fs-before"
ident_reset
( _harden_fs_revert hf.test ) > "${WORK}/.cikti" 2>&1; rc=$?
assert_eq "$rc" "0" "harden-fs --revert başarılı"
assert_eq "$(ident_n ROOT chown "-h ${wu}:${wu} ${b}/releases")" "1" "releases önceki sahibine (web) geri verildi"
assert_eq "$(_stat_mode "${b}/releases")" "750" "releases önceki moda (750) döndü"
assert_eq "$([[ -e "$rec" ]] && echo var || echo yok)" "yok" "başarılı geri almadan sonra kayıt silindi"
_mkdom rv.test
b="${WEB_ROOT}/rv.test"
mkdir -p "${SRVCTL_STATE_DIR}/rv.test"
rec="${SRVCTL_STATE_DIR}/rv.test/fs-before"
printf '%s root 751\n%s/releases root 751\n%s/shared web_rv_test 750\n' "$b" "$b" "$b" > "$rec"
FAKE_OWNERS="$(_dom_owners rv.test web_rv_test)"
assert_ok _fs_revert_gate "$rec" rv.test
ident_reset; command chmod 750 "${b}/releases"
( _fs_revert "$rec" rv.test ) > "${WORK}/.cikti" 2>&1; rc=$?
assert_eq "$rc" "0" "root sahipli releases satırıyla geri alma başarılı"
assert_eq "$(ident_n ROOT chown "-h root:root ${b}/releases")" "1" "releases root'a geri verildi"
assert_eq "$(_stat_mode "${b}/releases")" "751" "releases modu 751"
printf '%s root 751\n%s/releases yabanci 751\n' "$b" "$b" > "$rec"
assert_fail _fs_revert_gate "$rec" rv.test
FAKE_OWNERS=""

# ── D: kapılar ──
echo "== D deploy/rollback/prune kapıları =="
# shellcheck disable=SC2329
_mkrun() { # alan => kök-yalnız alan dizini + deploy iskeleti (.deploy-repo ile); releases 751
    local b="${WEB_ROOT}/$1"
    mkdir -p "${b}/releases" "${b}/shared" "${b}/tmp" "${b}/public_html"
    command chmod 755 "$b"; command chmod 751 "${b}/releases"
    printf 'https://example.invalid/r.git\n' > "${b}/.deploy-repo"
}
# shellcheck disable=SC2329
_run() { # alan => çıkış kodu (çıktı .cikti)
    ident_reset
    ( set +u; _deploy_run "$1" --dry-run ) > "${WORK}/.cikti" 2>&1 <<< "https://example.invalid/r.git"
    echo $?
}
# shellcheck disable=SC2329
_mkrb() { # alan => iki release + public_html bağı
    _mkrun "$1"
    mkdir -p "${WEB_ROOT}/$1/releases/${RID1}/public" "${WEB_ROOT}/$1/releases/${RID2}/public"
    command rm -rf "${WEB_ROOT}/$1/public_html"
    ln -s "releases/${RID2}/public" "${WEB_ROOT}/$1/public_html"
}
# shellcheck disable=SC2329
_mkpr() { # alan => altı release + public_html bağı
    _mkrun "$1"
    local i
    for i in 1 2 3 4 5 6; do mkdir -p "${WEB_ROOT}/$1/releases/2026010${i}_00000${i}/public"; done
    command rm -rf "${WEB_ROOT}/$1/public_html"
    ln -s "releases/20260106_000006/public" "${WEB_ROOT}/$1/public_html"
}
# shellcheck disable=SC2329
_deploy_refused() { # etiket alan => deploy reddi: çıkış kodu, hiçbir şey oluşmadı/değişmedi, ileti
    local label="$1" d="$2" before after rc out mode_before mode_after
    mode_before="$(_stat_mode "${WEB_ROOT}/${d}/releases")"
    before="$(find "${WEB_ROOT}/${d}/" | sort)"
    rc="$(_run "$d")"
    after="$(find "${WEB_ROOT}/${d}/" | sort)"
    mode_after="$(_stat_mode "${WEB_ROOT}/${d}/releases")"
    out="$(cat "${WORK}/.cikti")"
    assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "${label}: deploy sıfır olmayan çıkış"
    assert_contains "$out" "deploy REDDEDİLDİ (${d}): releases/" "${label}: ileti alanı ve releases/'i söyler"
    assert_contains "$out" "srvctl security harden-fs ${d} --apply" "${label}: ileti çözümü söyler"
    assert_eq "$(ident_n ROOT git "")" "0" "${label}: git clone çağrılmadı"
    assert_eq "$(ident_n ROOT mkdir "")" "0" "${label}: kök hiç mkdir çağırmadı (releases altında ilk yazma yok)"
    assert_eq "$([[ "$after" == "$before" ]] && echo ayni || echo degisti)" "ayni" "${label}: alan ağacında hiçbir dosya/dizin oluşmadı"
    assert_eq "$(ident_n ROOT chown "")" "0" "${label}: sessiz chown düzeltmesi yok"
    assert_eq "$(ident_n ROOT chmod "")" "0" "${label}: sessiz chmod düzeltmesi yok"
    assert_eq "$mode_after" "$mode_before" "${label}: releases modu düzeltilmedi"
}
_mkrun d1.test
FAKE_OWNERS="${WEB_ROOT}/d1.test/releases=web_d1_test"
_deploy_refused "releases web sahipli" d1.test
FAKE_OWNERS=""
_mkrun d2.test; command chmod 775 "${WEB_ROOT}/d2.test/releases"
_deploy_refused "releases grup yazılabilir (775)" d2.test
_mkrun d3.test; command chmod 757 "${WEB_ROOT}/d3.test/releases"
_deploy_refused "releases diğer yazılabilir (757)" d3.test
_mkrun d4.test; command chmod 770 "${WEB_ROOT}/d4.test/releases"
FAKE_OWNERS="${WEB_ROOT}/d4.test/releases=web_d4_test"
_deploy_refused "releases web sahipli 770" d4.test
FAKE_OWNERS=""

echo "-- D-2: 'diğer' için geçiş (x) biti yoksa RED (750, 700): site sunulamaz"
for m in 750 700; do
    _mkrun "x${m}.test"; command chmod "$m" "${WEB_ROOT}/x${m}.test/releases"
    _deploy_refused "releases ${m} kök-yalnız ama diğer x yok" "x${m}.test"
    assert_contains "$(cat "${WORK}/.cikti")" "'diğer' için geçiş (x) bitine sahip değil" "releases ${m}: ileti x bitini söyler"
done
echo "-- yeşil: kök-yalnız VE diğer-geçişli releases (751, 755) KABUL"
for m in 751 755; do
    _mkrun "g${m}.test"; command chmod "$m" "${WEB_ROOT}/g${m}.test/releases"
    rc="$(_run "g${m}.test")"
    assert_eq "$rc" "0" "releases ${m} root: dry-run deploy başarılı"
    assert_eq "$(ident_n ROOT git "clone")" "1" "releases ${m} root: git clone çalıştı"
done
rc=0; ( unset domain; set -u; _deploy_assert_root_layout g751.test deploy ) > /dev/null 2>&1 || rc=$?
assert_eq "$rc" "0" "kapı çağıranın 'domain' değişkenine (dinamik kapsam) bağlı değil (set -u)"
echo "-- D-2: releases yokken ilk deploy sürer; releases açık modla (751) doğar, umask'tan bağımsız"
_mkrun f1.test; command rm -rf "${WEB_ROOT}/f1.test/releases"
rc="$(umask 077; _run f1.test)"
assert_eq "$rc" "0" "releases yok: dry-run deploy başarılı"
assert_eq "$([[ -d "${WEB_ROOT}/f1.test/releases" && ! -L "${WEB_ROOT}/f1.test/releases" ]] && echo var || echo yok)" "var" "releases kök tarafından oluşturuldu"
assert_eq "$(grep -Fxc "ROOT|mkdir|-m 751 -- ${WEB_ROOT}/f1.test/releases" "$IDENT_LOG")" "1" "kök mkdir -m 751 releases"
assert_eq "$(_stat_mode "${WEB_ROOT}/f1.test/releases")" "751" "umask 077 altında yeni releases modu 751"
assert_eq "$(ident_n ROOT git "clone")" "1" "git clone çalıştı"
assert_not_contains "$(cat "${WORK}/.cikti")" "REDDEDİLDİ" "ileti 'REDDEDİLDİ' yok"
_mkrun f2.test; command rm -rf "${WEB_ROOT}/f2.test/releases"
rc="$(umask 022; _run f2.test)"
assert_eq "$(_stat_mode "${WEB_ROOT}/f2.test/releases")" "751" "umask 022 altında yeni releases modu 751 (755 değil)"
_mkrun f3.test; command chmod 755 "${WEB_ROOT}/f3.test/releases"
rc="$(_run f3.test)"
assert_eq "$rc" "0" "var olan releases (755): deploy başarılı"
assert_eq "$(_stat_mode "${WEB_ROOT}/f3.test/releases")" "755" "var olan releases'in modu DEĞİŞMEDİ"
assert_eq "$(grep -Fxc "ROOT|mkdir|-m 751 -- ${WEB_ROOT}/f3.test/releases" "$IDENT_LOG")" "0" "var olan releases için kök mkdir çağrılmadı"

echo "-- rollback: releases kök-yalnız değil => REDDEDİLDİ; kök-yalnız => sürer"
# shellcheck disable=SC2329
_rb() { # alan => çıkış kodu (çıktı .cikti)
    : > "$CALLS"; ident_reset
    ( _deploy_rollback "$1" ) > "${WORK}/.cikti" 2>&1; echo $?
}
_mkrb rb1.test
FAKE_OWNERS="${WEB_ROOT}/rb1.test/releases=web_rb1_test"
rc="$(_rb rb1.test)"
assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "releases web sahipli: rollback reddedildi"
assert_contains "$(cat "${WORK}/.cikti")" "rollback REDDEDİLDİ (rb1.test): releases/" "ileti alanı ve releases/'i söyler"
assert_contains "$(cat "${WORK}/.cikti")" "srvctl security harden-fs rb1.test --apply" "ileti çözümü söyler"
assert_eq "$(cat "$CALLS")" "" "bağ anahtarlama çağrılmadı"
assert_eq "$(readlink "${WEB_ROOT}/rb1.test/public_html")" "releases/${RID2}/public" "public_html bağı değişmedi"
FAKE_OWNERS=""
_mkrb rb2.test; command chmod 775 "${WEB_ROOT}/rb2.test/releases"
rc="$(_rb rb2.test)"
assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "releases 775: rollback reddedildi"
assert_eq "$(cat "$CALLS")" "" "releases 775: bağ anahtarlama çağrılmadı"
assert_eq "$(ident_n ROOT chmod "")" "0" "releases 775: sessiz chmod yok"
_mkrb rb4.test; command chmod 750 "${WEB_ROOT}/rb4.test/releases"
rc="$(_rb rb4.test)"
assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "releases 750 (diğer x yok): rollback reddedildi"
assert_contains "$(cat "${WORK}/.cikti")" "'diğer' için geçiş (x) bitine sahip değil" "releases 750: ileti x bitini söyler"
assert_eq "$(cat "$CALLS")" "" "releases 750: bağ anahtarlama çağrılmadı"
_mkrb rb3.test
rc="$(_rb rb3.test)"
assert_eq "$rc" "0" "YEŞİL: releases kök-yalnız: rollback sürer"
assert_contains "$(cat "$CALLS")" " releases/${RID1}/public" "önceki release'e bağ anahtarlandı"

echo "-- prune --apply: releases kök-yalnız değil => REDDEDİLDİ, hiçbir release silinmez; dry-run engellenmez"
# shellcheck disable=SC2329
_nrel() { find "${WEB_ROOT}/$1/releases" -mindepth 1 -maxdepth 1 -type d | wc -l | tr -d ' '; }
_mkpr pr1.test
FAKE_OWNERS="${WEB_ROOT}/pr1.test/releases=web_pr1_test"
ident_reset
out="$(_deploy_prune_one pr1.test 2 apply false 2>&1)"
assert_eq "$(_nrel pr1.test)" "6" "releases web sahipli: hiçbir release silinmedi"
assert_eq "$(ident_n ROOT rm "pr1.test")" "0" "kök rm çağırmadı"
assert_contains "$out" "prune REDDEDİLDİ (pr1.test): releases/" "ileti alanı ve releases/'i söyler"
assert_contains "$out" "srvctl security harden-fs pr1.test --apply" "ileti çözümü söyler"
out="$(_deploy_prune_one pr1.test 2 dry false 2>&1)"
assert_contains "$out" "silinecek: releases/" "dry-run salt okur: kapıya takılmaz, aday listesini yazar"
assert_eq "$(_nrel pr1.test)" "6" "dry-run hiçbir şey silmedi"
FAKE_OWNERS=""
_mkpr pr2.test; command chmod 775 "${WEB_ROOT}/pr2.test/releases"
ident_reset
out="$(_deploy_prune_one pr2.test 2 apply false 2>&1)"
assert_eq "$(_nrel pr2.test)" "6" "releases 775: hiçbir release silinmedi"
assert_eq "$(ident_n ROOT rm "pr2.test")" "0" "releases 775: kök rm çağırmadı"
assert_contains "$out" "prune REDDEDİLDİ (pr2.test): releases/" "releases 775: ileti"
_mkpr pr3.test; command chmod 757 "${WEB_ROOT}/pr3.test/releases"
( _deploy_prune_one pr3.test 2 apply false ) > /dev/null 2>&1
assert_eq "$(_nrel pr3.test)" "6" "releases 757: hiçbir release silinmedi"
_mkpr pr4.test
( _deploy_prune_one pr4.test 2 apply false ) > /dev/null 2>&1
assert_eq "$(_nrel pr4.test)" "2" "YEŞİL: releases kök-yalnız: prune eski release'leri siler (keep=2)"
_mkpr pr5.test; command chmod 750 "${WEB_ROOT}/pr5.test/releases"
( _deploy_prune_one pr5.test 2 apply false ) > /dev/null 2>&1
assert_eq "$(_nrel pr5.test)" "2" "releases 750: prune x bitini aramaz (siteyi sunmaz, yalnız siler) — silme sürer"

echo "== E kilit SONRASI kapı: kilit beklenirken releases bozulursa deploy/rollback yine RED =="
# shellcheck disable=SC2329
_post_lock_refused() { # etiket alan => deploy: kilit ALINDI, ardından reddedildi, hiçbir şey oluşmadı
    local label="$1" d="$2" rc out
    : > "${WORK}/lock.log"
    rc="$(_run "$d")"; out="$(cat "${WORK}/.cikti")"
    assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "${label}: deploy reddedildi"
    assert_eq "$(grep -Fxc "$d" "${WORK}/lock.log")" "1" "${label}: kilit alındı (ret kilit SONRASI; erken kapı geçmişti)"
    assert_contains "$out" "deploy REDDEDİLDİ (${d}): releases/" "${label}: ileti alanı ve releases/'i söyler"
    assert_eq "$(ident_n ROOT git "")" "0" "${label}: git clone çağrılmadı"
    assert_eq "$(ident_n ROOT mkdir "")" "0" "${label}: kök mkdir çağırmadı"
}
_mkrun e1.test
LOCK_FAKE_OWNERS="${WEB_ROOT}/e1.test/releases=web_e1_test"; _post_lock_refused "kilitte releases web sahipli oldu" e1.test; LOCK_FAKE_OWNERS=""
_mkrun e2.test
LOCK_REL_MODE=775; _post_lock_refused "kilitte releases 775 oldu" e2.test; LOCK_REL_MODE=""
_mkrun e3.test
LOCK_REL_MODE=750; _post_lock_refused "kilitte releases 750 (x yok) oldu" e3.test; LOCK_REL_MODE=""
_mkrun e4.test; : > "${WORK}/lock.log"
rc="$(_run e4.test)"
assert_eq "$rc" "0" "kontrol: kilitte değişiklik yok => deploy sürer"
assert_eq "$(grep -Fxc e4.test "${WORK}/lock.log")" "1" "kontrol: kilit bir kez alındı"
_mkrb e5.test
LOCK_FAKE_OWNERS="${WEB_ROOT}/e5.test/releases=web_e5_test"; : > "${WORK}/lock.log"
rc="$(_rb e5.test)"; LOCK_FAKE_OWNERS=""
assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "kilitte releases web sahipli oldu: rollback reddedildi"
assert_eq "$(grep -Fxc e5.test "${WORK}/lock.log")" "1" "rollback: kilit alındı (ret kilit SONRASI)"
assert_contains "$(cat "${WORK}/.cikti")" "rollback REDDEDİLDİ (e5.test): releases/" "rollback: ileti"
assert_eq "$(cat "$CALLS")" "" "rollback: bağ anahtarlama çağrılmadı"
assert_eq "$(readlink "${WEB_ROOT}/e5.test/public_html")" "releases/${RID2}/public" "rollback: public_html bağı değişmedi"

command rm -rf "$WORK"
test_summary
