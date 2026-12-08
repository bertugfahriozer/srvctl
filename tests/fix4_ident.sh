# shellcheck shell=bash
# fix4 kimlik izleyici (test_fix4_* dosyaları source eder; kendi başına koşmaz).
# Kök (varsayılan) ile 'runuser' altındaki web kullanıcısını (W) ayırır: PATH başına taklit dış komutlar
# koyar, her çağrıyı $IDENT_LOG'a "KİMLİK|komut|argümanlar" yazar; W kimliği kök-yalnız dizine
# ($ROOTONLY_DIR) yazamaz/oradan bağ üzerinden okuyamaz (EPERM taklidi), sonra gerçek komutu çalıştırır.
# SWAP_ON/SWAP_PATH/SWAP_TO: ilgili komut ilk çalışmadan hemen önce SWAP_PATH'i SWAP_TO'ya sembolik bağ yapar
# (denetim ile kullanım arasındaki yarış taklidi).
# Önkoşul: WORK tanımlı (fiziksel yol). Çağıran: ident_setup

ident_setup() {
    IDENT_LOG="${WORK}/ident.log"
    IDENT_STUBS="${WORK}/stubs"
    ROOTONLY_DIR="${WORK}/rootonly"
    mkdir -p "$IDENT_STUBS" "$ROOTONLY_DIR"
    ROOTONLY_DIR="$(cd "$ROOTONLY_DIR" && pwd -P)"
    export IDENT_LOG IDENT_STUBS ROOTONLY_DIR
    : > "$IDENT_LOG"
    cat > "${IDENT_STUBS}/_ortak" <<'EOF'
_id="${FAKE_IDENT:-ROOT}"
_log() { printf '%s|%s|%s\n' "$_id" "$1" "${*:2}" >> "$IDENT_LOG"; }
_pdir() { local d; d="$(dirname -- "$1")"; while [[ ! -d "$d" ]]; do d="$(dirname -- "$d")"; done; (cd "$d" && pwd -P); }
_ro() { [[ "$1" == "$ROOTONLY_DIR" || "$1" == "$ROOTONLY_DIR"/* ]]; }
_blk_dir() { [[ "$_id" == W ]] || return 1; _ro "$(_pdir "$1")"; }
_blk_target() {
    [[ "$_id" == W ]] || return 1
    local r
    if [[ -L "$1" ]]; then
        r="$(readlink -f -- "$1" 2>/dev/null)" || r=""
        [[ -n "$r" ]] || r="$(_pdir "$1")"
    elif [[ -d "$1" ]]; then
        r="$(cd "$1" && pwd -P)"
    else
        r="$(_pdir "$1")/$(basename -- "$1")"
    fi
    _ro "$r"
}
_deny() { echo "$1: EPERM (W kimliği kök-yalnız yola erişemez): $2" >&2; exit 1; }
_swap() {
    [[ "${SWAP_ON:-}" == "$1" && -n "${SWAP_PATH:-}" && ! -e "${IDENT_STUBS}/.swapped" ]] || return 0
    : > "${IDENT_STUBS}/.swapped"
    /bin/rm -rf -- "$SWAP_PATH"
    /bin/ln -s "$SWAP_TO" "$SWAP_PATH"
}
_g_dir() { local a; for a in "$@"; do [[ "$a" == /* ]] && _blk_dir "$a" && _deny "$_c" "$a"; done; return 0; }
_g_target() { local a; for a in "$@"; do [[ "$a" == /* ]] && _blk_target "$a" && _deny "$_c" "$a"; done; return 0; }
_g_ln() { local last="${!#}"; [[ "$last" == /* ]] && _blk_dir "$last" && _deny ln "$last"; return 0; }
_g_cp() {
    local last="${!#}" a nofollow=0
    for a in "$@"; do [[ "$a" == -*P* || "$a" == -*a* ]] && nofollow=1; done
    if (( nofollow == 0 )); then
        for a in "$@"; do [[ "$a" == /* && "$a" != "$last" && -L "$a" ]] && _blk_target "$a" && _deny cp "$a"; done
    fi
    [[ "$last" == /* ]] && _blk_target "$last" && _deny cp "$last"
    return 0
}
EOF
    local c real guard
    for c in rm mv mkdir mktemp ln cp touch chmod; do
        real="$(command -v "$c")"
        case "$c" in
            ln)          guard='_g_ln "$@"' ;;
            cp)          guard='_g_cp "$@"' ;;
            touch|chmod) guard='_g_target "$@"' ;;
            *)           guard='_g_dir "$@"' ;;
        esac
        {
            echo '#!/bin/bash'
            # shellcheck disable=SC2016  # betik METNİ çalışırken genişler
            echo '. "${IDENT_STUBS}/_ortak"'
            echo "_c=$c"
            echo "_log $c \"\$@\""
            echo "_swap $c"
            echo "$guard"
            echo "exec \"$real\" \"\$@\""
        } > "${IDENT_STUBS}/${c}"
    done
    cat > "${IDENT_STUBS}/chown" <<'EOF'
#!/bin/bash
. "${IDENT_STUBS}/_ortak"
_log chown "$@"
exit 0
EOF
    cat > "${IDENT_STUBS}/chgrp" <<'EOF'
#!/bin/bash
. "${IDENT_STUBS}/_ortak"
_log chgrp "$@"
exit 0
EOF
    cat > "${IDENT_STUBS}/runuser" <<'EOF'
#!/bin/bash
. "${IDENT_STUBS}/_ortak"
[[ "${1:-}" == "-u" && "${3:-}" == "--" ]] || { echo "runuser taklidi: beklenmeyen argüman: $*" >&2; exit 2; }
u="$2"; shift 3
_log runuser "-u $u -- $*"
_id=W; _c=runuser
_g_dir "$@"
FAKE_IDENT=W exec "$@"
EOF
    cat > "${IDENT_STUBS}/git" <<'EOF'
#!/bin/bash
. "${IDENT_STUBS}/_ortak"
_log git "$@"
[[ "${1:-}" == clone ]] || exit 0
dest="${!#}"
/bin/mkdir -p "${dest}/.git" "${dest}/public" "${dest}/writable/cache"
: > "${dest}/spark"
: > "${dest}/.git/config"
: > "${dest}/public/index.php"
: > "${dest}/writable/cache/x.txt"
EOF
    for c in rm mv mkdir mktemp ln cp touch chmod chown chgrp runuser git; do
        /bin/chmod +x "${IDENT_STUBS}/${c}"
    done
    export PATH="${IDENT_STUBS}:${PATH}"
    unset SWAP_ON SWAP_PATH SWAP_TO
}

ident_reset() {
    /bin/rm -f "${IDENT_STUBS}/.swapped"
    : > "$IDENT_LOG"
    unset SWAP_ON SWAP_PATH SWAP_TO
}

# ident_n <kimlik> <komut> [argümanda geçen metin] => eşleşen çağrı sayısı
ident_n() {
    local n=0 l
    while IFS= read -r l; do
        [[ "$l" == "$1|$2|"*"${3:-}"* ]] && n=$((n + 1))
    done < "$IDENT_LOG"
    echo "$n"
}

# ident_line <kimlik> <komut> <metin> => ilk eşleşen satır no (yoksa 0)
ident_line() {
    local i=0 l
    while IFS= read -r l; do
        i=$((i + 1))
        [[ "$l" == "$1|$2|"*"$3"* ]] && { echo "$i"; return 0; }
    done < "$IDENT_LOG"
    echo 0
}

# Dizin altındaki öğe sayısı (kök-yalnız dizinin dokunulmadığını doğrulamak için)
tree_count() { find "$1" -mindepth 1 | wc -l | tr -d ' '; }
