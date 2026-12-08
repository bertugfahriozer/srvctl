#!/bin/bash
# harden-fs --apply / --revert alanın DEPLOY KİLİDİNİ (deploy.sh:_deploy_lock) alır: süren deploy (ya da aynı kilidi tutan cron işi)
# varken sahiplik değişmez. Kuru kip kilit almaz. Kilit tutuluyorsa BEKLEMEZ: deploy ile aynı iletiyle reddedilir.
#  A  taklit kilit: çağrı durum değişikliğinden ÖNCE; ret => kayıt/işaret/durum dizini/chown/chmod/runuser yok; dry kilit almaz;
#     '--all' her alanı kendi kilidiyle işler (yalnız kilitli alan başarısız sayılır)
#  B  GERÇEK deploy kilidi (flock, deploy ile aynı dosya): tutulurken apply/revert RED, dry geçer, bırakınca geçer;
#     harden-fs kilidi tutarken deploy REDDEDİLİR (iki yön)
#  C  'flock' komutu yok: _deploy_lock kilitsiz uyarıp geçer, harden-fs geçmez; apply/revert açık iletiyle durur, _deploy_lock'a gidilmez
# Kök yok: kimlik ayrımı tests/fix4_ident.sh (chown/runuser PATH taklidi, yalnız KAYDEDİLİR).
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SRVCTL_RATE_PROFILES="${REPO_ROOT}/conf/rate-profiles.conf"
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/hflock.XXXXXX")"
WORK="$(cd "$WORK" && pwd -P)"
export WORK
trap 'command rm -rf "$WORK"' EXIT
export WEB_ROOT="${WORK}/www"
export SRVCTL_STATE_DIR="${WORK}/state"
export SRVCTL_MOUNTINFO="${WORK}/mountinfo"
export SRVCTL_LOCK_DIR="${WORK}/locks"
mkdir -p "$WEB_ROOT" "$SRVCTL_STATE_DIR"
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
ident_setup

LOCKLOG="${WORK}/lock.log"; : > "$LOCKLOG"
LOCK_BUSY=""
# Kilit taklidi: çağrıldığı ANDAKİ durumu kaydeder (kayıt var mı, chown sayısı); LOCK_BUSY'deki alanlar için deploy iletisiyle düşer.
# shellcheck disable=SC2329
_deploy_lock() {
    printf '%s|rec=%s|chown=%s\n' "$1" "$([[ -e "${SRVCTL_STATE_DIR}/$1/fs-before" ]] && echo var || echo yok)" "$(ident_n ROOT chown "${WEB_ROOT}/$1")" >> "$LOCKLOG"
    case " ${LOCK_BUSY} " in *" $1 "*) error "Bu domain için bir deploy zaten çalışıyor: $1" ;; esac
}
# A bölümünde 'flock' varlığı taklit edilir (macOS'ta yok); C bölümü yokluğu, B bölümü gerçeğini sınar.
# shellcheck disable=SC2329
flock() { :; }
_mkdom() { # alan => alan iskeleti (alan dizini kök-yalnız, web yaprakları + chroot dizinleri)
    local d="${WEB_ROOT}/$1"
    mkdir -p "$d"/{public_html,private/writable,logs,tmp,sessions,releases,dev,etc,lib,lib64,usr}
    mkdir -p "$d"/shared/writable/{cache,logs,session,uploads}
    : > "$d/shared/.env"; printf 'x\n' > "$d/.credentials"; printf 'FRAMEWORK=ci4\n' > "$d/.srvctl-meta"
    command chmod 751 "$d"; command chmod 750 "$d/releases"
}
_untouched() { # etiket alan => ret sonrası: durum dizini yok, işaret yok, alan ağacına chown/chmod/runuser yok
    local label="$1" d="$2"
    assert_eq "$([[ -e "${SRVCTL_STATE_DIR}/${d}" ]] && echo var || echo yok)" "yok" "${label}: durum dizini oluşturulmadı (kayıt/işaret yok)"
    assert_eq "$(ident_n ROOT chown "${WEB_ROOT}/${d}")" "0" "${label}: alan ağacına chown yok"
    assert_eq "$(ident_n ROOT chmod "${WEB_ROOT}/${d}")" "0" "${label}: alan ağacına chmod yok"
    assert_eq "$(ident_n ROOT runuser "")" "0" "${label}: web kimliğiyle işlem yok"
    assert_eq "$(_stat_mode "${WEB_ROOT}/${d}/releases")" "750" "${label}: releases modu değişmedi"
}

echo "== A harden-fs --apply: kilit durum değişikliğinden ÖNCE alınır =="
_mkdom ok1.test; ident_reset; : > "$LOCKLOG"
( _harden_fs_apply ok1.test ) > "${WORK}/.cikti" 2>&1; rc=$?
assert_eq "$rc" "0" "kilit serbest: --apply başarılı"
assert_eq "$(cat "$LOCKLOG")" "ok1.test|rec=yok|chown=0" "kilit TEK kez, kayıt yazılmadan ve chown'dan ÖNCE alındı"
assert_eq "$([[ -f "${SRVCTL_STATE_DIR}/ok1.test/hardened" ]] && echo var || echo yok)" "var" "hardened işareti yazıldı"

echo "== A harden-fs --apply: kilit TUTULUYOR => reddedilir, hiçbir şey değişmez =="
_mkdom busy1.test; ident_reset; : > "$LOCKLOG"; LOCK_BUSY="busy1.test"
( _harden_fs_apply busy1.test ) > "${WORK}/.cikti" 2>&1; rc=$?
assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "--apply sıfır olmayan çıkış"
assert_contains "$(cat "${WORK}/.cikti")" "Bu domain için bir deploy zaten çalışıyor: busy1.test" "deploy ile AYNI ileti"
assert_not_contains "$(cat "${WORK}/.cikti")" "harden-fs uygulandı" "başarı iletisi yok"
_untouched "apply/kilitli" busy1.test

echo "== A harden-fs --revert: kilit alınır; TUTULUYORSA reddedilir, kayıt korunur =="
mkdir -p "${SRVCTL_STATE_DIR}/rv1.test"; _mkdom rv1.test
rec="${SRVCTL_STATE_DIR}/rv1.test/fs-before"
printf '%s root 751\n%s/releases web_rv1_test 750\n' "${WEB_ROOT}/rv1.test" "${WEB_ROOT}/rv1.test" > "$rec"
ident_reset; : > "$LOCKLOG"; LOCK_BUSY="rv1.test"
( _harden_fs_revert rv1.test ) > "${WORK}/.cikti" 2>&1; rc=$?
assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "--revert sıfır olmayan çıkış"
assert_contains "$(cat "${WORK}/.cikti")" "Bu domain için bir deploy zaten çalışıyor: rv1.test" "deploy ile AYNI ileti"
assert_eq "$(grep -c . "$rec" | tr -d ' ')" "2" "geri alma kaydı korundu"
assert_eq "$(ident_n ROOT chown "${WEB_ROOT}/rv1.test")" "0" "revert/kilitli: alan ağacına chown yok"
assert_eq "$(ident_n ROOT chmod "${WEB_ROOT}/rv1.test")" "0" "revert/kilitli: alan ağacına chmod yok"
assert_eq "$(_stat_mode "${WEB_ROOT}/rv1.test/releases")" "750" "revert/kilitli: releases modu değişmedi"
assert_eq "$(cat "$LOCKLOG")" "rv1.test|rec=var|chown=0" "revert: kilit chown'dan ÖNCE tek kez alındı"
LOCK_BUSY=""; ident_reset; : > "$LOCKLOG"
( _harden_fs_revert rv1.test ) > "${WORK}/.cikti" 2>&1; rc=$?
assert_eq "$rc" "0" "kilit serbest: --revert başarılı"
assert_eq "$(grep -c "^rv1.test|" "$LOCKLOG" | tr -d ' ')" "1" "kilit serbest: revert kilidi bir kez aldı"

echo "== A kuru kip kilit ALMAZ =="
_mkdom dry1.test; : > "$LOCKLOG"; LOCK_BUSY="dry1.test"
out="$(_harden_fs_dry dry1.test 2>&1)"; rc=$?
assert_eq "$rc" "0" "kilitli alanda kuru kip başarılı"
assert_contains "$out" "dry1.test (dry-run" "kuru çıktı yazıldı"
assert_eq "$(cat "$LOCKLOG")" "" "kuru kip _deploy_lock çağırmadı"
out="$(_security_harden_fs dry1.test 2>&1)"; rc=$?
assert_eq "$rc" "0" "dağıtıcı kuru kip (varsayılan) kilitli alanda başarılı"
assert_eq "$(cat "$LOCKLOG")" "" "dağıtıcı kuru kip _deploy_lock çağırmadı"
LOCK_BUSY=""

echo "== A --all --apply: her alan KENDİ kilidiyle; yalnız kilitli alan başarısız =="
WEB_ROOT="${WORK}/www_all"; export WEB_ROOT; mkdir -p "$WEB_ROOT"
_mkdom all1.test; _mkdom all2.test; _mkdom all3.test
ident_reset; : > "$LOCKLOG"; LOCK_BUSY="all2.test"
out="$(_security_harden_fs --all --apply 2>&1)"; rc=$?
assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "--all: kilitli alan varken sıfır olmayan çıkış"
assert_contains "$out" "harden-fs TAMAMLANAMADI: 1/3 domain başarısız: all2.test" "yalnız kilitli alan başarısız listelendi"
assert_eq "$(grep -c '|rec=yok|' "$LOCKLOG" | tr -d ' ')" "3" "üç alan da kendi kilidini sordu"
assert_eq "$([[ -f "${SRVCTL_STATE_DIR}/all1.test/hardened" && -f "${SRVCTL_STATE_DIR}/all3.test/hardened" ]] && echo var || echo yok)" "var" "kilitsiz iki alan sertleştirildi"
assert_eq "$([[ -e "${SRVCTL_STATE_DIR}/all2.test" ]] && echo var || echo yok)" "yok" "kilitli alana dokunulmadı"
LOCK_BUSY=""
WEB_ROOT="${WORK}/www"; export WEB_ROOT

echo "== C 'flock' YOK => --apply/--revert REDDEDİLİR (kilitsiz sürmez); _deploy_lock'a hiç gidilmez =="
mkdir -p "${WORK}/nof"           # PATH'te yalnız kimlik taklitleri + bu boş dizin: gerçek flock görünmez
_mkdom nof1.test; ident_reset; : > "$LOCKLOG"
# Kilit adımı geçilirse (gerileme) ilk durum değişikliğinde nöbetçi iletiyle çıkılır: kısıtlı PATH'te ileri gitmeye çalışıp takılmaz.
# shellcheck disable=SC2329
( unset -f flock; secure_dir() { echo "KİLİTSİZ DEVAM"; exit 77; }; PATH="${IDENT_STUBS}:${WORK}/nof" _harden_fs_apply nof1.test ) > "${WORK}/.cikti" 2>&1; rc=$?
assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "flock yok: --apply sıfır olmayan çıkış"
assert_not_contains "$(cat "${WORK}/.cikti")" "KİLİTSİZ DEVAM" "flock yok: kilit adımı geçilmedi (durum değişikliğine ulaşılmadı)"
assert_contains "$(cat "${WORK}/.cikti")" "harden-fs REDDEDİLDİ (nof1.test): 'flock' bulunamadı" "flock yok: açık ileti (alan adı + neden)"
assert_not_contains "$(cat "${WORK}/.cikti")" "harden-fs uygulandı" "flock yok: başarı iletisi yok"
assert_eq "$(cat "$LOCKLOG")" "" "flock yok: _deploy_lock çağrılmadı (kilitsiz uyarıp geçen yola düşülmedi)"
_untouched "apply/flock yok" nof1.test
mkdir -p "${SRVCTL_STATE_DIR}/nof2.test"; _mkdom nof2.test
rec="${SRVCTL_STATE_DIR}/nof2.test/fs-before"
printf '%s root 751\n%s/releases web_nof2_test 750\n' "${WEB_ROOT}/nof2.test" "${WEB_ROOT}/nof2.test" > "$rec"
ident_reset; : > "$LOCKLOG"
# shellcheck disable=SC2329
( unset -f flock; _fs_revert_gate() { echo "KİLİTSİZ DEVAM"; exit 77; }; PATH="${IDENT_STUBS}:${WORK}/nof" _harden_fs_revert nof2.test ) > "${WORK}/.cikti" 2>&1; rc=$?
assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "flock yok: --revert sıfır olmayan çıkış"
assert_not_contains "$(cat "${WORK}/.cikti")" "KİLİTSİZ DEVAM" "flock yok: revert kilit adımını geçmedi"
assert_contains "$(cat "${WORK}/.cikti")" "harden-fs REDDEDİLDİ (nof2.test): 'flock' bulunamadı" "flock yok: revert de açık iletiyle reddedildi"
assert_eq "$(grep -c . "$rec" | tr -d ' ')" "2" "flock yok: geri alma kaydı korundu"
assert_eq "$(cat "$LOCKLOG")" "" "flock yok: revert _deploy_lock'a gitmedi"
assert_eq "$(ident_n ROOT chown "${WEB_ROOT}/nof2.test")" "0" "flock yok: revert alan ağacına chown yapmadı"
assert_eq "$(_stat_mode "${WEB_ROOT}/nof2.test/releases")" "750" "flock yok: revert releases modunu değiştirmedi"
unset -f flock                   # B bölümü gerçek (ya da perl köprülü) flock ister

echo "== B GERÇEK deploy kilidi: deploy ile aynı dosya, BEKLEMEZ =="
FAKEBIN="${WORK}/fakebin"; mkdir -p "$FAKEBIN"
if command -v flock >/dev/null 2>&1; then
    have_flock=1
elif command -v perl >/dev/null 2>&1; then
    cat > "${FAKEBIN}/flock" <<'FLOCKEOF'
#!/usr/bin/env bash
# Test-amaçlı minimal flock(1): yalnız _deploy_lock'un kullandığı fd-modu ('flock -n <fd>'); perl flock() ile GERÇEK kilit.
if [[ "${1:-}" == "-n" && "${2:-}" =~ ^[0-9]+$ ]]; then
    exec perl -e 'use Fcntl qw(:flock); open(my $fh, "<&=" . $ARGV[0]) or exit 1; flock($fh, LOCK_EX | LOCK_NB) or exit 1; exit 0;' "$2"
fi
exit 0
FLOCKEOF
    /bin/chmod +x "${FAKEBIN}/flock"
    export PATH="${FAKEBIN}:${PATH}"
    have_flock=1
else
    have_flock=0
    echo "  UYARI: ne 'flock' ne 'perl' var — B bölümü bu host'ta ÇALIŞTIRILAMADI"
fi
if (( have_flock )); then
    # shellcheck disable=SC1091
    source "${REPO_ROOT}/lib/deploy.sh"   # gerçek _deploy_lock taklidin yerini alır
    _mkdom real1.test; D=real1.test
    _deploy_lock "$D"                      # bu kabuk (fd 9) kilidi TUTAR: süren deploy / cron işi
    ident_reset
    ( _harden_fs_apply "$D" ) > "${WORK}/.cikti" 2>&1; rc=$?
    assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "kilit tutulurken --apply reddedildi"
    assert_contains "$(cat "${WORK}/.cikti")" "Bu domain için bir deploy zaten çalışıyor: ${D}" "gerçek kilit: deploy ile AYNI ileti"
    _untouched "gerçek kilit/apply" "$D"
    ( _harden_fs_revert "$D" ) > "${WORK}/.cikti" 2>&1; rc=$?
    assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "kilit tutulurken --revert reddedildi"
    assert_contains "$(cat "${WORK}/.cikti")" "Bu domain için bir deploy zaten çalışıyor: ${D}" "gerçek kilit: revert de deploy ile AYNI iletiyle reddedildi"
    out="$(_harden_fs_dry "$D" 2>&1)"; rc=$?
    assert_eq "$rc" "0" "kilit tutulurken kuru kip başarılı"
    exec 9>&-                              # deploy bitti: kilit bırakıldı
    ( _harden_fs_apply "$D" ) > "${WORK}/.cikti" 2>&1; rc=$?
    assert_eq "$rc" "0" "kilit bırakılınca --apply başarılı"
    assert_eq "$([[ -f "${SRVCTL_STATE_DIR}/${D}/hardened" ]] && echo var || echo yok)" "var" "hardened işareti yazıldı"
    rc="$( _harden_fs_lock "$D"; ( _deploy_lock "$D" ) > "${WORK}/.cikti2" 2>&1; echo $? )"
    assert_eq "$([[ "$rc" != 0 ]] && echo red || echo gecti)" "red" "harden-fs kilidi tutarken deploy kilidi REDDEDİLİR"
    assert_contains "$(cat "${WORK}/.cikti2")" "Bu domain için bir deploy zaten çalışıyor: ${D}" "deploy tarafı da aynı kilidi görür"
    # bin/srvctl yalnız security.sh yükler: _deploy_lock tanımsızsa deploy.sh guard'lı source edilir; yüklenemezse alan DEĞİŞTİRİLMEZ
    out="$( unset -f _deploy_lock; SRVCTL_ROOT="$REPO_ROOT" _harden_fs_lock real1.test >/dev/null 2>&1; declare -F _deploy_lock >/dev/null && echo YUKLENDI )"
    assert_eq "$out" "YUKLENDI" "yükleyici: _deploy_lock yokken ${REPO_ROOT}/lib/deploy.sh source edilip kilit alınır"
    out="$( unset -f _deploy_lock; SRVCTL_ROOT="${WORK}/yok" _harden_fs_lock real1.test 2>&1; echo "rc=$?" )"
    assert_contains "$out" "deploy.sh yüklenemedi — harden-fs kilidi alınamıyor" "yükleyici: deploy.sh yoksa açık hata"
    assert_not_contains "$out" "rc=0" "yükleyici: deploy.sh yoksa sıfır olmayan çıkış (kilitsiz sürmez)"
fi

test_summary
