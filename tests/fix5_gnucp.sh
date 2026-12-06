# shellcheck shell=bash
# fix5: macOS'un BSD cp'si '--remove-destination' ve '-T' bilmez (Linux'ta GNU cp). Bu sarmalayıcı GNU anlamını taklit eder
# (yalnız tek dosya kopyası): -T yoksa ve hedef dizinse (bağ izlenerek) kopya DEST/<kaynak adı> olur; --remove-destination
# o SON yolu önce siler (bağsa bağı); -T hedef dizini içine kopya sayılmaz, hedef dizinse (gerçek) hata verir.
# Test dosyaları source eder; ident_setup'tan sonra çalışmalıdır (cp taklidi PATH'te kalır, 'command cp' ona gider).
cp() {
    local a rd=0 tt=0 dest="${!#}" src=""
    local -a args=()
    for a in "$@"; do
        case "$a" in
            --remove-destination) rd=1 ;;
            -T) tt=1 ;;
            *) args+=("$a") ;;
        esac
    done
    if (( ! rd && ! tt )); then command cp "${args[@]}"; return; fi
    for a in "${args[@]}"; do
        [[ "$a" == -* || "$a" == "$dest" ]] || { src="$a"; break; }
    done
    if (( tt )); then
        if [[ -d "$dest" ]] && { [[ ! -L "$dest" ]] || (( ! rd )); }; then
            echo "cp: cannot overwrite directory '${dest}' with non-directory" >&2
            return 1
        fi
    elif [[ -d "$dest" ]]; then
        dest="${dest}/$(basename "$src")"
    fi
    if (( rd )) && [[ -e "$dest" || -L "$dest" ]]; then /bin/rm -f -- "$dest"; fi
    command cp -P "$src" "$dest"
}
