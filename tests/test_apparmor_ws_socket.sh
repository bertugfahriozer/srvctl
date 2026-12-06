#!/bin/bash
# AppArmor: pano WebSocket daemon'unun Unix soketi kuralı kilidi (SEC-WS-02).
#
# NEDEN VAR: daemon (worker birimi, profil srvctl-<sname>-cli) soketi
# '<alan kökü>/shared/ws/board.sock' yoluna bind eder; nginx (www-data, domain
# grubunun üyesi) buraya bağlanır. CLI profilinde bu yol için yazma kuralı
# YOKTU ('{{WEB_ROOT}}/{{DOMAIN}}/** r' yalnız okur): bind (dosya oluşturma) reddedilir.
# Kural TEK dosya, glob'suz, 'rw'dir. FPM profili (web istekleri) bu yola
# YAZAMAMALI: kural orada yoksa, web kodu soketi silip yerine kendi soketini
# koyamaz. Hiçbir 'deny' bu allow'u ezmemeli (AppArmor'da deny her zaman kazanır).
#
# apparmor_parser ÇALIŞTIRMAZ (macOS'ta yok): kuralın VARLIĞINI, TAMLIĞINI ve
# KAPSAMINI kilitler; sözdizimi/uygulanış canlıda 'apparmor_parser -r' ve
# 'aa-exec' ile doğrulanır. Yalnız YORUM DIŞI satırlar sayılır; kural 'audit/allow/deny/owner/file'
# önekleri atılıp '{a,b}' kümeleri açılarak eşlenir (düz bash glob bunları kaçırır).
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "${REPO_ROOT}/tests/lib.sh"

PROFILE_TPL="${REPO_ROOT}/templates/apparmor/profile.tpl"
PROFILE_CLI_TPL="${REPO_ROOT}/templates/apparmor/profile-cli.tpl"
SOCK='{{WEB_ROOT}}/{{DOMAIN}}/shared/ws/board.sock'

# Yorum ve boş satırları at; girdi METİN (fixture'lanabilir).
_aa_rules_only() {
    printf '%s\n' "$1" | grep -vE '^[[:space:]]*(#|$)'
}

# Yolu TAM eşleşen kuralın izin harfleri (ör. 'rw'); yoksa boş.
_aa_perm_for() {
    local rules="$1" path="$2" line first second
    while IFS= read -r line; do
        read -r first second _ <<< "$line"
        if [[ "$first" == "$path" ]]; then
            printf '%s' "${second%,}"
            return 0
        fi
    done <<< "$rules"
    return 0
}

# Yolu TAM eşleşen kural sayısı.
_aa_rule_count() {
    local rules="$1" path="$2" line first n=0
    while IFS= read -r line; do
        read -r first _ <<< "$line"
        [[ "$first" == "$path" ]] && n=$((n + 1))
    done <<< "$rules"
    printf '%s' "$n"
}

# '{a,b}' kümelerini açar (eval yok: en içteki virgüllü küme tekrar tekrar). Virgülsüz '{{TOKEN}}'
# aynen kalır. Bash glob'u süslü parantez bilmez: açmadan '{ws,zz}' gibi bir desen yolu kaçırır.
_aa_brace_expand() {
    local re='^(.*)\{([^{}]*,[^{}]*)\}(.*)$' pre alts post alt
    if [[ "$1" =~ $re ]]; then
        pre="${BASH_REMATCH[1]}"; alts="${BASH_REMATCH[2]}"; post="${BASH_REMATCH[3]}"
        while IFS= read -r alt; do
            _aa_brace_expand "${pre}${alt}${post}"
        done <<< "${alts//,/$'\n'}"
    else
        printf '%s\n' "$1"
    fi
}

# Kural satırını çözer: audit/allow/owner/file önekleri atılır, 'deny' R_DENY=1 yapar; R_PAT yol
# deseni, R_PERM virgülsüz izin. Yol kuralı değilse (network, capability, ...) 1 döner.
_aa_parse_rule() {
    local rest="$1" re='^[[:space:]]*(audit|allow|deny|owner|file)[[:space:]]+(.*)$'
    R_DENY=0
    while [[ "$rest" =~ $re ]]; do
        [[ "${BASH_REMATCH[1]}" == deny ]] && R_DENY=1
        rest="${BASH_REMATCH[2]}"
    done
    read -r R_PAT R_PERM _ <<< "$rest"
    R_PERM="${R_PERM%,}"
    [[ "$R_PAT" == /* || "$R_PAT" == '{{'* ]]
}

# Desenin açılmış alternatiflerinden biri yolu kapsıyor mu? Bash glob '*' ve '**' ikisi de '/' eşler:
# AppArmor'dan geniş okur, yani yanlış pozitife meyleder, kaçırmaz (güvenli yön).
_aa_pat_covers() {
    local path="$1" p
    while IFS= read -r p; do
        # shellcheck disable=SC2053
        [[ "$path" == $p ]] && return 0
    done <<< "$(_aa_brace_expand "$2")"
    return 1
}

# Yazma ('w'/'a') veren ALLOW kurallarından yolu KAPSAYANLAR.
_aa_write_rules_matching() {
    local rules="$1" path="$2" line
    while IFS= read -r line; do
        _aa_parse_rule "$line" && [[ $R_DENY -eq 0 && "$R_PERM" == *[wa]* ]] || continue
        _aa_pat_covers "$path" "$R_PAT" && printf '%s\n' "$R_PAT"
    done <<< "$rules"
}

# Yolu KAPSAYAN 'deny' kuralları (r/w içerenler; yalnız 'x' denyleri gölgeleme yapmaz).
_aa_deny_rules_matching() {
    local rules="$1" path="$2" line
    while IFS= read -r line; do
        _aa_parse_rule "$line" && [[ $R_DENY -eq 1 && "$R_PERM" == *[wr]* ]] || continue
        _aa_pat_covers "$path" "$R_PAT" && printf '%s\n' "$R_PAT"
    done <<< "$rules"
}

# ═══════════════════════════════════════════════════════════════
# Kendi kendini doğrulama (sentetik fixture)
# ═══════════════════════════════════════════════════════════════
echo "== Kendi kendini doğrulama (sentetik fixture) =="

fx_ok="  ${SOCK} rw,"
assert_eq "$(_aa_perm_for "$(_aa_rules_only "$fx_ok")" "$SOCK")" "rw" "dedektör: 'rw' kuralını okuyor"

fx_comment="  # ${SOCK} rw,"
assert_eq "$(_aa_perm_for "$(_aa_rules_only "$fx_comment")" "$SOCK")" "" "dedektör: YORUM satırındaki kuralı saymıyor"

fx_x="  ${SOCK} rwx,"
assert_eq "$(_aa_perm_for "$(_aa_rules_only "$fx_x")" "$SOCK")" "rwx" "dedektör: 'x' eklenmiş kuralı farklı okuyor (yakalanır)"

fx_dup="  ${SOCK} rw,
  ${SOCK} rw,"
assert_eq "$(_aa_rule_count "$(_aa_rules_only "$fx_dup")" "$SOCK")" "2" "dedektör: çift tanımı sayıyor"

fx_broad="  {{WEB_ROOT}}/{{DOMAIN}}/shared/** rwk,"
assert_eq "$(_aa_write_rules_matching "$(_aa_rules_only "$fx_broad")" "$SOCK")" "{{WEB_ROOT}}/{{DOMAIN}}/shared/**" \
    "yazma-kapsama dedektörü: 'shared/**' geniş kuralını yakalıyor"

fx_dir="  {{WEB_ROOT}}/{{DOMAIN}}/shared/ws/** rw,"
assert_eq "$(_aa_write_rules_matching "$(_aa_rules_only "$fx_dir")" "$SOCK")" "{{WEB_ROOT}}/{{DOMAIN}}/shared/ws/**" \
    "yazma-kapsama dedektörü: 'shared/ws/**' kuralını yakalıyor"

fx_legit="  {{WEB_ROOT}}/{{DOMAIN}}/** r,
  {{WEB_ROOT}}/{{DOMAIN}}/shared/writable/** rwk,
  {{WEB_ROOT}}/{{DOMAIN}}/shared/media/** rwk,
  /run/php/php8.3-fpm-x.sock rw,"
assert_eq "$(_aa_write_rules_matching "$(_aa_rules_only "$fx_legit")" "$SOCK")" "" \
    "yazma-kapsama dedektörü: meşru FPM kurallarında YANLIŞ POZİTİF üretmiyor"

fx_deny="  deny {{WEB_ROOT}}/{{DOMAIN}}/shared/** w,"
assert_eq "$(_aa_deny_rules_matching "$(_aa_rules_only "$fx_deny")" "$SOCK")" "{{WEB_ROOT}}/{{DOMAIN}}/shared/**" \
    "deny dedektörü: allow'u ezen 'deny' kuralını yakalıyor"

fx_deny_ok="  deny /home/** rwx,
  audit deny /usr/bin/{bash,curl} x,
  deny /etc/shadow r,"
assert_eq "$(_aa_deny_rules_matching "$(_aa_rules_only "$fx_deny_ok")" "$SOCK")" "" \
    "deny dedektörü: ilgisiz deny kurallarında YANLIŞ POZİTİF üretmiyor"

assert_eq "$(_aa_brace_expand '{{WEB_ROOT}}/{a,b}/{c,d}')" \
    "$(printf '%s\n' '{{WEB_ROOT}}/a/c' '{{WEB_ROOT}}/b/c' '{{WEB_ROOT}}/a/d' '{{WEB_ROOT}}/b/d')" \
    "süslü parantez açıcı: iki küme = 4 yol, '{{TOKEN}}' dokunulmadan kalıyor"

fx_deny_brace="  deny {{WEB_ROOT}}/{{DOMAIN}}/shared/{ws,zz}/** w,"
assert_eq "$(_aa_deny_rules_matching "$(_aa_rules_only "$fx_deny_brace")" "$SOCK")" "{{WEB_ROOT}}/{{DOMAIN}}/shared/{ws,zz}/**" \
    "deny dedektörü: '{ws,zz}' süslü parantez kümesini açıp yakalıyor"

fx_deny_owner="  deny owner {{WEB_ROOT}}/{{DOMAIN}}/shared/ws/board.sock w,"
assert_eq "$(_aa_deny_rules_matching "$(_aa_rules_only "$fx_deny_owner")" "$SOCK")" "$SOCK" \
    "deny dedektörü: 'deny owner' önekli kuralı yakalıyor"

fx_deny_file="  audit deny file {{WEB_ROOT}}/{{DOMAIN}}/shared/ws/board.sock rw,"
assert_eq "$(_aa_deny_rules_matching "$(_aa_rules_only "$fx_deny_file")" "$SOCK")" "$SOCK" \
    "deny dedektörü: 'audit deny file' önekli kuralı yakalıyor"

fx_deny_brace_ok="  deny {{WEB_ROOT}}/{{DOMAIN}}/shared/{zz,yy}/** w,"
assert_eq "$(_aa_deny_rules_matching "$(_aa_rules_only "$fx_deny_brace_ok")" "$SOCK")" "" \
    "deny dedektörü: soketi kapsamayan süslü parantez kümesinde YANLIŞ POZİTİF üretmiyor"

fx_owner_glob="  owner {{WEB_ROOT}}/{{DOMAIN}}/shared/{ws,zz}/* rw,"
assert_eq "$(_aa_write_rules_matching "$(_aa_rules_only "$fx_owner_glob")" "$SOCK")" "{{WEB_ROOT}}/{{DOMAIN}}/shared/{ws,zz}/*" \
    "yazma-kapsama dedektörü: 'owner' önekli ve süslü parantezli glob kuralını yakalıyor"

# ═══════════════════════════════════════════════════════════════
# Gerçek profil şablonları
# ═══════════════════════════════════════════════════════════════
echo ""
echo "== Gerçek templates/apparmor/profile-cli.tpl (worker) denetimi =="

if [[ ! -f "$PROFILE_CLI_TPL" || ! -f "$PROFILE_TPL" ]]; then
    assert_eq "eksik" "var" "templates/apparmor/profile*.tpl bulunamadı"
    test_summary
    exit $?
fi

cli_rules="$(_aa_rules_only "$(cat "$PROFILE_CLI_TPL")")"
assert_eq "$(_aa_perm_for "$cli_rules" "$SOCK")" "rw" "profile-cli.tpl: soket yolu için TAM 'rw' kuralı var (x/m/l/k yok)"
assert_eq "$(_aa_rule_count "$cli_rules" "$SOCK")" "1" "profile-cli.tpl: soket kuralı tam 1 kez tanımlı"
assert_contains "$cli_rules" "network unix stream," "profile-cli.tpl: 'network unix stream,' mevcut (bind/listen/accept)"
assert_eq "$(_aa_deny_rules_matching "$cli_rules" "$SOCK")" "" "profile-cli.tpl: soket yolunu ezen bir 'deny' (r/w) yok"
# Kural kapsamı genişlemedi: soketi kapsayan yazma kuralları YALNIZ tek-dosya kuralı.
assert_eq "$(_aa_write_rules_matching "$cli_rules" "$SOCK")" "$SOCK" "profile-cli.tpl: soketi kapsayan tek yazma kuralı kendisi (glob kuralı sızmadı)"

echo ""
echo "== Gerçek templates/apparmor/profile.tpl (FPM / web istekleri) denetimi =="

fpm_rules="$(_aa_rules_only "$(cat "$PROFILE_TPL")")"
assert_eq "$(_aa_write_rules_matching "$fpm_rules" "$SOCK")" "" "profile.tpl: FPM profilinde soket yolunu kapsayan YAZMA kuralı yok"
assert_not_contains "$fpm_rules" "shared/ws" "profile.tpl: 'shared/ws' yoluna hiç kural yok"
assert_not_contains "$fpm_rules" "board.sock" "profile.tpl: 'board.sock' adına hiç kural yok"

test_summary
