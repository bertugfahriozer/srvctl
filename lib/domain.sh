#!/bin/bash
# ═══════════════════════════════════════════════
#  domain.sh — Domain CRUD Operasyonları
#  Her domain için 12 güvenlik katmanı otomatik
# ═══════════════════════════════════════════════

# AppArmor profili yüklü mü? ('aa-status | grep -q' pipefail altında SIGPIPE
# yarışı verirdi: grep ilk eşleşmede çıkar, aa-status yazarken öldürülür →
# boru hattı 141 → yüklü profil "yok" sanılırdı.) Çıktı önce değişkene alınır.
# PREDİKAT: 0=yüklü, 1=yüklü değil/aa-status yok.
_domain_aa_profile_loaded() {
    command -v aa-status >/dev/null 2>&1 || return 1
    local out
    out=$(aa-status 2>/dev/null) || true
    grep -q -- "$1" <<< "$out"
}

# domconf.sh'ı talep üzerine yükler (CLAUDE.md cross-module deseni).
# _load_and_run yalnız TEK modül source ettiği için, guard'sız bir çağrı
# çalışma zamanında 'command not found' (exit 127) verirdi.
_domain_load_conf_lib() {
    if ! declare -F _domconf_reload >/dev/null 2>&1; then
        # shellcheck disable=SC1091
        source "${SRVCTL_ROOT}/lib/domconf.sh" || return 1
    fi
    # edge.sh (origin-lock / fm-up / tls-default): domconf'a bağlı; yoksa/yüklenemezse yalnız ilgili komutlar çalışmaz.
    if ! declare -F _edge_fmup_cmd >/dev/null 2>&1 && [[ -f "${SRVCTL_ROOT}/lib/edge.sh" ]]; then
        # shellcheck disable=SC1091
        source "${SRVCTL_ROOT}/lib/edge.sh" || return 1
    fi
    return 0
}

# FM destekli sürüme İLK self-update geçişi. Çalışan süreç FM ÖNCESİ selfupdate.sh'in BELLEKTEKİ gövdesini
# (_selfupdate_run) yürütür; dosyalar kopyalandıktan sonra o gövde "Şimdi 'srvctl domain repair --all'
# çalıştırılsın mı?" diye sorar ve yeni bu dosyayı source edip 'cmd_domain repair --all' çağırır. Bellekteki
# eski gövde DEĞİŞTİRİLEMEZ — bu yüzden geniş eylemi YENİ KOD üstlenir: _selfupdate_run çağrı zincirindeyken
# gelen 'repair' isteği GENİŞ repair'e DÖNÜŞMEZ; yalnız /_fm 403 kökü yolu (fm-root: kuru plan + ikinci onay)
# işletilir. Yeni selfupdate.sh hiçbir zaman 'repair' çağırmaz (yalnız fm-root), yani bu kol YALNIZ eski gövde
# için tetiklenir; operatörün elle yazdığı 'srvctl domain repair' zincirinde _selfupdate_run yoktur, etkilenmez.
# rc 0 = yönlendirildi (çağıran repair'e geçmesin), rc 1 = normal akış.
_domain_selfupdate_transition_redirect() {
    local _f _hit=false
    for _f in "${FUNCNAME[@]}"; do
        [[ "$_f" == "_selfupdate_run" ]] && _hit=true
    done
    $_hit || return 1
    warn "GEÇİŞ KORUMASI: self-update'in ESKİ (FM desteği öncesi) gövdesi geniş 'domain repair' istedi — ÇALIŞTIRILMADI."
    warn "Geniş repair (FPM/AppArmor, DB yetkisi+parola, Redis ACL) bu güncellemede otomatik YAPILMAZ."
    warn "Yalnız /_fm 403 kökü yolu sunulur; geniş onarım gerekirse bakım penceresinde elle: sudo srvctl domain repair <alan>|--all"
    # Bu onay/uyarı bloğu lib/selfupdate.sh'deki _selfupdate_offer_fm_root ile KASITLI kopyadır: bu işlev ESKİ, bellekte çalışan bir
    # self-update sürecinde koşar (eski core.sh yüklü) ve yalnız bu dosyaya güvenebilir; ortak bir yardımcı oraya ulaşamaz.
    # İki yüzün metni tests/test_domain_single_reload_wording.sh ve tests/test_fm_f9b_text.sh ile birlikte kilitlidir.
    info "/_fm 403 kökü durumu (KURU — hiçbir şey yazılmaz):"
    cmd_domain fm-root --all || true
    if confirm "Eksik /_fm 403 kökleri şimdi kurulsun mu ('srvctl domain fm-root --all --apply'; yalnız FM dosyaları; yazılacak iş varsa tek nginx -t + tek reload, yoksa ikisi de çalışmaz)?"; then
        cmd_domain fm-root --all --apply || warn "fm-root --apply tamamlanamadı — önce: sudo srvctl domain fm-auth <alan> status; kayıt dizini güvensizse ÖNCE root:root 0700 yapıp 'sudo srvctl domain fm-auth <alan> off' koşun (repair/fm-root alanı hiçbir koşulda açmaz — yalnız açık 'fm-auth <alan> on' açar); sonra tekrar: sudo srvctl domain fm-root --all --apply"
    else
        info "Atlandı. Unutmayın: sudo srvctl domain fm-root --all --apply"
    fi
    return 0
}

cmd_domain() {
    require_root
    case "${1:-help}" in
        add)       _domain_add "${@:2}" ;;
        remove)    _domain_remove "${@:2}" ;;
        list)      _domain_list ;;
        info)      _domain_info "${@:2}" ;;
        clone)     _domain_clone "${@:2}" ;;
        suspend)   _domain_suspend "${@:2}" ;;
        unsuspend) _domain_unsuspend "${@:2}" ;;
        php-switch) _domain_php_switch "${@:2}" ;;
        resources) _domain_resources "${@:2}" ;;
        reload)    _domain_load_conf_lib || error "domconf modülü yüklenemedi"; _domconf_reload "${@:2}" ;;
        ini)       _domain_load_conf_lib || error "domconf modülü yüklenemedi"; _domconf_edit_ini "${@:2}" ;;
        nginx)     _domain_load_conf_lib || error "domconf modülü yüklenemedi"; _domconf_edit_nginx "${@:2}" ;;
        fm-auth)   _domain_load_conf_lib || error "domconf modülü yüklenemedi"; _domconf_fm_auth "${@:2}" ;;
        fm-root)   _domain_load_conf_lib || error "domconf modülü yüklenemedi"; _domconf_fm_root_cmd "${@:2}" ;;
        nginx-audit) _domain_load_conf_lib || error "domconf modülü yüklenemedi"; _domconf_nginx_audit "${@:2}" ;;
        origin-lock) _domain_load_conf_lib || error "domconf/edge modülü yüklenemedi"; _edge_origin_lock_cmd "${@:2}" ;;
        fm-up)     _domain_load_conf_lib || error "domconf/edge modülü yüklenemedi"; _edge_fmup_cmd "${@:2}" ;;
        ws-proxy)  _domain_load_conf_lib || error "domconf/edge modülü yüklenemedi"; _edge_ws_cmd "${@:2}" ;;
        open-basedir) _domain_load_conf_lib || error "domconf modülü yüklenemedi"; _domconf_open_basedir "${@:2}" ;;
        staging)   _domain_staging "${@:2}" ;;
        migrate)    _domain_migrate "${@:2}" ;;
        rate-limit) _domain_rate_limit "${@:2}" ;;
        framework) _domain_framework "${@:2}" ;;
        repair)    _domain_selfupdate_transition_redirect && return 0; _domain_repair "${@:2}" ;;
        bootid-restore) _domain_bootid_restore ;;
        worker)    _domain_worker "${@:2}" ;;
        scheduler) _domain_scheduler "${@:2}" ;;
        *)
            # BİLİNMEYEN alt komut kullanımı basar AMA rc≠0 döner (eskiden 0: eski kurulu srvctl'de
            # olmayan bir komutu — ör. 'fm-root' — çağıran betik sahte başarı görüyordu). Yalnız açık yardım
            # istekleri (hiç alt komut / help / -h / --help) rc 0.
            local _usage_rc=1
            case "${1:-help}" in help|-h|--help) _usage_rc=0 ;; esac
            [[ "$_usage_rc" -eq 0 ]] || warn "Bilinmeyen domain alt komutu: ${1}"
            echo ""
            echo "  Kullanım: srvctl domain <komut>"
            echo ""
            echo "  Temel:"
            echo "    add <domain> [--php=8.3] [--framework=ci4|laravel|symfony]"
            echo "        [--resources=micro|standard|ecommerce|heavy] [--redis-queue]"
            echo "                                     Yeni domain ekle (framework varsayılan: ci4,"
            echo "                                     kaynak profili varsayılan: standard)"
            echo "                                     --redis-queue: Laravel Redis kuyruk sürücüsü/"
            echo "                                     Horizon için EVAL/Lua scripting'i AÇIKÇA iste"
            echo "                                     (varsayılan HER ZAMAN kapalı — Redis 7+ olsa"
            echo "                                     BİLE bu bayrak olmadan açılmaz; yalnız Redis 7+"
            echo "                                     VE bu bayrakla onaylanır, bkz. çıktıdaki uyarı)"
            echo "    remove <domain>                 Domain kaldır"
            echo "    list                            Tüm domain'leri listele"
            echo "    info <domain> [--show-secrets]  Domain bilgisi (parolalar varsayılan gizli)"
            echo ""
            echo "  Operasyonel:"
            echo "    clone <kaynak> <hedef> [--skip-custom-d]"
            echo "                                     Domain klonla (DB + dosya). Kaynağın 00-custom.conf'u"
            echo "                                     izin listesine uymuyorsa klon DURUR; --skip-custom-d"
            echo "                                     custom.d'yi AÇIKÇA atlar (FM dosyaları hiç kopyalanmaz)"
            echo "    suspend <domain>                Bakım moduna al"
            echo "    unsuspend <domain>              Bakım modundan çıkar"
            echo "    php-switch <domain> <versiyon>  PHP versiyonu değiştir"
            echo "    resources <domain> [--memory=2G] [--cpu=200%] [--io=100] [--reset] [--show]"
            echo "                                     Kaynak limitleri (cgroups v2). --memory verilen"
            echo "                                     değeri TAVAN (MemoryMax) tutar; MemoryHigh ve"
            echo "                                     MemorySwapMax ondan türetilir (throttle payı"
            echo "                                     korunur). --reset bellek üçlüsünü + TasksMax'ı"
            echo "                                     kaynak profiline döndürür (CPU/IO korunur)."
            echo "    reload <domain>|--all [--fpm|--nginx]"
            echo "                                     PHP-FPM + nginx reload. Domainin GERÇEKTEN"
            echo "                                     kullandığı unit'i kendi bulur (izole FPM'de"
            echo "                                     'systemctl reload php<ver>-fpm' sessizce hiçbir"
            echo "                                     şey yapmaz). --all hatada durmaz, sonda özetler."
            echo "    ini <domain> [--show] [--file <yol>] [--force]"
            echo "                                     Domaine özel PHP ayarları (/etc/srvctl/php.d/)."
            echo "                                     Pool'a php_admin_value olarak enjekte edilir;"
            echo "                                     'repair'/'php-switch' EZMEZ. İzolasyonu delen"
            echo "                                     anahtarlar --force ister. \$EDITOR için 'sudo -E'."
            echo "    open-basedir <domain>|--all <on|off> [--show]"
            echo "                                     open_basedir'i AÇ/KAPAT. 'off' ayarı gevşetmez,"
            echo "                                     TAMAMEN kaldırır; sınır chroot'a kalır. Kazanç:"
            echo "                                     open_basedir set iken PHP realpath cache'i"
            echo "                                     kapatır (ölçüm: CI4 bootstrap 1.28s → 0.032s)."
            echo "                                     Varsayılan DEĞİŞMEZ; .ini'de saklanır, 'repair'"
            echo "                                     ve 'php-switch' EZMEZ. --show durumu listeler."
            echo "    nginx <domain> [--show] [--file <yol>]"
            echo "                                     Domaine özel nginx ayarları"
            echo "                                     (/etc/nginx/custom.d/<safe_name>/). vhost'a en"
            echo "                                     sonda include edilir; 'repair' EZMEZ. Dosya"
            echo "                                     İZİN LİSTESİNE (varsayılan ret) uymalıdır; --force"
            echo "                                     YOKTUR. 'sudo -E'. Vhost custom.d'yi include ETMİYORSA"
            echo "                                     (eski kurulum) komut durur:"
            echo "                                     'repair' vhost'u şablondan yeniden ÜRETMEZ, include eklemez, çare DEĞİLDİR;"
            echo "                                     vhost'un server bloğuna elle 'include"
            echo "                                     /etc/nginx/custom.d/<safe_name>/*.conf;' ekleyip nginx -t."
            echo "    nginx-audit [<domain>|--all] [--quarantine]"
            echo "                                     custom.d kullanıcı dosyalarını izin listesine karşı"
            echo "                                     SALT-OKUR denetler (çıkış 0 temiz/1 ihlal/2 doğrulanamadı)."
            echo "                                     --quarantine yalnız AÇIK bayrakla ihlalli dosyayı"
            echo "                                     '<ad>.srvctl-rejected'e taşır (nginx -t, reload; hata→geri)."
            echo "                                     srvctl/FM rezerve adları (20/21/90, 403 kökü) ASLA taşınmaz;"
            echo "                                     STATE-UNTRUSTED ya da 403 kökü sağlam olmayan alanda karantina"
            echo "                                     YAPILMAZ. 403 kökü yok/bozuk alanlar KÖK-* satırıyla raporlanır (çıkış 1)"
            echo "    fm-auth <domain> <on|off|status> [--script=/current/modules/<Modül>/Auth/<ad>.php]"
            echo "            [--region=eu|us]         FileManager (OPT-IN, varsayılan KAPALI): şablondan"
            echo "                                     üç dosya (90 auth, 21 indirme, 20 yükleme) + köken kaydı."
            echo "                                     'off': 90/21'i kaldırır, 20'yi (yükleme) 403 köküne çevirir;"
            echo "                                     ACİL yolda 90/21 SİLİNMEZ, '<ad>.srvctl-emergency.*' adıyla"
            echo "                                     kenara alınır; bayat yarım-işlem yedekleri geri yüklenmeden"
            echo "                                     '.superseded.bk.*'a ayrılır; kayıtsız FM adlı dosya"
            echo "                                     '<ad>.srvctl-tampered'a alınır (hiçbiri nginx'e yüklenmez)."
            echo "                                     'status' diski VE çalışan nginx'i sınar (yerel sonda)."
            echo "                                     [--force] [--dry]  (--force: off, custom.d referansı"
            echo "                                     varken; --dry: doğrula, dosya YAZMA, 'DRY-OK' basar)"
            echo "                                     [--emergency]  (yalnız off: ACİL kapatma — kayıt/kilit/"
            echo "                                     nginx -t geri almasından bağımsız; normal off başarısız"
            echo "                                     olursa zaten buna düşer. Çalışan nginx hâlâ açıksa"
            echo "                                     'FM HÂLÂ AÇIK' + çıkış 3/4/5/6; status çalışan durumu sınar)"
            echo "                                     'on' çıkış 4 = AÇILDI ama canlıda DOĞRULANAMADI (geri ALINMAZ;"
            echo "                                     'status' ile doğrula). Var olan kayıt dizini yabancı sahipli"
            echo "                                     ya da grup/herkese yazılabilirse (ör. 0777) on/fm-root/"
            echo "                                     provision REDDEDER ('kayıt dizini güvenilmez', çıkış 1; mod"
            echo "                                     sessizce onarılmaz, 'off' yine kapatır). Yetenek:"
            echo "                                     fm-auth --capabilities -> f9e-on-rc4=1 f9e-state-untrusted=1"
            echo "    origin-lock <domain> <on|off|status> [--dry]"
            echo "                                     KÖKEN KİLİDİ: Cloudflare/yerel/kendi IP dışından doğrudan gelen bağlantı 444"
            echo "                                     (edge.d/<safe>/05-srvctl-origin-lock.conf; kiracı custom.d'den ÖNCE; yalnız 443; önce: srvctl trusted sync)"
            echo "                                     origin-lock --capabilities -> srvctl-origin-lock-caps v1 ..."
            echo "    fm-up <domain> <on|off|status> [--host=up.<domain>] [--origin=https://<domain>] [--adopt-cert] [--dry] [--purge-cert]"
            echo "                                     Cloudflare'siz YÜKLEME ADRESİ (DNS-only up.<domain>): ayrı nginx sunucu bloğu,"
            echo "                                     Let's Encrypt (webroot), CORS tam köken; 20/90 kapıları TEK KAYNAK."
            echo "                                     on: önce dig A = sunucunun IPv4'ü ve CF dışı (aksi DUR). fm-up --capabilities"
            echo "    ws-proxy <domain> <on|off|status> [--dry]"
            echo "                                     Pano WebSocket'i: nginx /ws/board → <domain>/shared/ws/board.sock (yalnız ci4, admin + alan yetkisi;"
            echo "                                     yol/soket/URL ALINMAZ). edge.d/<safe>/30-srvctl-ws-board.conf + ortak conf.d/srvctl-ws.conf."
            echo "                                     on önkoşulları reddedilir (framework, vhost sırası, kök günlük dizini, shared/ws 0750 web_<safe>,"
            echo "                                     WORKER_COMMAND ...); önce --dry. ws-proxy --capabilities -> srvctl-ws-proxy-caps v1 ..."
            echo "    fm-root <domain>|--all [--apply]"
            echo "                                     YALNIZ /_fm 403 kökü + FM dosyaları (repair'in FPM/AppArmor/"
            echo "                                     DB/Redis yan etkileri YOK). Varsayılan KURU: yapılacak işi"
            echo "                                     listeler, hiçbir şey yazmaz. --apply: tek kilit; yazılacak"
            echo "                                     iş varsa tek nginx -t (hata→HEPSİ geri) + tek reload, yoksa"
            echo "                                     nginx -t/reload ÇALIŞMAZ. Kök yok→kurar; kayıtlı KAPALI"
            echo "                                     alanda eksik/kurcalanmış kök→yeniden üretir; kayıtlı AÇIK"
            echo "                                     alanda 20/21/90'dan biri tanınmıyorsa→403 köküne KAPATIR"
            echo "                                     (yeniden üretmez, AÇMAZ);"
            echo "                                     kayıtsız FM adı→devralır (<ad>.srvctl-tampered); yarım"
            echo "                                     işlem yedeği→kesinti öncesine geri yükler"
            echo "    staging <domain> [--skip-custom-d]"
            echo "                                     Staging ortamı oluştur (clone ile AYNI custom.d kapısı:"
            echo "                                     ihlalde DUR; --skip-custom-d clone'a geçer)"
            echo "    migrate <domain> <user@host>    Sunucular arası taşı"
            echo "    rate-limit <domain> <profil>    Rate-limit profilini değiştir/göster"
            echo "    framework <domain> <ci4|laravel|symfony|none>"
            echo "                                     Mevcut domain'in framework beyanını değiştir/temizle"
            echo "                                     ('ci4' putenv'i AÇAR — bilinçli güvenlik ödünü, bkz."
            echo "                                     çıktıdaki uyarı); sonrasında 'domain repair' ÖNERİLİR"
            echo "                                     (disable_functions'ın fiilen render edilmesi için)"
            echo "    repair <domain>|--all           Alanı GENİŞ onarır: chroot kütüphaneleri, FPM havuzu/unit +"
            echo "                                     AppArmor (paylaşılan FPM reload/restart), DB yetkisi + parola"
            echo "                                     senkronu, Redis ACL, cgroups slice, FM dosyaları/403 kökü."
            echo "                                     YALNIZ /_fm 403 kökü için: fm-root"
            echo "    bootid-restore                  Tüm alanların chroot boot_id bağlarını kurar"
            echo "                                     (açılışta srvctl-chroot-bootid.service çağırır)"
            echo "    worker <domain> <eylem> [ad]    Kuyruk worker'ı yönet (start/stop/status/enable/disable)"
            echo "    worker <domain> command \"spark <komut> [--bayrak[=değer] ...]\" | --show | --clear"
            echo "                                     ci4: özel worker komutunu beyan et (ör. WebSocket"
            echo "                                     daemon'u). Yalnız 'spark' + komut adı + en çok 4"
            echo "                                     uzun bayrak kabul edilir (kabuk karakteri/yol YASAK);"
            echo "                                     birim 'worker enable' (çalışıyorsa stop+start) ile"
            echo "                                     yeniden render edilir; beyan edilen komutta Restart=always."
            echo "    scheduler <domain> <eylem>      Zamanlanmış görev yönet (start/stop/status/enable/disable)"
            echo ""
            return "$_usage_rc"
            ;;
    esac
}

# Chroot'a kök yetkisiyle yazmadan önce hedef zincirindeki her dizin gerçek, kök
# sahipli ve grup/diğer yazılamaz olmalı; hedef dosya sembolik bağ ya da sert
# bağlı olamaz. Aksi halde REDDEDİLİR (1). Kiracı bu dizinlere yazamadığından
# denetim sonrası yarış yok. Eksik dizin tek tek (mkdir -p DEĞİL) yaratılır.
_chroot_dir_ensure() {
    local base="$1" rel="$2" p="$1" c
    local -a comps=()
    if ! _dir_root_only "$base"; then
        security_event "chroot REDDEDİLDİ: alan dizini '${base}' kök sahipli/grup-diğer yazılamaz değil"
        return 1
    fi
    IFS=/ read -r -a comps <<< "${rel#/}"
    for c in ${comps[@]+"${comps[@]}"}; do
        [[ -n "$c" ]] || continue
        p="${p}/${c}"
        if [[ -L "$p" ]] || { [[ -e "$p" ]] && ! _dir_root_only "$p"; }; then
            security_event "chroot REDDEDİLDİ: '${p}' sembolik bağ ya da kiracının yazabildiği/kök olmayan dizin"
            return 1
        fi
        [[ -e "$p" ]] || mkdir -m 0755 "$p" || return 1
    done
}

# Hedef yoksa ya da düz, tek bağlantılı dosyaysa kopyalanır; sembolik bağ, sert bağ, dizin, FIFO
# gibi başka her şey REDDEDİLİR (cp bunları izler/takılır). '-T' hedefi dizin saymaz,
# '--remove-destination' hedefi izlemek yerine yeni dosya koyar.
_chroot_copy_in() {
    local base="$1" src="$2" dest="${1}${2}"
    _chroot_dir_ensure "$base" "$(dirname "$src")" || return 1
    if [[ -L "$dest" ]] || { [[ -e "$dest" ]] && [[ ! -f "$dest" ]]; } \
        || [[ -n "$(find "$dest" -maxdepth 0 -type f -links +1 2>/dev/null)" ]]; then
        security_event "chroot REDDEDİLDİ: hedef '${dest}' düz tek dosya değil (sembolik bağ, sert bağ, dizin ya da özel dosya)"
        return 1
    fi
    cp -u -T --remove-destination "$src" "$dest" 2>/dev/null || true
}

# Chroot'a YALNIZ boot_id dosyası salt okur bağlanır (/proc dizini bağlanmaz). Hedef zinciri
# _chroot_dir_ensure'den geçer; kalıcılık açılışta çalışan srvctl-chroot-bootid.service ile
# (srvctl domain bootid-restore → bu ensure); fstab KULLANILMAZ (kiracı yolu izleyen kalıcı bağ olmaz).
_CHROOT_BOOTID_REL="/proc/sys/kernel/random/boot_id"

# stdout: none | ro | rw  (hedefteki en üstteki bağın durumu; /proc/self/mountinfo alan 5/6)
_chroot_bootid_state() {
    local target="$1" mi="${SRVCTL_MOUNTINFO:-/proc/self/mountinfo}" line st=none
    [[ -r "$mi" ]] || { printf 'none'; return 0; }
    while IFS= read -r line; do
        [[ "$line" == *" ${target} "* ]] || continue
        case "$line" in
            *" ${target} ro,"*|*" ${target} ro "*) st=ro ;;
            *) st=rw ;;
        esac
    done < "$mi"
    printf '%s' "$st"
}

_chroot_bootid_ensure() {
    local base="$1" target="${1}${_CHROOT_BOOTID_REL}"
    local src="${SRVCTL_BOOTID_SRC:-/proc/sys/kernel/random/boot_id}"
    local st owner mode self="${_SRVCTL_SELF_USER:=$(command id -un)}"
    _chroot_dir_ensure "$base" "${_CHROOT_BOOTID_REL%/*}" || return 1
    st=$(_chroot_bootid_state "$target")
    if [[ -L "$target" ]]; then
        security_event "boot_id bağı REDDEDİLDİ: '${target}' sembolik bağ"
        return 1
    fi
    if [[ "$st" == none ]]; then
        if [[ -e "$target" ]]; then
            owner="$(_stat_owner "$target")" || return 1
            mode="$(_stat_mode "$target")" || return 1
            mode="${mode: -2}"
            if [[ ! -f "$target" || -n "$(find "$target" -maxdepth 0 -type f -links +1 2>/dev/null)" \
                || ! ( "$owner" == "root" || "$owner" == "$self" ) \
                || $(( (${mode:0:1} & 2) | (${mode:1:1} & 2) )) -ne 0 ]]; then
                security_event "boot_id bağı REDDEDİLDİ: '${target}' düz/kök sahipli/yazılamaz tek dosya değil"
                return 1
            fi
        else
            ( umask 022; : > "$target" ) && chmod 0444 "$target" || return 1
        fi
        mount --bind "$src" "$target" || return 1
    fi
    if [[ "$st" != ro ]]; then
        if ! mount -o remount,bind,ro,nosuid,nodev,noexec "$target" \
            || [[ "$(_chroot_bootid_state "$target")" != ro ]]; then
            umount -l "$target" 2>/dev/null || true
            security_event "boot_id bağı salt okur yapılamadı: '${target}' — bağ çözüldü"
            return 1
        fi
    fi
}

# Kökü kiracıya geri veren ve alanı kaldıran yollar önce bunu çağırır: bağ çözülür.
# Tek yönlü ayrılma: bağ açık dosya tanıtıcısı yüzünden EBUSY vermesin (kiracı tutabilir); salt okur olduğundan
# ayrılmış bağın tanıtıcıları zararsızdır.
_chroot_bootid_umount() {
    local target="${1}${_CHROOT_BOOTID_REL}"
    [[ "$(_chroot_bootid_state "$target")" != none ]] || return 0
    if ! umount -l "$target" || [[ "$(_chroot_bootid_state "$target")" != none ]]; then
        security_event "boot_id bağı çözülemedi: '${target}'"
        return 1
    fi
}

# Açılışta srvctl-chroot-bootid.service çağırır (FPM'den önce): her alan için KORUMALI ensure; reddedilen alan
# bağsız kalır (fail-closed), diğerleri etkilenmez. Alan adları list_all_domains (validate_domain) kapısından gelir.
_domain_bootid_restore() {
    local rdomain bad=0
    while IFS= read -r rdomain; do
        domain_exists "$rdomain" || continue
        _chroot_bootid_ensure "${WEB_ROOT}/${rdomain}" || { warn "boot_id bağı kurulamadı: ${rdomain}"; bad=1; }
    done < <(list_all_domains)
    return "$bad"
}

_apply_chroot_php_deps() {
    local base="$1" php_ver="$2" rejected=0

    # 1. PHP-FPM ana kütüphaneleri
    local fpm_bin="/usr/sbin/php-fpm${php_ver}"
    if [[ -x "$fpm_bin" ]]; then
        local lib loader
        while IFS= read -r lib; do
            [[ -z "$lib" ]] && continue
            _chroot_copy_in "$base" "$lib" || rejected=1
        done < <(ldd "$fpm_bin" 2>/dev/null | awk '{print $3}' | grep -v '^$')

        loader=$(ldd "$fpm_bin" 2>/dev/null | grep 'ld-linux' | awk '{print $1}')
        if [[ -n "$loader" && -f "$loader" ]]; then
            _chroot_copy_in "$base" "$loader" || rejected=1
        fi
    fi

    # 2. PHP Eklentileri (Extensions) ve bağımlılıkları
    local ext_dir
    ext_dir=$(php"${php_ver}" -i 2>/dev/null | grep "^extension_dir" | awk '{print $3}')
    if [[ -n "$ext_dir" && -d "$ext_dir" ]]; then
        _chroot_dir_ensure "$base" "$ext_dir" || rejected=1
        for ext in "${ext_dir}"/*.so; do
            [[ -f "$ext" ]] || continue
            _chroot_copy_in "$base" "$ext" || rejected=1
            while IFS= read -r lib; do
                [[ -z "$lib" ]] && continue
                _chroot_copy_in "$base" "$lib" || rejected=1
            done < <(ldd "$ext" 2>/dev/null | awk '{print $3}' | grep "^/")
        done
    fi

    # 3. NSS ve Resolv (DNS/Kullanıcı çözümleme)
    if _chroot_dir_ensure "$base" /lib/x86_64-linux-gnu \
        && [[ -z "$(find "${base}/lib/x86_64-linux-gnu" -maxdepth 1 \( -type l -o \( -type f -links +1 \) \) -print 2>/dev/null | head -1)" ]]; then
        local nss
        for nss in /lib/x86_64-linux-gnu/libnss_* /lib/x86_64-linux-gnu/libresolv*; do
            [[ -f "$nss" ]] || continue
            _chroot_copy_in "$base" "$nss" || rejected=1
        done
    else
        rejected=1
    fi
    return "$rejected"
}

# ─── AppArmor profilini parse edip enforce moda al (fail-closed) ───
# PREDİKAT: 0=profil gerçekten parse edildi VE enforce modda, 1=değil.
# ESKİDEN: 'apparmor_parser ... 2>/dev/null || true' ile parse hatası
# YUTULUYOR ve çağıran taraf KOŞULSUZ "enforce modda" başarı mesajı
# basıyordu — profil aslında hiç yüklenmemiş olsa bile. Bu, 'srvctl security
# audit' çıktısına da yansıyan YANLIŞ bir güvenceydi (T7b fail-closed audit
# ilkesiyle çelişir: varlık kontrolü ≠ gerçek enforcement kontrolü). Şimdi
# apparmor_parser'ın GERÇEK exit code'u kontrol ediliyor; hata mesajı
# stderr'e (uyarı olarak) yazdırılıyor, çağıran 1 dönünce KENDİSİ warn basar
# (bu fonksiyon "success" YALANI söylemez).
# Her iki AppArmor profilini (FPM + CLI/worker) verilen PHP sürümüyle yeniden
# render eder ve fail-closed yükler. PREDİKAT: 0=ikisi de enforce, 1=değil.
#
# HOST BULGUSU (gerçek Laravel deploy'u, Ubuntu 22.04): PHP sürümü profil
# İÇERİĞİNE GÖMÜLÜDÜR — hem binary yolu (/usr/sbin/php-fpm<ver>) hem SOCKET
# yolu (/run/php/php<ver>-fpm-<sname>.sock). 'domain php-switch' profili
# yenilemediği için 8.3→8.4 geçişinde unit şununla ölüyordu:
#   ERROR: unable to bind listening socket '/run/php/php8.4-fpm-<sname>.sock':
#          Permission denied (13)
# Yani AppArmor, profilde yazmayan yeni socket yolunu reddediyordu.
_domain_render_apparmor_profiles() {
    local domain="$1" php_ver="$2"
    local sname; sname=$(safe_name "$domain")
    local web_user="web_${sname}"
    local rc=0

    render_template "${SRVCTL_TEMPLATES}/apparmor/profile.tpl" \
        "SAFE_NAME=${sname}" "DOMAIN=${domain}" "WEB_USER=${web_user}" \
        "WEB_ROOT=${WEB_ROOT}" "PHP_VERSION=${php_ver}" \
        > "/etc/apparmor.d/srvctl-${sname}"
    _domain_load_apparmor_profile "/etc/apparmor.d/srvctl-${sname}" "srvctl-${sname}" || rc=1

    render_template "${SRVCTL_TEMPLATES}/apparmor/profile-cli.tpl" \
        "SAFE_NAME=${sname}" "DOMAIN=${domain}" "WEB_USER=${web_user}" \
        "WEB_ROOT=${WEB_ROOT}" "PHP_VERSION=${php_ver}" \
        > "/etc/apparmor.d/srvctl-${sname}-cli"
    _domain_load_apparmor_profile "/etc/apparmor.d/srvctl-${sname}-cli" "srvctl-${sname}-cli" || rc=1

    return $rc
}

_domain_load_apparmor_profile() {
    local profile_path="$1" profile_name="$2"
    local parser_err
    if ! parser_err=$(apparmor_parser -r "$profile_path" 2>&1); then
        warn "AppArmor profili PARSE/YÜKLEME hatası: ${profile_name} — profil ENFORCE MODDA DEĞİL"
        [[ -n "$parser_err" ]] && echo "$parser_err" | sed 's/^/    /' >&2
        return 1
    fi
    if ! aa-enforce "$profile_path" >/dev/null 2>&1; then
        warn "aa-enforce başarısız: ${profile_name} — profil parse edildi ama enforce moda alınamadı"
        return 1
    fi
    return 0
}

# ─── Hayalet/kalıntı domain tespiti (GÜVENLİK DENETİMİ EKİ — kendi kendini
# sahiplenme döngüsünün kırılması) ───
# HOST bulgusu (srvctl-jammy): nginx paketi kendi '/var/www/html' dizinini
# kurar. 'list_all_domains()' (lib/core.sh) bunu '.credentials' varlığına
# bakarak eler — AMA '_domain_repair'in KENDİSİ o dizine (DB/Redis adımı
# atlanıp fonksiyon sonunda) '.credentials' YAZIYOR ve bir AppArmor profili
# YÜKLÜYORDU. Yani BİR KEZ 'repair --all' çalıştıktan sonra '/var/www/html'
# ARTIK 'list_all_domains()'e göre de MEŞRU bir domain oluyordu: işaret,
# onu YARATAN komut tarafından tüketiliyordu (kendi kendini doğrulayan bir
# döngü — 'repair' kendi ürettiği kalıntıyı bir sonraki çalıştırmada
# "onarılacak domain" sanıyordu).
#
# NEDEN '.srvctl-meta' DEĞİL, 'web_<sname>' LİNUX KULLANICISI SEÇİLDİ: ilk
# akla gelen çözüm '.srvctl-meta' varlığını da şart koşmaktı (repair bu
# dosyayı YALNIZCA Redis ACL adımı DB/Redis parolaları GERÇEKTEN
# üretilmişse yazar — bkz. aşağıdaki Redis bloğu — boş parola için hiç
# tetiklenmez, bu yüzden '.srvctl-meta' de repair'in kendi kendine
# üretemeyeceği bir işarettir). AMA '.srvctl-meta' Faz 2'de eklenen GÖRECELİ
# YENİ bir dosya: bu özellikten ÖNCE '_domain_add' ile eklenmiş MEŞRU/eski
# bir domain bu kontrolde YANLIŞLIKLA hayalet sayılıp '--all' dışında
# bırakılırdı — sessiz bir regresyon. 'web_<sname>' Linux sistem kullanıcısı
# ise '_domain_add'in EN İLK adımından beri (bu dosyada 'useradd' YALNIZCA
# BİR YERDE çağrılır — '_domain_add'in adım 1'i, aşağıda ARANDI ve
# doğrulandı) HER domain için oluşturulur ve _domain_repair bunu ASLA
# oluşturmaz (bu fonksiyon hiçbir yerde 'useradd'/'groupadd' ÇAĞIRMAZ) —
# yani geriye dönük yanlış pozitif üretmeyen, repair'in kendi eylemleriyle
# ASLA taklit edilemeyen tek sinyal budur.
#
# PREDİKAT: 0=hayalet (domain GİBİ görünmüyor), 1=gerçek domain gibi görünüyor.
_domain_repair_is_ghost() {
    local domain="$1"
    local sname web_user
    sname=$(safe_name "$domain")
    web_user="web_${sname}"
    ! id "$web_user" &>/dev/null
}

# Hayalet/kalıntı teşhisini AÇIKÇA raporlar — sessizce atlamak YOK, otomatik
# silme YOK (karar operatöre bırakılır; '.credentials' içinde üretilmiş
# gerçek parolalar olabilir ve/veya operatörün GERÇEK ama bozuk bir domaini
# olabilir — bkz. görev talebi).
_domain_repair_ghost_report() {
    local domain="$1"
    local base="${WEB_ROOT}/${domain}"
    local sname web_user
    sname=$(safe_name "$domain")
    web_user="web_${sname}"
    local has_creds="YOK" has_meta="YOK"
    [[ -f "${base}/.credentials" ]] && has_creds="VAR"
    [[ -f "${base}/.srvctl-meta" ]] && has_meta="VAR"
    warn "'${domain}' (${base}) srvctl tarafından yönetilen GERÇEK bir domain gibi GÖRÜNMÜYOR:"
    warn "    Linux sistem kullanıcısı '${web_user}': YOK  |  .credentials: ${has_creds}  |  .srvctl-meta: ${has_meta}"
    if [[ "$has_creds" == "VAR" ]]; then
        warn "    (.credentials VAR ama web kullanıcısı YOK — muhtemelen DAHA ÖNCEKİ bir 'repair --all' çalıştırmasının bıraktığı bir KALINTI; ör. nginx'in varsayılan '/var/www/html' dizini yanlışlıkla domain sanılmış olabilir.)"
    fi
    warn "    'domain repair' bu dizine DOKUNMADI (otomatik silme YAPILMAZ). Elle karar verin:"
    warn "      - Meşru ama bozuk bir domainse: eksik Linux kullanıcısını oluşturup (groupadd/useradd '${web_user}') tekrar deneyin."
    warn "      - Hayalet bir kalıntıysa (ör. nginx varsayılan dizini): '${base}' içeriğini inceleyip gerekiyorsa elle kaldırın."
}

# ═══════════════════════════════════════════════════════════════
#  DEPLOY KİLİT DİZİNİ SAHİPLİK ONARIMI (KRİTİK — kod düzeltmesi TEK
#  BAŞINA YETMEZ)
# ═══════════════════════════════════════════════════════════════
# Kaynak kodu düzeltmek, HÂLİHAZIRDA KURULU sistemlerdeki zafiyeti
# KAPATMAZ: '/run/srvctl/locks/<sname>' dizini o sunucularda ŞU AN
# '700 web_<sname>:web_<sname>' durumundadır ve domain kullanıcısı orada
# hâlâ unlink+create yapabilir — yani sömürü silahlı kalır. ('/run' bir
# tmpfs'tir; yeniden başlatma dizini SİLER ama srvctl bir sonraki
# deploy/cron-add'de onu YENİ formülle tekrar yaratır. Yeniden başlatmadan
# ÖNCEKİ pencere ise tamamen açıktır.)
#
# Bu fonksiyon 'srvctl domain repair <domain>' akışına bağlanır ve:
#   1) Kilit dosyası bir SEMBOLİK BAĞ ise — bu bir AKTİF SALDIRI göstergesidir
#      — bağı SİLER ve operatörü AÇIKÇA uyarır (hedefe DOKUNMAZ; 'rm' bağın
#      kendisini kaldırır, işaret ettiği dosyayı DEĞİL).
#   2) Ağacı core.sh'taki TEK KAYNAK formülüyle (710 root:web_<sname> +
#      660 root:web_<sname> ön-oluşturulmuş kilit dosyası) YENİDEN kurar.
#   3) Bulduğu YANLIŞ durumu (sahip/mod) raporlar — sessiz düzeltme YOK.
# Dönüş: 0=sorun yok ya da onarıldı, 1=onarılamadı (çağıran repair_failed'i
# işaretler).
_domain_repair_lock_dir() {
    local domain="$1" sname="$2" web_user="$3"
    local dom_dir lock_file
    dom_dir=$(_srvctl_lock_dir_path "$sname")
    lock_file=$(_srvctl_lock_file_path "$sname")

    # ─── 1) Aktif saldırı göstergesi: kilit dosyası sembolik bağ mı? ───
    if [[ -L "$lock_file" ]]; then
        local target=""
        target=$(readlink "$lock_file" 2>/dev/null) || target="?"
        # 'warn' DEĞİL 'security_event' (bkz. core.sh): AKTİF bir saldırı
        # göstergesi yalnız ekranda kalmamalı, srvctl olay günlüğüne de
        # düşmelidir — operatör olaydan GÜNLER SONRA da kanıta ulaşabilmeli.
        security_event "GÜVENLİK UYARISI (${domain}): deploy kilit dosyası bir SEMBOLİK BAĞ — '${lock_file}' → hedef: '${target}'"
        warn "    Bu, domain kullanıcısının ('${web_user}') root'a KEYFİ bir dosyayı chown/truncate ettirme girişimidir."
        warn "    Bağ KALDIRILIYOR (hedef dosyaya DOKUNULMAZ). Sunucuyu ihlal açısından inceleyin: '${target}' dosyasının sahipliğini/içeriğini DOĞRULAYIN."
        rm -f -- "$lock_file" || {
            security_event "    Sembolik bağ KALDIRILAMADI: ${lock_file}"
            return 1
        }
    fi

    # ─── 2) Mevcut (onarım ÖNCESİ) durumu tespit et — sessiz düzeltme YOK ───
    if [[ -d "$dom_dir" && ! -L "$dom_dir" ]]; then
        local cur_owner="" cur_mode=""
        cur_owner=$(_stat_owner "$dom_dir" 2>/dev/null) || cur_owner=""
        cur_mode=$(_stat_mode "$dom_dir" 2>/dev/null) || cur_mode=""
        if [[ -n "$cur_owner" && "$cur_owner" != "root" ]]; then
            security_event "GÜVENLİK ONARIMI (${domain}): kilit dizini '${dom_dir}' root'a DEĞİL '${cur_owner}' kullanıcısına aitti (mod ${cur_mode:-?}) — bu, o kullanıcının kilit dosyasını silip yerine sembolik bağ koymasına izin veriyordu. Sahiplik root'a ALINIYOR (710 root:${web_user})."
        elif [[ -n "$cur_mode" && "$cur_mode" != "710" ]]; then
            info "Kilit dizini modu ${cur_mode} → 710 olarak güncelleniyor: ${dom_dir}"
        fi
    fi

    # ─── 3) TEK KAYNAK formülüyle yeniden kur ───
    _srvctl_lock_ensure "$sname" "$web_user" >/dev/null || {
        security_event "ONARIM BAŞARISIZ (${domain}): kilit dizini güvenli hâle getirilemedi — ${dom_dir} (gerekçe yukarıdaki 'GÜVENLİK OLAYI' satırında)"
        return 1
    }
    return 0
}

# ─── public_html / current onarımı (GÜVENLİK DENETİMİ EKİ — KARAR REVİZYONU) ───
# İLK KARAR (bu fonksiyonun önceki sürümü) yalnız TEŞHİS koyuyordu:
# "kök neden deploy tarafında, releases/ boşken yönlendirilecek geçerli
# hedef yok" gerekçesiyle onarmıyordu. HOST'ta (srvctl-jammy) elde edilen
# YENİ kanıt bu gerekçeyi geçersiz kıldı: deploy tarafının kendi kurtarma
# kodu (BUG C düzeltmesi, lib/deploy.sh:_deploy_no_rollback_recover, bu
# görevin kapsamı DIŞI — DOKUNULMADI) çalışıp kırık symlink'i KALDIRDI ve
# arkasında 'public_html.bak.<epoch>/' adlı GERÇEK, kurtarılabilir bir yedek
# BIRAKTI. Yani "yönlendirilecek geçerli hedef yok" iddiası artık DOĞRU
# DEĞİL. Ayrıca ölçüldü: 'public_html' TAMAMEN YOKKEN (ne dizin ne symlink)
# 'domain repair', 'php-switch', 'security harden-fpm --apply' — YANİ TÜM
# belgelenmiş kurtarma yolları — FPM config-test aşamasında BAŞARISIZ
# oluyordu ('chdir = /public_html', chroot'a göreli, pool.conf.tpl DOĞRU —
# sorun şablonda değil, YOLUN YOKLUĞUNDA). Repair'in "domainimi düzelt"
# komutu olması ve kendi önerdiği kurtarma yolunun (harden-fpm --apply) AYNI
# nedenle çalışmaması bu döngüyü ACİL kılıyor: repair'in onaramadığı tek
# şey, repair'in ÇALIŞMASINI ENGELLEYEN şeyin ta kendisiydi — bu yüzden
# artık KENDİSİ onarıyor.
#
# SIRALAMA SÖZLEŞMESİ: çağıran (_domain_repair) bunu FPM config-test/
# aktivasyon adımından (2/4) ÖNCE çağırmalı — aksi halde 'chdir' invariant'ı
# hâlâ bozukken config-test yine düşer.
#
# 'current' İÇİN AYRI karar: 'current' bir release'e işaret ETMEK
# ZORUNDADIR — geçerli bir release yoksa SAHTE bir hedef ÜRETMEK YANLIŞ
# olur. lib/deploy.sh:_deploy_no_rollback_recover İLE AYNI karar (o
# fonksiyonun başlık yorumu: "'current' İÇİN AYRI bir yedek YOKTUR ...
# systemd WorkingDirectory'si için 'current'ın VAR OLMASI ZORUNLU
# DEĞİLDİR"). Bu yüzden kırık 'current' YALNIZCA KALDIRILIR, ASLA yeniden
# ÜRETİLMEZ.
#
# YAN ETKİLİ — PREDİKAT DEĞİL: her zaman koşulsuz döner (bir sonraki adımın
# — FPM config-test — kendi başarı/başarısızlığı ZATEN doğru sinyali verir;
# bu fonksiyonun kendi başarısızlığını AYRICA izlemek gereksiz tekrar olurdu).
_domain_repair_fix_docroot() {
    local target="$1" base="$2" web_user="$3"

    # 'current': kırıksa kaldır, UYDURMA (bkz. yukarı).
    if [[ -L "${base}/current" && ! -e "${base}/current" ]]; then
        local cur_target
        cur_target=$(readlink "${base}/current" 2>/dev/null)
        rm -f "${base}/current"
        warn "'${target}': 'current' kırık bir symlink'ti (hedef: ${cur_target:-?}) — kaldırıldı. 'current' YENİDEN ÜRETİLMEDİ (geçerli bir release'e işaret etmesi ZORUNLU; sahte bir hedef üretmek yanlış olur) — 'srvctl deploy' ile yeni bir release yayınlayın."
    fi

    # 'public_html' zaten sağlıklıysa (gerçek dizin ya da hedefi mevcut bir
    # symlink) dokunma. '-e' kırık symlink'te YANLIŞ döner (hedefi takip
    # eder) — bu yüzden bu tek satır hem "yok" hem "kırık" durumunu birlikte
    # yakalar.
    [[ -e "${base}/public_html" ]] && return 0

    # Kırık symlink varsa aşağıdaki kademelere geçmeden önce temizle.
    [[ -L "${base}/public_html" ]] && rm -f "${base}/public_html"

    # 1) Diskteki EN YENİ 'public_html.bak.<epoch>' dizinini geri yükle.
    # lib/deploy.sh:_deploy_no_rollback_recover İLE AYNI desen/gerekçe: epoch
    # dizin ADINDAN okunur (mtime'DAN DEĞİL) — 'base' root:root 751
    # olduğundan (T1 fs-ownership modeli) web_user base İÇİNE YENİ bir
    # '.bak.<epoch>' dizini YARATAMAZ, bu yüzden isimdeki epoch güvenilirdir.
    local newest_epoch="" newest_bak="" epoch
    while IFS= read -r epoch; do
        [[ -z "$epoch" ]] && continue
        newest_epoch="$epoch"
    done < <(find "$base" -maxdepth 1 -type d -name 'public_html.bak.*' 2>/dev/null \
                 | sed 's#.*/public_html\.bak\.##' \
                 | grep -E '^[0-9]+$' \
                 | sort -n)
    if [[ -n "$newest_epoch" ]]; then
        newest_bak="${base}/public_html.bak.${newest_epoch}"
        if [[ -d "$newest_bak" && ! -L "$newest_bak" ]]; then
            local bak_human
            bak_human=$(date -r "$newest_epoch" '+%Y-%m-%d %H:%M:%S' 2>/dev/null \
                || date -d "@${newest_epoch}" '+%Y-%m-%d %H:%M:%S' 2>/dev/null \
                || echo "epoch ${newest_epoch}")
            mv "$newest_bak" "${base}/public_html"
            warn "'${target}': 'public_html' eksik/kırıktı — diskte bulunan ÖNCEKİ bir yedek geri yüklendi: $(basename "$newest_bak") (tarih: ${bak_human}). Bu içerik BAYAT olabilir, kontrol edin."
        fi
    fi

    # 2) Hâlâ yoksa: BOŞ bir public_html oluştur (chdir invariant'ı için
    # ZORUNLU) — sahiplik/izin '_domain_fs_plan' (TEK doğruluk kaynağı,
    # harden-fs'in de kullandığı) İLE TUTARLI. Framework argümanı burada
    # ÖNEMSİZ: 'public_html' satırı _domain_fs_plan'ın TABAN listesindedir
    # (framework'e özgü case bloğunun DIŞINDA), bu yüzden hangi framework
    # verilirse verilsin AYNI değeri döner.
    if [[ ! -e "${base}/public_html" ]]; then
        mkdir -p "${base}/public_html"
        local pub_mode
        pub_mode=$(_domain_fs_plan "${base}" "${web_user}" "ci4" | awk -F'|' '$1=="public_html"{print $3}')
        [[ -n "$pub_mode" ]] || pub_mode=750
        chown "${web_user}:${web_user}" "${base}/public_html" 2>/dev/null || true
        chmod "$pub_mode" "${base}/public_html" 2>/dev/null || true
        if command -v setfacl &>/dev/null; then
            setfacl -m "u:www-data:rx" "${base}/public_html" 2>/dev/null || true
            setfacl -d -m "u:www-data:rx" "${base}/public_html" 2>/dev/null || true
        fi
        warn "'${target}': 'public_html' YOKTU ve geri yüklenecek bir yedek bulunamadı — BOŞ bir 'public_html' oluşturuldu (PHP-FPM 'chdir' invariant'ı için ZORUNLU; aksi halde domain HİÇBİR komutla — php-switch/harden-fpm/repair dahil — kurtarılamazdı). 'srvctl deploy' ile içerik yayınlayın."
    fi
}

# ─── PHP sürümünü DOSYA SİSTEMİNDEN türet ('.credentials' YOKKEN) ───
# _domain_ensure_credentials (aşağıda) tarafından kullanılır: '.credentials'
# hiç yoksa PHP_VERSION'ı öğrenmenin tek yolu gözlemlenebilir duruma bakmaktır
# ('.credentials'a zaten güvenilemez — konu bu). Sıra: izole per-domain FPM
# unit'inin ExecStart'ı (php-fpm<ver> — bkz. templates/systemd/
# srvctl-fpm.service.tpl) → paylaşılan pool.d'nin bulunduğu sürüm dizini.
# İkisi de bulunamazsa DEFAULT_PHP_VERSION'a düşer — bu bir TAHMİNDİR, gerçek
# kurulu sürüm DEĞİL; çağırana ve operatöre açıkça warn edilir.
#
# GÜVENLİK NOTU: doğrulama 'php_version_exists' (bu MAKİNEDE gerçekten kurulu
# mu) İLE DEĞİL, '_derive_php'İLE (core.sh) BİREBİR AYNI 'assert_php_version'
# (yalnız BİÇİM: ^[0-9]+\.[0-9]+$) ile yapılır — kaynak (kendi ürettiğimiz
# systemd unit'i / pool.d dizin adı) '.credentials' kadar güvenilir DEĞİLDİR
# ama rastgele saldırgan girdisi de DEĞİLDİR; asıl güvenlik sınırı zaten
# downstream'de (unit render/aktivasyon gerçek kurulumu doğrular) sağlanır.
# Bu ayrıca test edilebilirliği sağlar: macOS/CI'da '/usr/sbin/php-fpm*'
# hiç yoktur, 'php_version_exists' burada kullanılsaydı HER ZAMAN false
# dönüp bu fonksiyonu fiilen test edilemez kılardı.
# PREDİKAT DEĞİL — her zaman bir sürüm string'i basar (stdout), asla boş
# dönmez.
_domain_detect_installed_php() {
    local sname="$1"
    local sysd_dir="${SRVCTL_SYSTEMD_DIR:-/etc/systemd/system}"
    local unit_file="${sysd_dir}/srvctl-fpm-${sname}.service"
    local ver=""

    if [[ -f "$unit_file" ]]; then
        ver="$(grep -oE 'php-fpm[0-9]+\.[0-9]+' "$unit_file" 2>/dev/null | head -1 \
                 | grep -oE '[0-9]+\.[0-9]+')" || true
        if [[ -n "$ver" ]] && assert_php_version "$ver"; then
            echo "$ver"
            return 0
        fi
        ver=""
    fi

    # Paylaşılan havuz: /etc/php/<ver>/fpm/pool.d/<sname>.conf. Test-seam
    # YOK — mevcut kod tabanında bu yol zaten her yerde hardcoded (ör.
    # lib/security.sh '_harden_fpm_apply', bu dosyada '_domain_php_switch');
    # macOS/CI'da '/etc/php' bulunmadığından glob sessizce eşleşmez, hataya
    # düşmez (aşağıdaki döngü hiç çalışmaz).
    local pool_dir
    for pool_dir in /etc/php/*/fpm/pool.d; do
        [[ -f "${pool_dir}/${sname}.conf" ]] || continue
        ver="$(basename "$(dirname "$(dirname "$pool_dir")")")"
        if assert_php_version "$ver"; then
            echo "$ver"
            return 0
        fi
        ver=""
    done

    warn "'${sname}' için kurulu PHP sürümü dosya sisteminden tespit edilemedi — varsayılan (${DEFAULT_PHP_VERSION}) kullanılacak, DOĞRULAYIP gerekiyorsa 'domain php-switch' ile düzeltin"
    echo "${DEFAULT_PHP_VERSION}"
    return 0
}

# ─── '.credentials' KURTARMA (GÜVENLİK DENETİMİ EKİ — designwestgate.art
#     sınıfı, HOST'ta ölçüldü) ───
# _domain_repair_fix_docroot İLE AYNI SINIF sorunu çözer: repair'in (ve
# 'security harden-fpm --apply'ın) KENDİSİ, düzelteceği domain'in eksik bir
# ön-koşulu YÜZÜNDEN çalışamıyordu. Buradaki ön-koşul 'public_html' değil
# '.credentials': eski bir srvctl sürümünde eklenmiş ya da yarıda kesilmiş
# bir 'domain add'de bu dosya HİÇ YAZILMAMIŞ olabilir. Domain GERÇEKTEN
# hardened ise (bkz. _domain_is_hardened, core.sh) read_credentials/
# _derive_php bu eksikliği fail-closed 'tamper' sayıp error() ile ÇIKARDI —
# yani audit'in FAIL dediği domain'i düzeltecek TEK komutların (repair,
# harden-fpm --apply) kendisi de çalışamıyordu (çıkmaz). KUSUR 2 mesaj
# ayrımı (core.sh:_require_owned_or_warn) bu çıkmazı GÖRÜNÜR kıldı ama TEK
# BAŞINA ÇÖZMEDİ — operatör hâlâ dosyayı ELLE üretmek zorundaydı. Bu
# fonksiyon onu OTOMATİK yapar.
#
# İKİ SERT KURAL (görev talebi):
#  1) VAR OLAN bir '.credentials'a ASLA dokunulmaz — üretim SADECE dosya
#     GERÇEKTEN yoksa ('-e' testi) tetiklenir.
#  2) DB/Redis parolası UYDURULMAZ. DB_NAME/DB_USER identifier'ları BİLE
#     yazılmaz — '_domain_repair' zaten bunları HER ZAMAN safe_name'den
#     yeniden türetir, '.credentials'taki değerlere GÜVENMEZ (bkz.
#     _domain_repair başlık yorumu); domain'in GERÇEKTEN bir veritabanı/
#     Redis ACL kullanıcısı olup olmadığı BİLİNMİYORSA var olduğunu iddia
#     eden bir isim yazmak yanıltıcı olurdu. Altı alanın (DB_NAME/DB_USER/
#     DB_PASS/REDIS_USER/REDIS_PASS/REDIS_PREFIX) TÜMÜ boş bırakılır —
#     '_domain_repair'in kendi DB/Redis provizyon blokları zaten
#     '-n "$db_pass"'/'-n "$redis_pass"' şartıyla GATED'tır (bkz. o
#     fonksiyondaki ilgili bloklar): boş parola bu adımları GÜVENLE atlar,
#     YANLIŞ bir parola ÜRETMEZ/UYGULAMAZ.
#
# ÇAĞRI YERİ SÖZLEŞMESİ: yalnız GERÇEK domainler için çağrılmalıdır —
# çağıranlar ('_domain_repair', 'security harden-fpm') zaten kendi hayalet
# tespitini yapmış olmalı; bu fonksiyon 'id web_<sname>' ile KENDİ savunma-
# derinliği kapısını da taşır (ghost bir dizine credentials üretmez).
#
# PREDİKAT DEĞİL — yan etkili. Dosya zaten varsa ya da domain hayaletse
# hiçbir şey YAPMADAN 0 döner.
_domain_ensure_credentials() {
    local domain="$1"
    local base="${WEB_ROOT}/${domain}"
    local creds_file="${base}/.credentials"

    [[ -e "$creds_file" ]] && return 0

    local sname; sname=$(safe_name "$domain")
    local web_user="web_${sname}"
    id "$web_user" &>/dev/null || return 0

    local php_ver; php_ver=$(_domain_detect_installed_php "$sname")

    warn "'${domain}': '.credentials' eksik (muhtemelen eski bir srvctl sürümünde eklenmiş domain — TAMPER DEĞİL) — gözlemlenen durumdan yeniden üretiliyor"
    _domain_write_credentials "$domain" "$base" "$web_user" "$php_ver" \
        "" "" "" "" "" "" || return 1
    warn "'${domain}': '.credentials' yeniden üretildi (PHP=${php_ver}). DB_NAME/DB_USER/DB_PASS ve REDIS_* alanları BİLİNMİYOR, BOŞ bırakıldı — bu domain bir veritabanı/Redis kullanıyorsa parolaları ELLE belirleyip dosyaya yazmanız gerekir (aksi halde 'domain repair' bu adımları sessizce atlar); kullanmıyorsa (ör. statik site) boş kalması ZARARSIZDIR."
    log_action "domain repair/harden-fpm: '.credentials' yeniden üretildi (${domain}, php=${php_ver}, DB/Redis alanları boş)"
    return 0
}

# ─── Hayalet FPM pool.d dosyalarının temizliği (GÜVENLİK DENETİMİ EKİ —
# ikinci dereceden hasar: hayalet domain düzeltmesi kaynağı kapattı ama
# ZATEN ÜRETİLMİŞ kalıntı filoyu bloke etmeye devam ediyordu) ───
# HOST bulgusu (srvctl-jammy): önceki bir 'repair --all' çalıştırması,
# hayalet '/var/www/html' için 'user = web_html' (VAR OLMAYAN bir sistem
# kullanıcısı) içeren bir 'pool.d/html.conf' YAZMIŞTI (hayalet-tespiti
# eklenmeden ÖNCE — bkz. _domain_repair_is_ghost). php-fpm böyle bir havuzu
# KABUL ETMEZ — TEK bu dosya yüzünden paylaşılan php<ver>-fpm.service HİÇ
# BAŞLAYAMIYOR ('Restart=on-failure' döngüsü → "start request repeated too
# quickly" rate-limit). Sonuç: o php sürümünü kullanan HİÇBİR YENİ domain
# eklenemiyordu — 'domain add' 4/10. adımda (PHP-FPM pool) ölüyordu.
# Hayalet-tespiti kaynağı KAPATTI (yeni kalıntı ÜRETİLMEZ) ama zaten var
# olan kalıntıyı TEMİZLEMİYORDU — kullanıcı komut satırından çıkamayacağı
# bir çıkmaza düşüyordu ('domain add' çalışmıyor, eski 'repair' de bu
# dosyayı kaldırmıyordu).
#
# KARAR — burada OTOMATİK SİL, '.credentials' kararından (yalnız raporla,
# silme) BİLİNÇLİ olarak FARKLI: bir pool.d/*.conf dosyası SAF altyapı
# konfigürasyonudur — hiçbir sır/parola/kullanıcı verisi İÇERMEZ (bkz.
# templates/php-fpm/pool.conf.tpl — DB/Redis kimlikleri '.credentials'ta,
# BURADA değil) ve 'user = <var olmayan sistem kullanıcısı>' HİÇBİR meşru
# senaryoda geçerli olamaz: gerçek bir domain'in web_user'ı _domain_add'in
# İLK adımından beri HER ZAMAN var olur (AYNI sinyal —
# _domain_repair_is_ghost başlık yorumuna bkz., o fonksiyonda da 'id
# web_<sname>' kullanılıyor). '.credentials'ta kaybedilecek YENİDEN
# ÜRETİLEMEZ bir değer (üretilmiş parola) varken, burada YOK; buna karşın
# BIRAKMANIN bedeli somut ve yüksek: TEK bir kalıntı dosya o php sürümünü
# paylaşan TÜM filonun 'domain add'ini kilitler. Yine de SESSİZ değil:
# silinen HER dosyanın TAM YOLU hem kullanıcıya (warn) hem log_action'a
# yazılır.
#
# PREDİKAT DEĞİL — yan etkili, koşulsuz döner (bir php sürümünün pool.d'si
# henüz yoksa/boşsa bu HATA değildir).
_domain_fpm_purge_ghost_pools() {
    local php_version="$1"
    local pool_dir="${SRVCTL_PHP_POOL_DIR:-/etc/php/${php_version}/fpm/pool.d}"
    [[ -d "$pool_dir" ]] || return 0

    local conf pool_user
    for conf in "${pool_dir}"/*.conf; do
        [[ -f "$conf" ]] || continue
        # 'www.conf'(.disabled) bu taramanın kapsamı DIŞI — srvctl-yönetimli
        # değil, init.sh tarafından zaten devre dışı bırakılıp yönetiliyor
        # (bkz. lib/init.sh:_install_php).
        [[ "$(basename "$conf")" == "www.conf" ]] && continue
        pool_user=$(grep -m1 -E '^[[:space:]]*user[[:space:]]*=' "$conf" 2>/dev/null \
            | sed -E 's/^[^=]*=[[:space:]]*//' | tr -d '[:space:]')
        [[ -n "$pool_user" ]] || continue
        if ! id "$pool_user" &>/dev/null; then
            warn "Hayalet FPM havuzu bulundu ve KALDIRILDI: ${conf} (var olmayan sistem kullanıcısı: '${pool_user}' — bu dosya TEK BAŞINA paylaşılan php${php_version}-fpm servisinin hiç başlamamasına yol açabiliyordu)"
            log_action "hayalet pool.d dosyası kaldırıldı: ${conf} (user=${pool_user} sistemde yok)"
            rm -f -- "$conf"
        fi
    done
}

# Kökün açtığı günlükler (nginx access/error, FPM master/access/slow) kiracı ağacının DIŞINDA durur.
# ${SRVCTL_DOMAIN_LOG_ROOT} 751 root; <alan> dizini 750 root:<web_user>. Önceden var olan dizin kök-yalnız değilse
# (başka sahip, grup/diğer yazılabilir, bağ, düz dosya) sahiplenilmez, REDDEDİLİR; yoksa oluşturulur.
_domain_log_dir_ensure() {
    local domain="$1" web_user="$2" d
    validate_domain "$domain" || return 1
    for d in "$SRVCTL_DOMAIN_LOG_ROOT" "${SRVCTL_DOMAIN_LOG_ROOT}/${domain}"; do
        [[ -e "$d" || -L "$d" ]] || continue
        _dir_root_only "$d" && continue
        security_event "günlük dizini REDDEDİLDİ: '${d}' önceden var ve kök-yalnız değil (başka sahip, grup/diğer yazılabilir, sembolik bağ ya da dizin değil) — sahiplenilmedi"
        return 1
    done
    secure_dir "$SRVCTL_DOMAIN_LOG_ROOT" 751 || return 1
    secure_dir "${SRVCTL_DOMAIN_LOG_ROOT}/${domain}" 750 "root:${web_user}" || return 1
    _dir_root_only "$SRVCTL_DOMAIN_LOG_ROOT" && _dir_root_only "${SRVCTL_DOMAIN_LOG_ROOT}/${domain}"
}

# logrotate dosyası şablondan üretilir (domain add ve repair aynı yolu kullanır).
_domain_write_logrotate() {
    local domain="$1" sname="$2" web_user="$3" php_ver="$4"
    local target="${SRVCTL_LOGROTATE_DIR:-/etc/logrotate.d}/srvctl-${sname}"
    _reject_symlink "$target" "logrotate" || return 1
    render_template "${SRVCTL_TEMPLATES}/logrotate/domain.tpl" \
        "DOMAIN=${domain}" \
        "WEB_USER=${web_user}" \
        "WEB_ROOT=${WEB_ROOT}" \
        "PHP_VERSION=${php_ver}" \
        "SAFE_NAME=${sname}" \
        > "$target"
}

# Mevcut alanın vhost'unda access_log/error_log yollarını yeni kök günlük dizinine taşır; logrotate'i yeniden üretir.
# Kiracı dizinindeki eski günlüklere dokunmaz (kök orada hiçbir şey açmaz/taşımaz). Başarısızlıkta vhost eski haline döner.
_domain_repair_log_paths() {
    local domain="$1" sname="$2" web_user="$3" php_ver="$4"
    local vhost="${SITES_AVAILABLE:-/etc/nginx/sites-available}/${domain}.conf"
    local vdir="${vhost%/*}" custom="${SRVCTL_NGINX_CUSTOM_DIR:-/etc/nginx/custom.d}/${sname}"
    local old="${WEB_ROOT}/${domain}/logs/" new="${SRVCTL_DOMAIN_LOG_ROOT}/${domain}/"
    local bak tmp line nl left="" changed=0 rc=0

    if [[ -L "$vhost" ]]; then
        security_event "domain repair günlük yolu REDDEDİLDİ (${domain}): vhost sembolik bağ: ${vhost}"
        return 1
    fi
    if [[ ! -f "$vhost" ]]; then
        warn "domain repair günlük yolu: vhost düz dosya değil/yok (${vhost})"
        return 1
    fi
    if ! _dir_root_only "$vdir"; then
        security_event "domain repair günlük yolu REDDEDİLDİ (${domain}): ${vdir} kök-yalnız dizin değil"
        return 1
    fi

    bak="$(mktemp "${vdir}/.srvctl-vhost-bak.XXXXXX")" || return 1
    if ! tmp="$(mktemp "${vdir}/.srvctl-vhost-new.XXXXXX")"; then
        rm -f -- "$bak"
        return 1
    fi
    if ! cp -p -- "$vhost" "$bak"; then
        rm -f -- "$bak" "$tmp"
        return 1
    fi

    {
        while :; do
            nl=$'\n'
            if ! IFS= read -r line; then
                [[ -n "$line" ]] || break
                nl=""
            fi
            if [[ "$line" =~ ^[[:space:]]*(access_log|error_log)[[:space:]] && "$line" == *"$old"* ]]; then
                line="${line%%"$old"*}${new}${line#*"$old"}"
                changed=$((changed + 1))
            fi
            printf '%s%s' "$line" "$nl"
        done
    } < "$vhost" > "$tmp" || rc=1

    if (( rc == 0 && changed > 0 )); then
        if chmod "$(_stat_mode "$vhost")" "$tmp"; then
            chown "$(_stat_owner "$vhost"):$(_stat_group "$vhost")" "$tmp" 2>/dev/null || true
            mv -f -- "$tmp" "$vhost" || rc=1
        else
            rc=1
        fi
    fi
    rm -f -- "$tmp"

    # Kapalı kalan doğrulama: eski önek vhost'ta ya da custom.d'de kaldıysa (sabit metin) geri al.
    if (( rc == 0 )); then
        left="$(grep -lF -- "$old" "$vhost" 2>/dev/null; if [[ -d "$custom" ]]; then grep -rlF -- "$old" "$custom" 2>/dev/null; fi)" || true
        if [[ -n "$left" ]]; then
            security_event "domain repair günlük yolu REDDEDİLDİ (${domain}): eski kiracı günlük yolu şu dosyalarda kaldı, vhost geri alındı: ${left//$'\n'/ }"
            rc=1
        fi
    fi

    if (( rc == 0 && changed > 0 )); then
        if nginx -t >/dev/null 2>&1; then
            systemctl reload nginx >/dev/null 2>&1 || { warn "nginx reload başarısız (${domain}) — vhost geri alındı"; rc=1; }
        else
            warn "nginx -t başarısız (${domain}) — vhost geri alındı"
            rc=1
        fi
    fi

    if (( rc != 0 )); then
        mv -f -- "$bak" "$vhost" || warn "vhost yedeği geri konamadı: ${bak}"
    else
        rm -f -- "$bak"
        (( changed == 0 )) || success "Kök günlükleri kiracı ağacı dışına taşındı: ${new}"
    fi

    _domain_write_logrotate "$domain" "$sname" "$web_user" "$php_ver" || rc=1
    return "$rc"
}

_domain_repair() {
    local target="$1"
    [[ -z "$target" ]] && error "Kullanım: srvctl domain repair <domain> | --all"
    # Fail-closed: repair'in son adımı /_fm 403 kökünü kurar (domconf.sh). domconf yüklenemiyorsa
    # kök KURULAMAZ; ESKİDEN yalnız uyarı + rc 0 idi ("Domain onarıldı", köksüz alan). Artık HİÇBİR
    # yan etkiden (FPM/AppArmor/DB/Redis/slice) ÖNCE reddedilir — add/fm-auth/fm-root/nginx-audit ile aynı kural.
    _domain_load_conf_lib || error "domconf modülü yüklenemedi — repair yan etkilerden ÖNCE iptal edildi (fail-closed: /_fm 403 kökü kurulamazdı)"

    if [[ "$target" == "--all" ]]; then
        header "Tüm Domainler Onarılıyor..."
        # ─── GÜVENLİK DENETİMİ EKİ (fail-open raporlama düzeltmesi) ───
        # ESKİDEN: '_domain_repair "$domain"' çıplak çağrılıyordu (dönüş
        # değeri YOK SAYILIYORDU) ve döngü sonunda KOŞULSUZ
        # 'success "Tüm domainler onarıldı."' + implicit EXIT=0 basılıyordu.
        # HOST'ta ölçüldü (srvctl-jammy): FPM unit aktif edilemeyen bir
        # domain'de bile (izole unit durdurulmuş/disable edilmiş, site
        # KAPALI) çıktı "✓ Domain onarıldı." + "✓ Tüm domainler onarıldı." +
        # EXIT=0 basıyordu — bir cron/betik yalnız exit kodunu kontrol
        # ederse her şeyin yolunda olduğunu SANIR (composer/privdrop'ta
        # yakalanan sınıfla AYNI). Artık her domain'in GERÇEK dönüş değeri
        # toplanır; TEK bir domain başarısız olsa bile DÖNGÜ DEVAM EDER
        # (toplu iş yarıda kesilmez) ama SONUÇ dürüst: kaç domain başarısız
        # olduğu yazılır ve en az biri başarısızsa fonksiyon SIFIRDAN FARKLI
        # döner. NOT: 'set -e' altında çıplak '_domain_repair "$domain"'
        # çağrısı, fonksiyon 1 dönünce TÜM döngüyü/'--all' komutunu
        # KOŞULSUZ sonlandırırdı (bkz. CLAUDE.md/proje kuralı — koşul
        # olmayan bağlamda non-zero exit script'i düşürür); bu yüzden çağrı
        # 'if ! ...' ile GUARD'lanır.
        #
        # GÜVENLİK DENETİMİ EKİ (kendi kendini sahiplenme döngüsü — HOST'ta
        # ölçüldü): buradaki numaralandırma ESKİDEN '${WEB_ROOT}/*/' üzerinde
        # HAM bir glob'du — 'domain list'/'security audit' gibi diğer
        # tüketicilerin kullandığı 'list_all_domains()' (lib/core.sh)
        # sözleşmesini ATLIYORDU. Artık AYNI sözleşme kullanılıyor (tekilleşme)
        # VE ONA EK OLARAK 'list_all_domains()'in çıktısı
        # '_domain_repair_is_ghost' ile bir kez daha süzülüyor — yalnız
        # 'list_all_domains()'e geçmek TEK BAŞINA yetmezdi: o fonksiyonun
        # işareti '.credentials' ve repair'in KENDİSİ tam olarak bu dosyayı
        # üretiyor (bkz. '_domain_repair_is_ghost' başlık yorumu — kendi
        # kendini doğrulayan döngü). Hayalet bulunan her dizin AÇIKÇA
        # raporlanır (bkz. '_domain_repair_ghost_report') ve ATLANIR — ne
        # 'failed_domains'e ne de 'repair_total'e sayılır: bu, gerçek
        # domain başarısızlıklarını sabit bir "nginx varsayılan dizini"
        # gürültüsünden AYIRIR (bu ayrım olmadan düzeltmenin dürüst
        # exit-kodu değeri, HER standart sunucuda '/var/www/html' yüzünden
        # SIFIRLANIRDI).
        local -a failed_domains=()
        local -a ghost_domains=()
        local repair_total=0
        # FM adımı alan başına nginx reload ETMEZ; yazım yapan alanlar bu dosyaya not düşer
        # (her alan alt kabukta koşar); dosya boş değilse (hiçbir alan yazmadıysa nginx -t/reload YOK) döngü sonunda TEK 'nginx -t' + TEK reload.
        local _fm_pending=""
        _fm_pending=$(mktemp) || _fm_pending=""
        if [[ -n "$_fm_pending" ]]; then export _DOMAIN_REPAIR_FM_PENDING="$_fm_pending"; fi
        while IFS= read -r domain; do
            [[ -n "$domain" ]] || continue
            if _domain_repair_is_ghost "$domain"; then
                ghost_domains+=("$domain")
                _domain_repair_ghost_report "$domain"
                continue
            fi
            repair_total=$((repair_total + 1))
            # GÜVENLİK DENETİMİ EKİ (MADDE 1 yan bulgusu — list_all_domains'in
            # ikinci kapısı açıldıktan SONRA ortaya çıkan yeni bir çökme yolu):
            # '_domain_repair' tek bir domain için 'read_credentials'/
            # '_domain_read_framework'/'_domain_framework_declared' (core.sh)
            # üzerinden 'error()' çağırabilir — hardened bir domain'de
            # '.credentials'/'.srvctl-meta' root-owned DEĞİLSE (tamper) bu
            # fonksiyonlar KOŞULSUZ 'exit 1' eder. 'error()' bir RETURN değil,
            # gerçek bir 'exit'tir; çıplak (subshell'siz) bir çağrıda bu
            # yalnız BU domain'in onarımını değil, TÜM '--all' SÜRECİNİ
            # (döngünün geri kalanını) SESSİZCE yarıda keserdi — HOST mutasyon
            # testiyle doğrulandı: hardened+'.credentials'sız bir domain'den
            # SONRA gelen alfabetik sırada bir domain HİÇ işlenmiyordu, ne
            # "TAMAMLANAMADI" özeti ne de dönüş değeri asla basılmıyordu
            # (process anında ölüyordu). Bu yol ÖNCEDEN ulaşılamazdı — böyle
            # bir domain '.credentials' yokluğu yüzünden 'list_all_domains()'
            # tarafından zaten ELENİYORDU; ikinci kapı (web_<sname> kullanıcı
            # varlığı) bu domainleri artık GÖRÜNÜR kıldığından bu çökme yolu
            # '--all' için YENİ ortaya çıktı. Çözüm: her domain'in onarımı
            # bir ALT-KABUKTA ('( ... )') çalıştırılır — 'exit' yalnız o alt
            # kabuğu sonlandırır, DÖNÜŞ KODU normal şekilde '$?' ile geri
            # gelir ve 'if !' bunu her zamanki gibi 'başarısız' sayar; döngü
            # KESİLMEDEN devam eder (tek domain kaybı, toplu iş KAYBOLMAZ).
            if ! ( _domain_repair "$domain" ); then
                failed_domains+=("$domain")
            fi
        done < <(list_all_domains)
        unset _DOMAIN_REPAIR_FM_PENDING
        if [[ -n "$_fm_pending" && -s "$_fm_pending" ]]; then
            if nginx -t >/dev/null 2>&1 && systemctl reload nginx >/dev/null 2>&1; then
                success "nginx TEK sefer reload edildi (FM dosyası yenilenen alanlar: $(tr '\n' ' ' < "$_fm_pending"))"
            else
                warn "FM dosyaları yazıldı ama toplu 'nginx -t'/reload BAŞARISIZ — çalışan nginx eski yapılandırmada kalmış olabilir (FM HÂLÂ AÇIK OLABİLİR); 'nginx -t' ve 'systemctl status nginx' ile denetleyin"
                failed_domains+=("(nginx-reload)")
            fi
        fi
        if [[ -n "$_fm_pending" ]]; then rm -f -- "$_fm_pending"; fi
        if [[ "${#failed_domains[@]}" -eq 0 ]]; then
            if [[ "${#ghost_domains[@]}" -gt 0 ]]; then
                success "Tüm GERÇEK domainler onarıldı (${repair_total}/${repair_total}) — ${#ghost_domains[@]} hayalet kalıntı ATLANDI (yukarıya bakın): ${ghost_domains[*]}"
            else
                success "Tüm domainler onarıldı (${repair_total}/${repair_total})."
            fi
            return 0
        else
            warn "Onarım TAMAMLANAMADI: ${#failed_domains[@]}/${repair_total} domain başarısız: ${failed_domains[*]}"
            warn "Her biri için ayrıntılı hata yukarıda — tek tek 'srvctl domain repair <domain>' ile tekrar deneyin."
            return 1
        fi
    fi

    domain_exists "$target" || error "Domain bulunamadı: ${target}"
    # GÜVENLİK DENETİMİ EKİ: doğrudan 'srvctl domain repair <ad>' çağrısı da
    # AYNI hayalet kontrolünden geçer — 'domain_exists' yalnız dizin+ad
    # sözdizimini doğrular (bkz. core.sh), nginx'in '/var/www/html' gibi
    # srvctl-DIŞI bir dizinini ELEMEZ. Bu kontrol olmadan operatör elle de
    # olsa bir hayalet dizine '.credentials'/AppArmor profili YAZDIRABİLİRDİ.
    if _domain_repair_is_ghost "$target"; then
        _domain_repair_ghost_report "$target"
        error "'${target}' bir srvctl domain'i gibi görünmüyor (web kullanıcısı yok) — onarım İPTAL EDİLDİ, yukarıya bakın."
    fi
    # Harden edilmemiş alanda kök, kiracının yazabildiği dizinde bağ izler ve FPM'i yeniden
    # başlatıp siteyi düşürebilir: onarım hiçbir şeye dokunmadan reddedilir.
    if ! _dir_root_only "${WEB_ROOT}/${target}"; then
        security_event "domain repair REDDEDİLDİ (${target}): alan dizini kök sahipli/grup-diğer yazılamaz değil"
        error "Onarım reddedildi: '${target}' alan dizini kök-yalnız değil (harden edilmemiş) — önce 'srvctl security harden-fs ${target} --apply'"
    fi
    # KUSUR 3 (designwestgate.art): ghost DEĞİLSE ama '.credentials' hiç
    # yoksa, aşağıdaki 'read_credentials' hardened bir domainde fail-closed
    # 'tamper' reddi verip repair'in KENDİSİNİ bloke ederdi — bkz.
    # _domain_ensure_credentials başlık yorumu. Yalnız dosya GERÇEKTEN
    # eksikse üretir, var olana DOKUNMAZ.
    _domain_ensure_credentials "$target"
    read_credentials "$target"
    local base="${WEB_ROOT}/${target}"
    # PHP sürümü _derive_php ile DOĞRULANMIŞ biçimde alınır (assert_php_version) —
    # ham '.credentials' değeri path/komut enjekte edemesin (O2/K3 sertleştirmesi;
    # _domain_remove/_domain_clone zaten aynı deseni kullanıyordu, repair atlanmıştı).
    local php_ver; php_ver=$(_derive_php "$target" "${DEFAULT_PHP_VERSION}")
    # Kimlikler (sname/web_user/db_name/db_user) HER ZAMAN safe_name'den türetilir;
    # .credentials içindeki SAFE_NAME/WEB_USER/DB_NAME/DB_USER alanlarına GÜVENİLMEZ.
    # Henüz hardened olmayan (harden-fs uygulanmamış) bir domainde bu dosya
    # web_<domain> tarafından tamper edilebilirse, dosyadan okunan bir DB adı/
    # kullanıcısı ele geçirilmiş kiracının BAŞKA bir kiracının şemasına
    # CREATE USER/GRANT almasına yol açar (Faz 1/T2 tehdit modeli).
    local sname; sname=$(safe_name "$target")
    local web_user="web_${sname}"
    local db_name="db_${sname}"
    local db_user="usr_${sname}"
    local redis_user="redis_${sname}"
    local redis_prefix="${REDIS_PREFIX:-${sname}:}"
    if ! [[ "$redis_prefix" =~ ^[a-z0-9_]+:$ ]]; then
        warn "REDIS_PREFIX beklenmeyen karakter içeriyor (${target}) — tamper şüphesi, '${sname}:' kullanılıyor"
        redis_prefix="${sname}:"
    fi
    # ─── K3 DÜZELTMESİ (denetim DALGA 4 — KRİTİK) ───
    # db_pass/redis_pass kimlik/grant KAPSAMINI belirlemez ama artık DOĞRUDAN
    # SQL heredoc'una ve tek satırlık Redis ACL metnine GÖMÜLÜYOR — ikisi de
    # birer string-enjeksiyon sink'i. Henüz hardened olmayan bir domainde
    # .credentials web_user tarafından silinip YENİDEN YAZILABİLİR
    # (_require_owned_or_warn bu durumda yalnız warn verip 0 döner — core.sh).
    # Saldırgan ör. DB_PASS="x'; GRANT ALL PRIVILEGES ON *.* TO 'usr_evil'@'127.0.0.1' ...; --"
    # ya da REDIS_PASS="x ~* &* +@all" yazarsa root MySQL oturumuna SQL enjekte
    # edebilir ya da Redis ACL satırına (boşlukla ayrılmış token'lar — printf
    # TEK satır üretir) fazladan token ekleyip '~*' ile TÜM anahtarlara
    # erişebilirdi. generate_password() yalnızca [A-Za-z0-9] üretir (core.sh) —
    # bu karakter seti, kullanmadan ÖNCE beyaz liste olarak uygulanır; uymayan
    # (tampered) bir değer ASLA SQL/ACL'e akmaz — bunun yerine YENİ bir parola
    # üretilip fonksiyon sonunda .credentials'a GERİ YAZILIR (dosya bu
    # vesileyle kanonik hale döner; sonraki 'domain repair' aynı tamper'ı
    # tekrar bulmaz).
    local db_pass="${DB_PASS:-}"
    if [[ -n "$db_pass" ]] && ! [[ "$db_pass" =~ ^[A-Za-z0-9]+$ ]]; then
        warn "DB_PASS beklenmeyen karakter içeriyor (${target}) — tamper şüphesi, yeni parola üretiliyor"
        db_pass=$(generate_password 24)
    fi
    local redis_pass="${REDIS_PASS:-}"
    if [[ -n "$redis_pass" ]] && ! [[ "$redis_pass" =~ ^[A-Za-z0-9]+$ ]]; then
        warn "REDIS_PASS beklenmeyen karakter içeriyor (${target}) — tamper şüphesi, yeni parola üretiliyor"
        redis_pass=$(generate_password 24)
    fi
    local redis_ws_pass="${REDIS_WS_PASS:-}"
    if [[ -n "$redis_ws_pass" ]] && ! [[ "$redis_ws_pass" =~ ^[A-Za-z0-9]+$ ]]; then
        warn "REDIS_WS_PASS beklenmeyen karakter içeriyor (${target}) — tamper şüphesi, yeni parola üretiliyor"
        redis_ws_pass=""
    fi

    header "Domain Onarılıyor: ${target}"

    # ─── GÜVENLİK DENETİMİ EKİ: genel başarı takibi ───
    # 'repair' birden fazla BAĞIMSIZ alt-sistemi (chroot, FPM, AppArmor,
    # DB/Redis, credentials) yeniden kurar; bunlardan biri başarısız olsa
    # bile KALAN adımlar mümkün olduğunca çalışmaya devam eder — bu KASITLI
    # (kısmi onarım, hiç onarım yapmamaktan iyidir). Ama fonksiyon SONUNDA
    # koşulsuz "✓ Domain onarıldı" basmak YANLIŞ GÜVENCE üretir — HOST'ta
    # ölçüldü (srvctl-jammy): FPM unit aktif edilemeyen (site fiilen KAPALI)
    # bir domain'de bile bu mesaj + EXIT=0 basılıyordu. 'repair_failed'
    # aşağıdaki adımlar boyunca gerçek durumu izler; fonksiyon sonunda mesaj
    # VE dönüş değeri buna göre seçilir (bkz. fonksiyon sonu).
    local repair_failed=false

    # ─── Kökün açtığı günlükler kiracı ağacının dışında. Dizin kurulamazsa FPM'e dokunulmadan çıkılır. ───
    if ! _domain_log_dir_ensure "$target" "$web_user"; then
        security_event "domain repair REDDEDİLDİ (${target}): ${SRVCTL_DOMAIN_LOG_ROOT}/${target} kök-yalnız kurulamadı (sembolik bağ, düz dosya ya da sahiplik) — hiçbir şey değiştirilmedi"
        return 1
    fi
    if ! _domain_repair_log_paths "$target" "$sname" "$web_user" "$php_ver"; then
        repair_failed=true
        warn "Kök günlük yolları taşınamadı (${target}) — vhost eski haliyle kaldı; ayrıntı yukarıda"
    fi

    # ─── public_html / current onarımı (KARAR REVİZYONU — artık BURADA
    # ONARILIYOR, bkz. _domain_repair_fix_docroot başlık yorumu) ───
    # FPM config-test/aktivasyon adımından (2/4) ÖNCE çağrılır ki 'chdir'
    # invariant'ı düzeltilmiş olarak o adıma girilsin.
    _domain_repair_fix_docroot "$target" "$base" "$web_user"

    # ─── Deploy kilit dizini sahiplik onarımı (KRİTİK güvenlik) ───
    # MEVCUT kurulumlarda dizin '700 web_<sname>:web_<sname>' olarak duruyor
    # olabilir; kaynak kodu düzeltmek bunu tek başına kapatmaz. Bkz.
    # _domain_repair_lock_dir başlık yorumu. 'set -e' altında çıplak çağrı
    # 1 dönünce TÜM repair'i düşürürdü — 'if !' ile guard'lanır ve gerçek
    # sonuç 'repair_failed' üzerinden dürüstçe raporlanır.
    if ! _domain_repair_lock_dir "$target" "$sname" "$web_user"; then
        repair_failed=true
    fi

    step "1/4" "Chroot kütüphaneleri güncelleniyor (PHP ${php_ver})..."
    if ! _apply_chroot_php_deps "${base}" "${php_ver}"; then
        repair_failed=true
        warn "Chroot kütüphane kopyası REDDEDİLDİ (${target}) — 'srvctl security harden-fs ${target} --apply' sonrası tekrar deneyin"
    fi
    if ! _chroot_bootid_ensure "${base}"; then
        repair_failed=true
        warn "boot_id salt okur bağı kurulamadı (${target}) — 'srvctl security harden-fs ${target} --apply' sonrası tekrar deneyin"
    fi

    step "2/4" "PHP-FPM Pool ve AppArmor yapılandırmaları yenileniyor..."
    # AppArmor FPM'DEN ÖNCE: FPM ana süreci /var/log/srvctl/<alan>/ günlüklerini yeni profilin kuralıyla açar
    # (eski profil altında başlayan birim günlüğü açamaz ve devre dışı kalır).
    # Profil yüklenemediyse FPM adımı ATLANIR: yeniden başlayan FPM yeni günlük yollarını eski profille açamayıp ölürdü.
    local aa_ok=true
    if _domain_render_apparmor_profiles "$target" "$php_ver"; then
        success "AppArmor profilleri enforce modda: srvctl-${sname}, srvctl-${sname}-cli"
    else
        aa_ok=false
        repair_failed=true
        warn "AppArmor profil(ler)i enforce modda DEĞİL — FPM adımı ATLANDI, FPM eski hâliyle çalışmaya devam ediyor (${target}); 'aa-status' ile kontrol edip 'srvctl domain repair ${target}' ile tekrar deneyin"
    fi
    # ─── İZOLASYON-FARKINDA POOL HEDEFİ (BLOKE EDİCİ düzeltme — gerçek Ubuntu
    #     22.04 VM'de kanıtlandı) ───
    # ESKİDEN bu adım KOŞULSUZ paylaşılan pool.d/'ye yazıyordu. Domain
    # DOMAIN_ISOLATED_FPM=true (varsayılan) ile per-domain unit'e
    # (srvctl-fpm-<sname>.service, config: ${SRVCTL_FPM_DIR:-/etc/srvctl/fpm}/
    # <sname>.conf) geçmişse, bu koşulsuz yazım pool tanımını PAYLAŞILAN
    # master'a GERİ KOYUYORDU: aynı unix socket'i artık İKİ master (izole unit
    # + paylaşılan master) tanımlıyor; izole unit socket'i zaten bind ettiğinden
    # paylaşılan master 'status=78' (config hatası) ile ölüyor ve BİR SONRAKİ
    # 'domain add' (önce paylaşılan pool'a yazıp master'ı başlatan akış) bu
    # noktadan itibaren HER ZAMAN başarısız oluyordu (VM'de ölçülen belirti:
    # "php8.3-fpm.service failed... Main PID ... status=78").
    # 'Kullanılıyor mu' durumu META TERCİHİNE bakılarak DEĞİL (o yalnız
    # BEYANDIR — _domain_isolated_fpm_effective; migrasyon başarısız kalmış
    # olabilir) dosya sisteminin GERÇEK haline bakılarak belirlenir —
    # _domain_php_switch'teki (satır ~2551) AYNI desen.
    local php_pool_dir="${SRVCTL_PHP_POOL_DIR:-/etc/php/${php_ver}/fpm/pool.d}"
    local isolated_conf="${SRVCTL_FPM_DIR:-/etc/srvctl/fpm}/${sname}.conf"
    local shared_pool="${php_pool_dir}/${sname}.conf"
    local using_isolated_fpm=false
    [[ -f "$isolated_conf" ]] && using_isolated_fpm=true

    # GÜVENLİK DENETİMİ EKİ: bu domain'in kendi işini yapmadan ÖNCE, aynı php
    # sürümünün pool.d'sindeki hayalet kalıntıları temizle — bkz.
    # _domain_fpm_purge_ghost_pools başlık yorumu. Bu, operatörün
    # 'srvctl domain repair --all' ile fleet'i PROAKTİF temizleyebilmesini
    # sağlar (bir sonraki 'domain add' bu temizliğe muhtaç kalmadan önce).
    _domain_fpm_purge_ghost_pools "$php_ver"

    # Birim durdurulmadan ÖNCE yeni yapılandırma doğrulanır; geçmezse FPM'e dokunulmaz (bkz. _domain_fpm_precheck).
    local fpm_ok=true
    if $aa_ok && $using_isolated_fpm && ! _domain_fpm_precheck "$target" "$php_ver"; then
        fpm_ok=false
        repair_failed=true
        warn "Yeni FPM yapılandırması doğrulanamadı — FPM'e DOKUNULMADI, eski yapılandırmayla çalışmaya devam ediyor (${target}); yukarıdaki hatayı düzeltip 'srvctl domain repair ${target}' ile tekrar deneyin"
    fi

    if ! $aa_ok; then
        info "FPM adımı atlandı (AppArmor profili yüklenemedi) — pool/unit yeniden üretilmedi, FPM durdurulmadı"
    elif ! $fpm_ok; then
        info "FPM adımı atlandı (yeni yapılandırma doğrulanamadı) — pool/unit yeniden üretilmedi, FPM durdurulmadı"
    elif $using_isolated_fpm; then
        info "Domain izole FPM unit kullanıyor (srvctl-fpm-${sname}.service) — pool tanımı paylaşılan pool.d/'ye DEĞİL izole hedefe yazılacak"
        # Unit'i ÖNCE durdur ki render+activate ESKİ config'le çalışır kalmasın
        # (zaten aktif bir unit'te 'enable --now' no-op'tur, yeni config'i
        # YÜKLEMEZ — _domain_php_switch'teki AYNI desen).
        systemctl stop "srvctl-fpm-${sname}.service" 2>/dev/null || true
        _domain_render_fpm_unit "$target" "$php_ver"
        if _domain_activate_fpm_unit "$target"; then
            success "İzole FPM unit yenilendi: srvctl-fpm-${sname}.service"
        else
            # GÜVENLİK DENETİMİ EKİ: HOST'ta doğrulandı — bu dal başarısız
            # olduğunda '_domain_activate_fpm_unit' unit'i ZATEN disable+stop
            # etmiş durumda (fail-closed — kendi başlık yorumuna bkz.).
            # Yukarıda BİZ de repair başlamadan unit'i durdurmuştuk; yani
            # BURADAN itibaren domain'in FPM'i KESİN KAPALI ve bu 'repair'
            # çağrısı onu GERİ AÇAMADI. Eskiden bu yalnız "elle deneyin" diye
            # warn ediyordu ve fonksiyon sonunda yine de "✓ Domain onarıldı"
            # basıyordu — kullanıcı sitenin şu an tamamen KAPALI olduğunu
            # buradan ASLA öğrenemiyordu (Bulgu 1 — journalctl'de doğrulandı:
            # unit repair ÖNCESİ aktifken repair SONRASI 'inactive').
            repair_failed=true
            warn "İzole FPM unit AKTİF EDİLEMEDİ — bu domain ŞU AN KAPALI kaldı (unit durduruldu, eskisi gibi ÇALIŞMIYOR): srvctl-fpm-${sname}.service"
            warn "Elle deneyin: srvctl security harden-fpm ${target} --apply"
        fi

        # ─── Kalıntı temizliği (madde 3 — bozuk MEVCUT kurulumları onar) ───
        # Bu bug'a DAHA ÖNCE çarpmış bir sunucuda "izole unit VAR + pool.d'de
        # AYNI isimde kalıntı VAR" durumu kalmış olabilir (yukarıdaki dal bunu
        # artık ÜRETMEZ, ama GEÇMİŞTE üretilmiş olabilir). Kalıntı paylaşılan
        # master'ın socket çakışmasıyla 'status=78' ile ölmeye devam etmesine
        # yol açar — kaldırılıp master toparlanır.
        if [[ -f "$shared_pool" ]]; then
            warn "Paylaşılan pool.d'de kalıntı bulundu (${shared_pool}) — izole unit'le socket çakışması yaratıyordu, kaldırılıyor"
            rm -f -- "$shared_pool"
            if compgen -G "${php_pool_dir}/*.conf" > /dev/null 2>&1; then
                systemctl reset-failed "php${php_ver}-fpm" 2>/dev/null || true
                systemctl reload "php${php_ver}-fpm" 2>/dev/null || systemctl restart "php${php_ver}-fpm" 2>/dev/null || true
                info "Paylaşılan php${php_ver}-fpm başka domain(ler) için hâlâ havuz barındırıyor — yeniden yüklendi"
            else
                systemctl stop "php${php_ver}-fpm" 2>/dev/null || true
                systemctl disable "php${php_ver}-fpm" 2>/dev/null || true
                systemctl reset-failed "php${php_ver}-fpm" 2>/dev/null || true
                info "Paylaşılan php${php_ver}-fpm havuzsuz kaldı — durduruldu (tüm domainler izole unit'lerde)"
            fi
            log_action "domain repair: pool.d kalıntısı temizlendi (${target}) — izole unit socket çakışması onarıldı"
        fi
    else
        mkdir -p "$php_pool_dir" 2>/dev/null || true
        # Kaynak profili domain'in KENDİ meta beyanından (RESOURCE_PROFILE) okunur
        # — repair, 'domain add' anındaki '--resources=' seçimini sessizce
        # 'standard'a DÜŞÜRMEMELİ (bkz. _domain_render_fpm_unit ile AYNI desen).
        local repair_resource_profile; repair_resource_profile=$(_domain_read_resource_profile "$target")
        resource_profile_load "$repair_resource_profile"
        # BUG 2: disable_functions listesi framework'e göre türetilir (ci4'te
        # 'putenv' hariç) — bkz. _domain_disable_functions_for başlık yorumu.
        local repair_framework
        # shellcheck disable=SC2034  # okuma KASITLI (meta doğrulama yan etkisi); değer şablona fw_declared üzerinden gider
        repair_framework=$(_domain_read_framework "$target")
        # disable_functions gevşetmesi AÇIK beyan ister (bkz. _domain_framework_declared)
        local repair_fw_declared; repair_fw_declared=$(_domain_framework_declared "$target")
        render_template "${SRVCTL_TEMPLATES}/php-fpm/pool.conf.tpl" \
            "SAFE_NAME=${sname}" \
            "DOMAIN=${target}" \
            "WEB_USER=${web_user}" \
            "WEB_ROOT=${WEB_ROOT}" \
            "PHP_VERSION=${php_ver}" \
            "PM_MODE=${RES_PM_MODE}" "PM_MAX_CHILDREN=${RES_MAX_CHILDREN}" \
            "PM_START_SERVERS=${RES_PM_START_SERVERS}" \
            "PM_MIN_SPARE_SERVERS=${RES_PM_MIN_SPARE_SERVERS}" \
            "PM_MAX_SPARE_SERVERS=${RES_PM_MAX_SPARE_SERVERS}" \
            "MEMORY_LIMIT=${RES_MEMORY_LIMIT_MB}M" \
            "DISABLE_FUNCTIONS=$(_domain_disable_functions_for "$repair_fw_declared")" \
            > "$shared_pool"
    fi

    step "3/4" "Veritabanı yetkileri, parola senkronu ve Redis ACL yenileniyor..."
    if [[ -n "$db_name" && -n "$db_user" && -n "$db_pass" ]]; then
        # CREATE USER IF NOT EXISTS mevcut kullanıcıda no-op'tur — parola ESKİ
        # kalır. ALTER USER ile HER onarımda .credentials'taki parolaya
        # idempotent senkronlanır (aksi halde eski parola kalıp yeni DB
        # grant'i ile karışır → teşhisi zor bağlantı hatası).
        mysql --force << SQL
CREATE USER IF NOT EXISTS '${db_user}'@'localhost' IDENTIFIED BY '${db_pass}';
CREATE USER IF NOT EXISTS '${db_user}'@'127.0.0.1' IDENTIFIED BY '${db_pass}';
ALTER USER '${db_user}'@'localhost' IDENTIFIED BY '${db_pass}';
ALTER USER '${db_user}'@'127.0.0.1' IDENTIFIED BY '${db_pass}';
GRANT ALL PRIVILEGES ON \`${db_name}\`.* TO '${db_user}'@'localhost';
GRANT ALL PRIVILEGES ON \`${db_name}\`.* TO '${db_user}'@'127.0.0.1';
FLUSH PRIVILEGES;
SQL
    fi

    # Redis ACL: TEK KAYNAK olan _domain_build_redis_acl_line ile _domain_add
    # ile BİREBİR AYNI mantıkla yeniden üretilir (iki yerde ayrışma riski yok).
    # Bu, ör. 'redis-server' yeniden kurulumu sonrası kaybolan ACL girdisinin
    # onarılmasını sağlar.
    #
    # İKİ YÖNLÜ SESSİZ DEĞİŞİM KORUMASI (kullanıcı kararı — ÖLÇÜM: repair
    # ÖNCEDEN scripting_status'u DOĞRUDAN _domain_redis_scripting_mode(major)
    # çıktısından, o ÇALIŞTIRMADAKİ sürümle SIFIRDAN hesaplıyordu — domainin
    # '.srvctl-meta'sındaki ÖNCEKİ değere HİÇ bakmıyordu. Bu, host Redis 6→7'ye
    # yükseltildiğinde (ör. resmi depo geçişiyle) HİÇBİR '--redis-queue'
    # talebi olmayan domainlerin repair çalıştığında SESSİZCE 'enabled'a
    # dönmesine yol açardı — 'domain add'deki TAM OLARAK aynı sınıf regresyon,
    # bkz. _domain_redis_queue_gate. Düzeltme: repair bir CLI bayrağı ALMAZ
    # (idempotent bakım komutu); bunun yerine domainin BU çalıştırmadan
    # ÖNCEKİ REDIS_SCRIPTING meta değeri "operatör daha önce AÇIKÇA istedi
    # mi" sinyali olarak kullanılır — önceden 'enabled' ise kalıcı bir istek
    # gibi ele alınır (sürüm hâlâ izin veriyorsa AÇIK kalır, SESSİZCE
    # KAPANMAZ); önceden 'disabled'/'unknown'/meta hiç yoksa istek YOK
    # sayılır (sürüm sonradan izin verse bile SESSİZCE AÇILMAZ).
    # Dinleyici güveni ve users.acl kopyası ACL bölümünün başında BİR KEZ alınır; güvenilmezse
    # dosyaya hiç dokunulmaz (kiracı portu bağlayıp diskteki ACL'i zayıf yazdıramaz).
    local acl_skip=false acl_snap=""
    trap '[[ -z "${acl_snap:-}" ]] || rm -f -- "$acl_snap"' EXIT
    if ! _redis_acl_gate || ! acl_snap=$(_redis_acl_snapshot); then
        acl_skip=true
        repair_failed=true
        warn "GÜVENLİK: Redis ACL adımı ATLANDI (${target}) — dinleyici doğrulanamadı ya da users.acl kopyası alınamadı; /etc/redis/users.acl'e DOKUNULMADI. Redis'i doğrulayıp 'srvctl domain repair ${target}' ile tekrar deneyin."
    fi
    if [[ -n "$redis_user" && -n "$redis_pass" ]] && ! $acl_skip; then
        local prev_scripting_status
        prev_scripting_status=$(_domain_read_redis_scripting_status "$target")
        local redis_queue_prev_requested=false
        [[ "$prev_scripting_status" == "enabled" ]] && redis_queue_prev_requested=true

        _sed_inplace /etc/redis/users.acl "/^user ${redis_user} /d" 2>/dev/null || true
        local redis_major="" redis_minor="" base_scripting_flag base_scripting_status channel_status
        read -r redis_major redis_minor <<< "$(_redis_version_pair)"
        read -r base_scripting_flag base_scripting_status <<< "$(_domain_redis_scripting_mode "$redis_major")"
        channel_status=$(_redis_channel_isolation_mode "$redis_major" "$redis_minor")

        local scripting_flag scripting_status redis_queue_reason
        read -r scripting_flag scripting_status redis_queue_reason <<< \
            "$(_domain_redis_queue_gate "$base_scripting_flag" "$base_scripting_status" "$redis_queue_prev_requested")"

        local acl_line pubsub_status
        pubsub_status=$(_domain_redis_pubsub_status "$redis_major" "$channel_status")
        acl_line=$(_domain_build_redis_acl_line "$redis_user" "$redis_pass" "$sname" "$scripting_flag" "$channel_status" "$pubsub_status")
        echo "$acl_line" >> /etc/redis/users.acl
        redis_ws_pass=$(_domain_redis_ws_prepare "$target" "$(_domain_read_framework "$target")" "$channel_status" "$redis_ws_pass") || {
            repair_failed=true
            redis_ws_pass=""
        }

        local redis_admin_pass
        redis_admin_pass=$(grep "^REDIS_ADMIN_PASS=" "${SRVCTL_CONF}" 2>/dev/null | cut -d= -f2)
        if [[ -n "$redis_admin_pass" ]]; then
            # GÜVENLİK DENETİMİ EKİ (BUG 3 — core.sh sahibi agent'ın bulgusu):
            # 'redis-cli', sunucudan HERHANGİ bir yanıt aldığı sürece —
            # yanıt bir HATA METNİ olsa bile — genellikle 0 ile çıkar. Çıplak
            # 'ACL LOAD ... || systemctl restart' zinciri bu yüzden ACL'in
            # CANLI kural kümesine GERÇEKTEN uygulanıp uygulanmadığını HİÇ
            # ÖLÇMÜYORDU. HOST'ta ölçüldü: 'ACL LOAD' "ERR .../users.acl:5:
            # Syntax error" ile çöktü, Redis "no change to the previously
            # active ACL rules was performed" dedi — ama repair "✓ Domain
            # onarıldı" + EXIT=0 basıyordu. Sonuç: bu domainin Redis kanal
            # izolasyonu (komşu domainin pub/sub kanalını dinlemesini/yayın
            # yapmasını ENGELLEYEN kontrol) hiç yürürlüğe girmemişti —
            # fonksiyonel testte domain A, domain B'nin kanalına hem
            # PUBLISH hem SUBSCRIBE yapabiliyordu.
            #
            # '_redis_acl_load' (core.sh, paylaşılan sarmalayıcı) hem dönüş
            # kodunu HEM çıktının TAM OLARAK 'OK' olduğunu kontrol eder;
            # başarısızlıkta Redis'in kendi teşhis metnini zaten stderr'e
            # basar. Dönüş değeri ARTIK YUTULMUYOR — bu turda repair için
            # kurulan dürüst raporlama mekanizmasına ('repair_failed')
            # bağlanıyor: ACL LOAD başarısızlığı da FPM aktivasyon
            # başarısızlığı gibi "✓ Domain onarıldı" YALANINI engeller.
            #
            # 'systemctl restart redis-server' fallback'i BİLEREK KALDIRILDI
            # (yalnız bu dalda — 'redis_admin_pass' YOKSA aşağıdaki 'else'
            # dalı hâlâ restart'a başvurur, o farklı bir senaryo): ACL LOAD
            # başarısızlığının en olası nedeni /etc/redis/users.acl'deki bir
            # SÖZDİZİMİ HATASIDIR (HOST'ta doğrulandı) — Redis, ACL dosyası
            # bozukken BAŞLAMAYI REDDEDER. Bu durumda 'restart' denemek TEK
            # domainin izolasyon eksikliğini TÜM domainlerin Redis'e hiç
            # erişememesine (Redis'in tamamen çökmesine) çevirebilirdi — bu
            # daha büyük bir hasardır. Bunun yerine operatör AÇIKÇA uyarılır.
            if ! _redis_acl_load_or_restore "$redis_admin_pass" "$acl_snap"; then
                repair_failed=true
                warn "GÜVENLİK: Redis ACL bu domain için CANLI kural kümesine UYGULANMADI (${target}) — anahtar alanı VE kanal izolasyonu kontrolleri YÜRÜRLÜKTE DEĞİL, komşu domainler bu domainin Redis verilerine/pub-sub kanallarına erişebilir. Redis'in kendi hata metni yukarıda. 'systemctl restart redis-server' BİLEREK DENENMEDİ (ACL dosyası bozuksa restart TÜM domainlerin Redis'ini çökertebilir) — önce /etc/redis/users.acl'i elle inceleyip düzeltin, sonra 'srvctl domain repair ${target}' ile tekrar deneyin."
            fi
        else
            systemctl restart redis-server
        fi

        write_meta "$target" "REDIS_SCRIPTING" "$scripting_status" || repair_failed=true
        if [[ "$scripting_status" != "enabled" ]]; then
            if [[ "$prev_scripting_status" == "enabled" ]]; then
                # DÜŞÜŞ: domain daha önce AÇIKTI, artık Redis ${redis_major}
                # bunu güvenle DESTEKLEMİYOR (ör. downgrade/yeniden kurulum) —
                # fail-closed korunur ama bu SESSİZ bir kapanma DEĞİL.
                warn "Redis scripting (EVAL/Lua) bu domainde DAHA ÖNCE AÇIKTI, artık Redis ${redis_major:-bilinmiyor} bunu güvenle desteklemediği için KAPATILDI — Laravel Redis kuyruk sürücüsü/Horizon ÇALIŞMAYABİLİR."
            else
                warn "Redis scripting (EVAL/Lua) bu domainde KAPALI (${scripting_status}) — Laravel Redis kuyruk sürücüsü/Horizon ÇALIŞMAZ; QUEUE_CONNECTION=database kullanın."
            fi
        fi

        write_meta "$target" "REDIS_CHANNEL_ISOLATION" "$channel_status" || repair_failed=true
        case "$channel_status" in
            unsupported)
                warn "Redis ${redis_major}.${redis_minor} tespit edildi (6.2 altı) — pub/sub KANAL izolasyonu ACL ile YAPILAMIYOR: bu domain diğer domainlerin kanallarını görebilir/yayın yapabilir. İzolasyon için Redis'i 6.2+'a yükseltin ya da domain başına ayrı Redis instance'ı kullanın."
                ;;
            unknown)
                warn "Redis sürümü tespit edilemedi — fail-closed: pub/sub KANAL izolasyon token'ları ACL'e EKLENMEDİ (izolasyonsuz ama çalışan Redis, hiç başlamayan Redis'e tercih edildi). 'redis-cli ACL GETUSER ${redis_user}' ile doğrulayın."
                ;;
        esac
    fi

    [[ -z "$acl_snap" ]] || rm -f -- "$acl_snap"
    trap - EXIT

    # ─── .credentials'ı KANONİK hale getir (K3 kapanışı) ───
    # Kimlikler safe_name'den, sırlar yukarıdaki beyaz liste/regen adımından
    # sonraki GEÇERLİ değerlerden yazılır — 'repair', .credentials'ı kendi
    # kendini onaran bir dosyaya çevirir: bir sonraki çalıştırmada dosya
    # tampered değilse aynı değerler korunur, tampered ise yeniden tespit
    # edilip düzeltilir.
    _domain_write_credentials "$target" "$base" "$web_user" "$php_ver" \
        "$db_name" "$db_user" "$db_pass" \
        "$redis_user" "$redis_pass" "$redis_prefix" "$redis_ws_pass" || repair_failed=true
    if [[ -n "$redis_ws_pass" ]] \
        && ! _domain_redis_ws_write_file "$target" "$web_user" "redisws_${sname}" "$redis_ws_pass"; then
        repair_failed=true
        warn "Pano WebSocket parola dosyası YAZILAMADI (${target}) — shared/.redis-ws yok/eski olabilir"
    fi

    step "4/4" "PHP-FPM yeniden başlatılıyor..."
    # ─── 100 domain ölçeğinde önemli fark ───
    # ESKİDEN bu adım İZOLASYON DURUMUNDAN BAĞIMSIZ paylaşılan php${php_ver}-fpm
    # master'ını restart ediyordu — izole bir domain'in 'repair'i bile o anda
    # paylaşılan pool'da çalışan TÜM DİĞER domainleri kısa bir kesintiye
    # sokuyordu (ve zaten havuzsuzsa 'harden-fpm'in bilerek durdurduğu ölü
    # servisi anlamsızca yeniden başlatmaya çalışıyordu). İzole domain kendi
    # unit'inde adım 2/4'te zaten yenilendi; paylaşılan master'a burada
    # DOKUNULMAZ.
    if ! $aa_ok; then
        info "FPM yeniden başlatılmadı (AppArmor profili yüklenemedi) — FPM eski hâliyle çalışıyor"
    elif ! $fpm_ok; then
        info "FPM yeniden başlatılmadı (yeni yapılandırma doğrulanamadı) — FPM eski hâliyle çalışıyor"
    elif $using_isolated_fpm; then
        info "İzole FPM unit zaten yenilendi (adım 2/4) — paylaşılan php${php_ver}-fpm'e dokunulmadı (bu domain onu kullanmıyor)"
    else
        # GÜVENLİK DENETİMİ EKİ: 'restart ... || true' izole daldaki AYNI
        # fail-open sınıfıydı — paylaşılan master'ın restart'ı başarısız
        # olursa SESSİZCE yutuluyordu. Artık gerçek durum izlenir ve
        # 'repair_failed' üzerinden fonksiyon sonucuna yansır.
        if ! systemctl restart "php${php_ver}-fpm" 2>/dev/null; then
            repair_failed=true
            warn "Paylaşılan php${php_ver}-fpm yeniden BAŞLATILAMADI — bu domain (ve aynı master'ı paylaşan diğer domainler) ETKİLENMİŞ olabilir: 'systemctl status php${php_ver}-fpm' ile kontrol edin"
        fi
    fi

    # ─── GÜVENLİK DENETİMİ EKİ: dürüst sonuç raporlama ───
    # Yukarıdaki adımlardan HERHANGİ biri 'repair_failed'i true yaptıysa
    # (izole/paylaşılan FPM aktivasyonu) koşulsuz "✓ Domain onarıldı" ARTIK
    # BASILMAZ — bu tam olarak HOST'ta yakalanan fail-open bulgusuydu
    # (Bulgu 1). Fonksiyon de SIFIRDAN FARKLI döner ki '--all' dalı VE
    # doğrudan tek-domain çağrısı gerçek durumu (ve doğru exit kodunu)
    # yansıtsın.
    # ─── cgroups slice: eksikse oluştur, bozuksa UYAR ───
    # Bu adım eskiden HİÇ YOKTU: '_apply_cgroups_slice' yalnız 'domain add'
    # yolundan çağrılıyordu, dolayısıyla kaynak profili sistemine geçildikten
    # SONRA mevcut domainler slice'larını ASLA güncellemiyordu. HOST'ta
    # ölçüldü: profil sisteminden ÖNCE oluşturulmuş bir domain'in slice'ı
    # aylarca eski sabitlerde (MemoryMax=512M/MemoryHigh=450M/MemorySwapMax=0)
    # kalmıştı — oysa 'standard' profili 2048M/2304M/256M üretir. 'repair'
    # adı "onar" derken kaynak limitlerini onarmıyordu.
    _domain_repair_cgroups_slice "$target" "$sname" || repair_failed=true

    # fm-auth açıksa auth alt isteği soketi alanın GERÇEK havuzuyla eşleşmeli
    # (php-switch eski sürümlerde bayat bırakmış olabilir); kayıt yoksa 403 kökü kurulur.
    _domain_repair_fm_step "$target" "$php_ver" || repair_failed=true

    if $repair_failed; then
        warn "Domain KISMEN onarıldı — yukarıdaki hata(lar)a bakın: ${target}"
        return 1
    fi
    success "Domain onarıldı: ${target}"
    return 0
}

# repair'in FM adımı (FM dosyaları / 403 kökü). 'repair --all' altında (alt kabuklar
# _DOMAIN_REPAIR_FM_PENDING dosyasını görür) alan başına nginx reload YAPILMAZ; yazım yapan alan
# adını o dosyaya ekler; dosya boş değilse --all döngü sonunda TEK 'nginx -t' + TEK reload yapar (yazım yoksa ikisi de çalışmaz). rc 0/1.
_domain_repair_fm_step() {
    local target="$1" php_ver="$2" fm_reload=1 rc=0
    if ! _domain_load_conf_lib; then
        # Fail-closed (savunma derinliği; _domain_repair başında zaten reddeder): kök kurulamadı → rc 1
        # ("Domain KISMEN onarıldı"), ASLA sessiz başarı değil.
        warn "domconf modülü yüklenemedi — fm-auth soketi/403 kökü kurulamadı/denetlenemedi (${target})"
        return 1
    fi
    if [[ -n "${_DOMAIN_REPAIR_FM_PENDING:-}" ]]; then fm_reload=0; fi
    _DOMCONF_FM_WROTE=0
    _domconf_fm_auth_repair "$target" "$php_ver" "$fm_reload" || rc=$?
    if [[ "$fm_reload" == "0" && "${_DOMCONF_FM_WROTE:-0}" == "1" ]]; then
        printf '%s\n' "$target" >> "$_DOMAIN_REPAIR_FM_PENDING" || true
    fi
    return $rc
}

# ───────────────────────────────────────────────────────────────
#  repair adımı — cgroups slice'ı denetler.
#
#  İKİ FARKLI DURUM, İKİ FARKLI DAVRANIŞ:
#   1) Slice dosyası YOK → gerçek bir EKSİKLİK, profilden sessizce oluşturulur.
#   2) Slice VAR → ASLA körlemesine ezilmez. Operatör 'domain resources' ile
#      bilinçli bir ayar yapmış olabilir; onu 'repair'in sessizce geri alması,
#      bu dosyada başka bir yerde (bkz. _domain_resources alan-koruma yorumu)
#      zaten bir kez yaşanmış regresyon sınıfıdır.
#
#  PEKİ DRIFT NASIL YAKALANIR: "profilden farklı" olmak TEK BAŞINA bulgu
#  SAYILMAZ — o çoğu zaman operatörün tercihidir ve her repair'de gürültü
#  üretirdi. Yalnızca OBJEKTİF OLARAK YANLIŞ, hiçbir operatörün bilerek
#  istemeyeceği üç durum raporlanır:
#    a) MemorySwapMax=0  → conf/resource-profiles.conf'un kendi notu bunun
#       iki eşzamanlı ağır istekte OOM-kill ürettiğini HOST'ta doğrulanmış
#       olarak kaydediyor.
#    b) MemoryHigh == MemoryMax → kernel'in throttle/reclaim aşaması TAMAMEN
#       atlanır; süreç yavaşlamadan doğrudan OOM-kill yer.
#    c) MemoryMax < pool'un teorik tepe talebi (max_children × memory_limit)
#       → havuz tam dolduğunda cgroup tavanı MATEMATİKSEL OLARAK yetmez.
#  Üçü de 'srvctl domain resources <domain> --reset' ile tek komutta düzelir.
#
#  PREDİKAT: 0 = slice sağlıklı ya da oluşturuldu, 1 = oluşturma başarısız.
#  Bulgu raporlamak fonksiyonu BAŞARISIZ yapmaz — repair'in exit kodu
#  "site ayakta mı" sorusunu yanıtlar, "limitler ideal mi" sorusunu değil.
# ───────────────────────────────────────────────────────────────
_domain_repair_cgroups_slice() {
    local domain="$1" sname="$2"
    local slice_path="${SRVCTL_SYSTEMD_DIR:-/etc/systemd/system}/srvctl-${sname}.slice"
    local profile; profile=$(_domain_read_resource_profile "$domain")

    if [[ ! -f "$slice_path" ]]; then
        info "cgroups slice eksik — '${profile}' profilinden oluşturuluyor"
        # _apply_cgroups_slice içindeki yazmalar '2>/dev/null' ile susturulmuş
        # olduğundan dönüş değeri TEK BAŞINA kanıt DEĞİL: dosyanın gerçekten
        # oluştuğunu ayrıca doğrula (fail-closed).
        _apply_cgroups_slice "$domain" "$sname" "$profile" || true
        if [[ ! -s "$slice_path" ]]; then
            warn "cgroups slice oluşturulamadı: ${slice_path}"
            return 1
        fi
        return 0
    fi

    resource_profile_load "$profile"
    local cur_high cur_max cur_swap
    cur_high=$(grep -m1 '^MemoryHigh='    "$slice_path" 2>/dev/null | cut -d= -f2)
    cur_max=$(grep -m1  '^MemoryMax='     "$slice_path" 2>/dev/null | cut -d= -f2)
    cur_swap=$(grep -m1 '^MemorySwapMax=' "$slice_path" 2>/dev/null | cut -d= -f2)

    local -a findings=()
    [[ "$cur_swap" == "0" ]] && \
        findings+=("MemorySwapMax=0 — eşzamanlı ağır isteklerde OOM-kill riski (profil önerisi: ${RES_MEMORY_SWAP})")
    [[ -n "$cur_high" && "$cur_high" == "$cur_max" ]] && \
        findings+=("MemoryHigh == MemoryMax (${cur_max}) — throttle aşaması atlanır, doğrudan OOM-kill")

    # Kapasite: cgroup tavanı, FPM havuzunun teorik tepe talebini karşılıyor mu?
    # 'infinity' bir tavan değil, sınırsızlıktır — kıyaslama yapılmaz.
    if [[ -n "$cur_max" && "$cur_max" != "infinity" ]]; then
        local cur_max_mb
        if cur_max_mb=$(_domain_mem_to_mb "$cur_max"); then
            (( cur_max_mb < RES_MEMORY_HIGH_MB )) && \
                findings+=("MemoryMax=${cur_max} < havuz tepe talebi ${RES_MEMORY_HIGH} (${RES_MAX_CHILDREN} worker × ${RES_MEMORY_LIMIT_MB}M) — havuz dolduğunda tavan yetmez")
        fi
    fi

    if (( ${#findings[@]} > 0 )); then
        warn "cgroups slice'ta düzeltilmesi gereken ayar(lar) — '${domain}' (profil: ${profile}):"
        local f
        for f in "${findings[@]}"; do
            warn "  • ${f}"
        done
        warn "  Düzeltmek için: srvctl domain resources ${domain} --reset"
    fi
    return 0
}


# Bir domain için HEDEF dosya-sahiplik/izin modelini (uygulamadan) yazar.
# Çıktı: "<path>|<owner>|<mode>" satırları. Saf fonksiyon — chown/chmod YOK.
# harden-fs dry-run (Task 4) ve unit-testler bunu kullanır.
# 3. argüman (framework) OPSİYONELDİR — geriye uyumluluk için varsayılan 'ci4'
# (mevcut 2-argümanlı çağıranlar — security.sh/testler — davranışı DEĞİŞMEZ).
# shared/ altındaki framework'e özgü alt dizinler burada da listelenir ki
# harden-fs (security.sh) dry-run/apply çıktısı gerçek dizin yapısıyla
# tutarlı kalsın (var olmayan yollar zaten çağıran tarafta [[ -e ]] ile atlanır).
_domain_fs_plan() {
    local base="$1" web_user="$2" framework="${3:-ci4}"
    local rows=(
        ".|root|751"
        "dev|root|755" "etc|root|755" "lib|root|755" "lib64|root|755" "usr|root|755"
        ".credentials|root|600" ".srvctl-meta|root|644" ".deploy-repo|root|600"
        "public_html|${web_user}|750"
        "private|${web_user}|750"
        "private/writable|${web_user}|770"
        "logs|${web_user}|750"
        "tmp|${web_user}|770"
        "sessions|${web_user}|770"
        "releases|root|751"
        "shared|${web_user}|750"
        "shared/.env|${web_user}|640"
    )
    case "$framework" in
        laravel)
            rows+=(
                "shared/storage|${web_user}|770"
                "shared/storage/app|${web_user}|770"
                "shared/storage/app/public|${web_user}|770"
                "shared/storage/framework|${web_user}|770"
                "shared/storage/framework/cache|${web_user}|770"
                "shared/storage/framework/sessions|${web_user}|770"
                "shared/storage/framework/views|${web_user}|770"
                "shared/storage/logs|${web_user}|770"
                "shared/bootstrap-cache|${web_user}|770"
            )
            ;;
        symfony)
            rows+=(
                "shared/var|${web_user}|770"
                "shared/var/cache|${web_user}|770"
                "shared/var/log|${web_user}|770"
            )
            ;;
        *)
            rows+=(
                "shared/writable|${web_user}|770"
                "shared/writable/cache|${web_user}|770"
                "shared/writable/logs|${web_user}|770"
                "shared/writable/session|${web_user}|770"
                "shared/writable/uploads|${web_user}|770"
            )
            ;;
    esac
    local row rel owner mode path
    for row in "${rows[@]}"; do
        IFS='|' read -r rel owner mode <<< "$row"
        [[ "$rel" == "." ]] && path="$base" || path="${base}/${rel}"
        printf '%s|%s|%s\n' "$path" "$owner" "$mode"
    done
}

# Alan dizininin doğrudan altındaki SABİT adlar (TEK kaynak): _domain_apply_fs_ownership döngüleri, _fs_record_before
# kaydı ve _fs_revert_gate doğrulaması bunları kullanır. Kiracının koyduğu başka ad kayda/geri almaya hiç girmez.
_DOMAIN_FS_WEB_NAMES=(public_html private logs tmp sessions releases shared)
_DOMAIN_FS_SYS_NAMES=(dev etc lib lib64 usr proc)
_DOMAIN_FS_CTL_NAMES=(.credentials .srvctl-meta .deploy-repo)
_DOMAIN_FS_TOP_NAMES=("${_DOMAIN_FS_SYS_NAMES[@]}" "${_DOMAIN_FS_WEB_NAMES[@]}" "${_DOMAIN_FS_CTL_NAMES[@]}")

# 'public_html' bağı yalnız deploy düzeninde meşrudur: göreli 'releases/<id>' ya da 'releases/<id>/public'.
_domain_deploy_link_ok() {
    local t
    t="$(readlink -- "$1"; printf x)" || return 1
    t="${t%x}"; t="${t%$'\n'}"
    [[ "$t" == releases/* ]] || return 1
    t="${t#releases/}"; t="${t%/public}"
    [[ "$t" != */* && "$t" != *..* && "$t" =~ $_DEPLOY_RELEASE_ID_RE ]]
}

# Mevcut sahiplik/izinleri kaydet (revert güvenlik ağı). Satır: "<path> <owner> <mode>".
# Yalnız alan dizini ve sabit adlar kaydedilir (glob YOK: dosya adındaki satır sonu kayda sahte satır sokamaz).
_fs_record_before() {
    local base="$1" out="$2" n p
    : > "$out"
    printf '%s %s %s\n' "$base" "$(_stat_owner "$base")" "$(_stat_mode "$base")" >> "$out"
    for n in "${_DOMAIN_FS_TOP_NAMES[@]}"; do
        p="${base}/${n}"
        [[ -e "$p" ]] || continue
        printf '%s %s %s\n' "$p" "$(_stat_owner "$p")" "$(_stat_mode "$p")" >> "$out"
    done
}

# Tek kayıt satırını geri yükler. 'chown -h' bağı izlemez; mod kayıtlı sahip web kullanıcısı ise web kullanıcısı kimliğiyle verilir
# (yarışla başka dosyaya yönlenirse çekirdek, web kullanıcısına ait olmayan dosyada chmod'u reddeder).
_fs_revert_row() {
    local path="$1" owner="$2" mode="$3"
    [[ -e "$path" ]] || return 0
    if [[ -L "$path" ]]; then
        security_event "harden-fs --revert: '${path}' sembolik bağ — ATLANDI (bağ izlenmez)"
        return 0
    fi
    chown -h "${owner}:${owner}" "$path" 2>/dev/null || true
    if [[ "$owner" == "root" ]]; then
        chmod "$mode" "$path" 2>/dev/null || true
        return 0
    fi
    command -v runuser >/dev/null 2>&1 || { warn "runuser yok — '${path}' modu geri yüklenemedi"; return 1; }
    runuser -u "$owner" -- chmod "$mode" "$path" 2>/dev/null || true
}

# Revert kapısı — hiçbir chown/chmod çalışmadan, kayıt silinmeden RED (kayıt korunur):
#  1) istenen alan (2. argüman) verilmezse RED; kaydın TÜM satırları doğrulanır; tek geçersiz satır revert'i
#     bütünüyle reddeder: ilk satır alan dizini ("${WEB_ROOT}/<alan>"), sonrakiler alan dizini ya da
#     "<alan>/<sabit ad>"; sahip root ya da bu alanın web
#     kullanıcısı; mod 3 sekizlik hane (setuid/setgid/sticky YOK); satırda fazladan alan yok. Eski (glob'la
#     yazılmış) kayıtlar da aynı doğrulamadan geçer.
#  2) alan dizini HER DURUMDA kök-yalnız olmalı: kök, kiracı yazılabilir dizinde bağ izleyen chown/chmod yapamaz.
_fs_revert_gate() {
    local rec="$1" want="${2:-}" base="" rec_dom web_user path owner mode extra n known line=0
    read -r base _ < "$rec" || [[ -n "$base" ]] || {
        security_event "harden-fs --revert REDDEDİLDİ: geri alma kaydı boş/okunamadı (${rec}); kayıt korundu"
        return 1
    }
    rec_dom="${base#"${WEB_ROOT}"/}"
    if [[ -z "$want" ]]; then
        security_event "harden-fs --revert REDDEDİLDİ: alan verilmedi (geri alınacak alan açıkça belirtilmeli); kayıt korundu (${rec})"
        return 1
    fi
    if [[ -z "$rec_dom" || "$rec_dom" == */* || "$base" != "${WEB_ROOT}/${rec_dom}" ]] \
        || ! validate_domain "$rec_dom" || [[ "$rec_dom" != "$want" ]]; then
        security_event "harden-fs --revert REDDEDİLDİ: kaydın ilk satırı istenen alanın dizini değil; kayıt korundu (${rec})"
        return 1
    fi
    web_user="web_$(safe_name "$rec_dom")"
    while IFS=' ' read -r path owner mode extra || [[ -n "$path" ]]; do
        line=$((line + 1))
        known=false
        [[ "$path" == "$base" ]] && known=true
        if (( line > 1 )) && ! $known; then
            for n in "${_DOMAIN_FS_TOP_NAMES[@]}"; do
                [[ "$path" == "${base}/${n}" ]] && { known=true; break; }
            done
        fi
        [[ "$owner" == root || "$owner" == "$web_user" ]] || known=false
        [[ "$mode" =~ ^0?[0-7]{3}$ && -z "$extra" ]] || known=false
        $known || {
            security_event "harden-fs --revert REDDEDİLDİ: kayıt satır ${line} geçersiz (yol/sahip/mod doğrulanamadı: $(printf '%q' "$path")); hiçbir değişiklik yapılmadı, kayıt korundu (${rec})"
            return 1
        }
    done < "$rec"
    _dir_root_only "$base" && return 0
    security_event "harden-fs --revert REDDEDİLDİ: '${base}' kök-yalnız değil — önce 'srvctl security harden-fs ${rec_dom} --apply', sonra --revert; kayıt korundu"
    return 1
}

# Kayıttan geri yükle (chown/chmod — gerçek etki [HOST]). İlk kayıt alan dizininin kendisidir (_fs_record_before):
# EN SON uygulanır — alan kökü kiracıya geçmeden önce girdiler kök sahipli dizinde işlenir, kiracı bağ takas edemez.
# Kökü kiracıya vermeden önce chroot boot_id bağı çözülür (kiracı bağ zincirinin ata dizinini yeniden adlandıramasın).
_fs_revert() {
    local rec="$1" path owner mode base="" base_owner="" base_mode="" bad=0
    _fs_revert_gate "$rec" "${2:-}" || return 1
    while read -r path owner mode; do
        if [[ -z "$base" ]]; then
            base="$path"; base_owner="$owner"; base_mode="$mode"
            _chroot_bootid_umount "$base" \
                || { security_event "harden-fs --revert REDDEDİLDİ: '${base}' boot_id bağı çözülemedi"; return 1; }
            continue
        fi
        _fs_revert_row "$path" "$owner" "$mode" || bad=1
    done < "$rec"
    [[ -z "$base" ]] || _fs_revert_row "$base" "$base_owner" "$base_mode" || bad=1
    return "$bad"
}

# HEDEF sahiplik modelini UYGULAR (root gerekir). Strateji: önce tüm ağaç web_user,
# sonra base'in KENDİSİ + chroot sistem dizinleri + kontrol dosyaları root'a geri alınır.
# Böylece web app yazma erişimini korur ama base'de write/unlink yapamaz (RC1 kapalı).
#
# ─── _domain_fs_plan İLE İLİŞKİSİ (O7 kalıntısı — denetim DALGA 5'te
#     DEĞERLENDİRİLDİ, BİLİNÇLİ OLARAK BİRLEŞTİRİLMEDİ) ───
# İki ayrı sahiplik uygulayıcısı var: bu fonksiyon (RECURSIVE, chroot-iskelet
# odaklı, framework'ten BAĞIMSIZ) ve _domain_fs_plan (FLAT/declarative,
# framework-farkında, tek-yol-başına satır modeli — hem apply hem dry-run/
# audit'in TEK doğruluk kaynağı). Her iki çağıran (_domain_add,
# _harden_fs_apply) BU fonksiyonu ÖNCE, _domain_fs_plan döngüsünü HEMEN
# ARDINDAN çalıştırır — bu yüzden basit birleştirme (yalnız _domain_fs_plan
# satırlarını uygulamak) YANLIŞ olur, çünkü:
#   1) _domain_fs_plan satır modeli TEK bir yolu hedefler (recursive DEĞİL).
#      Chroot sistem dizinleri (dev/etc/lib/lib64/usr) İÇİNDEKİ yüzlerce
#      kopyalanmış kütüphane/binary dosyasının ayrı ayrı satır olması
#      pratik değil — bunlar yalnız BURADA 'chown -R'/'chmod -R' ile
#      toplu olarak root'a alınır.
#   2) 'private/writable/{cache,logs,session,uploads}' (chroot içinde,
#      _domain_add'in mkdir -p ile oluşturduğu) _domain_fs_plan'da HİÇ SATIR
#      OLARAK YOK — yalnız üst 'private/writable' satırı var. Bu alt
#      dizinlerin 770 moduna kavuşması TAMAMEN aşağıdaki 'chmod -R 770
#      private/writable' satırına bağlıdır; bu satır _domain_fs_plan'ın
#      ARDINDAN çalışan döngüsüyle KESİNLİKLE REDÜNDANT DEĞİLDİR — kaldırılırsa
#      bu alt dizinler mkdir'in varsayılan umask'ından kalan modda (tipik 755:
#      group/other r-x) kalır; sahiplik chown -R ile web_user olsa bile bu,
#      group/other'a gereksiz OKUMA erişimi bırakır (en-az-yetki ihlali).
#   3) Yukarıdaki public_html/private/logs/tmp/sessions üst-düzey chmod'ları
#      İSE gerçekten _domain_fs_plan'ın aynı satırlarıyla ÇAKIŞIR (idempotent
#      overlap) — BİLEREK korunuyor: bu fonksiyon _domain_fs_plan'sız TEK
#      BAŞINA çağrılsa bile (ör. ileride yeni bir çağıran eklenirse) taban
#      model uygulanmış olsun diye savunma katmanıdır, hata DEĞİLDİR.
# SONUÇ: birleştirme _domain_fs_plan'ın "satır = tek yol, recursive yok"
# sözleşmesini (dry-run/audit çıktı formatını da) değiştirmeyi gerektirir —
# bu DALGA 5 kapanış oturumunun kapsamı dışında bırakıldı; ayrı kalmaları
# BİLİNÇLİ bir tasarım kararıdır, unutulmuş bir TODO değil.
_domain_apply_fs_ownership() {
    local base="$1" web_user="$2"
    # 0. base gerçek dizin olmalı (kiracı bağı üzerinden hiçbir şey yapılmaz)
    if [[ -L "$base" || ! -d "$base" ]]; then
        security_event "harden-fs REDDEDİLDİ: '${base}' gerçek dizin değil"
        return 1
    fi
    # Hepsi değişiklikten ÖNCE doğrulanır (alan dizini kök-yalnız olunca adım 2'den sonra bir kez daha).
    _domain_fs_web_links_ok "$base" || return 1
    local wleaf
    # boot_id bağı varsa 'chown -R' salt okur dosyaya çarpmasın diye çözülür, iş sonunda yeniden kurulur
    local had_bootid=false
    [[ "$(_chroot_bootid_state "${base}${_CHROOT_BOOTID_REL}")" == none ]] || had_bootid=true
    _chroot_bootid_umount "$base" || return 1
    # 1. YALNIZ web_user yaprakları web_user'a verilir (chown -R bağları izlemez). chroot sistem dizinleri
    #    (proc dahil) ve kontrol dosyaları hiç web_user'a geçmez: kiracı onları yeniden adlandıramaz/değiştiremez.
    #    Yaprak sembolik bağsa (yukarıda doğrulanan deploy bağı) bağın KENDİSİ 'chown -h' ile verilir;
    #    bağ izlenmez, bağ yolu üzerinden 'chown -R' ASLA çalışmaz.
    #    'releases' ATLANIR: düğüm hiçbir anda kiracıya verilmez (adım 5'te root:root 751), release dizinlerini deploy verir.
    for wleaf in "${_DOMAIN_FS_WEB_NAMES[@]}"; do
        [[ "$wleaf" != releases ]] || continue
        if [[ -L "${base}/${wleaf}" ]]; then
            chown -h "${web_user}:${web_user}" "${base}/${wleaf}" || return 1
            continue
        fi
        [[ -d "${base}/${wleaf}" ]] || continue
        chown -R "${web_user}:${web_user}" "${base}/${wleaf}"
    done
    # 2. base dizininin KENDİSİ root (yalnız bu inode — çocuklar web kalır).
    #    Bundan sonra base'in doğrudan girdilerini kiracı değiştiremez.
    chown root:root "$base"; chmod 751 "$base"
    # Adım 0 ile 2 arasında kiracı yaprağı bağa çevirmiş olabilir: alan dizini artık kök-yalnız, doğrulama son kez.
    _domain_fs_web_links_ok "$base" || return 1
    # 3. chroot sistem dizinleri root (recursive); kiracının bıraktığı grup/diğer
    #    yazma biti ve ACL girdileri temizlenir (sonradan kopya yazılabilir kalmasın)
    local sysd
    for sysd in "${_DOMAIN_FS_SYS_NAMES[@]}"; do
        if [[ -L "${base}/${sysd}" ]]; then
            security_event "harden-fs REDDEDİLDİ: '${base}/${sysd}' sembolik bağ"
            return 1
        fi
        [[ -d "${base}/${sysd}" ]] || continue
        chown -R root:root "${base}/${sysd}"
        chmod 755 "${base}/${sysd}"
        [[ "$sysd" != "dev" ]] || continue
        chmod -R go-w "${base}/${sysd}"
        ! command -v setfacl >/dev/null 2>&1 || setfacl -R -P -b "${base}/${sysd}" 2>/dev/null || true
    done
    # 4. kontrol dosyaları root
    local cf
    for cf in "${_DOMAIN_FS_CTL_NAMES[@]}"; do
        if [[ -L "${base}/${cf}" ]]; then
            security_event "harden-fs REDDEDİLDİ: '${base}/${cf}' sembolik bağ"
            return 1
        fi
        [[ -e "${base}/${cf}" ]] && chown -h root:root "${base}/${cf}"
    done
    [[ -e "${base}/.credentials" ]] && chmod 600 "${base}/.credentials"
    [[ -e "${base}/.srvctl-meta" ]] && chmod 644 "${base}/.srvctl-meta"
    [[ -e "${base}/.deploy-repo" ]] && chmod 600 "${base}/.deploy-repo"
    # 5. leaf izinleri (sahiplik zaten web_user)
    local leaf
    for leaf in public_html private logs; do _domain_fs_row_apply "$base" "${base}/${leaf}" "$web_user" 750; done
    for leaf in tmp sessions; do _domain_fs_row_apply "$base" "${base}/${leaf}" "$web_user" 770; done
    _domain_fs_row_apply "$base" "${base}/private/writable" "$web_user" 770 -R
    # 'releases' düğümü kök sahipli (yalnız bu inode; altındaki release dizinlerine dokunulmaz, sahibi deploy'dur): deploy kökü
    # release'i burada açar, kiracı bu dizinde girdi oluşturup yeniden adlandıramaz. Alan dizini kök-yalnız olduktan sonra uygulanır.
    _domain_fs_row_apply "$base" "${base}/releases" root 751
    ! $had_bootid || _chroot_bootid_ensure "$base" \
        || warn "boot_id salt okur bağı yeniden kurulamadı (${base}) — 'srvctl domain repair' ile kurun"
    return 0
}

# Web kullanıcısına ait bağlı yaprak YALNIZ 'public_html -> releases/<id>[/public]' (deploy düzeni) olabilir; başka her bağ
# (başka yaprak, mutlak yol, '..', başka hedef) kiracının koyduğu yönlendirmedir: deploy kökü o bağı izlerdi.
_domain_fs_web_links_ok() {
    local base="$1" wleaf
    for wleaf in "${_DOMAIN_FS_WEB_NAMES[@]}"; do
        [[ -L "${base}/${wleaf}" ]] || continue
        if [[ "$wleaf" != public_html ]] || ! _domain_deploy_link_ok "${base}/${wleaf}"; then
            security_event "harden-fs REDDEDİLDİ: '${base}/${wleaf}' sembolik bağ (yalnız 'public_html -> releases/<id>[/public]' kabul edilir) — sertleştirme tamamlanmadı"
            return 1
        fi
    done
}

# Plan satırını sembolik bağ izlemeden uygular. Yolda bağ varsa ATLAR (güvenlik olayı).
# Kök sahipli satırlar base'in doğrudan girdisidir (base root:root 751 → kiracı değiştiremez),
# 'chown -h' bağı izlemez. Web sahipli satırlarda sahiplik zaten 'chown -R' ile verildi; mod
# web kullanıcısı kimliğiyle değiştirilir — yarışla başka bir dosyaya yönlenirse çekirdek reddeder.
# 5. argüman: chmod -R için '-R'.
_domain_fs_row_apply() {
    local base="$1" path="$2" owner="$3" mode="$4" rec="${5:-}"
    [[ -e "$path" || -L "$path" ]] || return 0
    if _domain_fs_path_has_symlink "$base" "$path"; then
        security_event "harden-fs: '${path}' yolunda sembolik bağ var — satır ATLANDI (bağ izlenmez)"
        return 0
    fi
    if [[ "$owner" == "root" ]]; then
        chown -h root:root "$path" 2>/dev/null || true
        chmod "$mode" "$path" 2>/dev/null || true
        return 0
    fi
    command -v runuser >/dev/null 2>&1 || { warn "runuser yok — '${path}' modu uygulanamadı"; return 1; }
    runuser -u "$owner" -- chmod ${rec:+"$rec"} "$mode" "$path" 2>/dev/null \
        || warn "harden-fs: '${path}' modu ${mode} uygulanamadı"
    return 0
}

# Domain'in framework beyanını (.srvctl-meta) BEYAZ LİSTEDEN geçirerek oku.
# KULLANICI KARARI: framework yalnızca 'domain add --framework=' ile açıkça
# beyan edilir — otomatik tespit YOK. .srvctl-meta web-yazılabilir olduğundan
# ham FRAMEWORK değerine GÜVENİLMEZ: read_meta (core.sh) yalnız RATE_PROFILE/
# SENSITIVE_PATHS okuduğundan burada aynı sahiplik kapısı (_require_owned_or_warn,
# core.sh) elle uygulanır — hardened bir domain'de dosya root-owned değilse
# (tamper) sert hata; migrate edilmemiş eski domain'de warn+oku (read_meta ile
# birebir aynı politika). Değer whitelist'te değilse (bozuk/saldırgan) 'ci4'e
# düşülür + warn — PREDİKAT DEĞİL, normalize edilmiş framework adını yazdırır.
_domain_read_framework() {
    local domain="$1"
    local meta_file="${WEB_ROOT}/${domain}/.srvctl-meta"
    local FRAMEWORK=""
    if [[ -f "$meta_file" ]]; then
        if _require_owned_or_warn "$domain" "$meta_file"; then
            read_kv_file "$meta_file" FRAMEWORK
        else
            error "Güvenlik: ${meta_file} root-owned değil (tamper). Okuma reddedildi."
        fi
    fi
    case "${FRAMEWORK:-}" in
        ci4|laravel|symfony) echo "$FRAMEWORK" ;;
        "") echo "ci4" ;;
        *)
            warn "Geçersiz FRAMEWORK meta değeri (${domain}): '${FRAMEWORK}' — 'ci4' kullanılıyor"
            echo "ci4"
            ;;
    esac
}

# Domain'in AÇIKÇA BEYAN EDİLMİŞ framework'ünü oku — _domain_read_framework'ün
# aksine varsayılana DÜŞMEZ: beyan yoksa/geçersizse BOŞ döner.
#
# NEDEN AYRI BİR OKUYUCU VAR (güvenlik denetimi bulgusu): _domain_read_framework
# "beyan yok" ile "beyan = ci4"u AYIRT ETMEZ, ikisinde de 'ci4' döndürür. Bu
# fallback vhost/dizin yapısı için doğru (dizin şeması zaten CI4 varsayımlı),
# ama GÜVENLİK GEVŞETMESİNİ beslerse fail-open olur: _domain_disable_functions_for
# 'ci4' dalında 'putenv'i açtığından, '--framework' verilmeden eklenmiş HER
# domain ve meta'sı olmayan TÜM eski domainler sessizce 'putenv' AÇIK pool
# alırdı — oysa gevşetme yalnız gerçekten CI4 çalıştıran domainler için
# amaçlanmıştı.
#
# KURAL: bir güvenlik kontrolünü gevşeten her karar AÇIK BEYAN istemeli;
# "beyan yok / okunamadı / geçersiz" durumu HER ZAMAN sıkı tarafa düşmeli.
# Bu yüzden disable_functions kararı _domain_read_framework'ü DEĞİL bunu
# kullanır (bkz. tests/test_disable_functions_sync.sh — zinciri test eder).
_domain_framework_declared() {
    local domain="$1"
    local meta_file="${WEB_ROOT}/${domain}/.srvctl-meta"
    local FRAMEWORK=""
    if [[ -f "$meta_file" ]]; then
        if _require_owned_or_warn "$domain" "$meta_file"; then
            read_kv_file "$meta_file" FRAMEWORK
        else
            error "Güvenlik: ${meta_file} root-owned değil (tamper). Okuma reddedildi."
        fi
    fi
    case "${FRAMEWORK:-}" in
        ci4|laravel|symfony) echo "$FRAMEWORK" ;;
        *) echo "" ;;   # beyan yok / geçersiz → sıkı tarafa düş
    esac
}

# BUG 2 düzeltmesi: pool.conf.tpl'nin {{DISABLE_FUNCTIONS}} token'ını
# framework'e göre üretir. TABAN liste lib/init.sh'daki global
# 99-srvctl-security.ini ile BİREBİR AYNIDIR — TEK BİLİNÇLİ İSTİSNA:
# FRAMEWORK=ci4 domainlerde 'putenv' listeden ÇIKARILIR.
#
# KÖK NEDEN: CodeIgniter 4'ün DotEnv sınıfı (system/Config/DotEnv.php)
# .env yüklerken putenv() çağırır, alternatifi YOKTUR; 'putenv' devre dışıyken
# framework hiç boot edemiyordu ('Call to undefined function putenv()',
# HTTP 500 — CI4 appstarter deploy'unda kanıtlandı). Laravel/Symfony
# etkilenmiyor (vlucas/phpdotenv ve Symfony Dotenv putenv()'i opsiyonel/hiç
# kullanmaz) — bu yüzden istisna yalnız ci4'e ÖZGÜ, diğer TÜM framework'ler
# (ve framework beyan edilmemiş domainler) 'putenv' DAHİL sıkı listeyi alır.
#
# NEDEN İSTİSNA POOL'DA, GLOBAL'DE DEĞİL: 'disable_functions' tek yönlüdür —
# global 99-srvctl-security.ini'de listelenen fonksiyon php.ini işlenirken
# tablodan silinir ve pool'un php_admin_value'u onu GERİ AÇAMAZ, yalnızca
# listeyi UZATABİLİR. Ubuntu 22.04'te ölçüldü: pool listesinde 'putenv' YOKKEN
# bile global'de olduğu için function_exists('putenv') = false döndü. Bu yüzden
# 'putenv' global tabandan ÇIKARILDI ve sıkılaştırma buraya taşındı; böylece
# per-domain granülerlik gerçekten uygulanabiliyor.
#
# TEHDİT MODELİ (ci4'te putenv'i açık bırakmak neden düşük risk): putenv()'in
# tek başına gerçek riski putenv("LD_PRELOAD=...") ile YENİ bir process spawn
# edildiğinde ortaya çıkar (env yalnız fork+exec'te İNHERİT edilir, hâlihazırda
# çalışan process'i RETROAKTİF etkilemez). Process-spawn primitifleri (exec,
# shell_exec, system, passthru, proc_open, popen, pcntl_exec, pcntl_fork) bu
# listede FRAMEWORK FARK ETMEKSİZİN HER ZAMAN kapalı — putenv tek başına bir
# sömürü zincirini TAMAMLAYAMAZ (LD_PRELOAD'ı devreye sokacak bir spawn yolu
# yok). Bu yüzden marjinal risk düşük, CI4'ün TAMAMEN boot edememesi ise
# kritik bir fonksiyonel kırılma — güvenlik kazancı bu dar kullanım
# kaybından ağır basmıyor, dar bir istisna yeterli.
#
# ─── GÜVENLİK DENETİMİ EKİ (2. TUR — HOST ÖLÇÜMÜYLE DÜZELTİLDİ): mail-ailesi
# fonksiyonlar + LD_PRELOAD zinciri, ve asıl kesen katmanın ne olduğu ───
# Bu yorumun İLK sürümü "mail()'i disable_functions'a eklemek yeterli, çünkü
# chroot'ta zaten sendmail/sh yok, zincir zaten kırık" diyordu. HOST ölçümü
# (srvctl-jammy, Ubuntu 22.04, PHP 8.3) bunun İKİ noktada YANLIŞ/eksik
# olduğunu gösterdi — aşağıda düzeltilmiş hâli.
#
# HATA 1 — 'mail' TEK BAŞINA yeterli değil (mail-ailesi başka fonksiyonlar
# var): disable_functions yalnız LİSTELENEN Zend fonksiyon tablosu girişini
# kapatır. mbstring'in mb_send_mail()'i ve imap eklentisinin imap_mail()'i
# mail() ile AYNI dahili popen(sendmail_path) yolunu kullanır ve
# disable_functions'taki 'mail' girişinden ETKİLENMEZ (ayrı fonksiyon tablosu
# girdileri). HOST'ta doğrulandı: 'mail' disable_functions'tayken bile
# sendmail_path marker-yazan bir betiğe yönlendirildi ve
# @mb_send_mail("a@b.c","s","b") GERÇEKTEN spawn etti (argv=-t -i). Bu yüzden
# 'mb_send_mail' ve 'imap_mail' de 'mail' ile AYNI gerekçeyle (hiçbir
# framework boot'ta ihtiyaç duymaz → istisnasız) TABANA eklendi — bkz.
# aşağıdaki 'base'. imap_mail eklentisi bugün kurulu olmasa da eklendi:
# disable_functions'a var olmayan bir fonksiyon adı yazmak PHP'yi hataya
# düşürmez (php -d ile doğrulandı — ini işlenirken yalnızca fonksiyon
# tabloda BULUNURSA silinir, bulunamazsa sessizce yok sayılır); yani operatör
# ileride 'php-imap' kurarsa liste SESSİZCE delinmez.
#
# HATA 2 — DAHA ÖNEMLİSİ, "chroot boşluğu zinciri kapatıyor" savunması TEK
# BAŞINA GÜVENİLMEZ: HOST mutasyon testi canlı ci4.local chroot'una elle bir
# /bin/sh (dash) VE /usr/sbin/sendmail YERLEŞTİRDİ, sonra web üzerinden bir
# spawn tetikleyici (error_log($m,1,...) — aşağıya bkz.) çağrıldı. Spawn YİNE
# olmadı; auditd sebebi:
#   apparmor="DENIED" operation="exec" profile="srvctl-ci4_local"
#   name="/var/www/ci4.local/bin/sh" requested_mask="x" denied_mask="x"
# Yani zinciri fiilen kesen katman chroot'un BOŞLUĞU DEĞİL, AppArmor
# profilinin exec İZİN VERMEMESİDİR (web kökü altındaki hiçbir yola 'x' izni
# yok — templates/apparmor/*, bu görevin kapsamı DIŞI). Chroot boşluğu
# İKİNCİL/ek bir katman: chroot İÇERİĞİNİ deploy/build adımları
# yazabildiğinden (bkz. lib/deploy.sh, kapsam dışı) TEK BAŞINA dayanılacak
# bir kontrol DEĞİLDİR — "chroot boş, o yüzden güvenli" varsayımı YANLIŞ
# GÜVENCE üretir.
#
# SONUÇ — bu fonksiyonun ürettiği disable_functions listesi BEST-EFFORT'TUR,
# TEK/YETERLİ KATMAN DEĞİL: yalnız BİLİNEN "mail ailesi" PHP fonksiyonlarını
# (mail, mb_send_mail, imap_mail) kapatabilir. Asıl/güvenilir kontrol
# AppArmor'ın exec deny'i ve — ondan bağımsız, ikincil bir katman olarak —
# chroot'un fiilen boş tutulmasıdır. PAYLAŞILAN pool'daki (AppArmor attach
# EDİLMEYEN — bkz. _domain_isolated_fpm_effective) domainlerde bu liste
# pratikte TEK giriş engelidir; framework istisnası olmadan GENİŞ tutulması
# bu yüzden daha da önemli.
#
# error_log KASITLI OLARAK EKLENMEDİ — KAPATILAMAYAN KALICI BİR DELİK:
# error_log($msg, 1, $to) (message_type=1) AYNI dahili sendmail yolunu
# kullanır ve HOST'ta doğrulandı: 'mail' disable_functions'tayken bile
# GERÇEKTEN spawn etti (error_log kendi popen çağrısını mail()/
# mb_send_mail()'in disable durumuna BAKMADAN yapar — ayrı bir C-seviyesi
# çağrı yolu). error_log ise Laravel/CI4/Monolog'un TEMEL hata loglama
# altyapısına gömülüdür; disable_functions'a eklemek framework'ü ÇALIŞAMAZ
# hale getirir (fonksiyonel kırılma, kabul edilemez). BU YÜZDEN
# error_log disable_functions'a EKLENMEDİ ve EKLENMEMELİDİR — bir sonraki
# okuyucu "tutarlılık" adına eklemeye kalkışmasın. Bu satırın anlamı:
# disable_functions'ın 'mail ailesi' kapsamı error_log'u KAPSAMAZ; error_log
# üzerinden AYNI sınıf (popen→/bin/sh→LD_PRELOAD) spawn PAYLAŞILAN pool'da
# (AppArmor'sız) teorik olarak HÂLÂ mümkündür — bunu durduran TEK katman
# yine AppArmor exec deny'idir (yukarıdaki HATA 2). php_admin_value
# [sendmail_path] override'ı da bunu ÇÖZMEZ: popen() glibc içinde HER
# ZAMAN '/bin/sh -c "<komut>"' exec eder — sendmail_path yalnız <komut>
# dizesini değiştirir, /bin/sh'in KENDİSİNİN exec edilmesini ENGELLEMEZ; bu
# yüzden sendmail_path override'ı BİLİNÇLİ OLARAK EKLENMEDİ (gerçek koruma
# yine exec'i reddeden AppArmor'dur, komut dizesini kısıtlamak değil).
_domain_disable_functions_for() {
    local framework="$1"
    # TABAN: lib/init.sh:99-srvctl-security.ini'deki disable_functions satırıyla
    # BİREBİR AYNI olmalı ('putenv' ikisinde de YOK; 'mail'/'mb_send_mail'/
    # 'imap_mail' ikisinde de VAR; 'error_log' İKİSİNDE DE YOK — kasıtlı,
    # yukarı bkz.). Sapmayı tests/test_disable_functions_sync.sh yakalar.
    local base="exec,passthru,shell_exec,system,proc_open,popen,proc_close,proc_get_status,proc_nice,proc_terminate,pcntl_alarm,pcntl_exec,pcntl_fork,pcntl_get_last_error,pcntl_getpriority,pcntl_setpriority,pcntl_signal,pcntl_signal_dispatch,pcntl_strerror,pcntl_wait,pcntl_waitpid,pcntl_wexitstatus,pcntl_wifexited,pcntl_wifsignaled,pcntl_wifstopped,pcntl_wstopsig,pcntl_wtermsig,dl,show_source,highlight_file,mail,mb_send_mail,imap_mail"
    if [[ "$framework" == "ci4" ]]; then
        echo "$base"
    else
        echo "${base},putenv"
    fi
}

# Domain'in kaynak (cgroups/FPM pool) profili beyanını (.srvctl-meta)
# whitelist'ten geçirerek oku. _domain_read_framework İLE AYNI KAPI/DESEN
# (core.sh read_meta yalnız RATE_PROFILE/SENSITIVE_PATHS bilir) — .srvctl-meta
# web-yazılabilir olduğundan ham RESOURCE_PROFILE değerine GÜVENİLMEZ;
# resource_profile_resolve (core.sh, conf/resource-profiles.conf'a karşı)
# ile doğrulanır, tanınmayan/boş değer 'standard'a düşer. Hardened bir
# domain'de dosya root-owned değilse (tamper) sert hata — bu fonksiyon
# yalnız OPERATÖR tarafından çağrılan çalışma-zamanı komutlarında
# (_domain_resources, _domain_render_fpm_unit) kullanılır; 'domain add'
# İÇİNDE KULLANILMAZ (add zaten CLI'dan gelen doğrulanmış değeri elinde
# tutar — bkz. _domain_capacity_read_profile, KAPASİTE taraması için ayrı
# ve YUMUŞAK/warn-only bir kopya kullanır, başka bir domainin tamper'ı BU
# domain add'i asla engellememeli).
_domain_read_resource_profile() {
    local domain="$1"
    local meta_file="${WEB_ROOT}/${domain}/.srvctl-meta"
    local RESOURCE_PROFILE=""
    if [[ -f "$meta_file" ]]; then
        if _require_owned_or_warn "$domain" "$meta_file"; then
            read_kv_file "$meta_file" RESOURCE_PROFILE
        else
            error "Güvenlik: ${meta_file} root-owned değil (tamper). Okuma reddedildi."
        fi
    fi
    resource_profile_resolve "${RESOURCE_PROFILE:-standard}"
}

# _domain_read_resource_profile'ın YUMUŞAK kopyası — yalnız kapasite
# planlayıcı (_domain_capacity_check) TÜM domainleri tararken kullanır.
# Tamper durumunda 'error' ile EXIT ETMEZ (yalnız warn + 'standard'a düşer):
# kapasite tahmini bir GÜVENLİK SINIRI değildir (config/unit'e akmaz, salt
# bilgi amaçlı toplam gösterir) — BAŞKA bir domainin tampered meta'sı, o an
# eklenmekte olan YENİ domainin 'domain add' akışını ASLA engellememeli.
_domain_capacity_read_profile() {
    local domain="$1"
    local meta_file="${WEB_ROOT}/${domain}/.srvctl-meta"
    local RESOURCE_PROFILE=""
    if [[ -f "$meta_file" ]]; then
        if _require_owned_or_warn "$domain" "$meta_file"; then
            read_kv_file "$meta_file" RESOURCE_PROFILE
        else
            warn "Kapasite tahmini: ${domain} meta dosyası root-owned değil (tamper şüphesi) — 'standard' varsayılıyor"
        fi
    fi
    resource_profile_resolve "${RESOURCE_PROFILE:-standard}"
}

# DOMAIN_ISOLATED_FPM efektif değerini döndürür (stdout: "true"|"false").
# Öncelik: .srvctl-meta ISOLATED_FPM > global DOMAIN_ISOLATED_FPM
# (conf/srvctl.conf, core.sh load_config zaten validate_bool ile doğruladı).
#
# DÜZELTME (HOST'ta ölçüldü, Ubuntu 22.04, dört domain): '.srvctl-meta'
# WEB-YAZILABİLİR DEĞİLDİR — bu yorumun önceki sürümü ("web-yazılabilir →
# validate_bool ile doğrulanır") yanlıştı. Gerçek sahiplik/izin: dosya
# root:root 644, üst dizin (${WEB_ROOT}/<domain>) root:root 751 (T1/
# _domain_apply_fs_ownership — 'domain add' anında doğuştan hardened).
# Gerçek tamper denemesiyle doğrulandı: domain'in KENDİ web kullanıcısı
# olarak ('sudo -u web_ci4_local bash -c "echo TAMPER=1 >>
# .../.srvctl-meta"') PERMISSION DENIED alındı — ne dosyanın kendisi
# değiştirilebiliyor ne de üst dizin 751 (o+x, o-w) olduğundan yerine yeni
# bir dosya konulabiliyor. Yani bu ISOLATED_FPM override'ı için tehdit
# modeli "düşman-kontrollü web kullanıcısı" DEĞİLDİR — bu vektör zaten
# dosya-sistemi izinleriyle KAPALI.
#
# 'validate_bool' NEDEN HÂLÂ VAR (yanlış gerekçe düzeltildi, kontrolün
# kendisi KALDIRILMADI): bu, adversarial girdiye karşı değil, OPERATÖRÜN
# ELLE DÜZENLEMESİNDEKİ YAZIM HATALARINA karşı bir korumadır (ör.
# 'ISOLATED_FPM=Yes' ya da 'ISOLATED_FPM=1' — yalnız 'true'/'false'
# bekleniyor). Bu meşru ve korunması gereken bir savunma katmanıdır.
#
# Aşağıdaki '_require_owned_or_warn' çağrısı AYRI bir katmandır ve bu
# yüzden KALDIRILMADI: henüz T1 sahiplik modeline geçmemiş/hardened
# OLMAYAN (ör. eski/migrate edilmemiş) bir domainde meta'nın GERÇEKTEN
# web-yazılabilir kalabileceği residual senaryoya karşı savunma-derinliği
# sağlıyor — normal/hardened bir domainde (yukarıdaki ölçüm) bu dal zaten
# tetiklenmiyor (ownership her zaman root).
#
# Meta değeri eksik/geçersizse SESSİZCE global değere düşülür — hatalı/
# yanlış yazılmış bir meta satırı varsayılanı ASLA override edemez
# (fail-closed: bkz. rapor — lib/security.sh:_meta_known_keys
# whitelist'ine ISOLATED_FPM eklenmesi gerekir, o dosya bu görevin
# kapsamı dışında).
_domain_isolated_fpm_effective() {
    local domain="$1"
    local meta_file="${WEB_ROOT}/${domain}/.srvctl-meta"
    local ISOLATED_FPM=""
    if [[ -f "$meta_file" ]]; then
        if _require_owned_or_warn "$domain" "$meta_file"; then
            read_kv_file "$meta_file" ISOLATED_FPM
        else
            warn "Güvenlik: ${meta_file} root-owned değil (tamper) — ISOLATED_FPM override YOK SAYILIYOR, global değer kullanılıyor"
        fi
    fi
    if [[ -n "$ISOLATED_FPM" ]] && validate_bool "$ISOLATED_FPM"; then
        echo "$ISOLATED_FPM"
    else
        [[ -n "$ISOLATED_FPM" ]] && warn "Geçersiz ISOLATED_FPM meta değeri (${domain}): '${ISOLATED_FPM}' — global değer (${DOMAIN_ISOLATED_FPM}) kullanılıyor"
        echo "${DOMAIN_ISOLATED_FPM}"
    fi
}

# ─── Per-domain FPM izolasyonuna OTOMATİK GEÇİŞ (Faz 2/T7a — Seçenek C) ───
# 'domain add' sonunda çağrılır. Migrasyon mantığı BURADA KOPYALANMAZ:
# lib/security.sh:_harden_fpm_apply zaten fail-closed davranışı sağlıyor
# (eski paylaşılan pool'u yedekler, yeni unit aktifleşmezse GERİ YÜKLER —
# bkz. o fonksiyonun başlık yorumu). '_load_and_run' (bin/srvctl) YALNIZ
# dispatch edilen TEK modülü source ettiğinden (bkz. CLAUDE.md) burada
# AÇIKÇA + GUARD'LI 'source' edilir — eksik/bozuk security.sh domain add'i
# ÖLDÜRMEMELİ, yalnız izolasyonu atlayıp uyarmalı.
# KRİTİK SÖZLEŞME: bu fonksiyon HİÇBİR KOŞULDA 'error' ile exit ETMEZ —
# dönüş değeri her zaman 0'dır; migrasyon başarısızlığı 'domain add'in
# genel başarısını ASLA etkilemez (çağıran taraf bu invariantı 'trap - EXIT'
# SONRASI çağırarak da garanti eder — bkz. _domain_add).
_domain_migrate_to_isolated_fpm() {
    local domain="$1"
    local effective; effective=$(_domain_isolated_fpm_effective "$domain")
    [[ "$effective" == "true" ]] || return 0

    # shellcheck disable=SC1091
    source "${SRVCTL_ROOT}/lib/security.sh" 2>/dev/null || {
        warn "lib/security.sh yüklenemedi — per-domain FPM izolasyonu ATLANDI (${domain}). Elle deneyin: srvctl security harden-fpm ${domain} --apply"
        return 0
    }
    if ! declare -F _harden_fpm_apply >/dev/null 2>&1; then
        warn "_harden_fpm_apply bulunamadı — per-domain FPM izolasyonu ATLANDI (${domain})"
        return 0
    fi

    info "Per-domain FPM izolasyonuna geçiliyor (DOMAIN_ISOLATED_FPM=true)..."
    if _harden_fpm_apply "$domain"; then
        success "Domain per-domain FPM unit'e taşındı: srvctl-fpm-$(safe_name "$domain")"
    else
        warn "Per-domain FPM izolasyonu BAŞARISIZ — domain PAYLAŞILAN pool'da çalışmaya devam ediyor: ${domain}"
        warn "Elle deneyin: srvctl security harden-fpm ${domain} --apply"
    fi
    return 0
}

# ─── Kapasite planlayıcı (100 domain hedefi) ───
# 'domain add' ÖNCESİ toplam taahhüdü fiziksel RAM ile karşılaştırır ve
# aşarsa UYARIR — ENGELLEMEZ (overcommit meşru bir operatör tercihidir,
# cgroups zaten MemoryMax ile HER domaini ayrı ayrı sınırlar) ama SESSİZ
# KALMAZ. Ölçülen gerçek sabit (bkz. rapor — Ubuntu 24.04 gerçek VM):
# DOMAIN_ISOLATED_FPM=true iken her per-domain FPM master'ı ~35 MB KALICI
# RSS ekler — bu, cgroups MemoryMax'ten (worker havuzunun TEPE talebi)
# BAĞIMSIZ, master sürecinin KENDİ sabit yüküdür.
_SRVCTL_FPM_MASTER_RSS_MB=35

_domain_capacity_check() {
    local new_profile="$1"

    # Test-seam: _domain_resources'taki SRVCTL_SYSTEMD_DIR ile aynı desen.
    # Yol sabitken eşik/uyarı mantığı YALNIZ gerçek Linux'ta test edilebiliyordu
    # (macOS'ta fonksiyon erken return 0 yapıp sessizce atlanıyordu). Üretimde
    # davranış değişmez — varsayılan hâlâ /proc/meminfo.
    local meminfo="${SRVCTL_MEMINFO:-/proc/meminfo}"
    [[ -r "$meminfo" ]] || return 0
    local mem_total_kb
    mem_total_kb=$(grep -m1 '^MemTotal:' "$meminfo" 2>/dev/null | awk '{print $2}')
    validate_uint "${mem_total_kb:-}" || return 0
    local mem_total_mb=$(( mem_total_kb / 1024 ))

    resource_profile_load "$new_profile"
    local total_commit_mb=$RES_MEMORY_MAX_MB
    local domain_count=1
    local d prof
    while IFS= read -r d; do
        [[ -n "$d" ]] || continue
        prof=$(_domain_capacity_read_profile "$d")
        resource_profile_load "$prof"
        total_commit_mb=$(( total_commit_mb + RES_MEMORY_MAX_MB ))
        domain_count=$(( domain_count + 1 ))
    done < <(list_all_domains)

    # Per-domain FPM master RSS'i yalnız izolasyon fiilen AÇIKSA kalıcı ek yüktür.
    local master_overhead_mb=0
    if [[ "${DOMAIN_ISOLATED_FPM}" == "true" ]]; then
        master_overhead_mb=$(( domain_count * _SRVCTL_FPM_MASTER_RSS_MB ))
    fi
    local grand_total_mb=$(( total_commit_mb + master_overhead_mb ))

    if (( grand_total_mb > mem_total_mb )); then
        warn "Kapasite uyarısı: bu ekleme dahil ${domain_count} domain, profil bazlı MemoryMax taahhüdü ~${total_commit_mb}MB"
        if [[ "${DOMAIN_ISOLATED_FPM}" == "true" ]]; then
            warn "  + per-domain FPM master kalıcı yükü: ${domain_count} × ${_SRVCTL_FPM_MASTER_RSS_MB}MB ≈ ${master_overhead_mb}MB"
        fi
        warn "  Toplam taahhüt ~${grand_total_mb}MB, fiziksel RAM ${mem_total_mb}MB'yi AŞIYOR (overcommit)"
        warn "  Öneri: bu domain için daha düşük profil (--resources=micro|standard) seçin ya da RAM artırın"
    else
        info "Kapasite: ${domain_count} domain, taahhüt ~${grand_total_mb}MB / fiziksel RAM ${mem_total_mb}MB"
    fi
}

# ─── Render sonrası leftover-token guard'ı (DALGA 5 — BLOKE EDİCİ kapanışı) ───
# render_template (core.sh) beslenmeyen bir token'ı SESSİZCE atlar ve literal
# '{{TOKEN}}' metnini ÇIKTIDA BIRAKIR (hata YOK) — bu sınıf boşluk bu
# oturumda ÜÇÜNCÜ kez tekrarlandı (önce DENY_DIRS, sonra IO_WEIGHT, şimdi
# DOMAIN_ROOT — bkz. rapor). Her render-yazan fonksiyon YAZDIĞI DOSYAYI bu
# guard'dan geçirir. PREDİKAT DEĞİL: literal '{{' bulursa dosyayı SİLER
# (bozuk unit/config — ör. geçersiz bir yola işaret eden ReadWritePaths=
# — canlı sistemde kalıcı kalmasın) ve 'error' ile EXIT eder (fail-closed;
# bir sonraki adım — systemctl daemon-reload/nginx reload — bu bozuk
# dosyayla ASLA çalışmamalı). Dosya yoksa (render zaten başarısız olup
# 'error' ile çıkmışsa) sessizce 0 döner.
_domain_assert_no_leftover_tokens() {
    local file="$1"
    [[ -f "$file" ]] || return 0
    if grep -q '{{' "$file" 2>/dev/null; then
        local leftover
        leftover=$(grep -oE '\{\{[A-Z_]+\}\}' "$file" 2>/dev/null | sort -u | tr '\n' ' ')
        rm -f -- "$file"
        error "Şablon render hatası: ${file} içinde beslenmeyen token kaldı (${leftover:-'{{...}}'}) — güvenlik için dosya silindi, işlem durduruldu."
    fi
    return 0
}

# vhost config'i seçili profil + meta ile üret ve yaz.
# mode: "http" → vhost.conf.tpl, "ssl" → vhost-ssl.conf.tpl
# SITES_AVAILABLE env'i test için override edilebilir (varsayılan /etc/nginx/sites-available).
_domain_write_vhost() {
    local domain="$1" php_version="$2" profile="$3" mode="$4"
    local sites="${SITES_AVAILABLE:-/etc/nginx/sites-available}"
    local sname
    sname=$(safe_name "$domain")
    # php_version sink-doğrulama (T2 residual): .credentials'tan gelen tainted
    # PHP_VERSION nginx vhost'una enjekte olmasın; geçersizse DEFAULT'a düş.
    if ! assert_php_version "$php_version"; then
        warn "Geçersiz PHP sürümü '${php_version}' — '${DEFAULT_PHP_VERSION}' kullanılıyor"
        php_version="${DEFAULT_PHP_VERSION}"
    fi
    local tpl="${SRVCTL_TEMPLATES}/nginx/vhost.conf.tpl"
    [[ "$mode" == "ssl" ]] && tpl="${SRVCTL_TEMPLATES}/nginx/vhost-ssl.conf.tpl"

    rate_profile_load "$profile"

    # Hassas yollar: meta override yoksa varsayılan.
    # Meta web kullanıcısı tarafından yazılabildiğinden değer GÜVENİLMEZ:
    # nginx token charset'ine uymuyorsa (boşluk, {, }, ; ...) varsayılana düş.
    local sensitive="${DEFAULT_SENSITIVE_PATHS}"
    read_meta "$domain"
    if [[ -n "${SENSITIVE_PATHS:-}" ]]; then
        if assert_regex_safe "${SENSITIVE_PATHS}"; then
            sensitive="${SENSITIVE_PATHS}"
        else
            warn "Geçersiz SENSITIVE_PATHS (${domain}) — varsayılan hassas yollar kullanılıyor"
        fi
    fi

    # ─── DENY_DIRS: framework beyanına göre seçilir (ops-infra sözleşmesi) ───
    # GENİŞ (CI4/legacy, docroot=repo kökü): app/system/vendor/... docroot
    # İÇİNDE ve gerçekten tehlikelidir — bu yüzden CI4 ve bilinmeyen/varsayılan
    # durum için GENİŞ liste kullanılır (güvenli taraf). NOT: modern public/
    # tabanlı bir CI4 layout'u da mümkündür ama vhost yalnız 'domain add'
    # anında bir kez render edilir; bu ayrımı 'deploy' zamanında yeniden render
    # ederek keskinleştirmek deploy-specialist'in işidir (bkz. rapor).
    # DAR (Laravel/Symfony, docroot=public/): 'storage' ve 'vendor' MEŞRU genel
    # alt dizinlerdir (storage:link → public/storage; public/vendor/livewire/
    # livewire.js gibi Livewire/Filament asset'leri) — geniş liste bunları
    # 404'lerdi, bu yüzden ikisi DAR listeden çıkarılmıştır.
    local deny_dirs_wide='app|system|vendor|modules|writable|private|tests|node_modules|\.composer|storage|bootstrap|config|database|routes|resources|var'
    local deny_dirs_narrow='app|system|modules|writable|private|tests|node_modules|\.composer|bootstrap|config|database|routes|resources|var'
    local framework; framework=$(_domain_read_framework "$domain")
    local deny_dirs="$deny_dirs_wide"
    [[ "$framework" == "laravel" || "$framework" == "symfony" ]] && deny_dirs="$deny_dirs_narrow"
    # Savunma katmanı: hardcoded sabitler bile render'a gitmeden önce nginx
    # regex charset'ine karşı doğrulanır (gelecekte bu değerler meta/override
    # ile genişletilirse sessizce bozuk config üretilmesin).
    if ! assert_regex_safe "$deny_dirs"; then
        warn "DENY_DIRS güvenli karakter setine uymuyor (${domain}) — geniş liste kullanılıyor"
        deny_dirs="$deny_dirs_wide"
    fi

    render_template "$tpl" \
        "DOMAIN=${domain}" \
        "SAFE_NAME=${sname}" \
        "WEB_ROOT=${WEB_ROOT}" \
        "PHP_VERSION=${php_version}" \
        "RL_REQ_ZONE=${RL_REQ_ZONE}" \
        "RL_REQ_BURST=${RL_REQ_BURST}" \
        "RL_LOGIN_ZONE=${RL_LOGIN_ZONE}" \
        "RL_LOGIN_BURST=${RL_LOGIN_BURST}" \
        "RL_CONN=${RL_CONN}" \
        "RL_SENSITIVE_PATHS=${sensitive}" \
        "DENY_DIRS=${deny_dirs}" \
        > "${sites}/${domain}.conf"
    _domain_assert_no_leftover_tokens "${sites}/${domain}.conf"
}

# ───────────────────────────────────────────────────────────────
#  Per-domain conf dosyaları — yaşam döngüsü kancaları
#  (domain add / remove / clone tarafından çağrılır)
# ───────────────────────────────────────────────────────────────

# İskeletleri oluşturur. MEVCUT dosyanın ÜZERİNE YAZMAZ — operatörün
# ayarlarını silmek, bu özelliğin çözmeye çalıştığı problemin ta kendisi
# olurdu (elle yapılan ayarın sessizce kaybolması).
_domain_provision_conf_skeletons() {
    local domain="$1"
    local sname; sname=$(safe_name "$domain")
    [[ -n "$sname" ]] || return 0
    _domain_load_conf_lib || { warn "domconf modülü yüklenemedi — conf iskeletleri oluşturulmadı"; return 0; }

    local ini_dir="${SRVCTL_PHP_INI_DIR:-/etc/srvctl/php.d}"
    local ini="${ini_dir}/${sname}.ini"
    mkdir -p "$ini_dir"
    if [[ ! -f "$ini" ]]; then
        _domconf_ini_skeleton "$domain" > "$ini"
        chmod 644 "$ini"
    fi

    local ng_dir="${SRVCTL_NGINX_CUSTOM_DIR:-/etc/nginx/custom.d}/${sname}"
    local ng="${ng_dir}/00-custom.conf"
    mkdir -p "$ng_dir"
    if [[ ! -f "$ng" ]]; then
        _domconf_nginx_skeleton "$domain" > "$ng"
        chmod 644 "$ng"
    fi
}

# 'domain remove' temizliği. sname BOŞSA hiçbir şey silmez — aksi halde
# 'rm -rf <dizin>/' kök dizini süpürürdü (bkz. bu kod tabanındaki diğer
# rm -rf yollarında uygulanan aynı isim doğrulaması).
_domain_purge_conf_files() {
    local domain="$1"
    local sname; sname=$(safe_name "$domain")
    [[ -n "$sname" ]] || return 0
    rm -f -- "${SRVCTL_PHP_INI_DIR:-/etc/srvctl/php.d}/${sname}.ini"
    rm -rf -- "${SRVCTL_NGINX_CUSTOM_DIR:-/etc/nginx/custom.d}/${sname}"
    # FM köken kaydı (state dizini): alan dizini ile birlikte gider (fm-auth kilidi altında; kilit
    # alınamazsa forget UYARIR ve kaydı BIRAKIR — kalıntıyı sonraki 'domain add' kapısı yakalar).
    # '|| true': remove/geri alma zinciri 'set -e' altında burada kesilmesin.
    if _domain_load_conf_lib; then
        _domconf_fm_auth_forget "$sname" || true
        # fm-up: conf.d/srvctl-fmup-<safe>.conf + köken kaydı + up sertifikası ('domain remove' temizler).
        if declare -F _edge_purge_domain >/dev/null 2>&1; then _edge_purge_domain "$domain" || true; fi
    fi
}

# 'domain clone' kopyalaması — klonun amacı kaynağın davranışını taşımaktır.
#
# FM KARARI: srvctl'in ürettiği FM dosyaları (20/21/90) ve köken kaydı
# KOPYALANMAZ — klon fm-auth KAPALI başlar (kaynağın "açık" durumunu kopyalamak
# 'fm-auth on' onay kapısını atlardı; script/release hedefe özgüdür). Yalnız
# 00-custom.conf kopyalanır ve KOPYADAN ÖNCE izin listesinden geçer; ihlalde klon
# DURUR. $3=1 (--skip-custom-d): custom.d AÇIKÇA atlanır (taranmaz, kopyalanmaz).
_domain_clone_conf_files() {
    local src="$1" dst="$2" skip_nginx="${3:-0}"
    local s_sname; s_sname=$(safe_name "$src")
    local d_sname; d_sname=$(safe_name "$dst")
    [[ -n "$s_sname" && -n "$d_sname" ]] || return 0
    local ini_dir="${SRVCTL_PHP_INI_DIR:-/etc/srvctl/php.d}"
    local ng_root="${SRVCTL_NGINX_CUSTOM_DIR:-/etc/nginx/custom.d}"

    local cand=""
    if [[ "$skip_nginx" != "1" && -f "${ng_root}/${s_sname}/00-custom.conf" ]]; then
        cand=$(mktemp) || return 1
        cp -- "${ng_root}/${s_sname}/00-custom.conf" "$cand" || { rm -f -- "${cand:?}"; return 1; }
        _domain_clone_conf_scan "$src" "$dst" "$cand" "$skip_nginx" || { rm -f -- "${cand:?}"; return 1; }
    else
        _domain_clone_conf_scan "$src" "$dst" "" "$skip_nginx" || return 1
    fi

    mkdir -p "$ini_dir" "${ng_root}/${d_sname}"
    if [[ -f "${ini_dir}/${s_sname}.ini" ]]; then
        cp "${ini_dir}/${s_sname}.ini" "${ini_dir}/${d_sname}.ini"
        chmod 644 "${ini_dir}/${d_sname}.ini"
    fi
    if [[ -n "$cand" ]]; then
        # Kopyalanan, TARANAN adayın kendisi (kaynak taramadan sonra değişse bile).
        cp "$cand" "${ng_root}/${d_sname}/00-custom.conf"
        chmod 644 "${ng_root}/${d_sname}/00-custom.conf"
        rm -f -- "${cand:?}"
    fi
    # Yalnız 00-custom.conf taşınır; kaynağın DİĞER custom.d dosyaları sessizce kalmasın.
    if [[ "$skip_nginx" != "1" && -d "${ng_root}/${s_sname}" ]] && _domain_load_conf_lib; then
        local f b others="" fms=""
        for f in "${ng_root}/${s_sname}"/*; do
            [[ -e "$f" || -L "$f" ]] || continue
            b="${f##*/}"
            if [[ "$b" == "00-custom.conf" ]]; then continue; fi
            if _fmprov_known_name "$b"; then fms+="${b} "; else others+="${b} "; fi
        done
        if [[ -n "$fms" ]]; then
            info "BİLGİ: kaynağın FM dosyaları (${fms% }) KOPYALANMADI — klon /_fm 403 kökü ile başlar (fm-auth KAPALI)"
        fi
        if [[ -n "$others" ]]; then
            warn "BİLGİ: kaynağın şu custom.d dosyaları KOPYALANMADI (yalnız 00-custom.conf taşınır): ${others% } — gerekiyorsa 'srvctl domain nginx ${dst} --file <dosya>' ile (izin listesinden geçerek) ekleyin"
        fi
    fi
    return 0
}

# 'domain clone' ön denetimi: kaynağın 00-custom.conf (ADAY kopya; $3) ve .ini dosyalarını
# 'domain nginx' / 'domain ini' ile AYNI tarayıcılardan geçirir. $4=1 → nginx kısmı atlanır.
# PREDİKAT: 0=temiz (ya da kaynakta dosya yok), 1=reddedildi/taranamadı. Hedefe hiçbir şey yazmaz.
# 00-custom.conf dışındaki kaynak dosyaları kopyalanmaz; bunu _domain_clone_conf_files kopyadan
# SONRA "BİLGİ:" satırıyla söyler (yorum, kodda olmayan bir uyarıyı vaat etmez).
_domain_clone_conf_scan() {
    local src="$1" dst="$2" cand="${3:-}" skip_nginx="${4:-0}" own_cand=0
    local s_sname; s_sname=$(safe_name "$src")
    local d_sname; d_sname=$(safe_name "$dst")
    [[ -n "$s_sname" && -n "$d_sname" ]] || return 0
    local ini_dir="${SRVCTL_PHP_INI_DIR:-/etc/srvctl/php.d}"
    local ng_root="${SRVCTL_NGINX_CUSTOM_DIR:-/etc/nginx/custom.d}"
    local ng_src="${ng_root}/${s_sname}/00-custom.conf" ini_src="${ini_dir}/${s_sname}.ini"
    if [[ "$skip_nginx" == "1" ]]; then ng_src=""; fi
    [[ -f "$ng_src" || -f "$ini_src" ]] || return 0
    if ! _domain_load_conf_lib; then
        warn "domconf modülü yüklenemedi — klon yapılandırması taranamadı, KOPYALANMADI (${src} → ${dst})"
        return 1
    fi
    if [[ -f "$ng_src" && -z "$cand" ]]; then
        cand=$(mktemp) || return 1
        own_cand=1
        cp -- "$ng_src" "$cand" || { rm -f -- "${cand:?}"; return 1; }
    fi
    local findings rc=0 frc=0
    if [[ -f "$ng_src" ]]; then
        findings=$(_domconf_user_scan "$cand" "$dst" "00-custom.conf") || frc=$?
        if (( frc != 0 )); then
            warn "Kaynağın nginx override'ı (${ng_src}) custom.d izin listesine UYMUYOR ya da doğrulanamadı — klon DURDURULDU (satır:direktif:gerekçe):"
            printf '%s\n' "$findings" | sed 's/^/    /' >&2
            warn "Kaynağın custom.d'sini ATLAYARAK klonlamak için: srvctl domain clone ${src} ${dst} --skip-custom-d  (staging için: srvctl domain staging ${src} --skip-custom-d)"
            rc=1
        fi
    fi
    if (( own_cand )); then rm -f -- "${cand:?}"; fi
    (( rc == 0 )) || return 1
    if [[ -f "$ini_src" ]] && ! findings=$(_domconf_scan_ini "$ini_src"); then
        warn "Kaynağın php .ini override'ı (${ini_src}) izolasyonu delen anahtar içeriyor — klonlanmadı:"
        printf '%s\n' "$findings" >&2
        return 1
    fi
    return 0
}

# Per-domain .ini override'larını 'php_admin_value[...]' satırlarına çevirir.
# parse_php_ini_overrides ÇIKTISINI alır (kendisi parse ETMEZ) — çağıran o
# sonucu şablon satırlarını düşürmek için zaten kullanıyor, iki kez parse
# etmenin anlamı yok.
# Boş girdide HİÇBİR ŞEY basmaz (pool çıktısı bugünküyle birebir aynı kalır).
#
# Neden hepsi php_admin_value (php_value DEĞİL): bu değerlerin uygulama
# içinden ini_set() ile değiştirilebilir olması İSTENMİYOR.
#
# ─── 'open_basedir = off' ÖZEL DEĞERİ (KALDIRMA EMRİ, DEĞER DEĞİL) ───
# Bu tek anahtar için 'off' bir php.ini değeri olarak BASILMAZ, çünkü PHP'de
# open_basedir'i kapatmanın yolu ayarı HİÇ SET ETMEMEKTİR: boş olmayan HERHANGİ
# bir değer (literal 'off' ya da '/' dahil) ayarı "set edilmiş" sayar. Dahası
# 'off' literal olarak basılsaydı PHP onu 'off' ADLI GÖRECELİ BİR DİZİN sanıp
# tüm dosya erişimini kırardı.
# Çağıran (_domain_render_fpm_unit) şablondaki 'php_admin_value[open_basedir]'
# satırını override edilen her anahtar için ZATEN düşürdüğünden, burada hiçbir
# şey basmamak ayarı pool'dan TAMAMEN kaldırır — istenen sonuç tam olarak budur.
#
# NEDEN İSTENİR (ölçüm): open_basedir set edildiğinde PHP realpath cache'i
# devre dışı bırakır; her dosya erişimi baştan tam yol çözümlemesi öder. Üretim
# ölçümünde (Ubuntu, PHP 8.3, chroot'lu pool) 58 dosyalık bir filemtime
# döngüsü 48.95ms → 3.29ms (dosya başına 0.84ms → 0.057ms) ve CI4 bootstrap
# 1.28s → 0.032s oldu. Güvenlik ödünü DAR: pool zaten 'chroot = WEB_ROOT/DOMAIN'
# ile çalışıyor ve chroot open_basedir'den DAHA GÜÇLÜ bir sınırdır; şablondaki
# open_basedir listesi de chroot içindeki dizinlerin neredeyse tamamını
# kapsıyordu (dışarıda kalan yalnızca /logs/ ve /etc/). Yine de VARSAYILAN
# DEĞİŞMEDİ — bu yalnızca operatörün açıkça talep ettiğinde devreye girer
# (srvctl domain open-basedir <domain> off).
_domain_render_php_overrides() {
    local parsed="$1" ini_file="$2"
    [[ -n "$parsed" ]] || return 0
    local kv key val body=""
    while IFS= read -r kv; do
        [[ -z "$kv" ]] && continue
        key="${kv%%=*}"
        val="${kv#*=}"
        [[ "$key" == "open_basedir" && "$val" == "off" ]] && continue
        body+="php_admin_value[${key}] = ${val}"$'\n'
    done <<< "$parsed"
    # Yalnız 'open_basedir = off' içeren bir .ini'de basılacak satır KALMAZ;
    # o durumda başlık yorumunu da basmayız (boş bir override bloğu, dosyaya
    # bakan operatöre "burada bir ayar var" izlenimi verirdi).
    [[ -n "$body" ]] || return 0
    printf '\n; ─── per-domain override (%s) ───\n' "$ini_file"
    printf '%s' "$body"
}

# Per-domain FPM config (global+pool) + systemd unit dosyalarını RENDER eder.
# systemctl ÇAĞIRMAZ (aktivasyon _domain_activate_fpm_unit, [HOST]).
# Test için SRVCTL_FPM_DIR / SRVCTL_SYSTEMD_DIR override edilebilir.
_domain_render_fpm_unit() {
    local domain="$1" php_version="$2"
    local sname; sname=$(safe_name "$domain")
    local fpm_dir="${SRVCTL_FPM_DIR:-/etc/srvctl/fpm}"
    local sysd_dir="${SRVCTL_SYSTEMD_DIR:-/etc/systemd/system}"
    mkdir -p "$fpm_dir" "$sysd_dir"
    _domain_render_fpm_files "$domain" "$php_version" \
        "${fpm_dir}/${sname}.conf" "${sysd_dir}/srvctl-fpm-${sname}.service"
}

# Config + unit'i VERİLEN yollara üretir ('_domain_render_fpm_unit' gerçek yolları verir,
# '_domain_fpm_precheck' geçici dizin verir). Hatada error() ile çıkar.
_domain_render_fpm_files() {
    local domain="$1" php_version="$2" fpm_conf="$3" unit_file="$4"
    local sname; sname=$(safe_name "$domain")
    local web_user="web_${sname}"

    # ─── Kaynak profili (GÖREV 2 — ops-infra sözleşmesi) ───
    # Domain'in KENDİ meta beyanından (RESOURCE_PROFILE) okunur — harden-fpm
    # migrasyonu 'domain add' anındaki '--resources=' seçimini KORUMALI,
    # sessizce 'standard'a düşürmemeli. PM_MODE/PM_MAX_CHILDREN/
    # PM_START_SERVERS/PM_MIN_SPARE_SERVERS/PM_MAX_SPARE_SERVERS/
    # MEMORY_LIMIT token adları pool.conf.tpl'nin kendi TOKENS beyanıyla
    # (ops-infra) BİREBİR eşleşir. pm.process_idle_timeout TOKEN DEĞİL —
    # pool.conf.tpl içine sabit '10s' olarak gömülü, buradan BESLENMEZ.
    # '|| return 1': '_domain_fpm_precheck' bu işlevi '( … ) || rc=1' içinde çağırır, orada errexit YOK SAYILIR.
    local resource_profile; resource_profile=$(_domain_read_resource_profile "$domain") || return 1
    resource_profile_load "$resource_profile"
    # BUG 2: disable_functions listesi framework'e göre türetilir (ci4'te
    # 'putenv' hariç) — bkz. _domain_disable_functions_for başlık yorumu.
    # .srvctl-meta henüz yazılmamışsa (ör. birim testleri) 'ci4' varsayılanına
    # düşer — _domain_read_framework'ün kendi güvenli fallback'i.
    local unit_framework
    # shellcheck disable=SC2034  # okuma KASITLI (meta doğrulama yan etkisi); değer şablona fw_declared üzerinden gider
    unit_framework=$(_domain_read_framework "$domain") || return 1
    # disable_functions gevşetmesi AÇIK beyan ister (bkz. _domain_framework_declared)
    local unit_fw_declared; unit_fw_declared=$(_domain_framework_declared "$domain") || return 1

    # ─── Per-domain .ini override'ları (2026-08-03) ───
    # Kaynak render'ın DIŞINDA (/etc/srvctl/php.d/<sname>.ini), uygulanması
    # render'ın İÇİNDE — böylece repair/php-switch/harden-fpm gibi pool'u
    # yeniden üreten HER yol override'ları otomatik yeniden uygular ve elle
    # yapılmış ayar bir daha SESSİZCE kaybolmaz.
    local ini_file="${SRVCTL_PHP_INI_DIR:-/etc/srvctl/php.d}/${sname}.ini"
    local parsed_ini=""
    if [[ -f "$ini_file" ]]; then
        parsed_ini=$(parse_php_ini_overrides "$ini_file") \
            || error "Geçersiz per-domain PHP ini: ${ini_file} — yukarıdaki satırı düzeltin ('srvctl domain ini ${domain}')"
    fi

    # config = [global] + pool (pool.conf.tpl TEK kaynak, kopyalanmaz)
    local pool_out
    pool_out=$( {
        render_template "${SRVCTL_TEMPLATES}/php-fpm/fpm-global.conf.tpl" \
            "DOMAIN=${domain}" "SAFE_NAME=${sname}"
        render_template "${SRVCTL_TEMPLATES}/php-fpm/pool.conf.tpl" \
            "DOMAIN=${domain}" "SAFE_NAME=${sname}" "WEB_ROOT=${WEB_ROOT}" \
            "PHP_VERSION=${php_version}" "WEB_USER=${web_user}" \
            "PM_MODE=${RES_PM_MODE}" "PM_MAX_CHILDREN=${RES_MAX_CHILDREN}" \
            "PM_START_SERVERS=${RES_PM_START_SERVERS}" \
            "PM_MIN_SPARE_SERVERS=${RES_PM_MIN_SPARE_SERVERS}" \
            "PM_MAX_SPARE_SERVERS=${RES_PM_MAX_SPARE_SERVERS}" \
            "MEMORY_LIMIT=${RES_MEMORY_LIMIT_MB}M" \
            "DISABLE_FUNCTIONS=$(_domain_disable_functions_for "$unit_fw_declared")"
    } ) || return 1

    # Override edilen anahtarların ŞABLON satırlarını DÜŞÜR — böylece pool'da
    # her anahtar TEK KEZ görünür ve php-fpm'in çift tanımda hangi değeri
    # seçtiğine (BELGELENMEMİŞ davranış) bağımlı kalmayız. Ayrıca üretilen
    # dosyaya bakan operatör hangi değerin yürürlükte olduğunu tek bakışta görür.
    #
    # '.' karakteri grep deseninde 'herhangi bir karakter' demektir —
    # 'opcache.memory_consumption' gibi anahtarlarda KAÇIRILMALI, aksi halde
    # desen istenmeyen satırlarla da eşleşir.
    if [[ -n "$parsed_ini" ]]; then
        local ov_key ov_esc
        while IFS= read -r ov_key; do
            [[ -z "$ov_key" ]] && continue
            ov_key="${ov_key%%=*}"
            ov_esc="${ov_key//./\\.}"
            pool_out=$(grep -v "^php_admin_value\[${ov_esc}\][[:space:]]*=" <<< "$pool_out" || true)
        done <<< "$parsed_ini"
    fi

    {
        printf '%s\n' "$pool_out"
        _domain_render_php_overrides "$parsed_ini" "$ini_file"
    } > "$fpm_conf" || return 1
    _domain_assert_no_leftover_tokens "$fpm_conf"
    render_template "${SRVCTL_TEMPLATES}/systemd/srvctl-fpm.service.tpl" \
        "DOMAIN=${domain}" "SAFE_NAME=${sname}" "PHP_VERSION=${php_version}" \
        > "$unit_file" || return 1
    _domain_assert_no_leftover_tokens "$unit_file"
}

# Yeni FPM config+unit'i FPM'e DOKUNMADAN doğrular: geçici dizine üretir (ini ayrıştırma, şablon, beslenmeyen token:
# hepsi error() ile çıkabilir, bu yüzden alt kabukta) ve php-fpm varsa -t'den geçirir. 'domain repair' ve 'php-switch'
# birimi DURDURMADAN ÖNCE çağırır — durdurduktan sonra çıkan hata siteyi kapalı bırakıyordu.
# PREDİKAT: 0=geçerli, 1=geçersiz (neden stderr'de). Test dikişi: SRVCTL_PHP_FPM_SBIN_DIR.
_domain_fpm_precheck() {
    local domain="$1" php_version="$2" rc=0 out line
    local sname; sname=$(safe_name "$domain")
    # php-fpm -t kök olarak (AppArmor'suz) günlük dosyalarını açar; dizin kök-yalnız değilse hiç çalıştırılmaz.
    if ! _dir_root_only "${SRVCTL_DOMAIN_LOG_ROOT}/${domain}"; then
        warn "Kök günlük dizini kök-yalnız değil (${SRVCTL_DOMAIN_LOG_ROOT}/${domain}) — php-fpm -t ÇALIŞTIRILMADI; önce 'srvctl domain repair ${domain}'"
        return 1
    fi
    local stage; stage=$(mktemp -d) || return 1
    local fpm_bin="${SRVCTL_PHP_FPM_SBIN_DIR:-/usr/sbin}/php-fpm${php_version}"
    # '||' bağlamında alt kabukta errexit kapalıdır; render hatası error() çıkışıyla yakalanır.
    ( mkdir -p "${stage}/fpm" "${stage}/systemd" \
        && _domain_render_fpm_files "$domain" "$php_version" \
            "${stage}/fpm/${sname}.conf" "${stage}/systemd/srvctl-fpm-${sname}.service" ) || rc=1
    if (( rc == 0 )) && [[ ! -x "$fpm_bin" ]]; then
        warn "${fpm_bin} çalıştırılabilir değil — php-fpm -t ATLANDI; yalnız şablon/ini doğrulandı (${domain})"
    fi
    if (( rc == 0 )) && [[ -x "$fpm_bin" ]] && ! out=$("$fpm_bin" --fpm-config "${stage}/fpm/${sname}.conf" -t 2>&1); then
        rc=1
        warn "php-fpm -t yeni yapılandırmayı REDDETTİ (${domain}):"
        while IFS= read -r line; do printf '    %s\n' "$line" >&2; done <<< "$out"
    fi
    rm -rf -- "${stage:?}"
    return "$rc"
}

# Render edilmiş per-domain FPM unit'ini ETKİNLEŞTİRİR (systemctl — [HOST]).
# PREDİKAT: 0=unit gerçekten aktif, 1=değil. Çağıran (harden-fpm) 1'de eski
# shared pool'u SİLMEMELİ — fail-closed. Başarısızlıkta unit durdurulup
# disable edilir ki systemd Restart=on-failure ile döngüye girmesin.
_domain_activate_fpm_unit() {
    local domain="$1"
    local sname; sname=$(safe_name "$domain")
    local unit="srvctl-fpm-${sname}.service"
    local sysd_dir="${SRVCTL_SYSTEMD_DIR:-/etc/systemd/system}"
    local fpm_dir="${SRVCTL_FPM_DIR:-/etc/srvctl/fpm}"
    local php_version; php_version=$(_derive_php "$domain" "${DEFAULT_PHP_VERSION}")

    [[ -f "${sysd_dir}/${unit}" ]] \
        || { warn "Unit dosyası yok: ${sysd_dir}/${unit}"; return 1; }
    [[ -f "${fpm_dir}/${sname}.conf" ]] \
        || { warn "FPM config yok: ${fpm_dir}/${sname}.conf"; return 1; }

    # 1. Config sözdizimi kontrolü — systemd'yi bozuk config'le uğraştırma.
    #
    # GÜVENLİK DENETİMİ EKİ (HOST'ta ölçüldü, srvctl-jammy): eskiden bu test
    # '>/dev/null 2>&1' ile TÜM çıktıyı (php-fpm'in kendi ERROR satırlarını
    # DAHİL) yutuyor, kullanıcıya yalnız "FPM config testi başarısız" diyordu.
    # Gerçek bir kırık deploy'da (releases/ boş, public_html/current hedefi
    # silinmiş symlink) php-fpm'in asıl hatası şuydu:
    #   ERROR: [pool <sname>] the chdir path '/public_html' within the
    #          chroot path '<WEB_ROOT>/<domain>' (...) does not exist or is
    #          not a directory
    # — bu satır doğrudan çözüme (kırık symlink) götürüyor, ama önceki
    # kod BUNU YUTUYORDU; operatör kök nedeni yalnız php-fpm'i ELLE
    # çalıştırarak bulabiliyordu. Artık gerçek stdout+stderr YAKALANIP
    # (girintili) kullanıcıya gösteriliyor — _domain_load_apparmor_profile'daki
    # 'parser_err' deseniyle AYNI.
    local fpm_bin="/usr/sbin/php-fpm${php_version}"
    if [[ -x "$fpm_bin" ]]; then
        local fpm_test_err
        if ! fpm_test_err=$("$fpm_bin" --fpm-config "${fpm_dir}/${sname}.conf" -t 2>&1); then
            warn "FPM config testi başarısız: ${fpm_dir}/${sname}.conf"
            [[ -n "$fpm_test_err" ]] && echo "$fpm_test_err" | sed 's/^/    /' >&2
            return 1
        fi
    else
        warn "php-fpm binary yok: ${fpm_bin} — config testi atlandı"
    fi

    # 2. AppArmor profili yüklü mü? Unit'teki AppArmorProfile= yüklü olmayan bir
    #    profile işaret ederse systemd start'ı reddeder; önceden söyle.
    if command -v aa-status &>/dev/null; then
        _domain_aa_profile_loaded "srvctl-${sname}" \
            || warn "AppArmor profili yüklü değil: srvctl-${sname} (unit başlamayabilir)"
    fi

    # 3. Etkinleştir
    systemctl daemon-reload 2>/dev/null \
        || { warn "systemctl daemon-reload başarısız"; return 1; }

    if ! systemctl enable --now "$unit" >/dev/null 2>&1; then
        warn "Unit başlatılamadı: ${unit}"
        systemctl status "$unit" --no-pager -l 2>/dev/null | tail -20 >&2 || true
        systemctl disable --now "$unit" >/dev/null 2>&1 || true
        # GÜVENLİK DENETİMİ EKİ: yukarıdaki 'disable --now' bu unit'i FİİLEN
        # durdurup devre dışı bırakıyor — çağıran taraf (_domain_repair vb.)
        # bunu yalnız "elle deneyin" diye warn edip sanki hafif bir aksaklıkmış
        # gibi geçiştirebiliyordu. Kullanıcı burada AÇIKÇA bilsin: bu domain
        # şu an FPM'siz kaldı.
        warn "SONUÇ: ${unit} DURDURULDU/devre dışı bırakıldı — bu domain'in PHP-FPM'i şu an ÇALIŞMIYOR"
        return 1
    fi

    # 4. Fail-closed teyit: enable başarılı dönse de gerçekten aktif mi?
    if ! systemctl is-active --quiet "$unit"; then
        warn "Unit aktif değil: ${unit}"
        systemctl status "$unit" --no-pager -l 2>/dev/null | tail -20 >&2 || true
        systemctl disable --now "$unit" >/dev/null 2>&1 || true
        warn "SONUÇ: ${unit} DURDURULDU/devre dışı bırakıldı — bu domain'in PHP-FPM'i şu an ÇALIŞMIYOR"
        return 1
    fi

    success "Per-domain FPM unit aktif: ${unit}"
    return 0
}

# Sihirbaz: girdileri toplar, WIZ_* global değişkenlerine yazar. İptalde 1 döner.
_domain_wizard_collect() {
    WIZ_DOMAIN=""; WIZ_PHP=""; WIZ_PROFILE=""; WIZ_SSL="evet"; WIZ_SENSITIVE=""; WIZ_FRAMEWORK="ci4"
    local domain php_version profile ssl_ans sensitive framework

    # 1. Domain
    while :; do
        read -rp "  Domain adı (örn. example.com): " domain
        [[ -z "$domain" ]] && { warn "Domain boş olamaz."; continue; }
        if ! [[ "$domain" =~ ^[a-zA-Z0-9]([a-zA-Z0-9.-]*[a-zA-Z0-9])?$ ]]; then
            warn "Geçersiz domain formatı."; continue
        fi
        domain_exists "$domain" && { warn "Domain zaten mevcut: ${domain}"; continue; }
        break
    done

    # 2. PHP sürümü
    read -rp "  PHP sürümü [${DEFAULT_PHP_VERSION}]: " php_version
    php_version="${php_version:-${DEFAULT_PHP_VERSION}}"

    # 3. Rate-limit profili
    echo "  Profiller: $(rate_profile_names | tr '\n' ' ')"
    read -rp "  Rate-limit profili [standard]: " profile
    profile="${profile:-standard}"

    # 4. SSL
    read -rp "  SSL şimdi alınsın mı? (evet/hayır) [evet]: " ssl_ans
    ssl_ans="${ssl_ans:-evet}"

    # 5. Hassas yollar
    echo "  Varsayılan hassas yollar: ${DEFAULT_SENSITIVE_PATHS}"
    read -rp "  Değiştir (boş = varsayılan): " sensitive
    sensitive="${sensitive:-${DEFAULT_SENSITIVE_PATHS}}"

    # 6. Framework (KULLANICI KARARI: açık beyan, otomatik tespit YOK — bkz. CLAUDE.md).
    # Belirlenen değer shared/ iskeletini, vhost DENY_DIRS'ini ve worker/
    # scheduler komut varsayılanlarını etkiler.
    while :; do
        read -rp "  Framework [ci4/laravel/symfony] (varsayılan: ci4): " framework
        framework="${framework:-ci4}"
        case "$framework" in
            ci4|laravel|symfony) break ;;
            *) warn "Geçersiz framework: ${framework} (ci4|laravel|symfony)" ;;
        esac
    done

    # Özet
    divider
    echo "  Domain:    ${domain}"
    echo "  PHP:       ${php_version}"
    echo "  Profil:    ${profile}"
    echo "  SSL:       ${ssl_ans}"
    echo "  Hassas:    ${sensitive}"
    echo "  Framework: ${framework}"
    divider

    WIZ_DOMAIN="$domain"; WIZ_PHP="$php_version"; WIZ_PROFILE="$profile"
    WIZ_SSL="$ssl_ans"; WIZ_SENSITIVE="$sensitive"; WIZ_FRAMEWORK="$framework"

    confirm "Bu ayarlarla devam edilsin mi?" || return 1
    return 0
}

# Sihirbaz: girdi toplar ve _domain_add'i kurulu argümanlarla çağırır.
_domain_add_wizard() {
    header "Yeni Domain — İnteraktif Kurulum"
    _domain_wizard_collect || { info "İptal edildi."; return 1; }

    local args=("$WIZ_DOMAIN" "--php=${WIZ_PHP}" "--rate=${WIZ_PROFILE}" "--sensitive=${WIZ_SENSITIVE}" "--framework=${WIZ_FRAMEWORK}")
    [[ "$WIZ_SSL" != "evet" ]] && args+=("--no-ssl")
    _domain_add "${args[@]}"
}

# CLI yolu için domain doğrulama kapısı (test edilebilir ince sarmalayıcı).
# validate_domain predikatını birebir uygular; geçersizse 1 döner.
_domain_add_validate_gate() {
    validate_domain "$1"
}

# '.credentials' şablonundaki (aşağıdaki _domain_write_credentials) gizli (*_PASS) anahtarlar: klon bu değerleri
# hedefte temizler/arar. Şablona yeni *_PASS anahtarı eklenirse buraya da eklenir (test kilitler).
_DOMAIN_CRED_SECRET_KEYS=(DB_PASS REDIS_PASS REDIS_WS_PASS)

# Per-domain .credentials dosyasını güvenli yaz (umask 077 + 0600 root:root).
# Saf yardımcı: mysql/redis/nginx gerektirmez — macOS'ta unit-test edilebilir.
# Argümanlar: domain base web_user php_ver db_name db_user db_pass redis_user redis_pass redis_prefix [redis_ws_pass]
_domain_write_credentials() {
    local domain="$1" base="$2" web_user="$3" php_version="$4"
    local db_name="$5" db_user="$6" db_pass="$7"
    local redis_user="$8" redis_pass="$9" redis_prefix="${10}"
    local redis_ws_pass="${11:-}"
    local creds_file="${base}/.credentials"

    # Kök, kiracının yazabildiği dizinde dosya oluşturmaz/yeniden adlandırmaz (bağ/yarış): alan dizini kök-yalnız olmalı.
    if ! _dir_root_only "$base"; then
        security_event "'.credentials' YAZILMADI (${domain}): alan dizini kök sahipli/grup-diğer yazılamaz değil — önce 'srvctl security harden-fs ${domain} --apply'"
        return 1
    fi

    # Foundation primitive: dosyayı 0600 root:root ile önceden oluştur
    secure_file "$creds_file" 600 || return 1
    # İçerik umask 077 altında geçici dosyaya yazılıp yeniden adlandırılır: hedef sembolik bağsa
    # bağın kendisi değişir, bağın gösterdiği dosya yazılmaz.
    (
        umask 077
        tmp=$(mktemp "${creds_file}.XXXXXX") || exit 1
        cat > "$tmp" << CREDS
# ═══════════════════════════════════════════════
#  srvctl credentials — ${domain}
#  Oluşturulma: $(date '+%Y-%m-%d %H:%M:%S')
#  DİKKAT: Bu dosyayı güvenli bir yere yedekleyin!
# ═══════════════════════════════════════════════
DOMAIN=${domain}
SAFE_NAME=$(safe_name "$domain")
WEB_USER=${web_user}
PHP_VERSION=${php_version}
DB_NAME=${db_name}
DB_USER=${db_user}
DB_PASS=${db_pass}
REDIS_USER=${redis_user}
REDIS_PASS=${redis_pass}
REDIS_PREFIX=${redis_prefix}
REDIS_WS_PASS=${redis_ws_pass}
CREDS
        mv -f -- "$tmp" "$creds_file"
    )
}

# ─── shared/.env iskeleti (framework'e göre DB/Redis kimlikleri önceden dolu) ───
# db-redis-specialist (DALGA 1) sözleşmesi: REDIS_PREFIX değeri her zaman
# '<safe_name>:' biçimindedir.
#   - Laravel: config/database.php doğrudan env('REDIS_PREFIX') okur — ek kod
#     gerekmez, .env'e REDIS_PREFIX=<değer> yazmak yeterlidir.
#   - CI4: TEK bir 'redis.prefix' anahtarı YOKTUR — iki ayrı yerde ayarlanır:
#     cache.prefix = <değer> VE (Redis session kullanılıyorsa)
#     App\Config\Session::$savePath bir DSN'dir → 'tcp://127.0.0.1:6379?prefix=<değer>'.
#   - Symfony: KRİTİK UYUMSUZLUK — RedisAdapter ad alanını (namespace) MD5 HASH
#     olarak üretir, literal '<sname>:' ile BAŞLAMAZ; Redis ACL'i '~<sname>:*'
#     ile kısıtlı olduğundan cache NOPERM ile patlar. cache.prefix.seed YETMEZ
#     (yine hash türetir). Çözüm: adapter'a LİTERAL namespace geçirmek ya da
#     phpredis'te Redis::OPT_PREFIX kullanmak — aşağıdaki .env'de yorum olarak
#     örneklenir.
# GÜVENLİK: .env zaten VARSA üzerine YAZILMAZ (operatörün elle girdiği değerler
# kaybolmasın). Sahiplik/izin: web_user:web_user 640 (root:root DEĞİL — PHP-FPM
# chroot içinde aynı web_user olarak çalışır ve dosyayı okuyabilmelidir).
# NOT: generate_password/openssl çıktısı yalnızca [A-Za-z0-9+/=] setinden gelir
# (bkz. core.sh generate_password '/+=\n' filtresi) — heredoc'ta değişken
# genişlemesi güvenlidir; yalnız yorum içindeki PHP '$' işaretleri '\$' ile
# literal tutulur (aksi halde shell bunları değişken sanıp boşaltırdı).
_domain_write_env_skeleton() {
    local domain="$1" base="$2" web_user="$3" framework="$4"
    local db_name="$5" db_user="$6" db_pass="$7"
    local redis_user="$8" redis_pass="$9" redis_prefix="${10}"
    local env_file="${base}/shared/.env"

    if [[ -e "$env_file" ]]; then
        info "shared/.env zaten mevcut — dokunulmadı: ${env_file}"
        return 0
    fi

    # ─── H3 DÜZELTMESİ (denetim DALGA 4) ───
    # İçerik yazılmadan ÖNCE dosya 0600 root:root ile ÖN-OLUŞTURULUR
    # (_domain_write_credentials ile BİREBİR aynı desen). Eskiden aşağıdaki
    # 'cat > "$env_file"' YENİ dosyayı varsayılan umask ile (tipik 0644
    # root:root) oluşturuyordu ve dosya BU HALİYLE — herkes tarafından
    # okunabilir — birkaç adım sonraki 'chown/chmod 640' satırına kadar
    # kalıyordu; o pencerede BAŞKA bir domainin web_user'ı DB_PASSWORD/APP_KEY
    # gibi sırları okuyabilirdi. secure_file hedef modu (600) umask'tan
    # BAĞIMSIZ chmod ile garanti eder; aşağıdaki '(umask 077; cat > ...)'
    # sarmalaması ise bu adım ile secure_file arasında dosyanın silinip
    # yeniden oluşturulması (TOCTOU) ihtimaline karşı ek savunma katmanıdır.
    secure_file "$env_file" 600

    case "$framework" in
        laravel)
            local app_key; app_key="base64:$(openssl rand -base64 32)"
            ( umask 077; cat > "$env_file" << ENVEOF
# srvctl tarafından üretildi — ${domain} (framework: laravel)
# DİKKAT: bu dosya secrets içerir — web_user:${web_user} 640.
APP_NAME="${domain}"
APP_ENV=production
APP_DEBUG=false
APP_KEY=${app_key}
APP_URL=https://${domain}

DB_CONNECTION=mysql
DB_HOST=127.0.0.1
DB_PORT=3306
DB_DATABASE=${db_name}
DB_USERNAME=${db_user}
DB_PASSWORD=${db_pass}

# Laravel'in config/database.php'si REDIS_PREFIX'i env('REDIS_PREFIX') ile
# doğrudan okur — ek kod GEREKMEZ (db-redis-specialist sözleşmesi).
REDIS_HOST=127.0.0.1
REDIS_PORT=6379
REDIS_USERNAME=${redis_user}
REDIS_PASSWORD=${redis_pass}
REDIS_PREFIX=${redis_prefix}

CACHE_STORE=redis
SESSION_DRIVER=redis
QUEUE_CONNECTION=redis
ENVEOF
            )
            ;;
        symfony)
            local app_secret; app_secret=$(openssl rand -hex 16)
            ( umask 077; cat > "$env_file" << ENVEOF
# srvctl tarafından üretildi — ${domain} (framework: symfony)
# DİKKAT: bu dosya secrets içerir — web_user:${web_user} 640.
APP_ENV=prod
APP_DEBUG=0
APP_SECRET=${app_secret}

DATABASE_URL="mysql://${db_user}:${db_pass}@127.0.0.1:3306/${db_name}?serverVersion=8.0.32&charset=utf8mb4"

# ─── KRİTİK: Symfony RedisAdapter ad alanı (namespace) UYUMSUZLUĞU ───
# Symfony\\Component\\Cache\\Adapter\\RedisAdapter/RedisTagAwareAdapter
# namespace'i VARSAYILAN olarak MD5 HASH'tir (adapter sınıf adından türetilir);
# literal '${redis_prefix}' ile BAŞLAMAZ. Redis ACL'i '~${redis_prefix}*' ile
# kısıtlı olduğundan cache TAMAMEN NOPERM ile patlar. 'cache.prefix.seed' bu
# sorunu ÇÖZMEZ (o da yalnız hash'in TOHUMUNU değiştirir — üretilen ad yine
# hash'tir, '${redis_prefix}' ile başlamaz). Yalnızca yorumla uyarmak
# YETERSİZDİR eğer havuz gerçekten bu şekilde tanımlanmazsa — bu .env'i
# srvctl yazar ama config/packages/cache.yaml UYGULAMA KODUNA aittir; bu
# yüzden burada GERÇEKTEN ÇALIŞAN, doğrudan kopyalanabilir resmi Symfony
# mekanizması (framework.cache.pools.<ad>.namespace) veriliyor — deploy
# sırasında geliştirici/deploy-specialist bunu app koduna eklemelidir:
#   # config/packages/cache.yaml
#   framework:
#       cache:
#           default_redis_provider: '%env(REDIS_URL)%'
#           pools:
#               cache.app:
#                   adapter: cache.adapter.redis
#                   namespace: '%env(REDIS_PREFIX)%'   # <-- LİTERAL prefix, hash DEĞİL
# Cache bileşeni dışında (ör. doğrudan phpredis kullanan özel kod) için
# alternatif:
#   \$redis->setOption(Redis::OPT_PREFIX, getenv('REDIS_PREFIX'));
REDIS_URL="redis://${redis_user}:${redis_pass}@127.0.0.1:6379"
REDIS_PREFIX=${redis_prefix}
ENVEOF
            )
            ;;
        *)
            ( umask 077; cat > "$env_file" << ENVEOF
# srvctl tarafından üretildi — ${domain} (framework: ci4)
# DİKKAT: bu dosya secrets içerir — web_user:${web_user} 640.
CI_ENVIRONMENT = production

database.default.hostname = 127.0.0.1
database.default.database = ${db_name}
database.default.username = ${db_user}
database.default.password = ${db_pass}
database.default.DBDriver = MySQLi
database.default.port = 3306

# CI4'te TEK bir 'redis.prefix' anahtarı YOKTUR — iki ayrı yerde ayarlanır:
cache.prefix = ${redis_prefix}
# Redis SESSION kullanılıyorsa (App\\Config\\Session içinde
# \$driver = RedisHandler::class) \$savePath bir DSN'dir; DSN üzerinden
# ayarlamak için aşağıdaki satırı açın (varsayılan: FileHandler, KAPALI):
# session.savePath = 'tcp://127.0.0.1:6379?auth[user]=${redis_user}&auth[pass]=${redis_pass}&prefix=${redis_prefix}'
# Pano WebSocket Redis kimliği: shared/.redis-ws içindeki iki board.ws.* satırını buraya taşıyın
ENVEOF
            )
            ;;
    esac

    chown "${web_user}:${web_user}" "$env_file" 2>/dev/null || true
    chmod 640 "$env_file"
    success "shared/.env iskeleti oluşturuldu (framework: ${framework})"
}

# ─── Redis EVAL/Lua (scripting) ACL kararı — SÜRÜM KOŞULLU (lider/kullanıcı kararı) ───
# GEREKÇE: Redis 7+'ta bir Lua script içinden yapılan redis.call() çağrıları
# ÇAĞIRAN KULLANICININ ACL'ine (key pattern kısıtı dahil) tabidir — bu yüzden
# scripting AÇIK bırakılabilir; kiracı izolasyonu Redis 7'de zaten korunur ve
# Laravel'in Redis kuyruk sürücüsü (RedisQueue/LuaScripts) ve atomik cache
# kilitleri (RedisLock::release) çalışmaya devam eder. Redis <7'de bu garanti
# YOKTUR (script içi anahtar erişiminin her zaman ACL'e tabi tutulduğu garanti
# değildir) — scripting kapalı kalır ve operatöre QUEUE_CONNECTION=database
# uyarısı verilir. Sürüm tespit edilemezse FAIL-CLOSED: kısıtlı taraf seçilir.
# .claude/ubuntu-compat.md kuralı "yetenek tespiti > çıplak sürüm karşılaştırması"
# der; burada davranış farkı ('Lua script'in ACL'e tabi olması) bir "komut/paket
# var mı" sorusu değil, çalışma zamanı semantiği olduğundan yetenekle tespit
# edilemiyor — sürüm okuması burada meşru istisnadır.

# NOT (kapsam genişletmesi): '_redis_version_pair' ve '_redis_major_version'
# (redis-server/redis-cli sürüm tespiti) artık BURADA DEĞİL, lib/core.sh'ta
# tanımlı. Neden: lib/init.sh (sunucu-geneli admin/default Redis ACL
# kullanıcıları, bkz. _install_redis) de AYNI sürüm tespitine ihtiyaç
# duyuyor ve '_load_and_run' (bin/srvctl) YALNIZ dispatch edilen TEK modülü
# source ettiğinden domain.sh'ta kalsalardı init.sh'tan çağrısı "command not
# found" (127) verirdi — resource_profile_*/rate_profile_* İLE AYNI gerekçeyle
# core.sh (her modülde her zaman mevcut) doğru ev. domain.sh BURADAN sonra
# bu iki fonksiyonu core.sh'un genel sözleşmesinden (her zaman ilk source
# edilir) KULLANMAYA DEVAM EDER; çağrı yerleri DEĞİŞMEDİ.

# Saf karar fonksiyonu (macOS'ta argüman enjeksiyonuyla unit-test edilebilir,
# gerçek redis-server gerekmez): major sürüm girdisine göre ACL scripting
# bayrağını ve operatöre/meta'ya yazılacak durum kodunu üretir.
# Çıktı: "<acl_bayrağı> <durum_kodu>" (durum_kodu: enabled|disabled|unknown)
_domain_redis_scripting_mode() {
    local major="$1"
    if [[ "$major" =~ ^[0-9]+$ ]]; then
        if (( major >= 7 )); then
            echo "+@scripting enabled"
        else
            echo "-@scripting disabled"
        fi
    else
        echo "-@scripting unknown"
    fi
}

# '--redis-queue' (ya da 'domain repair'de eşdeğeri — bkz. aşağıdaki NOT)
# bayrağının nihai ACL/meta KARARINI üreten SAF fonksiyon. İKİ AYRI SORUYU
# BİLİNÇLİ OLARAK AYRI TUTAR (birinin gerekçesi TEKNİK, diğerininki POLİTİKA
# — birbirine KARIŞTIRILMAZ):
#   1) YETENEK (teknik): bu Redis sürümü scripting'i GÜVENLE sunabilir mi?
#      → _domain_redis_scripting_mode(major) yanıtlar. BU FONKSİYON O
#        FONKSİYONUN DAVRANIŞINI DEĞİŞTİRMEZ/TEKRAR HESAPLAMAZ — onun
#        ürettiği 'base_flag'/'base_status' (enabled|disabled|unknown) İKİ
#        GİRDİDEN biri olarak AYNEN alınır.
#   2) TALEP (politika): operatör bunu AÇIKÇA istedi mi (--redis-queue)?
#      → 'requested' parametresiyle temsil edilir.
# NİHAİ KARAR = YETENEK **VE** TALEP — ikisi de 'evet' olmadıkça scripting
# KAPALI kalır. KRİTİK: Redis sürümü scripting'i GÜVENLE destekse BİLE
# (major>=7, base_status=enabled), TALEP yoksa (requested != true) sonuç
# YİNE disabled'dır — sürüm YÜKSELTMESİ (ör. Ubuntu 22.04'te Redis'in resmi
# depodan 7.x'e taşınması) HİÇBİR domain'i, operatörün bilinçli bir
# '--redis-queue' talebi OLMADAN, sessizce 'enabled'a ÇEVİREMEZ. Kullanıcı
# "framework=laravel gibi dolaylı bir ipuncundan otomatik açma" seçeneğini
# AÇIKÇA reddetti; sürüm-tabanlı otomatik açma da AYNI sınıfa girer
# (operatörün bilinçli tercihi olmadan güvenlik yüzeyinin genişlemesi).
#
# GÜVENLİK GEREKÇESİ (TALEP olsa BİLE Redis <7'de scripting'i ZORLA AÇAMAZ):
# '+@scripting'in ACL anahtar-deseni (~<sname>:*) kısıtlamasını Lua script
# İÇİNDE de garanti altına alması Redis 7'DEN ÖNCE garanti değildir (bkz.
# yukarıdaki _domain_redis_scripting_mode notu). Bu garantisiz durumda
# scripting'i zorla açmak, komşu bir domainin Redis anahtar alanına EVAL ile
# erişilebilmesi — yani kiracı İZOLASYONUNUN KIRILMASI — anlamına gelir; bu
# yüzden TALEP tek başına YETERSİZDİR, YETENEK de ZORUNLUDUR.
#
# NOT ('domain repair' için 'requested' KAYNAĞI): repair bir CLI bayrağı
# ALMAZ (idempotent bir bakım komutudur) — bunun yerine domainin '.srvctl-
# meta'sındaki (BU çalıştırmadan ÖNCEKİ) REDIS_SCRIPTING değeri "operatör
# daha önce AÇIKÇA istedi mi" sinyali olarak kullanılır: önceden 'enabled'
# ise kalıcı bir istek gibi ele alınır (bkz. _domain_repair çağrı sitesi).
#
# Girdi: base_flag/base_status (_domain_redis_scripting_mode çıktısı),
#        requested ("true" ise açık talep VAR demektir)
# Çıktı: "<nihai_acl_bayrağı> <nihai_durum_kodu> <sebep_kodu>"
#   nihai_durum_kodu: enabled|disabled|unknown (meta'ya YAZILACAK gerçek değer)
#   sebep_kodu (yalnız MESAJLAŞMA için, karara DAHİL DEĞİL):
#     default          : talep yok — sonuç HER ZAMAN disabled/unknown'dır
#                        (yetenek 'enabled' olsa BİLE talep yoksa düşürülür).
#     requested        : talep VAR ve yetenek de VAR → onaylandı, açıldı.
#     rejected_version : talep VAR ama yetenek YOK (Redis <7/tespit
#                        edilemedi) → reddedildi, fail-closed korunur.
_domain_redis_queue_gate() {
    local base_flag="$1" base_status="$2" requested="${3:-false}"
    if [[ "$requested" != "true" ]]; then
        if [[ "$base_status" == "enabled" ]]; then
            # KRİTİK: yetenek VAR (Redis 7+) ama talep YOK — otomatik AÇILMAZ.
            echo "-@scripting disabled default"
        else
            # Zaten kısıtlıydı (disabled/unknown) — davranış DEĞİŞMEDİ.
            echo "${base_flag} ${base_status} default"
        fi
        return 0
    fi
    if [[ "$base_status" == "enabled" ]]; then
        echo "${base_flag} enabled requested"
    else
        echo "${base_flag} ${base_status} rejected_version"
    fi
}

# NOT (kapsam genişletmesi): 'Redis kanal (pub/sub) izolasyonu ACL kararı'
# saf fonksiyonu da ('_domain_redis_channel_isolation_mode' idi) artık BURADA
# DEĞİL, lib/core.sh'ta '_redis_channel_isolation_mode(major, minor)' adıyla
# tanımlı — aynı çapraz-modül gerekçesi (lib/init.sh:_install_redis, sunucu-
# geneli admin/default ACL kullanıcıları için AYNI karara ihtiyaç duyuyor).
# Kaynak referanslı GEREKÇE (Redis 6.2.0'da eklenen 'resetchannels'/
# '&pattern'/'allchannels' token'larının 6.0.x'te parser'da HİÇ TANIMLI
# olmaması, ACL "Syntax error"ı ve Ubuntu 22.04=6.0.16 / 24.04=7.0.15 paket
# eşlemesi) core.sh'taki tanımın başlık yorumunda BİREBİR KORUNDU.

# Redis ACL kullanıcı satırını üretir — TEK KAYNAK: hem _domain_add hem
# _domain_repair bunu çağırır, ACL mantığının iki yerde ayrışması/birbirinden
# kopması riski kalmaz. Saf string üretici — redis-cli/redis-server ÇAĞIRMAZ,
# dosya YAZMAZ, macOS'ta unit-test edilebilir.
# 5. argüman (channel_status) OPSİYONELDİR, varsayılan 'unsupported' —
# verilmezse/tanınmazsa FAIL-CLOSED (kanal token'ları eklenmez); yalnız tam
# olarak 'supported' değeriyle 'resetchannels &<sname>:*' satıra eklenir.
# Değer core.sh:_redis_channel_isolation_mode'dan gelir (bkz. yukarıdaki not).
# Redis 6.0'da bu token'lar sözdizimi hatasına yol açtığından (yukarıdaki
# gerekçe) burada KOŞULSUZ eklemek YERİNE sürüm bilgisine bağlanmıştır.
_domain_build_redis_acl_line() {
    local redis_user="$1" redis_pass="$2" sname="$3" scripting_flag="$4"
    local channel_status="${5:-unsupported}" pubsub_status="${6:-unsupported}"
    local line="user ${redis_user} on >${redis_pass} ~${sname}:*"
    if [[ "$channel_status" == "supported" ]]; then
        line+=" resetchannels &${sname}:*"
    fi
    line+=" +@all -@dangerous"
    if [[ "$pubsub_status" == "supported" ]]; then
        line+=" -pubsub|channels -pubsub|numsub -pubsub|numpat -pubsub|shardchannels -pubsub|shardnumsub"
    fi
    line+=" ${scripting_flag} +INFO -CONFIG -DEBUG -KEYS -SCAN -RANDOMKEY -FLUSHALL -FLUSHDB -SHUTDOWN"
    printf '%s' "$line"
}

# 6. argümanın kararı (core.sh _redis_pubsub_acl_mode); kanal ACL'i var ama PUBSUB alt komutları
# kapatılamıyorsa (Redis 6.2-6.x ya da sürüm ölçülemedi) başka kiracının kanal adı görünür kalır:
# ACL'e DOKUNULMAZ, operatör uyarılır. Durum kodu stdout'a, uyarı stderr'e gider.
_domain_redis_pubsub_status() {
    local major="$1" channel_status="$2" status
    status=$(_redis_pubsub_acl_mode "$major")
    if [[ "$channel_status" == "supported" && "$status" != "supported" ]]; then
        warn "Redis PUBSUB alt komut ACL'i desteklenmiyor/belirsiz (${status}) — önbellek kullanıcısı PUBSUB CHANNELS/NUMSUB ile başka alanın kanal adını görebilir (Redis 7.0+ gerekir)."
    fi
    printf '%s' "$status"
}

# Pano WebSocket'in alan başına Redis kimliği: yalnız kendi önekli kanalında
# PUBLISH/SUBSCRIBE, anahtar yok, başka komut yok ('+@pubsub'/'allchannels'/'nopass' yok;
# komut kümesi ölçülerek doğrulandı). Saf string üretici. Kullanıcı
# 'redisws_<sname>' dışındaysa ('default'ı yeniden yazmak dahil) ya da sname/parola beyaz
# liste dışındaysa 1 döner ve HİÇBİR ŞEY basmaz (oynanmış değer ACL'e giremez).
_domain_build_redis_ws_acl_line() {
    local ws_user="$1" ws_pass="$2" sname="$3"
    [[ "$sname" =~ ^[a-z0-9_]+$ && "$ws_user" == "redisws_${sname}" \
        && "$ws_pass" =~ ^[A-Za-z0-9]+$ ]] || return 1
    printf 'user %s on >%s resetkeys resetchannels &%s:request_board -@all +publish +subscribe' \
        "$ws_user" "$ws_pass" "$sname"
}

# users.acl'e 'redisws_<sname>' satırını yazar (varsa önce siler); ACL LOAD'ı ÇAĞIRAN
# yapar (tek seferde). Çıktı (stdout): satıra giren parola; kullanıcı oluşturulmadıysa
# boş. Yalnız ci4 domain'ler için; kanal ACL'i desteklenmiyorsa/belirsizse kullanıcı
# OLUŞTURULMAZ (kanal izolasyonu olmadan alan-başı kimlik bir şey sağlamaz).
# Argümanlar: domain framework channel_status [mevcut_parola — geçersiz/boşsa yenisi üretilir]
_domain_redis_ws_prepare() {
    local domain="$1" framework="$2" channel_status="$3" ws_pass="${4:-}"
    local sname; sname=$(safe_name "$domain")
    local ws_user="redisws_${sname}"
    local acl_file="${SRVCTL_REDIS_ACL_FILE:-/etc/redis/users.acl}"
    _sed_inplace "$acl_file" "/^user ${ws_user} /d" 2>/dev/null || true
    [[ "$framework" == "ci4" ]] || return 0
    local default_rc=0
    _redis_default_user_off || default_rc=$?
    if (( default_rc != 0 )); then
        local default_state="AÇIK"
        (( default_rc == 2 )) && default_state="doğrulanamadı (parola yok ya da dinleyici güvenilmez)"
        warn "Redis 'default' kullanıcısı CANLI ACL'de KAPALI doğrulanamadı: ${default_state} — board.ws.redisUser/redisPassword boşsa pano bağlantısı kimliksiz 'default' kullanıcıya düşer; 'user default off' satırını ekleyin ya da kimliği .env'e yazın."
        if [[ "${REDIS_REQUIRE_DEFAULT_OFF:-true}" == "true" ]]; then
            warn "REDIS_REQUIRE_DEFAULT_OFF=true — '${ws_user}' OLUŞTURULMADI (fail-closed)"
            return 1
        fi
    fi
    if [[ "$channel_status" != "supported" ]]; then
        warn "Redis kanal ACL'i desteklenmiyor/belirsiz (${channel_status}) — pano WebSocket kimliği '${ws_user}' OLUŞTURULMADI (kanal izolasyonu olmadan alan-başı kimlik güvenlik sağlamaz; Redis 6.2+ gerekir)."
        return 0
    fi
    [[ "$ws_pass" =~ ^[A-Za-z0-9]+$ ]] || ws_pass=$(generate_password 24)
    local ws_line
    ws_line=$(_domain_build_redis_ws_acl_line "$ws_user" "$ws_pass" "$sname") \
        || { warn "Pano WebSocket ACL satırı üretilemedi (${domain}) — '${ws_user}' OLUŞTURULMADI"; return 0; }
    printf '%s\n' "$ws_line" >> "$acl_file"
    printf '%s' "$ws_pass"
}

# Pano WebSocket parola dosyası (<alan>/shared/.redis-ws, 0600, sahip web_<sname>): WEB
# KULLANICISI olarak yazılır. Kök, web kullanıcısının yazabildiği 'shared/' içinde
# dosya oluşturmaz/chown/chmod etmez (kiracı dosyayı silip sembolik bağ koyar, kök
# izlerdi — bkz. core.sh _reject_symlink); yalnız lstat tabanlı doğrular. Parola stdin ile.
_domain_redis_ws_write_file() {
    local domain="$1" web_user="$2" ws_user="$3" ws_pass="$4"
    local file="${WEB_ROOT}/${domain}/shared/.redis-ws"
    if [[ -L "$file" ]]; then
        security_event "SEMBOLİK BAĞ REDDEDİLDİ (pano WebSocket parola dosyası): '${file}' — yazılmadı"
        return 1
    fi
    command -v runuser >/dev/null 2>&1 \
        || { warn "runuser bulunamadı (util-linux) — pano WebSocket parola dosyası yazılamadı"; return 1; }
    # shellcheck disable=SC2016  # betik METNİ web kullanıcısının kabuğunda genişler
    printf 'board.ws.redisUser = %s\nboard.ws.redisPassword = %s\n' "$ws_user" "$ws_pass" \
        | runuser -u "$web_user" -- bash -c \
            'umask 077; t=$(mktemp "$1.XXXXXX") || exit 1; cat > "$t" && mv -f -- "$t" "$1" || { rm -f -- "$t"; exit 1; }' \
            _ "$file" || return 1
    if [[ -L "$file" || "$(_stat_owner "$file")" != "$web_user" || "$(_stat_mode "$file")" != "600" ]]; then
        warn "Pano WebSocket parola dosyası beklenen sahip/izinde değil (${file}: ${web_user} 600)"
        return 1
    fi
}

# Domain'in Redis EVAL/Lua (scripting) durumunu (.srvctl-meta) BEYAZ LİSTEDEN
# geçirerek okur — sahiplik/tamper politikası _domain_read_framework ile
# birebir aynıdır (core.sh'un read_meta'sı yalnız RATE_PROFILE/SENSITIVE_PATHS
# okur; whitelist'i genişletmek core.sh'a dokunmayı gerektirirdi — bunun
# yerine aynı desen, read_kv_file + _require_owned_or_warn, burada tekrarlanır).
# 'unknown': ya meta hiç yazılmamış (eski domain — 'srvctl domain repair'
# çalıştırılınca yazılır) ya da değer whitelist dışı.
_domain_read_redis_scripting_status() {
    local domain="$1"
    local meta_file="${WEB_ROOT}/${domain}/.srvctl-meta"
    local REDIS_SCRIPTING=""
    if [[ -f "$meta_file" ]]; then
        if _require_owned_or_warn "$domain" "$meta_file"; then
            read_kv_file "$meta_file" REDIS_SCRIPTING
        else
            error "Güvenlik: ${meta_file} root-owned değil (tamper). Okuma reddedildi."
        fi
    fi
    case "${REDIS_SCRIPTING:-}" in
        enabled|disabled) echo "$REDIS_SCRIPTING" ;;
        *) echo "unknown" ;;
    esac
}

# Domain'in Redis pub/sub KANAL İZOLASYONU durumunu (.srvctl-meta) BEYAZ
# LİSTEDEN geçirerek okur — desen _domain_read_redis_scripting_status ile
# birebir aynıdır (aynı gerekçe: core.sh'un read_meta'sı bu anahtarı
# tanımıyor). 'unknown': meta hiç yazılmamış (eski domain — 'srvctl domain
# repair' ile yazılır) ya da değer whitelist dışı.
_domain_read_redis_channel_status() {
    local domain="$1"
    local meta_file="${WEB_ROOT}/${domain}/.srvctl-meta"
    local REDIS_CHANNEL_ISOLATION=""
    if [[ -f "$meta_file" ]]; then
        if _require_owned_or_warn "$domain" "$meta_file"; then
            read_kv_file "$meta_file" REDIS_CHANNEL_ISOLATION
        else
            error "Güvenlik: ${meta_file} root-owned değil (tamper). Okuma reddedildi."
        fi
    fi
    case "${REDIS_CHANNEL_ISOLATION:-}" in
        supported|unsupported) echo "$REDIS_CHANNEL_ISOLATION" ;;
        *) echo "unknown" ;;
    esac
}

# ─── Paylaşılan php-fpm'e dayanıklı reload/restart (GÜVENLİK DENETİMİ EKİ) ───
# HOST bulgusu: bu adım eskiden ÇIPLAK 'systemctl restart' çağrısıydı —
# hatası BASTIRILMAMIŞTI, 'set -e' altında TÜM 'domain add'i düşürüyordu
# (rollback tetiklenip kısmi kaynaklar düzgün temizleniyordu, ama ekleme
# HİÇ TAMAMLANAMIYORDU — geri alma mekanizması sağlıklı olsa bile, "hiç
# eklenemeyen domain" 100-domain hedefine giden yolda kabul edilemez).
#
# ÖLÇÜM — paylaşılan servise dokunmak DOMAIN_ISOLATED_FPM=true (varsayılan)
# durumunda bile GEREKSİZ DEĞİLDİR: lib/security.sh:_harden_fpm_apply'ın
# kendi başlık yorumu tam tersini varsayıyor ("Geri dönüş: 'domain add'
# paylaşılan havuza yeni bir pool yazdığında 'systemctl reload || systemctl
# restart' zincirini kullanır; restart durmuş/disable servisi yeniden
# ayağa kaldırır"). Yani: bir önceki migrasyon paylaşılan servisi BİLEREK
# durdurup devre dışı bırakmış olabilir (havuzsuz kalınca — bkz.
# _harden_fpm_apply); bu domain'in BİRAZDAN yazdığı geçici pool'un
# GERÇEKTEN yüklenmesi (yalnız diskte durması değil) için servisin şu an
# ÇALIŞIYOR olması gerekir — hem izole migrasyon başarısız olursa fallback
# olarak (bkz. _domain_migrate_to_isolated_fpm), hem de
# DOMAIN_ISOLATED_FPM=false ise KALICI üretim mekanizması olarak. Bu
# yüzden adım TAMAMEN ATLANMIYOR — üç somut sorunu çözecek şekilde
# DAYANIKLI hale getirildi:
#   1) Servis 'failed'/rate-limited durumdaysa çıplak 'restart' da
#      başarısız olurdu ("start request repeated too quickly") —
#      'reset-failed' şimdi restart'tan ÖNCE deneniyor.
#   2) Servis 'inactive' ise 'reload'un "Unit cannot be reloaded because it
#      is inactive" hatası NORMAL bir durumdur, hata değil — zaten
#      '|| restart' zincirine düşülüyor, ekstra dallanma gerekmiyor.
#   3) BAŞARISIZLIK ARTIK 'domain add'i ÖLDÜRMÜYOR: bu adım yalnız bir
#      ARA/bootstrap adımdır (fonksiyon SONUNDA çağrılan
#      _domain_migrate_to_isolated_fpm — trap temizlendikten SONRA, yani
#      domain add'in genel başarısını ASLA etkilemez — bu domain'i
#      birazdan izole unit'e taşıyacaktır).
#
# Kendi fonksiyonuna ÇIKARILDI (test edilebilirlik — _domain_activate_fpm_unit
# ile AYNI desen): çağıran taraf ('if ... ; then success ... ; fi') bir
# bare/unguarded çağrı DEĞİL, bu yüzden 'set -e' altında başarısızlık
# fonksiyonu/'domain add'i DÜŞÜRMEZ (bkz. CLAUDE.md/proje kuralı — koşul
# bağlamı 'set -e'den muaftır).
# PREDİKAT: 0=servis reload/restart ile ayakta (ya da zaten öyleydi), 1=değil
# (başarısızlıkta kendi içinde warn+log_action yapar; ÇAĞIRAN bunu ASLA
# fatal saymaz — yalnız _domain_add'in bu adımı, bkz. çağrı yeri).
_domain_add_bootstrap_shared_fpm() {
    local php_version="$1" domain="$2"
    if systemctl reload "php${php_version}-fpm" 2>/dev/null; then
        return 0
    fi
    systemctl reset-failed "php${php_version}-fpm" 2>/dev/null || true
    if systemctl restart "php${php_version}-fpm" 2>/dev/null; then
        return 0
    fi
    warn "Paylaşılan php${php_version}-fpm yeniden başlatılamadı (${domain}) — bu yalnız GEÇİCİ bir bootstrap adımıdır: domain birazdan izole FPM unit'ine taşınacak (DOMAIN_ISOLATED_FPM=${DOMAIN_ISOLATED_FPM}, bkz. _domain_migrate_to_isolated_fpm). İzolasyon da başarısız olursa domain paylaşılan pool'da ÇALIŞMAZ kalabilir — 'systemctl status php${php_version}-fpm' ile inceleyip 'srvctl domain repair ${domain}' ile tekrar deneyin."
    log_action "domain add: paylaşılan php${php_version}-fpm reload/restart başarısız (${domain}) — izole FPM migrasyonuna güveniliyor"
    return 1
}

# ═══════════════════════════════════════════════
#  DOMAIN ADD — 10 adımda tam güvenlikli domain
# ═══════════════════════════════════════════════
_domain_add() {
    # Argümansız (pozisyonel domain yok) çağrı → interaktif sihirbaz
    local _has_domain=false _a
    for _a in "$@"; do [[ "$_a" != -* ]] && _has_domain=true; done
    if [[ "$_has_domain" == false ]]; then
        _domain_add_wizard
        return
    fi

    local domain=""
    local php_version="${DEFAULT_PHP_VERSION}"
    local rate_profile="standard"
    local do_ssl=true
    local sensitive_paths="${DEFAULT_SENSITIVE_PATHS}"
    # KULLANICI KARARI: framework yalnızca açık --framework= beyanıyla
    # belirlenir — otomatik tespit YOK. Belirtilmezse 'ci4' (mevcut dizin
    # yapısı zaten CI4 varsayımlıydı — geriye uyumlu varsayılan).
    local framework="ci4"
    # AÇIK BEYAN İZİ: '--framework=' GERÇEKTEN verildi mi? $framework tek
    # başına bunu söyleyemez (varsayılanı da 'ci4'). disable_functions
    # gevşetmesi bu ize bakar — bkz. _domain_framework_declared.
    local framework_declared=""
    # GÖREV 2: kaynak (cgroups/FPM pool) profili — resource_profile_load
    # deseninin CLI kapısı (rate_profile ile AYNI YUMUŞAK desen: tanınmayan
    # değer sessizce 'standard'a düşer + warn, hard error DEĞİL).
    local resource_profile="standard"
    # KULLANICI KARARI: Redis EVAL/Lua (scripting) — Laravel Redis kuyruk
    # sürücüsü/Horizon'un ihtiyaç duyduğu özellik — VARSAYILAN OLARAK KAPALI
    # kalır ve bu HER ZAMAN GEÇERLİDİR: Redis sürümü bunu güvenle destekliyor
    # olsa BİLE (>=7), '--redis-queue' verilmedikçe scripting AÇILMAZ (bkz.
    # _domain_redis_queue_gate — yetenek VE talep birlikte gerekir; sürüm
    # yükseltmesi TEK BAŞINA hiçbir domain'i sessizce açamaz). '--redis-queue'
    # bunu AÇIKÇA istemenin TEK yoludur; framework=laravel gibi dolaylı bir
    # ipucundan OTOMATİK türetilmez (operatör bilinçli bir güvenlik ödünü
    # vermeli). Nihai karar (ACL flag'i/meta) Redis sürüm YETENEĞİYLE
    # BİRLEŞTİRİLİR, bkz. _domain_redis_queue_gate.
    local redis_queue_requested=false

    # Argümanları parse et
    for arg in "$@"; do
        case "$arg" in
            --php=*)       php_version="${arg#--php=}" ;;
            --rate=*)      rate_profile="${arg#--rate=}" ;;
            --sensitive=*) sensitive_paths="${arg#--sensitive=}" ;;
            --framework=*) framework="${arg#--framework=}"; framework_declared="$framework" ;;
            --resources=*) resource_profile="${arg#--resources=}" ;;
            --no-ssl)      do_ssl=false ;;
            --redis-queue) redis_queue_requested=true ;;
            -*) warn "Bilinmeyen seçenek: ${arg}" ;;
            *) domain="$arg" ;;
        esac
    done

    [[ -z "$domain" ]] && error "Domain belirtilmedi. Kullanım: srvctl domain add example.com [--php=8.3] [--rate=standard] [--framework=ci4|laravel|symfony] [--resources=micro|standard|ecommerce|heavy] [--redis-queue]"
    _domain_add_validate_gate "$domain" || error "Geçersiz domain adı: ${domain}"
    domain_exists "$domain" && error "Domain zaten mevcut: ${domain}"
    php_version_exists "$php_version" || error "PHP ${php_version} kurulu değil. Önce kurun."
    rate_profile="$(rate_profile_resolve "$rate_profile")"
    resource_profile="$(resource_profile_resolve "$resource_profile")"
    # --framework BEYAZ LİSTE: CLI girdisi (meta'dan farklı olarak) doğrudan
    # kullanıcı tarafından verilir ama yine de serbest bırakılmaz — geçersiz
    # değer sessizce 'ci4'e düşmez, açıkça reddedilir (kullanıcı hatası erken yakalanır).
    case "$framework" in
        ci4|laravel|symfony) : ;;
        *) error "Geçersiz --framework değeri: ${framework} (ci4|laravel|symfony)" ;;
    esac

    # ─── /_fm 403 KÖKÜ ÖN KOŞUL KAPISI ───
    # Kök aşağıda (vhost yazıldıktan sonra) kurulamazsa add FAIL-CLOSED durur ve geri alınır; ama
    # öngörülebilir nedenler (flock yok/kilit alınamıyor, köken kayıt dizini güvenilmez, kalıntı
    # kayıt/yarım yedek, custom.d yazılamaz/dosya/bağ, FM adlı kayıtsız dosya — sarkan bağ dahil)
    # HİÇBİR alan kaynağı (kullanıcı, dizin, DB, vhost) yaratılmadan BURADA yakalanır.
    # 'domain clone'/'domain staging' de buradan geçer (_domain_add'i çağırırlar).
    _domain_load_conf_lib || error "domconf modülü yüklenemedi — /_fm 403 kökü kurulamaz; domain add DURDURULDU (hiçbir kaynak oluşturulmadı)"
    local _fm_gate_why=""
    _fm_gate_why=$(_domconf_fm_root_precheck "$domain") \
        || error "domain add DURDURULDU (hiçbir kaynak oluşturulmadı): /_fm 403 kökü kurulamaz — ${_fm_gate_why}"

    # Değişkenler
    local sname
    sname=$(safe_name "$domain")
    local web_user="web_${sname}"
    local base="${WEB_ROOT}/${domain}"
    local db_name="db_${sname}"
    local db_user="usr_${sname}"
    local db_pass
    db_pass=$(generate_password 24)
    local redis_user="redis_${sname}"
    local redis_pass
    redis_pass=$(generate_password 24)

    # ─── B3 DÜZELTMESİ (denetim DALGA 4 — BLOKE EDİCİ) ───
    # Rollback'in DROP DATABASE / certbot delete çağırıp ÇAĞIRMAYACAĞINI
    # belirlemek için bu ÇALIŞTIRMADAN ÖNCE DB/sertifikanın zaten var olup
    # olmadığı KAYDEDİLİR. Senaryo: '/var/www/${domain}' yok ama 'db_${sname}'
    # (ör. yedekten 'zcat | mysql' ile ELLE geri yüklenmiş) VAR; 'domain add'
    # adım 8'de 'CREATE DATABASE IF NOT EXISTS' bu DB'ye DOKUNMAZ ama sonraki
    # bir adım (ör. redis restart) başarısız olup rollback tetiklenirse eski
    # kod KOŞULSUZ 'DROP DATABASE' çalıştırıyordu — geri yüklenmiş üretim
    # verisi yok oluyordu. Aynı sınıf: certbot sertifikayı bu çalıştırmada hiç
    # ALMAMIŞ olsa bile 'certbot delete' onu silerdi. Bayraklar rollback
    # kapanışında (bkz. _domain_add_rollback) kontrol edilir; bu ÇALIŞTIRMADA
    # gerçekten OLUŞTURULMAYAN kaynaklara rollback ASLA dokunmaz.
    local _db_preexisted=0
    if mysql -N -e "SELECT SCHEMA_NAME FROM information_schema.SCHEMATA WHERE SCHEMA_NAME = '${db_name}';" 2>/dev/null \
        | grep -qx -- "${db_name}"; then
        _db_preexisted=1
    fi
    local _cert_preexisted=0
    [[ -d "/etc/letsencrypt/live/${domain}" ]] && _cert_preexisted=1

    # ─── GÖREV 3: kapasite planlayıcı — ENGELLEMEZ, sadece uyarır ───
    _domain_capacity_check "$resource_profile"

    header "Yeni Domain: ${domain}"

    # ─── Rollback güvenlik ağı (yarım kalmış domain önleme) ───
    # _domain_add ORTASINDA bir adım başarısız olursa ('error' exit eder ya da
    # 'set -e' guard'sız bir komutta tetiklenirse) geride yarım kalmış kaynaklar
    # (linux user, dizin ağacı, chroot kütüphaneleri, FPM pool, vhost) kalırdı;
    # domain_exists artık true döner ama .credentials YOKTUR — sonraki
    # 'domain add' "zaten mevcut" der, 'domain remove' ise eksik .credentials
    # ile çalışır. EXIT trap'i (bash'te dinamik scope sayesinde bu fonksiyonun
    # local'lerini görebilir) süreç sonlanırken geri-alma zincirini tetikler;
    # BAŞARI yolunda en sonda 'trap - EXIT' ile temizlenir. Guard zinciri
    # (_deploy_prune'daki desenle aynı fikir): boş değişken kontrolü, base'in
    # gerçekten WEB_ROOT/domain'e eşit olduğu kontrolü, symlink reddi — var
    # olmayan kaynak sessizce atlanır, WEB_ROOT dışına asla taşılmaz.
    _DOMAIN_ADD_ROLLBACK_DONE=0
    _domain_add_rollback() {
        [[ "${_DOMAIN_ADD_ROLLBACK_DONE:-0}" == "1" ]] && return 0
        _DOMAIN_ADD_ROLLBACK_DONE=1
        [[ -z "${acl_snap:-}" ]] || rm -f -- "$acl_snap"
        warn "Domain add tamamlanamadı — kısmi kaynaklar geri alınıyor: ${domain}"

        [[ -n "${domain:-}" ]] || return 0
        [[ -n "${base:-}" && "$base" == "${WEB_ROOT}/${domain}" ]] || return 0
        [[ -n "${sname:-}" ]] || return 0

        # H2 DÜZELTMESİ (denetim DALGA 5): tüm sunucu-tarafı kaynak temizliği
        # artık TEK KAYNAK olan _domain_purge_resources'ta — bkz. o fonksiyonun
        # başlık yorumu (eskiden bu closure ile _domain_remove'un kendi kopyası
        # ayrışmıştı; _domain_remove worker/scheduler/per-domain-FPM-unit/
        # state-dir'i HİÇ BİLMİYORDU).
        _domain_purge_resources "$domain" "${php_version:-}" "${_db_preexisted:-0}" "${_cert_preexisted:-0}"

        log_action "DOMAIN ADD ROLLBACK: ${domain}"
        warn "Kısmi kaynaklar geri alındı: ${domain}"
    }
    # M8 DÜZELTMESİ: yalnız EXIT değil, INT/TERM için de trap kurulur.
    # 'trap ... EXIT' TEK BAŞINA Ctrl-C/SIGTERM'de çalışacağını GARANTİ ETMEZ
    # (certbot/apt gibi bir alt-süreç sinyali yutabilir ya da script INT/TERM
    # sonrası varsayılan olarak KALDIĞI yerden devam edebilir — bash sinyal
    # trap'ı çağırdıktan SONRA script'i kendiliğinden sonlandırmaz). Burada
    # INT/TERM handler'ları rollback'i çalıştırdıktan SONRA açıkça 'exit' eder
    # (geleneksel 128+sinyal kodlarıyla); '_domain_add_rollback' idempotent
    # olduğundan (bkz. _DOMAIN_ADD_ROLLBACK_DONE guard) ardından tetiklenen
    # EXIT trap'i no-op'tur.
    trap _domain_add_rollback EXIT
    trap '_domain_add_rollback; exit 130' INT
    trap '_domain_add_rollback; exit 143' TERM

    local total=10
    local current=0

    # ─── 1. Linux Kullanıcısı ───
    current=$((current + 1))
    step "${current}/${total}" "Linux kullanıcısı: ${web_user}"

    groupadd "${web_user}" 2>/dev/null || true
    useradd --system --no-create-home --shell /usr/sbin/nologin \
        -g "${web_user}" "${web_user}" 2>/dev/null || true
    usermod -aG "${web_user}" www-data 2>/dev/null || true

    # Deployer'a erişim ver
    if id "${DEPLOYER_USER}" &>/dev/null; then
        usermod -aG "${web_user}" "${DEPLOYER_USER}" 2>/dev/null || true
    fi

    success "Kullanıcı oluşturuldu"

    # ─── 2. Dizin Yapısı ───
    current=$((current + 1))
    step "${current}/${total}" "Dizin yapısı oluşturuluyor..."

    # Kökün açtığı günlük dizini pool/vhost üretiminden ÖNCE (vhost var olmayan dizini gösterirse nginx -t düşer).
    _domain_log_dir_ensure "$domain" "$web_user" \
        || error "Kök günlük dizini kök-yalnız kurulamadı: ${SRVCTL_DOMAIN_LOG_ROOT}/${domain} (yukarıdaki güvenlik olayına bakın)"

    mkdir -p "${base}"/{public_html,private,logs,tmp,sessions,releases,shared}
    mkdir -p "${base}/private"/{app,modules,system,vendor}
    mkdir -p "${base}/private/writable"/{cache,logs,session,uploads}

    # ─── shared/ iskeleti: framework beyanına göre (deploy.sh her release'de
    # bu dizinleri release köküne symlink/bind eder). shared/.env de burada
    # (framework'e göre DB/Redis kimlikleri önceden dolu) üretilir — deploy
    # anında '.env bulunamadı' uyarısıyla geçilip Laravel/Symfony'nin 500 ile
    # patlaması (encryption key/APP_SECRET eksik) önlenir.
    case "$framework" in
        laravel)
            mkdir -p "${base}/shared/storage"/{app/public,framework/{cache,sessions,views},logs}
            mkdir -p "${base}/shared/bootstrap-cache"
            ;;
        symfony)
            mkdir -p "${base}/shared/var"/{cache,log}
            ;;
        *)
            mkdir -p "${base}/shared/writable"/{cache,logs,session,uploads}
            ;;
    esac

    # Chroot için gerekli dizinler
    # Operatörün umask'ı (ör. 077) FPM'in okuyacağı chroot dizinlerini kapatmasın: her biri açık 0755
    # (her seviye ayrı argüman: '-m' ara dizinlere değil yalnız listelenenlere uygulanır)
    # shellcheck disable=SC2174
    mkdir -p -m 0755 "${base}"/{dev,etc,lib,lib64,usr,usr/lib,usr/share,usr/share/zoneinfo,etc/ssl,etc/ssl/certs}

    # İzinler — Yeni sahiplik modeli (T1, RC1): base root:root 751, leaf'ler web_user.
    # NOT: eski 'chmod o-rwx' + 'setfacl o::---' KALDIRILDI — base artık root:root ve
    # web_user "other" olarak o+x (traverse) iznine ihtiyaç duyar; www-data da öyle.
    _domain_apply_fs_ownership "${base}" "${web_user}"

    # ─── O7 DÜZELTMESİ (denetim DALGA 4) ───
    # '_domain_apply_fs_ownership' yalnız T1/RC1'in İSKELET izinlerini
    # uyguluyordu — 'releases'/'shared'ın KENDİSİ (750) ve framework'e özgü
    # shared alt dizinleri (ör. Laravel 'shared/storage/*' → 770) EKSİK
    # kalıyordu; 'mkdir -p' bunları varsayılan umask ile 755 bırakır. Aşağıdaki
    # marker'ın HEMEN yazılması bu domaini "hardened" ilan ediyordu ama plan
    # TAM uygulanmadan — base 751 (o+x) olduğundan tam yolu bilen KOMŞU bir
    # kiracı 'shared/' içine traverse edip 755 dizini listeleyebilir ve 644
    # varsayılan izinli dosyaları okuyabilirdi. _domain_fs_plan (harden-fs'in
    # de TEK doğruluk kaynağı) burada da uygulanır; marker ANCAK bundan SONRA
    # yazılır — "hardened" artık gerçekten TAMAMLANMIŞ bir plan anlamına gelir.
    while IFS='|' read -r _plan_path _plan_owner _plan_mode; do
        [[ -e "$_plan_path" ]] || continue
        if [[ "$_plan_owner" == "root" ]]; then
            chown root:root "$_plan_path" 2>/dev/null || true
        else
            chown "${_plan_owner}:${_plan_owner}" "$_plan_path" 2>/dev/null || true
        fi
        chmod "$_plan_mode" "$_plan_path" 2>/dev/null || true
    done < <(_domain_fs_plan "${base}" "${web_user}" "${framework}")

    # Yeni domain doğuştan hardened: marker yaz (fail-closed kapı hemen aktif).
    secure_dir "${SRVCTL_STATE_DIR}/${domain}" 700
    printf 'hardened %s srvctl-%s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "${SRVCTL_VERSION}" \
        > "${SRVCTL_STATE_DIR}/${domain}/hardened"
    chmod 600 "${SRVCTL_STATE_DIR}/${domain}/hardened"

    # ACL — www-data (nginx) public_html'i okuyabilsin (o::--- YOK; base o+x korunur)
    setfacl -R -m "u:www-data:rx" "${base}/public_html" 2>/dev/null || true
    setfacl -R -d -m "u:www-data:rx" "${base}/public_html" 2>/dev/null || true

    success "Dizin yapısı hazır"

    # ─── 3. Chroot Ortamı ───
    current=$((current + 1))
    step "${current}/${total}" "Chroot ortamı hazırlanıyor..."

    # /dev aygıtları
    [[ ! -c "${base}/dev/null" ]] && mknod -m 0666 "${base}/dev/null" c 1 3 2>/dev/null || true
    [[ ! -c "${base}/dev/urandom" ]] && mknod -m 0444 "${base}/dev/urandom" c 1 9 2>/dev/null || true
    [[ ! -c "${base}/dev/zero" ]] && mknod -m 0666 "${base}/dev/zero" c 1 5 2>/dev/null || true

    # Temel sistem dosyaları
    cp /etc/resolv.conf "${base}/etc/" 2>/dev/null || true
    cp /etc/hosts "${base}/etc/" 2>/dev/null || true
    cp /etc/nsswitch.conf "${base}/etc/" 2>/dev/null || true
    cp /etc/localtime "${base}/etc/" 2>/dev/null || true
    cp /etc/ssl/certs/ca-certificates.crt "${base}/etc/ssl/certs/" 2>/dev/null || true
    cp -r /usr/share/zoneinfo "${base}/usr/share/" 2>/dev/null || true

    # PHP-FPM, Eklentiler (Extensions) ve Shared Libraries
    _apply_chroot_php_deps "${base}" "${php_version}" \
        || error "Chroot kütüphane kopyası reddedildi: ${domain} (yukarıdaki güvenlik olayına bakın)"
    _chroot_bootid_ensure "${base}" \
        || warn "boot_id salt okur bağı kurulamadı (${domain}) — bağlı küçük resimler çıkmaz; 'srvctl domain repair ${domain}' ile tekrar deneyin"

    success "Chroot ortamı hazır"

    # ─── 4. PHP-FPM Pool (chroot) ───
    current=$((current + 1))
    step "${current}/${total}" "PHP-FPM pool (chroot jail, kaynak profili: ${resource_profile})..."

    # GÖREV 2: kaynak profili buradan itibaren PM_* token'larını besler
    # (RES_* değişkenleri resource_profile_load ile doldu — bkz. yukarısı).
    resource_profile_load "$resource_profile"
    # BUG 2: disable_functions listesi framework'e göre türetilir (ci4'te
    # 'putenv' hariç) — bkz. _domain_disable_functions_for başlık yorumu.
    # '$framework' burada zaten CLI'dan (--framework=) çözülmüş durumda
    # (write_meta ile .srvctl-meta'ya yazılması AŞAĞIDA gerçekleşir).

    # GÜVENLİK DENETİMİ EKİ (ikinci dereceden hasar — bkz.
    # _domain_fpm_purge_ghost_pools başlık yorumu): render'dan ÖNCE aynı php
    # sürümünün pool.d'sindeki hayalet kalıntılar temizlenir. HOST'ta
    # ölçüldü: önceki (hayalet-tespitinden ÖNCEKİ) bir 'repair --all'ın
    # bıraktığı 'user = web_html' (var olmayan kullanıcı) içeren bir
    # 'pool.d/html.conf' TEK BAŞINA paylaşılan php-fpm servisinin hiç
    # başlamamasına yol açıyordu — bu da aşağıdaki reload/restart'ı
    # (dolayısıyla TÜM 'domain add'i) bloke ediyordu. Kaynağı kapatan
    # hayalet-tespiti (bkz. _domain_repair_is_ghost) YENİ kalıntı üretilmesini
    # önlüyor ama ZATEN var olan kalıntıyı temizlemiyordu; bu çağrı BİR
    # SONRAKİ domain add'in aynı tuzağa düşmesini engeller.
    _domain_fpm_purge_ghost_pools "$php_version"

    render_template "${SRVCTL_TEMPLATES}/php-fpm/pool.conf.tpl" \
        "SAFE_NAME=${sname}" \
        "DOMAIN=${domain}" \
        "WEB_USER=${web_user}" \
        "WEB_ROOT=${WEB_ROOT}" \
        "PHP_VERSION=${php_version}" \
        "PM_MODE=${RES_PM_MODE}" "PM_MAX_CHILDREN=${RES_MAX_CHILDREN}" \
        "PM_START_SERVERS=${RES_PM_START_SERVERS}" \
        "PM_MIN_SPARE_SERVERS=${RES_PM_MIN_SPARE_SERVERS}" \
        "PM_MAX_SPARE_SERVERS=${RES_PM_MAX_SPARE_SERVERS}" \
        "MEMORY_LIMIT=${RES_MEMORY_LIMIT_MB}M" \
        "DISABLE_FUNCTIONS=$(_domain_disable_functions_for "$framework_declared")" \
        > "/etc/php/${php_version}/fpm/pool.d/${sname}.conf"

    # GÜVENLİK DENETİMİ EKİ: dayanıklı reload/restart — kendi fonksiyonuna
    # ÇIKARILDI (test edilebilirlik + _domain_activate_fpm_unit ile AYNI
    # desen), bkz. _domain_add_bootstrap_shared_fpm başlık yorumu. Bu 'if'
    # çağrısı BİLİNÇLİ: bare/unguarded bir çağrı 'set -e' altında
    # başarısızlıkta TÜM 'domain add'i düşürürdü.
    if _domain_add_bootstrap_shared_fpm "$php_version" "$domain"; then
        success "PHP-FPM pool aktif (chroot: ${base})"
    fi

    # ─── 5. Nginx Vhost ───
    current=$((current + 1))
    step "${current}/${total}" "Nginx vhost oluşturuluyor... (profil: ${rate_profile})"

    write_meta "$domain" "RATE_PROFILE" "$rate_profile"
    write_meta "$domain" "SENSITIVE_PATHS" "$sensitive_paths"
    # FRAMEWORK meta'ya YALNIZ açık '--framework=' beyanı varsa yazılır.
    # Beyan yokken varsayılan 'ci4'ü yazmak, 'domain add' (sıkı liste) ile
    # sonraki 'domain repair' (meta'da 'ci4' görüp GEVŞEK liste) arasında
    # tutarsızlık yaratırdı — repair sessizce fail-open olurdu.
    # Beyan yoksa _domain_read_framework zaten 'ci4' fallback'i uygular
    # (dizin/vhost şeması için doğru davranış); _domain_framework_declared ise
    # boş döndürerek disable_functions'ı sıkı tarafta tutar.
    # NOT: 'set -e' altında '[[ ]] && cmd' kalıbı koşul yanlışken tüm komutu
    # başarısız sayıp script'i düşürür — bu yüzden açık 'if' kullanılıyor.
    if [[ -n "$framework_declared" ]]; then
        write_meta "$domain" "FRAMEWORK" "$framework"
    fi
    # GÖREV 2: RESOURCE_PROFILE zaten resource_profile_resolve ile whitelist'ten
    # geçirildi — write_meta'ya doğrulanmamış ham CLI girdisi ASLA gitmez.
    # RAPOR: lib/security.sh:_meta_known_keys whitelist'ine RESOURCE_PROFILE
    # eklenmesi gerekir (o dosya bu görevin kapsamı dışında) — aksi halde
    # 'harden-fs --apply' bu satırı SESSİZCE atar (bkz. _meta_rewrite_whitelist).
    write_meta "$domain" "RESOURCE_PROFILE" "$resource_profile"

    # Per-domain conf iskeletleri (.ini + nginx custom.d). vhost render'ından
    # ÖNCE: custom.d dizini böylece ilk render'da zaten yerinde olur.
    _domain_provision_conf_skeletons "$domain"

    _domain_write_vhost "$domain" "$php_version" "$rate_profile" http

    # /_fm 403 kökü (kullanıcı kararı): fm-auth hiç açılmasa da yol CI4'e düşmez.
    # srvctl üretimi + köken kaydı; reload'u aşağıdaki adım yapar. Kurulamazsa add
    # FAIL-CLOSED DURUR — 'error' → EXIT tuzağı → _domain_add_rollback (_domain_purge_resources):
    # vhost hiç reload edilmeden, SSL'den ÖNCE geri alınır (köksüz alan canlıya ÇIKMAZ; Let's
    # Encrypt kotası harcanmaz). Öngörülebilir nedenler yukarıdaki ön koşul kapısında yakalanır.
    if _domain_load_conf_lib; then
        _domconf_fm_root_provision "$domain" 0 \
            || error "/_fm 403 kökü KURULAMADI (${domain}) — domain add DURDURULDU, kısmi kaynaklar geri alınıyor (köksüz alan canlıya çıkmaz). Nedeni yukarıda; düzeltip yeniden: srvctl domain add ${domain}"
    else
        error "domconf modülü yüklenemedi — /_fm 403 kökü kurulamadı (${domain}); domain add DURDURULDU, kısmi kaynaklar geri alınıyor"
    fi

    # Vhost'u ETKİNLEŞTİREN bağ (sites-enabled) 403 kökü KURULDUKTAN SONRA oluşturulur. ESKİDEN bağ kökten
    # ÖNCE kuruluyordu: provizyonun 'flock -w 30' beklemesinde ya da SIGKILL penceresinde bağımsız bir nginx reload
    # (başka bir srvctl komutu, logrotate, certbot hook) köksüz yeni vhost'u canlıya çıkarıp /_fm'yi uygulamaya
    # düşürebiliyordu (laboratuvarda 'domain add' SIGKILL ile erken kesilince ölçüldü). Artık vhost dosyası sites-available'da dururken
    # nginx onu HİÇ görmez; kök hazırlanınca bağ atılır, hemen ardından aşağıdaki nginx -t + reload gelir. Hata
    # yolu: kök kurulamazsa 'error' → _domain_add_rollback bağ henüz YOKKEN çalışır (rm -f bağsızlıkta zararsız).
    ln -sf "/etc/nginx/sites-available/${domain}.conf" \
        "/etc/nginx/sites-enabled/${domain}.conf"

    nginx_test
    systemctl reload nginx
    success "Nginx vhost aktif"

    # ─── 6. SSL (Let's Encrypt) ───
    current=$((current + 1))
    if [[ "$do_ssl" == true ]]; then
        step "${current}/${total}" "SSL sertifikası alınıyor..."
        if certbot --nginx -d "${domain}" \
            --non-interactive --agree-tos --redirect \
            -m "admin@${domain}" 2>/dev/null; then

            _domain_write_vhost "$domain" "$php_version" "$rate_profile" ssl
            nginx_test && systemctl reload nginx
            success "SSL aktif (Let's Encrypt + HSTS)"
        else
            warn "SSL alınamadı — DNS ayarlarını kontrol edin"
            warn "Sonra çalıştırın: certbot --nginx -d ${domain}"
        fi
    else
        step "${current}/${total}" "SSL atlandı (--no-ssl)"
        info "Sonra almak için: certbot --nginx -d ${domain}"
    fi

    # ─── 7. AppArmor Profilleri (FPM master + CLI/worker) ───
    current=$((current + 1))
    step "${current}/${total}" "AppArmor profilleri (enforce)..."

    render_template "${SRVCTL_TEMPLATES}/apparmor/profile.tpl" \
        "SAFE_NAME=${sname}" \
        "DOMAIN=${domain}" \
        "WEB_USER=${web_user}" \
        "WEB_ROOT=${WEB_ROOT}" \
        "PHP_VERSION=${php_version}" \
        > "/etc/apparmor.d/srvctl-${sname}"

    if _domain_load_apparmor_profile "/etc/apparmor.d/srvctl-${sname}" "srvctl-${sname}"; then
        success "AppArmor (FPM) profili enforce modda: srvctl-${sname}"
    else
        warn "AppArmor (FPM) profili enforce modda DEĞİL — manuel kontrol edin ('aa-status')"
    fi

    # CLI/worker profili — worker/scheduler unit'leri buna referans veriyor
    # (AppArmorProfile=srvctl-<sname>-cli, bkz. templates/systemd/srvctl-worker*.tpl).
    # Ayrı/dar profil: worker systemd User= ile exec'ten ÖNCE unprivileged UID'ye
    # düşer, FPM'in chroot/setuid capability'lerine ihtiyaç duymaz (bkz.
    # profile-cli.tpl başlık yorumu — en-az-yetki ilkesi).
    render_template "${SRVCTL_TEMPLATES}/apparmor/profile-cli.tpl" \
        "SAFE_NAME=${sname}" \
        "DOMAIN=${domain}" \
        "WEB_USER=${web_user}" \
        "WEB_ROOT=${WEB_ROOT}" \
        "PHP_VERSION=${php_version}" \
        > "/etc/apparmor.d/srvctl-${sname}-cli"

    if _domain_load_apparmor_profile "/etc/apparmor.d/srvctl-${sname}-cli" "srvctl-${sname}-cli"; then
        success "AppArmor (CLI/worker) profili enforce modda: srvctl-${sname}-cli"
    else
        warn "AppArmor (CLI/worker) profili enforce modda DEĞİL — 'domain worker/scheduler start' başlamayabilir"
    fi

    # ─── 8. MariaDB ───
    current=$((current + 1))
    step "${current}/${total}" "Veritabanı oluşturuluyor..."

    # B3: operatör şeffaflığı — DB bu çalıştırmadan ÖNCE de varsa (ör. yedekten
    # elle geri yüklenmiş), 'CREATE DATABASE IF NOT EXISTS' ona dokunmadan yeni
    # kullanıcıya GRANT eder; bunu operatöre açıkça bildir.
    [[ "${_db_preexisted}" == "1" ]] && \
        warn "Veritabanı zaten mevcuttu: ${db_name} — içeriğine dokunulmadı, '${db_user}' bu şemaya yetkilendirildi"

    # Parolayı argv'den uzak tut: SQL stdin heredoc ile beslenir (ps/cmdline'da sır görünmez).
    # Root kimliği /root/.my.cnf'ten gelir (0600 root:root).
    # --force: yeni kullanıcıda REVOKE ALL PRIVILEGES hata verse bile sonraki SQL'ler çalışır.
    # ALTER USER: CREATE USER IF NOT EXISTS aynı isimde eski (ör. daha önce
    # remove edilip DROP edilmemiş @127.0.0.1) bir kullanıcı bulursa no-op
    # kalır ve parola ESKİ haliyle kalır; ALTER USER ile HER add'de parola
    # .credentials'ta üretilen yeni değere idempotent senkronlanır.
    mysql --force << SQL
CREATE DATABASE IF NOT EXISTS \`${db_name}\` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE USER IF NOT EXISTS '${db_user}'@'localhost' IDENTIFIED BY '${db_pass}';
CREATE USER IF NOT EXISTS '${db_user}'@'127.0.0.1' IDENTIFIED BY '${db_pass}';
ALTER USER '${db_user}'@'localhost' IDENTIFIED BY '${db_pass}';
ALTER USER '${db_user}'@'127.0.0.1' IDENTIFIED BY '${db_pass}';
GRANT ALL PRIVILEGES ON \`${db_name}\`.* TO '${db_user}'@'localhost';
GRANT ALL PRIVILEGES ON \`${db_name}\`.* TO '${db_user}'@'127.0.0.1';
FLUSH PRIVILEGES;
SQL

    success "DB: ${db_name} / User: ${db_user}"

    # ─── 9. Redis ACL ───
    current=$((current + 1))
    step "${current}/${total}" "Redis ACL ekleniyor..."

    # Dinleyici güveni ve users.acl kopyası bu bölümün başında BİR KEZ alınır; güvenilmezse dosyaya
    # hiç dokunulmadan çıkılır (EXIT tuzağı yarım domain'i geri alır).
    local acl_snap=""
    if ! _redis_acl_gate || ! acl_snap=$(_redis_acl_snapshot); then
        error "Redis dinleyicisi doğrulanamadı ya da users.acl kopyası alınamadı — /etc/redis/users.acl'e DOKUNULMADI, domain eklenmedi; Redis'i doğrulayıp tekrar deneyin."
    fi

    # Mevcut ACL'den aynı kullanıcıyı sil (varsa) — KARAR 2: atomik/portable
    # _sed_inplace (bkz. core.sh) ile, çıplak GNU-only 'sed -i' yerine.
    _sed_inplace /etc/redis/users.acl "/^user ${redis_user} /d" 2>/dev/null || true

    # ─── ACL daraltma gerekçesi (domain/Redis/DB güvenlik incelemesi) ───
    # 1) '&*' → 'resetchannels &${sname}:*': eski satır TÜM pub/sub kanallarına
    #    izin veriyordu; domain A, domain B'nin Laravel broadcasting/Horizon/
    #    queue event kanallarına SUBSCRIBE/PUBLISH yapabiliyordu (domainler
    #    arası veri sızıntısı + mesaj enjeksiyonu). 'resetchannels', kanalları
    #    önce sıfırlayıp yalnız kendi prefix'ini ekler — AMA bu iki token
    #    SÜRÜM KOŞULLUDUR (bkz. core.sh:_redis_channel_isolation_mode üstündeki
    #    kaynak referanslı gerekçe): Redis 6.2.0'da eklendi, 6.0.x'in kendi
    #    parser'ında (src/acl.c) HİÇ TANIMLI DEĞİL — koşulsuz eklenirse ACL
    #    dosyası "Syntax error" ile REDDEDİLİR ve Redis HİÇ BAŞLAMAZ (Ubuntu
    #    22.04 = redis-server 6.0.16'da gerçek VM'de gözlemlendi). Redis <6.2
    #    ya da sürüm belirlenemezse token'lar ATLANIR + operatör UYARILIR.
    # 2) scripting: İKİ AŞAMALI — (a) YETENEK: SÜRÜM KOŞULLU (bkz.
    #    _domain_redis_scripting_mode üstündeki ayrıntılı gerekçe) — Redis
    #    7+'ta script içi ACL enforcement garantili, <7'de veya sürüm
    #    belirlenemezse GARANTİSİZ. (b) TALEP: operatör '--redis-queue' ile
    #    AÇIKÇA istedi mi (bkz. _domain_redis_queue_gate). NİHAİ '+@scripting'
    #    yalnız İKİSİ DE 'evet' ise yazılır — sürüm 7+ olsa BİLE talep yoksa
    #    '-@scripting' kalır (izolasyon önceliklidir, otomatik açılma YOK).
    # 3) '-SCAN -RANDOMKEY': ACL key pattern'i SCAN/RANDOMKEY sonuçlarını
    #    filtrelemez (yalnız sonrasında yapılan GET gibi komutlar NOPERM ile
    #    engellenir) → komşu domainlerin key adları numaralandırılabilirdi.
    #    '-KEYS' zaten vardı; aynı sınıf riski taşıyan SCAN/RANDOMKEY eklendi.
    # 4) '+INFO': '-@dangerous' INFO komutunu da kapsar — bu Laravel Horizon'un
    #    metrik/monitoring ekranını kırardı. INFO yalnız sunucu-geneli agregat
    #    istatistik döndürür (başka domainin key adı/değerini sızdırmaz), bu
    #    yüzden geri açıldı — Horizon dashboard'u çalışmaya devam eder.
    local redis_major="" redis_minor="" base_scripting_flag base_scripting_status channel_status
    read -r redis_major redis_minor <<< "$(_redis_version_pair)"
    read -r base_scripting_flag base_scripting_status <<< "$(_domain_redis_scripting_mode "$redis_major")"
    channel_status=$(_redis_channel_isolation_mode "$redis_major" "$redis_minor")

    # Nihai karar: YETENEK (base_scripting_status, sürüm) VE TALEP
    # (redis_queue_requested, '--redis-queue') BİRLEŞTİRİLİR — bkz.
    # _domain_redis_queue_gate üstündeki gerekçe. redis_queue_reason
    # yalnız MESAJLAŞMA için (karara dahil değil).
    local scripting_flag scripting_status redis_queue_reason
    read -r scripting_flag scripting_status redis_queue_reason <<< \
        "$(_domain_redis_queue_gate "$base_scripting_flag" "$base_scripting_status" "$redis_queue_requested")"

    local acl_line pubsub_status
    pubsub_status=$(_domain_redis_pubsub_status "$redis_major" "$channel_status")
    acl_line=$(_domain_build_redis_acl_line "$redis_user" "$redis_pass" "$sname" "$scripting_flag" "$channel_status" "$pubsub_status")
    echo "$acl_line" >> /etc/redis/users.acl
    local redis_ws_pass
    redis_ws_pass=$(_domain_redis_ws_prepare "$domain" "$framework" "$channel_status") \
        || error "Pano WebSocket kimliği OLUŞTURULMADI (${domain}) — Redis 'default' kullanıcısı açık ya da kapalı doğrulanamadı (REDIS_REQUIRE_DEFAULT_OFF=true); domain add geri alınıyor. Çözüm: 'user default off' ekleyin ya da bilinçli olarak REDIS_REQUIRE_DEFAULT_OFF=false verin"

    # ACL'i yeniden yükle
    local redis_admin_pass
    redis_admin_pass=$(grep "^REDIS_ADMIN_PASS=" "${SRVCTL_CONF}" 2>/dev/null | cut -d= -f2)
    if [[ -n "$redis_admin_pass" ]]; then
        # GÜVENLİK DENETİMİ EKİ (BUG 3 — _domain_repair'daki AYNI düzeltme,
        # bkz. o çağrı sitesindeki tam gerekçe): 'redis-cli' sunucudan
        # HERHANGİ bir yanıt aldığı sürece — hata metni olsa bile —
        # genellikle 0 ile çıkar; çıplak '|| systemctl restart' zinciri ACL
        # LOAD'ın CANLI kural kümesine GERÇEKTEN uygulanıp uygulanmadığını
        # HİÇ ÖLÇMÜYORDU. 'domain add' burada 'repair' gibi bir
        # 'add_failed'/dürüst-exit-kodu mekanizmasına sahip DEĞİL (bu
        # görevin kapsamı bu iş için yeni bir mekanizma icat etmek değil) —
        # ama SESSİZCE geçilmiyor: dönüş değeri kontrol edilir, başarısızlık
        # AÇIKÇA warn+log_action edilir (domain'in geri kalanı —DB, vhost,
        # dosyalar— yine de başarıyla oluşturulduğundan tüm eklemeyi
        # ÖLDÜRMEZ, ama operatör Redis izolasyonunun eksik olduğunu BİLİR).
        # 'restart redis-server' fallback'i BİLEREK KALDIRILDI — ACL dosyası
        # sözdizimi hatası içeriyorsa restart TÜM domainlerin Redis'ini
        # çökertebilir (bkz. _domain_repair'daki AYNI gerekçe).
        if ! _redis_acl_load_or_restore "$redis_admin_pass" "$acl_snap"; then
            warn "GÜVENLİK: Redis ACL bu domain için CANLI kural kümesine UYGULANMADI (${domain}) — anahtar alanı VE kanal izolasyonu kontrolleri YÜRÜRLÜKTE DEĞİL. Redis'in kendi hata metni yukarıda. 'systemctl restart redis-server' BİLEREK DENENMEDİ (ACL dosyası bozuksa restart TÜM domainlerin Redis'ini çökertebilir) — /etc/redis/users.acl'i elle inceleyip 'srvctl domain repair ${domain}' ile tekrar deneyin."
            log_action "domain add: Redis ACL LOAD başarısız (${domain}) — kanal izolasyonu YÜRÜRLÜKTE DEĞİL"
        fi
    else
        systemctl restart redis-server
    fi

    # Scripting durumunu meta'ya yaz (web-yazılabilir ama SIR değil — 'srvctl
    # domain info' bunu okuyup operatöre gösterir) — bu, NİHAİ (yetenek+talep
    # birleştirilmiş) değerdir, yalnız sürüm yeteneği DEĞİL.
    write_meta "$domain" "REDIS_SCRIPTING" "$scripting_status"

    case "$scripting_status" in
        enabled)
            success "Redis ACL: ${redis_user} → ${sname}:* (Redis ${redis_major}: scripting AÇIK)"
            if [[ "$redis_queue_reason" == "requested" ]]; then
                warn "--redis-queue: bu domain için Redis EVAL/Lua script çalıştırma AÇILDI (Laravel Redis kuyruk sürücüsü/Horizon bunu kullanır). Bu, varsayılan olarak KAPALI tutulan bir yetenektir; ACL yine de bu domaini kendi anahtar alanıyla (${sname}:*) sınırlar."
            fi
            ;;
        disabled)
            success "Redis ACL: ${redis_user} → ${sname}:*"
            if [[ "$redis_queue_reason" == "rejected_version" ]]; then
                warn "--redis-queue istendi ama REDDEDİLDİ: Redis ${redis_major}, script içindeki anahtar erişiminin ACL ile sınırlandığını garanti etmiyor (7.0 altı) — açılırsa komşu domainlerin anahtar alanına EVAL ile erişilebilir. Bu riski göze alamayız; Redis'i 7+'a yükseltin (bayrak olmadan yine AÇILMAZ, '--redis-queue' gerekir) ya da QUEUE_CONNECTION=database kullanın."
            elif [[ "$base_scripting_status" == "enabled" ]]; then
                # KRİTİK: Redis EVAL/Lua'yı GÜVENLE destekliyor (7+) ama
                # operatör AÇIKÇA istemedi — artık burada OTOMATİK
                # AÇILMIYOR (bilinçli tasarım kararı, bkz. _domain_redis_queue_gate).
                warn "Redis ${redis_major} EVAL/Lua scripting'i güvenle destekliyor ama bu domainde VARSAYILAN OLARAK KAPALI bırakıldı — Laravel Redis kuyruk sürücüsü/Horizon için 'srvctl domain add ... --redis-queue' ile AÇIKÇA isteyin, ya da QUEUE_CONNECTION=database kullanın."
            else
                warn "Redis ${redis_major} tespit edildi — scripting (EVAL/Lua) bu domainde KAPALI. Laravel Redis kuyruk sürücüsü/Horizon ÇALIŞMAZ; QUEUE_CONNECTION=database kullanın."
            fi
            ;;
        *)
            success "Redis ACL: ${redis_user} → ${sname}:*"
            warn "Redis sürümü tespit edilemedi — fail-closed: scripting (EVAL/Lua) KAPALI. Laravel Redis kuyruk sürücüsü/Horizon ÇALIŞMAZ; QUEUE_CONNECTION=database kullanın."
            if [[ "$redis_queue_reason" == "rejected_version" ]]; then
                warn "--redis-queue istendi ama REDDEDİLDİ: Redis sürümü tespit edilemediğinden fail-closed kural gereği scripting açılmadı."
            fi
            ;;
    esac

    # Kanal (pub/sub) izolasyon durumunu meta'ya yaz ve desteklenmiyorsa/
    # belirsizse operatörü AÇIKÇA uyar — sessiz izolasyonsuzluk YOK: operatör
    # komşu kiracıların pub/sub kanallarını görebildiğini bilmeli.
    write_meta "$domain" "REDIS_CHANNEL_ISOLATION" "$channel_status"
    case "$channel_status" in
        supported)
            success "Redis ACL: ${redis_user} → kanal izolasyonu AÇIK (Redis ${redis_major}.${redis_minor} ≥ 6.2, yalnız ${sname}:* kanalları)"
            ;;
        unsupported)
            warn "Redis ${redis_major}.${redis_minor} tespit edildi (6.2 altı) — pub/sub KANAL izolasyonu ACL ile YAPILAMIYOR: bu domain diğer domainlerin pub/sub kanallarını görebilir/yayın yapabilir. İzolasyon için Redis'i 6.2+'a yükseltin ya da domain başına ayrı Redis instance'ı kullanın."
            ;;
        *)
            warn "Redis sürümü tespit edilemedi — fail-closed: pub/sub KANAL izolasyon token'ları ACL'e EKLENMEDİ (izolasyonsuz ama çalışan Redis, hiç başlamayan Redis'e tercih edildi). 'redis-cli ACL GETUSER ${redis_user}' ile doğrulayın."
            ;;
    esac

    # ─── 10. Logrotate ───
    current=$((current + 1))
    step "${current}/${total}" "Logrotate yapılandırılıyor..."

    _domain_write_logrotate "$domain" "$sname" "$web_user" "$php_version" \
        || error "Logrotate dosyası yazılamadı: srvctl-${sname}"

    success "Logrotate aktif"
    # ─── 11. cgroups slice + seccomp (Faz 1) ───
    _apply_cgroups_slice "${domain}" "${sname}" "${resource_profile}"
    _apply_seccomp_hardening "${php_version}"
    success "cgroups slice + seccomp uygulandı"

    # ─── Credentials Dosyası (umask 077 + 0600 root:root) ───
    _domain_write_credentials "$domain" "$base" "$web_user" "$php_version" \
        "$db_name" "$db_user" "$db_pass" \
        "$redis_user" "$redis_pass" "${sname}:" "$redis_ws_pass"

    # ─── shared/.env iskeleti (framework'e göre; zaten varsa dokunulmaz) ───
    _domain_write_env_skeleton "$domain" "$base" "$web_user" "$framework" \
        "$db_name" "$db_user" "$db_pass" \
        "$redis_user" "$redis_pass" "${sname}:"

    if [[ -n "$redis_ws_pass" ]]; then
        _domain_redis_ws_write_file "$domain" "$web_user" "redisws_${sname}" "$redis_ws_pass" \
            || warn "Pano WebSocket parola dosyası YAZILAMADI (${domain}) — 'srvctl domain repair ${domain}' ile tekrar deneyin"
    fi

    # ─── Hoşgeldin sayfası ───
    cat > "${base}/public_html/index.php" << 'INDEXPHP'
<?php
echo '<h1>Domain is active</h1>';
echo '<p>Server time: ' . date('Y-m-d H:i:s') . '</p>';
echo '<p>PHP version: ' . PHP_VERSION . '</p>';
INDEXPHP
    chown "${web_user}:${web_user}" "${base}/public_html/index.php"

    # ─── Başarı: rollback güvenlik ağını devre dışı bırak ───
    # Buraya kadar tüm adımlar tamamlandı; bundan sonraki olası bir hata
    # (ör. log_action) TAM kurulu bir domain'i geri almamalı. M8: INT/TERM
    # trap'ları da EXIT ile birlikte temizlenir (aksi halde başarıdan SONRA
    # bir Ctrl-C hâlâ artık anlamsız rollback'i tetiklemeye çalışırdı).
    trap - EXIT INT TERM
    _DOMAIN_ADD_ROLLBACK_DONE=1
    unset -f _domain_add_rollback 2>/dev/null || true

    # ─── GÖREV 1: per-domain FPM izolasyonuna otomatik geçiş (Seçenek C) ───
    # Trap TEMİZLENDİKTEN SONRA çağrılır: domain bu noktada zaten TAM
    # kurulu ve çalışır durumda (paylaşılan pool üzerinde) — migrasyon
    # başarısız olsa bile 'domain add' rollback'i TEKRAR TETİKLEMEZ ve
    # BAŞARISIZ SAYILMAZ (bkz. _domain_migrate_to_isolated_fpm).
    _domain_migrate_to_isolated_fpm "$domain"

    # ─── Sonuç ───
    header "✅ Domain başarıyla eklendi: ${domain}"

    echo "  Web root:       ${base}/public_html"
    echo "  Private:        ${base}/private"
    echo "  PHP:            ${php_version} (chroot: ${base})"
    divider
    echo "  DB Name:        ${db_name}"
    echo "  DB User:        ${db_user}"
    # Parolalar yalnız doğrudan/interaktif CLI çağrısında gösterilir.
    # _DOMAIN_ADD_QUIET_SECRETS=1 ile çağrılırsa (ör. _domain_clone'un
    # programatik çağrısı) stdout'a basılmaz — terminal scrollback, CI logu
    # veya webhook logu gibi klon çıktısını yakalayan hiçbir yere sızmasın.
    if [[ "${_DOMAIN_ADD_QUIET_SECRETS:-0}" == "1" ]]; then
        echo "  DB Pass:        [gizli — ${base}/.credentials dosyasından okuyun]"
    else
        echo "  DB Pass:        ${db_pass}"
    fi
    divider
    echo "  Redis User:     ${redis_user}"
    if [[ "${_DOMAIN_ADD_QUIET_SECRETS:-0}" == "1" ]]; then
        echo "  Redis Pass:     [gizli — ${base}/.credentials dosyasından okuyun]"
    else
        echo "  Redis Pass:     ${redis_pass}"
    fi
    echo "  Redis Prefix:   ${sname}:"
    divider
    echo "  Credentials:    ${base}/.credentials"
    echo ""
    echo -e "  ${BOLD}Sonraki adım:${NC}  srvctl deploy ${domain}"
    echo ""

    log_action "DOMAIN ADD: ${domain} (user=${web_user}, php=${php_version}, db=${db_name})"
}

# ═══════════════════════════════════════════════
#  DOMAIN PURGE — TEK KAYNAK sunucu-tarafı kaynak temizliği (H2 kapanışı,
#  denetim DALGA 5)
#
#  _domain_add_rollback (yarım kalmış 'add') VE _domain_remove (tam silme)
#  BU fonksiyonu çağırır. ESKİDEN aynı temizlik mantığı İKİ AYRI KOPYA
#  halindeydi ve _domain_remove kopyası worker/scheduler/per-domain-FPM-unit/
#  state-dir'i HİÇ BİLMİYORDU: 'domain worker enable' + 'domain scheduler
#  enable' + 'domain remove' sırasıyla çalıştırılırsa 'web_<sname>' userdel
#  edilip '/var/www/<domain>' silinse bile scheduler TIMER'ı enable+aktif
#  kalıyor, her dakika artık var olmayan 'User=web_<sname>' ile tetiklenip
#  "Failed to determine user credentials" ile sonsuz journal spam üretiyordu;
#  domain yeniden eklenince de eski framework'ün ExecStart'ıyla BAYAT unit
#  dosyası orada duruyordu (bu tam olarak bu oturumda tekrarlanan "iki
#  yerde, biri güncel" hata sınıfı).
#
#  Argümanlar: domain php_version [db_preexisted=0] [cert_preexisted=0]
#  db_preexisted/cert_preexisted YALNIZ rollback'in B3 davranışı içindir:
#  '1' ise bu ÇALIŞTIRMADAN ÖNCE zaten var olan DB/sertifika SİLİNMEZ (olası
#  geri yüklenmiş üretim verisi/sertifika korunur). 'domain remove' HER ZAMAN
#  '0 0' geçer — bilinçli TAM silme talebidir, B3 ayrımı yalnız yarım kalmış
#  'add'e özgüdür. Dosya sistemi ağacı ve linux kullanıcısı da BU fonksiyonda
#  silinir; çağıran taraf yalnız kendine özgü ön-adımları (ör. _domain_remove
#  'son yedek') üstlenir.
# ═══════════════════════════════════════════════
_domain_purge_resources() {
    local domain="$1" php_version="${2:-}" db_preexisted="${3:-0}" cert_preexisted="${4:-0}"
    [[ -n "$domain" ]] || return 0

    local sname; sname=$(safe_name "$domain")
    local web_user="web_${sname}"
    local base="${WEB_ROOT}/${domain}"
    local db_name="db_${sname}"
    local db_user="usr_${sname}"
    local redis_user="redis_${sname}"
    local sysd_dir="${SRVCTL_SYSTEMD_DIR:-/etc/systemd/system}"
    local fpm_dir="${SRVCTL_FPM_DIR:-/etc/srvctl/fpm}"

    # 1. Kuyruk worker'ları (H2): enable/wants sembolik bağları + systemd'nin
    #    hâlâ bildiği TÜM instance'lar, sonra template unit dosyasının kendisi.
    local wants_dir="${sysd_dir}/multi-user.target.wants"
    local f unit
    for f in "${wants_dir}/srvctl-worker-${sname}@"*".service"; do
        [[ -e "$f" ]] || continue
        systemctl disable --now "$(basename "$f")" >/dev/null 2>&1 || true
    done
    while IFS= read -r unit; do
        [[ -z "$unit" ]] && continue
        systemctl disable --now "$unit" >/dev/null 2>&1 || true
    done < <(systemctl list-units --all --no-legend --plain "srvctl-worker-${sname}@*.service" 2>/dev/null | awk '{print $1}')
    rm -f -- "${sysd_dir}/srvctl-worker-${sname}@.service"

    # 2. Scheduler (H2): timer ÖNCE (aktivasyon hedefi timer'dır), sonra service.
    systemctl disable --now "srvctl-scheduler-${sname}.timer" >/dev/null 2>&1 || true
    systemctl stop "srvctl-scheduler-${sname}.service" >/dev/null 2>&1 || true
    rm -f -- "${sysd_dir}/srvctl-scheduler-${sname}.timer" "${sysd_dir}/srvctl-scheduler-${sname}.service"

    # 2.5. Domain cron görevleri (srvctl cron add <domain> ...) — worker/
    #      scheduler İLE AYNI gerekçe (H2): 'domain remove' sonrası bu
    #      unit'ler öksüz kalmasın (kullanıcısı silinmiş bir 'User=' ile her
    #      tetiklemede journal spam'i üretmesinler). Sistem geneli cron'lar
    #      ('srvctl-syscron-*') bu domain'e ÖZGÜ DEĞİLDİR — buraya ASLA
    #      dokunulmaz. lib/cron.sh'ı SOURCE ETMİYORUZ (CLAUDE.md deseni:
    #      çapraz modül çağrısı yalnızca fonksiyon GERÇEKTEN gerektiğinde
    #      guard'lı source edilir) — worker/scheduler'ın KENDİSİ de aynı
    #      şekilde başka bir modülü çağırmadan doğrudan systemctl/rm
    #      kullanıyor, cron temizliği de AYNI stile uyar. Ad uzayı ayrımı
    #      ('srvctl-cron-<sname>-*' vs 'srvctl-cronfail-<sname>-*') KASITLI
    #      farklı önek kullanır (bkz. lib/cron.sh:_cron_fail_svc_name) — bu
    #      glob'lar birbirini YAKALAMAZ.
    local cf
    for cf in "${sysd_dir}/srvctl-cron-${sname}-"*".timer"; do
        [[ -e "$cf" ]] || continue
        systemctl disable --now "$(basename "$cf")" >/dev/null 2>&1 || true
    done
    for cf in "${sysd_dir}/srvctl-cron-${sname}-"*".service"; do
        [[ -e "$cf" ]] || continue
        systemctl stop "$(basename "$cf")" >/dev/null 2>&1 || true
    done
    for cf in "${sysd_dir}/srvctl-cronfail-${sname}-"*".service"; do
        [[ -e "$cf" ]] || continue
        systemctl disable --now "$(basename "$cf")" >/dev/null 2>&1 || true
    done
    rm -rf -- "${sysd_dir}/srvctl-cron-${sname}-"*".service.d"
    rm -f -- "${sysd_dir}/srvctl-cron-${sname}-"*".timer" \
             "${sysd_dir}/srvctl-cron-${sname}-"*".service" \
             "${sysd_dir}/srvctl-cronfail-${sname}-"*".service"
    rm -rf -- "${SRVCTL_STATE_DIR:-/nonexistent}/_cron/${sname}" 2>/dev/null || true

    # 3. Per-domain FPM unit (T7a/harden-fpm) + config (H2: eskiden yalnız rollback biliyordu).
    systemctl disable --now "srvctl-fpm-${sname}.service" >/dev/null 2>&1 || true
    rm -f -- "${sysd_dir}/srvctl-fpm-${sname}.service" "${fpm_dir}/${sname}.conf"

    # 4. cgroups slice
    systemctl stop "srvctl-${sname}.slice" >/dev/null 2>&1 || true
    rm -f -- "${sysd_dir}/srvctl-${sname}.slice"

    systemctl daemon-reload >/dev/null 2>&1 || true

    # 5. Nginx vhost
    rm -f -- "/etc/nginx/sites-enabled/${domain}.conf" "/etc/nginx/sites-available/${domain}.conf"

    # 5.5. Per-domain conf override'ları (.ini + nginx custom.d).
    #      vhost SİLİNDİKTEN SONRA ama nginx reload'dan ÖNCE — custom.d
    #      dizini hâlâ include edilirken silinirse arada geçersiz bir an
    #      oluşmaz (vhost zaten yok).
    _domain_purge_conf_files "$domain"

    nginx -t >/dev/null 2>&1 && systemctl reload nginx >/dev/null 2>&1 || true

    # 6. Paylaşılan PHP-FPM pool (harden-fpm hiç uygulanmamış domainler için)
    if [[ -n "$php_version" ]]; then
        rm -f -- "/etc/php/${php_version}/fpm/pool.d/${sname}.conf"
        systemctl reload "php${php_version}-fpm" >/dev/null 2>&1 || true
    fi

    # 7. AppArmor (FPM master + CLI/worker — bkz. profile-cli.tpl)
    aa-disable "/etc/apparmor.d/srvctl-${sname}" >/dev/null 2>&1 || true
    rm -f -- "/etc/apparmor.d/srvctl-${sname}"
    aa-disable "/etc/apparmor.d/srvctl-${sname}-cli" >/dev/null 2>&1 || true
    rm -f -- "/etc/apparmor.d/srvctl-${sname}-cli"

    # 8. Logrotate + kök günlük dizini (vhost silindi ve nginx yeniden yüklendi; alan adı doğrulanmadan silinmez)
    rm -f -- "${SRVCTL_LOGROTATE_DIR:-/etc/logrotate.d}/srvctl-${sname}"
    if validate_domain "$domain" && [[ -n "${SRVCTL_DOMAIN_LOG_ROOT:-}" ]]; then
        rm -rf -- "${SRVCTL_DOMAIN_LOG_ROOT:?}/${domain}"
    fi

    # 9. MariaDB — HER İKİ host için DROP USER (localhost + 127.0.0.1) HER ZAMAN;
    #    DROP DATABASE yalnız bu çalıştırmadan ÖNCE VAR DEĞİLSE (B3).
    if [[ "$db_preexisted" != "1" ]]; then
        mysql -e "DROP DATABASE IF EXISTS \`${db_name}\`;" >/dev/null 2>&1 || true
    else
        warn "DB '${db_name}' bu çalıştırmadan ÖNCE de vardı — DROP DATABASE ATLANDI (mevcut veri korunuyor)"
    fi
    mysql -e "DROP USER IF EXISTS '${db_user}'@'localhost';" >/dev/null 2>&1 || true
    mysql -e "DROP USER IF EXISTS '${db_user}'@'127.0.0.1';" >/dev/null 2>&1 || true
    mysql -e "FLUSH PRIVILEGES;" >/dev/null 2>&1 || true

    # 10. Redis ACL — KARAR 2: atomik/portable _sed_inplace (bkz. core.sh).
    _sed_inplace /etc/redis/users.acl "/^user ${redis_user} /d" >/dev/null 2>&1 || true
    _sed_inplace "${SRVCTL_REDIS_ACL_FILE:-/etc/redis/users.acl}" "/^user redisws_${sname} /d" >/dev/null 2>&1 || true
    systemctl restart redis-server >/dev/null 2>&1 || true

    # 11. SSL sertifikası — yalnız bu çalıştırmadan ÖNCE VAR DEĞİLSE (B3).
    if [[ "$cert_preexisted" != "1" ]]; then
        certbot delete --cert-name "${domain}" --non-interactive >/dev/null 2>&1 || true
    else
        warn "SSL sertifikası '${domain}' bu çalıştırmadan ÖNCE de vardı — SİLİNMEDİ"
    fi

    # 12. Dosya ağacı + hardened state (H2: eskiden yalnız rollback biliyordu).
    if ! _chroot_bootid_umount "$base"; then
        warn "boot_id bağı çözülemedi — '${base}' SİLİNMEDİ (bağ üzerinden rm -rf yapılmaz); bağı çözüp dizini elle silin"
    elif [[ -e "$base" && ! -L "$base" ]]; then
        rm -rf -- "$base"
    fi
    rm -rf -- "${SRVCTL_STATE_DIR:-/nonexistent}/${domain}" 2>/dev/null || true
    rm -rf -- "${SRVCTL_COMPOSER_HOME_ROOT:?}/${sname:?}" 2>/dev/null || true

    # 13. Linux kullanıcısı
    userdel "${web_user}" >/dev/null 2>&1 || true
    groupdel "${web_user}" >/dev/null 2>&1 || true
}

# ═══════════════════════════════════════════════
#  DOMAIN REMOVE
# ═══════════════════════════════════════════════
_domain_remove() {
    local domain="$1"
    [[ -z "$domain" ]] && error "Domain belirtilmedi."
    domain_exists "$domain" || error "Domain bulunamadı: ${domain}"

    local base="${WEB_ROOT}/${domain}"

    echo ""
    warn "⚠️  ${domain} ve TÜM VERİLERİ silinecek!"
    warn "Bu işlem geri alınamaz."
    echo ""

    if ! confirm "Silmek istediğinizden emin misiniz?"; then
        info "İptal edildi."
        return 0
    fi

    # PHP sürümü _derive_php ile doğrulanmış biçimde alınır. NOT: eskiden burada
    # 'local php_version=DEFAULT' + ayrı bir 'read_credentials' çağrısı vardı;
    # ancak read_credentials BÜYÜK harfli global 'PHP_VERSION'ı set ediyor —
    # küçük harfli yerel 'php_version' hiç güncellenmiyordu. Sonuç: domain
    # örn. 8.2 kullanıyor olsa bile DEFAULT_PHP_VERSION'ın (ör. 8.3) pool'u
    # silinmeye çalışılıyor, gerçek 8.2 pool'u öksüz/ölü kalıyordu.
    local php_version
    php_version=$(_derive_php "$domain" "${DEFAULT_PHP_VERSION}")

    info "Son yedek alınıyor..."
    mkdir -p "${BACKUP_DIR}"
    tar czf "${BACKUP_DIR}/${domain}-final-$(date +%Y%m%d_%H%M%S).tar.gz" \
        "${base}" 2>/dev/null || true

    # ─── H2 DÜZELTMESİ (denetim DALGA 5) ───
    # Tüm sunucu tarafı kaynak temizliği artık TEK KAYNAK olan
    # _domain_purge_resources ile yapılır (_domain_add_rollback ile
    # PAYLAŞILIR) — worker/scheduler/per-domain FPM unit'leri + state dir
    # dahil (eskiden yalnız rollback bunları biliyordu, 'domain remove'
    # sonrası öksüz kalıyorlardı; bkz. fonksiyonun başlık yorumu). db/cert
    # 'preexisted' bayrakları burada HER ZAMAN 0 (koşulsuz sil) — 'remove'
    # bilinçli TAM silme talebidir, B3'teki "bu çalıştırma öncesi var mıydı"
    # ayrımı yalnız yarım kalmış 'add' rollback'ine özgüdür.
    _domain_purge_resources "$domain" "$php_version" 0 0

    success "Domain kaldırıldı: ${domain}"
    info "Son yedek: ${BACKUP_DIR}/${domain}-final-*.tar.gz"

    log_action "DOMAIN REMOVE: ${domain}"
}

# ───────────────────────────────────────────────────────────────
#  Tek domain dizini için liste satırı üret (saf, parse-not-source)
#  Çıktı: domain|php|user|ssl|chroot
#
#  GÜVENLİK DENETİMİ EKİ (MADDE 1 — designwestgate.art HOST bulgusu): PHP
#  sütunu ESKİDEN '.credentials' yoksa/PHP_VERSION alanı eksik/geçersizse
#  koşulsuz 'DEFAULT_PHP_VERSION'a düşüyordu — bu bir UYDURMA değerdi (tam
#  olarak 'web_html' kullanıcı adının uydurulması bug'ıyla AYNI SINIF: bir
#  şeyin GERÇEKTEN doğrulanmış olduğu izlenimini veren, aslında hiç
#  doğrulanmamış bir varsayılan). list_all_domains artık '.credentials'sız
#  ama 'web_<sname>' kullanıcısı VAR olan gerçek domainleri de döndürdüğünden
#  ('.credentials' eksik = PHP versiyonu operatöre BİLİNMİYOR demektir) bu
#  fallback burada 'bilinmiyor' — KULLANICI sütunu ise fabrikasyon DEĞİL:
#  'web_<sname>' her iki kapıdan (.credentials VEYA gerçek sistem kullanıcısı)
#  geçmiş bir domain için zaten DOĞRU/doğrulanmış kimliktir (safe_name'den
#  türetilir — _domain_add'in useradd'ı da AYNI kuralı kullanır).
# ───────────────────────────────────────────────────────────────
_domain_row() {
    local dir="$1"
    local domain sname php_ver user ssl chroot
    domain=$(basename "$dir")
    sname=$(safe_name "$domain")
    php_ver="bilinmiyor"
    user="web_${sname}"
    ssl="❌"
    chroot="❌"

    # Credentials'tan PHP/USER bilgisini parse et (source DEĞİL); her satırda sıfırla
    if [[ -f "${dir}.credentials" ]]; then
        local PHP_VERSION="" WEB_USER=""
        read_kv_file "${dir}.credentials" PHP_VERSION WEB_USER
        # Kimlik: dosyaya güvenme — safe_name'den türet, PHP'yi doğrula
        [[ -n "$PHP_VERSION" ]] && assert_php_version "$PHP_VERSION" && php_ver="$PHP_VERSION"
        user="web_${sname}"
    fi

    # SSL kontrolü
    [[ -f "/etc/letsencrypt/live/${domain}/fullchain.pem" ]] && ssl="✅"

    # Chroot kontrolü — İZOLASYON-FARKINDA (sistematik denetim bulgusu, bkz.
    # rapor): izole bir domain'in pool tanımı artık paylaşılan pool.d/'de
    # DEĞİL, ${SRVCTL_FPM_DIR:-/etc/srvctl/fpm}/<sname>.conf'ta yaşıyor
    # (bkz. _domain_render_fpm_unit) — yalnız pool.d'ye bakmak, izolasyona
    # geçmiş (yani DAHA GÜVENLİ) domainleri yanlışlıkla "chroot yok" gösterirdi.
    # _security_audit (lib/security.sh) zaten AYNI iki-yol desenini kullanıyor.
    # PHP versiyonu 'bilinmiyor' ise (yukarı bkz.) paylaşılan pool.d yolu
    # KURULAMAZ — uydurma bir sürüm numarasıyla var-olmayan bir yola bakıp
    # SESSİZCE "❌" dönmek, gerçek bir kontrolmüş gibi görünmesin diye php_ver
    # önce doğrulanır (assert_php_version); izole yol zaten PHP sürümünden
    # BAĞIMSIZ olduğundan bu kısıtlamadan ETKİLENMEZ.
    local pool_conf="${SRVCTL_FPM_DIR:-/etc/srvctl/fpm}/${sname}.conf"
    if [[ ! -f "$pool_conf" ]] && assert_php_version "$php_ver"; then
        pool_conf="${SRVCTL_PHP_POOL_DIR:-/etc/php/${php_ver}/fpm/pool.d}/${sname}.conf"
    fi
    if [[ -f "$pool_conf" ]]; then
        grep -q "chroot" "$pool_conf" 2>/dev/null && chroot="✅"
    fi

    printf '%s|%s|%s|%s|%s\n' "$domain" "$php_ver" "$user" "$ssl" "$chroot"
}

# ═══════════════════════════════════════════════
#  DOMAIN LIST
# ═══════════════════════════════════════════════
# GÜVENLİK DENETİMİ EKİ (HOST'ta ölçüldü, srvctl-jammy): bu fonksiyon
# ESKİDEN '${WEB_ROOT}/*/' üzerinde HAM bir glob ile numaralandırıyordu —
# 'security audit' (lib/security.sh) ve 'domain repair --all' zaten
# kullandığı 'list_all_domains()' (lib/core.sh) sözleşmesini ATLIYORDU. Bu
# tutarsızlık nginx paketinin kendi kurduğu '/var/www/html' dizinini
# TAMAMEN HAYALİ bir domain gibi gösteriyordu: 'web_html' diye bir sistem
# kullanıcısı YOKKEN çıktıda "KULLANICI: web_html" satırı basılıyordu ve
# 'Toplam: N domain' sayacı bunu içeriyordu — aynı sunucuda AYNI ANDA
# 'security audit' bu dizini HİÇ görmüyordu (iki komut aynı soruya farklı
# cevap veriyordu). Artık TEK sözleşme: 'list_all_domains()' (kapı:
# validate_domain + ('.credentials' VAR OLMASI VEYA 'web_<sname>' sistem
# kullanıcısının VARLIĞI) — üç tüketici (list/audit/repair --all) AYNI
# kümeyi görür.
#
# GÜVENLİK DENETİMİ EKİ (MADDE 1 — designwestgate.art HOST bulgusu): ikinci
# kapı eklendiğinden beri bu tablo artık '.credentials'ı OLMAYAN ama GERÇEK
# (web kullanıcısı var) domainleri de gösterebilir — bu durumda PHP sütunu
# 'bilinmiyor' basar (bkz. _domain_row başlık yorumu, uydurma değer YOK) ve
# aşağıda AYRI bir dipnotla operatöre '.credentials' eksikliğinin onarılması
# gerektiği AÇIKÇA söylenir (sessizce geçilmez).
_domain_list() {
    echo ""
    echo -e "  ${BOLD}Kayıtlı Domain'ler${NC}"
    divider
    printf "  ${DIM}%-30s %-8s %-15s %-6s %-8s${NC}\n" "DOMAIN" "PHP" "KULLANICI" "SSL" "CHROOT"
    divider

    local count=0
    local -a missing_creds=()
    local domain dir row php_ver user ssl chroot
    while IFS= read -r domain; do
        [[ -n "$domain" ]] || continue
        dir="${WEB_ROOT}/${domain}/"
        row=$(_domain_row "$dir")
        IFS='|' read -r domain php_ver user ssl chroot <<< "$row"
        printf "  %-30s %-8s %-15s %-6s %-8s\n" "$domain" "$php_ver" "$user" "$ssl" "$chroot"
        count=$((count + 1))
        [[ -f "${dir}.credentials" ]] || missing_creds+=("$domain")
    done < <(list_all_domains)

    divider
    echo "  Toplam: ${count} domain"

    # KARAR (görev talebi — WEB_ROOT altında domain OLMAYAN dizinler ne
    # olacak): SESSİZCE gizlemiyoruz AMA tabloya da HİÇBİR ZAMAN satır
    # olarak eklemiyoruz. Gerekçe: bu tür bir dizin için PHP/KULLANICI/SSL/
    # CHROOT üretmenin bir anlamı yok — '.credentials' yoksa bu değerler
    # tamamen UYDURULMUŞ olur (tam olarak bu görevin bulgusu — 'web_html'
    # diye bir kullanıcı YOKKEN öyle gösterilmesi) ve otomasyon 'domain
    # list' çıktısını ayrıştırıyorsa var olmayan bir domain üzerinde işlem
    # yapmaya kalkışabilir. Ama TAMAMEN sessiz kalmak da yanlış: operatör
    # '/var/www' altında gördüğü bir dizinin neden listede YOK olduğunu
    # merak eder (bu görevin bizzat kendisi böyle bir gözlemle başladı).
    # Orta yol: yönetilmeyen dizin SAYISI ayrı, açıkça etiketlenmiş bir
    # DİPNOT olarak gösterilir — ana tabloya KARIŞTIRILMAZ, sayaca DAHİL
    # EDİLMEZ. Sayım 'list_all_domains()'in iki-kapılı testini (validate_
    # domain + .credentials) TEKRAR YAZMADAN, WEB_ROOT altındaki TOPLAM
    # dizin sayısından yönetilen domain sayısını (yukarıdaki 'count')
    # ÇIKARARAK yapılır — böylece tek doğruluk kaynağı yine 'list_all_
    # domains()' kalır, burada yalnız bir fark alınır.
    local total_dirs=0 d
    for d in "${WEB_ROOT}"/*/; do
        [[ -d "$d" ]] || continue
        total_dirs=$((total_dirs + 1))
    done
    local unmanaged=$((total_dirs - count))
    if [[ "$unmanaged" -gt 0 ]]; then
        echo "  (${unmanaged} dizin listelenmedi: srvctl tarafından yönetilmiyor — ör. nginx'in varsayılan '/var/www/html' dizini. Ayrıntı için: ls ${WEB_ROOT})"
    fi

    # GÜVENLİK DENETİMİ EKİ (MADDE 1 — designwestgate.art HOST bulgusu): tabloda
    # görünen ama '.credentials'ı OLMAYAN domainler AYRICA raporlanır — bu,
    # yarım kalmış bir 'domain add' veya kaybolmuş/silinmiş bir '.credentials'
    # işaretidir ve sessizce geçilmemesi gereken bir onarım ihtiyacıdır (PHP
    # sütununda gösterilen 'bilinmiyor' bunun DOĞRUDAN sonucudur).
    if [[ "${#missing_creds[@]}" -gt 0 ]]; then
        warn "${#missing_creds[@]} domain '.credentials' dosyasına SAHİP DEĞİL (PHP sütununda 'bilinmiyor' bu yüzden gösteriliyor) — yarım kalmış bir kurulum/kayıp dosya işareti olabilir: ${missing_creds[*]}"
        warn "  Onarım için: 'srvctl domain repair <domain>' (her biri için tek tek) veya 'srvctl domain repair --all'"
    fi
    echo ""
}

# ═══════════════════════════════════════════════
#  DOMAIN INFO
# ═══════════════════════════════════════════════
_domain_info() {
    # O8 DÜZELTMESİ (denetim DALGA 4): DB parolası artık VARSAYILAN olarak
    # GİZLENİR — yalnızca açık '--show-secrets' ile gösterilir. 'developer'
    # rolünün sudoers'ında 'srvctl domain info *' bulunduğundan (lib/user.sh)
    # eskiden HER developer HER domainin DB parolasını doğrudan okuyabiliyor,
    # çıktı terminal scrollback/CI logunda kalabiliyordu (_domain_add'deki
    # _DOMAIN_ADD_QUIET_SECRETS deseniyle birebir aynı gerekçe).
    local domain="" show_secrets=0
    local _a
    for _a in "$@"; do
        case "$_a" in
            --show-secrets) show_secrets=1 ;;
            -*) warn "Bilinmeyen seçenek: ${_a}" ;;
            *) domain="$_a" ;;
        esac
    done
    [[ -z "$domain" ]] && error "Domain belirtilmedi. Kullanım: srvctl domain info <domain> [--show-secrets]"
    domain_exists "$domain" || error "Domain bulunamadı: ${domain}"
    # Y1 (denetim 2026-09): sudoers 'domain info *' bu bayrağı da geçirir —
    # gerçek kapı burada. Sır yalnız admin'e (ya da doğrudan root'a).
    require_domain_grant "$domain"
    [[ "$show_secrets" == "1" ]] && require_role admin

    local sname
    sname=$(safe_name "$domain")
    local base="${WEB_ROOT}/${domain}"

    header "Domain Bilgisi: ${domain}"

    # Credentials
    if [[ -f "${base}/.credentials" ]]; then
        read_credentials "$domain"
        echo -e "  ${CYAN}Genel${NC}"
        echo "  Kullanıcı:      ${WEB_USER:-web_${sname}}"
        echo "  PHP versiyonu:  ${PHP_VERSION:-${DEFAULT_PHP_VERSION}}"
        echo "  Dizin:          ${base}"
        divider
        echo -e "  ${CYAN}Veritabanı${NC}"
        echo "  DB Name:        ${DB_NAME:-db_${sname}}"
        echo "  DB User:        ${DB_USER:-usr_${sname}}"
        if [[ "$show_secrets" == "1" ]]; then
            echo "  DB Pass:        ${DB_PASS:-[credentials dosyasından okunabilir]}"
        else
            echo "  DB Pass:        [gizli — '--show-secrets' ile göster ya da ${base}/.credentials dosyasından okuyun]"
        fi
        divider
        echo -e "  ${CYAN}Redis${NC}"
        echo "  Redis User:     ${REDIS_USER:-redis_${sname}}"
        echo "  Redis Prefix:   ${REDIS_PREFIX:-${sname}:}"
        # Scripting (EVAL/Lua) durumu YETENEK (sürüm) VE TALEP (--redis-queue)
        # birleşimiyle belirlenir (bkz. _domain_redis_queue_gate) — operatör
        # Horizon/Redis queue neden çalışmadığını (ya da çalıştığını)
        # buradan anlayabilir. 'kapalı' Redis <7'DEN OLABİLECEĞİ GİBİ (yetenek
        # yok) Redis 7+ olup '--redis-queue' hiç İSTENMEMİŞ olmasından da
        # (talep yok) kaynaklanabilir — meta bu ikisini AYIRT ETMEZ (yalnız
        # nihai durumu tutar), bu yüzden mesaj HER İKİ olasılığı da kapsar.
        local scripting_status
        scripting_status=$(_domain_read_redis_scripting_status "$domain")
        case "$scripting_status" in
            enabled)
                echo -e "  Redis Scripting: ${GREEN}✅ açık${NC} (Redis 7+ VE '--redis-queue' ile AÇIKÇA istendi — EVAL/Lua ACL kısıtına tabi, Laravel queue/Horizon çalışır)"
                ;;
            disabled)
                echo -e "  Redis Scripting: ${YELLOW}⚠️  kapalı${NC} (Laravel Redis kuyruk sürücüsü/Horizon ÇALIŞMAZ — Redis <7 ise hiçbir zaman açılamaz; Redis 7+ ise 'srvctl domain add ... --redis-queue' ile açıkça istenmeliydi; QUEUE_CONNECTION=database kullanın)"
                ;;
            *)
                echo -e "  Redis Scripting: ${YELLOW}⚠️  bilinmiyor${NC} (henüz belirlenmedi — 'srvctl domain repair ${domain}' çalıştırın)"
                ;;
        esac
        # Kanal (pub/sub) izolasyon durumu — operatör komşu kiracıların
        # pub/sub kanallarını neden görebildiğini (ya da göremediğini)
        # buradan anlayabilir (bkz. core.sh:_redis_channel_isolation_mode).
        local channel_status
        channel_status=$(_domain_read_redis_channel_status "$domain")
        case "$channel_status" in
            supported)
                echo -e "  Redis Kanal İzolasyonu: ${GREEN}✅ açık${NC} (Redis 6.2+ — yalnız ${sname}:* kanalları)"
                ;;
            unsupported)
                echo -e "  Redis Kanal İzolasyonu: ${YELLOW}⚠️  yok${NC} (Redis <6.2 — pub/sub kanalları ACL ile kısıtlanamıyor, kiracılar birbirinin kanallarını görebilir; Redis 6.2+ ya da domain başına ayrı Redis instance gerekir)"
                ;;
            *)
                echo -e "  Redis Kanal İzolasyonu: ${YELLOW}⚠️  bilinmiyor${NC} (henüz belirlenmedi — 'srvctl domain repair ${domain}' çalıştırın)"
                ;;
        esac
    else
        warn "Credentials dosyası bulunamadı: ${base}/.credentials"
    fi

    divider

    # Disk kullanımı
    echo -e "  ${CYAN}Kaynaklar${NC}"
    local disk
    disk=$(du -sh "${base}" 2>/dev/null | awk '{print $1}')
    echo "  Disk kullanımı: ${disk}"

    # DB boyutu
    local db_size
    db_size=$(mysql -N -e "SELECT ROUND(SUM(data_length + index_length) / 1024 / 1024, 2) FROM information_schema.tables WHERE table_schema = 'db_${sname}';" 2>/dev/null)
    echo "  DB boyutu:      ${db_size:-0} MB"

    divider

    # Güvenlik durumu
    echo -e "  ${CYAN}Güvenlik Durumu${NC}"

    local php_ver="${PHP_VERSION:-${DEFAULT_PHP_VERSION}}"

    # PHP-FPM pool — izole unit varsa oradan oku, yoksa paylaşılan pool.d'ye
    # düş (bkz. _domain_row başlık yorumu — aynı sistematik denetim bulgusu:
    # izole domainler yalnız pool.d kontrolüyle yanlışlıkla "pool yok" görünürdü).
    local pool_conf="${SRVCTL_FPM_DIR:-/etc/srvctl/fpm}/${sname}.conf"
    local pool_kind="izole unit"
    if [[ ! -f "$pool_conf" ]]; then
        pool_conf="${SRVCTL_PHP_POOL_DIR:-/etc/php/${php_ver}/fpm/pool.d}/${sname}.conf"
        pool_kind="paylaşılan"
    fi
    local pool_status="${RED}❌ Yok${NC}"
    if [[ -f "$pool_conf" ]]; then
        if grep -q "chroot" "$pool_conf" 2>/dev/null; then
            pool_status="${GREEN}✅ Aktif (chroot, ${pool_kind})${NC}"
        else
            pool_status="${YELLOW}⚠️  Aktif (chroot yok, ${pool_kind})${NC}"
        fi
    fi
    echo -e "  PHP-FPM Pool:   ${pool_status}"

    # AppArmor
    local aa_status="${RED}❌ Yok${NC}"
    if _domain_aa_profile_loaded "srvctl-${sname}"; then
        aa_status="${GREEN}✅ Enforce${NC}"
    fi
    echo -e "  AppArmor:       ${aa_status}"

    # SSL
    local ssl_status="${RED}❌ Yok${NC}"
    if [[ -f "/etc/letsencrypt/live/${domain}/fullchain.pem" ]]; then
        local expiry
        expiry=$(openssl x509 -enddate -noout \
            -in "/etc/letsencrypt/live/${domain}/fullchain.pem" 2>/dev/null | cut -d= -f2)
        ssl_status="${GREEN}✅ Aktif (bitiş: ${expiry})${NC}"
    fi
    echo -e "  SSL:            ${ssl_status}"

    # Nginx
    local nginx_status="${RED}❌ Yok${NC}"
    [[ -f "/etc/nginx/sites-enabled/${domain}.conf" ]] && \
        nginx_status="${GREEN}✅ Aktif${NC}"
    echo -e "  Nginx:          ${nginx_status}"

    # Dosya izinleri
    local perm
    perm=$(stat -c %a "${base}" 2>/dev/null)
    local perm_status="${RED}❌ ${perm}${NC}"
    [[ "$perm" == "750" ]] && perm_status="${GREEN}✅ 750${NC}"
    echo -e "  Dosya izinleri: ${perm_status}"

    echo ""
}
# ═══════════════════════════════════════════════════════════════
#  domain.sh — EK BLOK (Faz 1 cgroups/seccomp helpers + Faz 2 ops)
#
#  Bu blok mevcut lib/domain.sh dosyanızın SONUNA eklenir.
#  cmd_domain() dispatcher'ı bu fonksiyonları zaten çağırıyor.
#  _domain_add içine 2 satırlık çağrı eklemeniz gerekir (bkz. INTEGRATION.md).
# ═══════════════════════════════════════════════════════════════

# ───────────────────────────────────────────────────────────────
#  ARTIK SABİT DEĞİL — profil tabanlı (GÖREV 2, kapasite planlama).
#  TEK türetme kaynağı lib/core.sh:resource_profile_load'dur (conf/
#  resource-profiles.conf sözleşmesi: profil:pm_mode:max_children:
#  memory_limit_mb:tasks_max). Burada BAĞIMSIZ bir sabit/formül YOKTUR —
#  eskiden "4096M 4608M 512M 200" hardcoded'dı ve pool.conf.tpl'nin
#  hardcoded pm.max_children=16/memory_limit=256M değerleriyle ELLE
#  senkronize tutuluyordu (bugünkü drift'in kök nedeni tam olarak buydu).
#  Argüman: kaynak profili adı (ör. "ecommerce"); verilmezse/boşsa/tanınmaz
#  ise resource_profile_load kendi içinde 'standard'a düşer.
#  Çıktı: "MEM_HIGH MEM_MAX MEM_SWAP_MAX TASKS_MAX" (M sonekli, sabit sıra —
#  eski çağıranlarla (_apply_cgroups_slice/_domain_resources) AYNI sözleşme).
# ───────────────────────────────────────────────────────────────
_domain_cgroups_defaults() {
    local profile="${1:-standard}"
    resource_profile_load "$profile"
    echo "${RES_MEMORY_HIGH} ${RES_MEMORY_MAX} ${RES_MEMORY_SWAP} ${RES_TASKS_MAX}"
}

# ───────────────────────────────────────────────────────────────
#  Helper: Per-domain cgroups v2 slice oluştur (Faz 1)
#  systemd "srvctl-<sname>.slice" otomatik olarak srvctl.slice altına girer.
#  3. argüman (profile) OPSİYONELDİR — verilmezse 'standard' (geriye uyumlu
#  varsayılan; mevcut 2-argümanlı çağıranların davranışı değişmez).
# ───────────────────────────────────────────────────────────────
_apply_cgroups_slice() {
    local domain="$1" sname="$2" profile="${3:-standard}"
    # SRVCTL_SYSTEMD_DIR test-seam'i (CLAUDE.md Faz 2 konvansiyonu). Yol
    # eskiden HARDCODED'dı: komşu render fonksiyonları (_domain_render_fpm_unit,
    # _domain_resources) seam'i zaten onurlandırdığı için bu tek fonksiyon
    # macOS/CI'da test edilemiyordu — ve aşağıdaki '2>/dev/null' yüzünden
    # yazamadığında SESSİZCE "başarılı" görünüyordu.
    local slice_file="${SRVCTL_SYSTEMD_DIR:-/etc/systemd/system}/srvctl-${sname}.slice"
    local mem_high mem_max mem_swap tasks_max
    read -r mem_high mem_max mem_swap tasks_max <<< "$(_domain_cgroups_defaults "$profile")"

    # Template varsa kullan, yoksa güvenli varsayılanlarla üret.
    if [[ -f "${SRVCTL_TEMPLATES}/cgroups/domain.slice.tpl" ]]; then
        render_template "${SRVCTL_TEMPLATES}/cgroups/domain.slice.tpl" \
            "DOMAIN=${domain}" \
            "CPU_QUOTA=100%" \
            "MEMORY_MAX=${mem_max}" \
            "MEMORY_HIGH=${mem_high}" \
            "MEMORY_SWAP_MAX=${mem_swap}" \
            "IO_READ_MAX=" \
            "IO_WRITE_MAX=" \
            "IO_WEIGHT=100" \
            "TASKS_MAX=${tasks_max}" \
            > "${slice_file}.tmp" 2>/dev/null
        # Geçersiz/boş IO satırlarını temizle (device gerektirir)
        grep -vE 'IO(Read|Write)BandwidthMax=\s*$' "${slice_file}.tmp" > "${slice_file}" 2>/dev/null
        rm -f "${slice_file}.tmp"
    else
        cat > "${slice_file}" << SLICE
[Unit]
Description=srvctl resource slice for ${domain}
[Slice]
CPUWeight=100
CPUQuota=100%
MemoryHigh=${mem_high}
MemoryMax=${mem_max}
MemorySwapMax=${mem_swap}
TasksMax=${tasks_max}
IOWeight=100
SLICE
    fi

    systemctl daemon-reload 2>/dev/null || true
    systemctl start "srvctl-${sname}.slice" 2>/dev/null || true
}

# ───────────────────────────────────────────────────────────────
#  Helper: PHP-FPM servisine seccomp benzeri syscall kısıtı (Faz 1)
#  systemd SystemCallFilter ile tehlikeli syscall'ları engeller.
#  Sistem geneli (php-fpm tek master) — sadece ilk kez/uygulanmamışsa
#  servisi yeniden başlatır (idempotent).
# ───────────────────────────────────────────────────────────────
_apply_seccomp_hardening() {
    local php_version="$1"
    local dropin_dir="/etc/systemd/system/php${php_version}-fpm.service.d"
    local dropin="${dropin_dir}/10-srvctl-seccomp.conf"

    # seccomp JSON'daki deny listesinden türetildi (clone3 hariç — glibc kırılmasın)
    local deny="kexec_load kexec_file_load reboot swapon swapoff mount umount2 pivot_root init_module finit_module delete_module create_module query_module unshare setns userfaultfd perf_event_open bpf add_key request_key keyctl ptrace process_vm_readv process_vm_writev kcmp lookup_dcookie io_uring_setup io_uring_enter io_uring_register"

    mkdir -p "$dropin_dir"
    local new_content
    new_content="[Service]
SystemCallFilter=~${deny}
SystemCallArchitectures=native
NoNewPrivileges=true
RestrictSUIDSGID=true
ProtectKernelModules=true
ProtectKernelTunables=true"

    # Sadece değişiklik varsa yaz + restart (her domain add'de restart etme)
    if [[ ! -f "$dropin" ]] || [[ "$(cat "$dropin")" != "$new_content" ]]; then
        echo "$new_content" > "$dropin"
        systemctl daemon-reload 2>/dev/null || true
        systemctl restart "php${php_version}-fpm" 2>/dev/null || \
            warn "php${php_version}-fpm yeniden başlatılamadı (seccomp drop-in)"
    fi
}

# ═══════════════════════════════════════════════════════════════
#  Faz 2 — OPERASYONEL KOMUTLAR
# ═══════════════════════════════════════════════════════════════

# ───────────────────────────────────────────────────────────────
#  domain clone <kaynak> <hedef> [--skip-custom-d]
# ───────────────────────────────────────────────────────────────

# Kaynak alanın shared/, public_html/, private/ ağaçlarında adı .env ya da .env.* olan her giriş düz dosya
# değilse (bağ, dizin, FIFO...) ya da ağaç taranamazsa 1 (rsync -a bağı olduğu gibi taşırdı).
_domain_clone_src_env_check() {
    local src_base="$1" root bad
    for root in shared public_html private; do
        [[ -e "${src_base}/${root}" || -L "${src_base}/${root}" ]] || continue
        if [[ -L "${src_base}/${root}" ]]; then
            security_event "KLON REDDEDİLDİ: '${src_base}/${root}' sembolik bağ"
            return 2
        fi
        bad=$(find "${src_base}/${root}" -xdev \( -name .env -o -name '.env.*' \) ! -type f -print) \
            || { security_event "KLON REDDEDİLDİ: '${src_base}/${root}' taranamadı"; return 1; }
        if [[ -n "$bad" ]]; then
            security_event "KLON REDDEDİLDİ: '${bad%%$'\n'*}' sembolik bağ ya da düz dosya değil"
            [[ -L "${bad%%$'\n'*}" ]] && return 2
            return 1
        fi
    done
}

# Kaynak alanın '.credentials' gizli DEĞERLERİNİ (boş olanlar hariç) satır satır stdout'a yazar; çağıran $(...) ile
# yakalar, argv/log/çıktıya basılmaz. Sahiplik kapısı read_credentials'ta (tamper -> çıkış).
# Anahtar listesi _DOMAIN_CRED_SECRET_KEYS (şablonla uyumu bir test kilitler).
_domain_clone_src_secrets() {
    local k v
    read_credentials "$1"
    for k in "${_DOMAIN_CRED_SECRET_KEYS[@]}"; do local "$k="; done
    read_kv_file "${WEB_ROOT}/${1}/.credentials" "${_DOMAIN_CRED_SECRET_KEYS[@]}"
    for k in "${_DOMAIN_CRED_SECRET_KEYS[@]}"; do
        v="${!k}"
        if [[ -n "$v" ]]; then printf '%s\n' "$v"; fi
    done
    return 0
}

# Framework'ün yeniden üretilebilir önbellekleri: klonda taramadan ve kopyadan (rsync --exclude) hariç.
# Desenler rsync'in uç-eşleşmesidir; _domain_clone_cache_path aynı kümeyi mutlak yol için sınar.
_DOMAIN_CLONE_CACHE_EXCLUDES=('bootstrap/cache/*.php' 'writable/cache/*' 'var/cache/*')
_domain_clone_cache_path() {
    case "$1" in
        */writable/cache/*|*/var/cache/*) return 0 ;;
        */bootstrap/cache/*.php) [[ "${1%/*}" == */bootstrap/cache ]] ;;
        *) return 1 ;;
    esac
}

# Kaynağın public_html/private/shared ağaçlarında '.credentials' gizli değerlerini (sabit dize) arar; KAYNAK web kullanıcısı
# kimliğiyle (kök bağ izlemez). Değerler ortamla geçer, grep'e '-f /dev/fd/N' ile verilir: argv'de değer yok.
# '.env'/'.env.*' (klonda temizlenir), önbellekler ve kopyalanmayan shared/.redis-ws hariç.
# 0 = temiz, 1 = eşleşme (yalnız DOSYA YOLLARI uyarı olarak basılır, değer asla), 2 = taranamadı.
_domain_clone_src_secret_scan() {
    local src_base="$1" web_user="$2" secrets="$3" out f
    local -a hits=()
    [[ -n "$secrets" ]] || return 0
    command -v runuser >/dev/null 2>&1 \
        || { warn "runuser bulunamadı (util-linux) — kaynak ağaç taranamadı"; return 2; }
    # shellcheck disable=SC2016  # betik METNİ kaynak web kullanıcısının kabuğunda genişler
    out=$(SRVCTL_CS_SEC="$secrets" runuser -u "$web_user" -- bash -c '
        for r in "$@"; do
            [[ -d "$r" && ! -L "$r" ]] || continue
            grep -rlF -f <(printf "%s\n" "$SRVCTL_CS_SEC") --exclude=.env --exclude=".env.*" -- "$r"
            (( $? <= 1 )) || exit 3
        done
    ' _ "${src_base}/public_html" "${src_base}/private" "${src_base}/shared") || return 2
    while IFS= read -r f; do
        [[ -n "$f" ]] || continue
        _domain_clone_cache_path "$f" && continue
        [[ "$f" == "${src_base}/shared/"* && "${f}/" == */.redis-ws/* ]] && continue
        hits+=("$f")
    done <<< "$out"
    (( ${#hits[@]} )) || return 0
    for f in "${hits[@]:0:20}"; do warn "  gizli değer içeren dosya: $(printf '%q' "$f")"; done
    (( ${#hits[@]} <= 20 )) || warn "  ... ve $(( ${#hits[@]} - 20 )) dosya daha"
    return 1
}

# Hedef .env'i hedef web kullanıcısı kimliğiyle düzenler: kök, kiracının yazabildiği dizinde dosya açmaz/izlemez.
# Kaynağın kimlikleri hedefte kalmaz: board.ws.*, cache.redis.*, REDIS_PASSWORD/URL/USERNAME ve 'auth[' içeren
# her satır (session.savePath yorumu dahil) silinir; '#', '//' ya da ';' ile yoruma alınmış kimlik/önek satırları
# da silinir; cache.prefix/REDIS_PREFIX hedef önekine, database.default.(database|username|password),
# DB_*, DATABASE_URL hedefin DB kimliğine çekilir; database.default.DSN, diğer TÜM database.<grup>.(hostname|
# database|username|password|DSN) ve DB_URL silinir; CI4'ün alt çizgili biçimi database_<grup>_<anahtar> noktalı
# biçimle aynı işlenir; kaynak alan adı hedefle değişir. Ek olarak (anahtar
# dönüşümlerinden SONRA) kaynağın '.credentials' gizli değerlerinden birini içeren her kalan satır silinir.
# Dizin yoksa 0; bağ/dizin-olmayan yol, runuser yok ya da düzenleme başarısızsa uyarı + 1. DB parolası ve gizli
# değerler argv'ye değil ortama konur.
# Anahtar eşleşmeleri büyük/küçük harfe duyarsızdır (nocasematch).
# Argümanlar: dizin web_user kaynak_alan hedef_alan hedef_önek db_adı db_kullanıcı db_parola [gizli_değerler(satır satır)]
# Web kullanıcısı kimliğiyle dizinin altındaki (-xdev, bağ izlenmez) tüm .env ve .env.* dosyaları düzenlenir; bunlardan biri
# düz dosya değilse hiçbiri düzenlenmeden 1 döner.
_domain_clone_env_edit() {
    local envf="$1" web_user="$2" src="$3" dst="$4" prefix="$5" db_name="$6" db_user="$7" db_pass="$8" rc=0
    [[ -e "$envf" || -L "$envf" ]] || return 0
    if [[ -L "$envf" || ! -d "$envf" ]]; then
        security_event "KLON .env REDDEDİLDİ: '${envf}' sembolik bağ ya da dizin değil — düzenlenmedi"
        return 1
    fi
    command -v runuser >/dev/null 2>&1 \
        || { warn "runuser bulunamadı (util-linux) — klon .env düzenlenemedi: ${envf}"; return 1; }
    # shellcheck disable=SC2016  # betik METNİ web kullanıcısının kabuğunda genişler
    SRVCTL_CE_DBN="$db_name" SRVCTL_CE_DBU="$db_user" SRVCTL_CE_DBP="$db_pass" SRVCTL_CE_SEC="${9:-}" \
    runuser -u "$web_user" -- bash -c '
        umask 077
        shopt -s nocasematch
        f=$1; src=$2; dst=$3; pre=$4
        dbn=${SRVCTL_CE_DBN:-}; dbu=${SRVCTL_CE_DBU:-}; dbp=${SRVCTL_CE_DBP:-}
        [[ -n "$dbn" && -n "$dbu" && -n "$dbp" ]] || exit 1
        sq=$(printf "\047")
        pfx="([[:space:]]|#|;|//)*"
        kdel="^${pfx}(export[[:space:]]+)?(board\.ws\.|cache\.redis\.|REDIS_(PASSWORD|URL|USERNAME)[[:space:]]*=|DB_URL[[:space:]]*=)"
        kdbg="^${pfx}(export[[:space:]]+)?database\.([^.[:space:]=]+)\.(hostname|database|username|password|DSN)[[:space:]]*="
        kdbu="^${pfx}(export[[:space:]]+)?database_([^[:space:]=]+)_(hostname|database|username|password|DSN)[[:space:]]*="
        kcm="^[[:space:]]*(#|;|//)${pfx}(export[[:space:]]+)?(cache\.prefix|REDIS_PREFIX|database[._]default[._](database|username|password)|DB_(DATABASE|USERNAME|PASSWORD)|DATABASE_URL)[[:space:]]*="
        kpre="^([[:space:]]*cache\.prefix[[:space:]]*=).*"
        rpre="^([[:space:]]*(export[[:space:]]+)?REDIS_PREFIX[[:space:]]*=).*"
        kdb="^([[:space:]]*database[._]default[._](database|username|password)[[:space:]]*=[[:space:]]*).*"
        ldb="^([[:space:]]*(export[[:space:]]+)?DB_(DATABASE|USERNAME|PASSWORD)[[:space:]]*=).*"
        udb="^([[:space:]]*(export[[:space:]]+)?DATABASE_URL[[:space:]]*=)"
        qre="[?]([^\"${sq}]*)"
        secs=()
        while IFS= read -r sv; do [[ -n "$sv" ]] && secs+=("$sv"); done <<< "${SRVCTL_CE_SEC:-}"
        ed() {
            t=$(mktemp "$1.XXXXXX") || exit 1
            chmod "$(stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1")" "$t" || exit 1
            while IFS= read -r l || [[ -n "$l" ]]; do
                l="${l//"$src"/$dst}"
                [[ "$l" == *"auth["* ]] && continue
                [[ "$l" =~ $kdel || "$l" =~ $kcm ]] && continue
                if [[ "$l" =~ $kdbg || "$l" =~ $kdbu ]]; then
                    g="${BASH_REMATCH[3]}"; kk="${BASH_REMATCH[4]}"
                    [[ "$g" == default && "$kk" != DSN ]] || continue
                fi
                if [[ "$l" =~ $kpre ]]; then
                    l="${BASH_REMATCH[1]} ${pre}"
                elif [[ "$l" =~ $rpre ]]; then
                    l="${BASH_REMATCH[1]}${pre}"
                elif [[ "$l" =~ $kdb ]]; then
                    case "${BASH_REMATCH[2]}" in
                        database) l="${BASH_REMATCH[1]}${dbn}" ;;
                        username) l="${BASH_REMATCH[1]}${dbu}" ;;
                        *)        l="${BASH_REMATCH[1]}${dbp}" ;;
                    esac
                elif [[ "$l" =~ $ldb ]]; then
                    case "${BASH_REMATCH[3]}" in
                        DATABASE) l="${BASH_REMATCH[1]}${dbn}" ;;
                        USERNAME) l="${BASH_REMATCH[1]}${dbu}" ;;
                        *)        l="${BASH_REMATCH[1]}${dbp}" ;;
                    esac
                elif [[ "$l" =~ $udb ]]; then
                    h="${BASH_REMATCH[1]}"; q="serverVersion=8.0.32&charset=utf8mb4"
                    [[ "$l" =~ $qre ]] && q="${BASH_REMATCH[1]}"
                    l="${h}\"mysql://${dbu}:${dbp}@127.0.0.1:3306/${dbn}?${q}\""
                fi
                for sv in ${secs[@]+"${secs[@]}"}; do
                    [[ "$l" == *"$sv"* ]] && continue 2
                done
                printf "%s\n" "$l"
            done < "$1" > "$t" && mv -f -- "$t" "$1" || { rm -f -- "$t"; exit 1; }
        }
        lst=$(mktemp) || exit 1
        trap "rm -f -- \"\$lst\"" EXIT
        find "$f" -xdev \( -name .env -o -name ".env.*" \) ! -type f -print > "$lst" || exit 1
        [[ -s "$lst" ]] && exit 3
        find "$f" -xdev \( -name .env -o -name ".env.*" \) -type f -print0 > "$lst" || exit 1
        while IFS= read -r -d "" p; do ed "$p"; done < "$lst"
    ' _ "$envf" "$src" "$dst" "$prefix" || rc=$?
    (( rc == 0 )) && return 0
    (( rc == 3 )) && security_event "KLON .env REDDEDİLDİ: '${envf}' altında .env/.env.* bağ ya da düz dosya değil — düzenlenmedi"
    warn "Klon .env düzenlemesi başarısız: ${envf}"
    return 1
}

_domain_clone() {
    local src="" dst="" skip_custom_d=0 arg
    for arg in "$@"; do
        case "$arg" in
            --skip-custom-d) skip_custom_d=1 ;;
            -*)              error "Bilinmeyen seçenek: ${arg} (kullanım: srvctl domain clone <kaynak> <hedef> [--skip-custom-d])" ;;
            *)               if [[ -z "$src" ]]; then src="$arg"; elif [[ -z "$dst" ]]; then dst="$arg"; else error "Fazla argüman: ${arg}"; fi ;;
        esac
    done
    [[ -z "$src" || -z "$dst" ]] && error "Kullanım: srvctl domain clone <kaynak> <hedef> [--skip-custom-d]"
    domain_exists "$src" || error "Kaynak domain bulunamadı: ${src}"
    domain_exists "$dst" && error "Hedef domain zaten mevcut: ${dst}"

    local src_base="${WEB_ROOT}/${src}"
    # Kök, kiracının yazabildiği alan dizininde '.credentials' okumaz (bağ izlenirdi): önce harden-fs.
    _dir_root_only "$src_base" \
        || security_error "Klon reddedildi: '${src}' alan dizini kök sahipli/grup-diğer yazılamaz değil. Ne yapmalı: önce 'srvctl security harden-fs ${src} --apply', sonra klonlayın."
    local chk_rc=0
    _domain_clone_src_env_check "$src_base" || chk_rc=$?
    case "$chk_rc" in
        0) ;;
        2) error "Klon reddedildi: '${src}' deploy edilmiş bir alan — deploy düzeninde 'public_html' ve '.env' dosyaları sembolik bağdır ve srvctl kökü bağları izlemediği için klonlanamaz. Ne yapmalı: yeni alanı 'srvctl domain add <yeni-alan>' ile açın, depoyu oraya 'srvctl deploy' ile yayınlayın." ;;
        *) error "Klon reddedildi: kaynak .env düz dosya değil ya da taranamadı (ayrıntı yukarıda)" ;;
    esac
    local src_sname; src_sname=$(safe_name "$src")
    local dst_sname; dst_sname=$(safe_name "$dst")

    # Kimlikleri dosyaya güvenmeden safe_name'den türet; PHP'yi doğrula
    local src_php; src_php=$(_derive_php "$src" "${DEFAULT_PHP_VERSION}")
    local src_db="db_${src_sname}"
    local src_secrets
    src_secrets=$(_domain_clone_src_secrets "$src") \
        || error "Klon reddedildi: '${src}' .credentials gizli değerleri okunamadı — kaynağın kimlikleri hedefte temizlenemeyeceği için devam edilmez"
    # Hedefte HİÇBİR şey oluşmadan önce: gizli değer .env ve önbellek dışında bir dosyada duruyorsa klon yok.
    local scan_rc=0
    _domain_clone_src_secret_scan "$src_base" "web_${src_sname}" "$src_secrets" || scan_rc=$?
    case "$scan_rc" in
        0) ;;
        1) security_event "KLON REDDEDİLDİ: ${src} kaynağının .credentials gizli değerleri .env dışındaki dosyalarda geçiyor (yollar yukarıda)"
           error "Klon reddedildi: yukarıda yolu yazılı dosyalarda '${src}' alanının gizli değerleri var; kopyalanırsa hedefte kalır. Ne yapmalı: gizli değeri o dosyadan çıkarıp '.env' dosyasına taşıyın (kod .env'den okusun) ya da dosya bir önbellekse silin, sonra yeniden klonlayın." ;;
        *) error "Klon reddedildi: kaynak ağaç gizli değerler için taranamadı (ayrıntı yukarıda)" ;;
    esac

    # Yapılandırma override'ları taranamaz/reddedilirse HİÇBİR şey oluşturulmadan dur
    # (yarım hedef domain bırakma).
    _domain_clone_conf_scan "$src" "$dst" "" "$skip_custom_d" \
        || error "Klon durduruldu: kaynağın override dosyaları taramadan geçemedi (yukarıya bakın)"

    header "Domain Klonlama: ${src} → ${dst}"

    step "1/4" "Hedef domain oluşturuluyor (tam güvenlik kurulumu)..."
    # Programatik çağrı: parolalar klon çıktısına (terminal scrollback/CI
    # logu/webhook logu) sızmasın diye _domain_add'in "Sonuç" bloğunda
    # gizlenir; gerçek parola yalnızca ${dst_base}/.credentials içinde
    # (root:600) kalır.
    _DOMAIN_ADD_QUIET_SECRETS=1 _domain_add "$dst" "--php=${src_php}"

    local dst_base="${WEB_ROOT}/${dst}"
    local dst_web_user="web_${dst_sname}"
    local dst_db="db_${dst_sname}"
    # Hedef DB kimliği .credentials'tan (kaynak .env'e değil); kaynak .env kopyalanmadan ÖNCE okunur.
    read_credentials "$dst"
    local dst_db_user="$DB_USER" dst_db_pass="$DB_PASS"
    [[ -n "$dst_db_user" && -n "$dst_db_pass" ]] \
        || error "Hedef DB kimliği .credentials'ta yok: ${dst} — klon durduruldu (kaynak .env kopyalanmadı)"

    # Per-domain conf override'larını klona taşı — klonun amacı kaynağın
    # DAVRANIŞINI taşımaktır; memory_limit/client_max_body_size gibi ayarlar
    # geride kalırsa klon "aynı site" olmaz. _domain_add iskeletleri zaten
    # oluşturdu; burada kaynağın gerçek içeriğiyle ÜZERİNE yazılıyor.
    _domain_clone_conf_files "$src" "$dst" "$skip_custom_d" \
        || error "Klon durduruldu: override dosyaları kopyalanmadı (hedef domain oluşturuldu — gerekirse: srvctl domain remove ${dst})"

    step "2/4" "Dosyalar kopyalanıyor..."
    local -a cache_ex=() cp_pat
    for cp_pat in "${_DOMAIN_CLONE_CACHE_EXCLUDES[@]}"; do cache_ex+=(--exclude "$cp_pat"); done
    if [[ -d "${src_base}/public_html" ]]; then
        rsync -a --delete --exclude 'releases/' --exclude '.credentials' --exclude '.deploy-repo' "${cache_ex[@]}" \
            "${src_base}/public_html/" "${dst_base}/public_html/" 2>/dev/null || true
    fi
    [[ -d "${src_base}/private" ]] && rsync -a "${cache_ex[@]}" "${src_base}/private/" "${dst_base}/private/" 2>/dev/null || true
    [[ -d "${src_base}/shared"  ]] && rsync -a --exclude '.redis-ws' "${cache_ex[@]}" "${src_base}/shared/"  "${dst_base}/shared/"  2>/dev/null || true
    chown -R "${dst_web_user}:${dst_web_user}" "${dst_base}/public_html" "${dst_base}/private" "${dst_base}/shared" 2>/dev/null || true
    success "Dosyalar kopyalandı"

    step "3/4" "Veritabanı kopyalanıyor (${src_db} → ${dst_db})..."
    if mysql -e "USE \`${src_db}\`" 2>/dev/null; then
        mysqldump --single-transaction --routines --triggers "${src_db}" 2>/dev/null \
            | mysql "${dst_db}" 2>/dev/null \
            && success "Veritabanı kopyalandı" || warn "DB kopyalanamadı"
    else
        warn "Kaynak DB bulunamadı: ${src_db} — atlanıyor"
    fi

    step "4/4" "Yapılandırma referansları güncelleniyor..."
    local env_failed=false envf
    for envf in "${dst_base}/shared" "${dst_base}/public_html" "${dst_base}/private"; do
        _domain_clone_env_edit "$envf" "$dst_web_user" "$src" "$dst" "${dst_sname}:" \
            "$dst_db" "$dst_db_user" "$dst_db_pass" "$src_secrets" || env_failed=true
    done
    if $env_failed; then
        warn "Klon .env düzenlemesi BAŞARISIZ — kaynağın kimliği hedefte kalmış olabilir: ${dst_base}"
        log_action "DOMAIN CLONE .env HATASI: ${src} -> ${dst}"
        return 1
    fi
    success "Tamamlandı"

    echo ""
    warn "Hedef DB kimliği .env'e yazıldı; Redis kimliği (REDIS_*/cache.redis.*) kaynaktan KALDIRILDI — ${dst_base}/.credentials dosyasından ekleyin."
    warn "APP anahtarı (APP_KEY/APP_SECRET/encryption.key) kaynakla AYNI taşındı. Klon başka bir müşteriye/sahibe aitse kaynak sitenin şifreli verileri ve imzaları bu anahtarla çözülebilir/taklit edilebilir — farklı sahipse anahtarı yenileyin ve şifreli verileri yeniden şifreleyin."
    log_action "DOMAIN CLONE: ${src} -> ${dst}"
    log_action "DOMAIN CLONE UYARI: APP anahtarı klonda aynen taşındı: ${src} -> ${dst}"
}

# ───────────────────────────────────────────────────────────────
#  domain suspend <domain>  — bakım modu (503 + maintenance.html)
# ───────────────────────────────────────────────────────────────
_domain_suspend() {
    local domain="$1"
    [[ -z "$domain" ]] && error "Kullanım: srvctl domain suspend <domain>"
    domain_exists "$domain" || error "Domain bulunamadı: ${domain}"

    local base="${WEB_ROOT}/${domain}"
    _dir_root_only "$base" \
        || security_error "domain suspend REDDEDİLDİ (${domain}): alan dizini kök sahipli/grup-diğer yazılamaz değil — önce 'srvctl security harden-fs ${domain} --apply'"
    local vhost="/etc/nginx/sites-available/${domain}.conf"
    [[ -f "$vhost" ]] || error "Nginx vhost bulunamadı: ${vhost}"

    info "Bakım moduna alınıyor: ${domain}"

    # maintenance.html: public_html'i kiracı yazabildiğinden WEB KULLANICISI olarak
    # geçici dosya + rename (bkz. _domain_redis_ws_write_file); kök bu yola yazmaz.
    if [[ -f "${SRVCTL_TEMPLATES}/nginx/maintenance.html" ]]; then
        command -v runuser >/dev/null 2>&1 \
            || error "runuser bulunamadı (util-linux) — maintenance.html yazılamadı"
        # shellcheck disable=SC2016  # betik METNİ web kullanıcısının kabuğunda genişler
        render_template "${SRVCTL_TEMPLATES}/nginx/maintenance.html" "DOMAIN=${domain}" \
            | runuser -u "web_$(safe_name "$domain")" -- bash -c \
                'umask 077; t=$(mktemp "$1.XXXXXX") || exit 1; cat > "$t" && chmod -- 0644 "$t" && mv -f -- "$t" "$1" || { rm -f -- "$t"; exit 1; }' \
                _ "${base}/public_html/maintenance.html" \
            || error "maintenance.html yazılamadı: ${base}/public_html/maintenance.html"
    fi

    # Bakım bloğunu vhost'a idempotent ekle (KARAR 2: atomik/portable
    # _sed_inplace — bkz. core.sh — çıplak GNU-only 'sed -i' yerine).
    if ! grep -q "srvctl-maintenance-block" "$vhost"; then
        _sed_inplace "$vhost" "/server_name ${domain}/a\\
    # srvctl-maintenance-block\\
    error_page 503 @srvctl_maintenance;\\
    location @srvctl_maintenance { root ${base}/public_html; rewrite ^ /maintenance.html break; }\\
    if (-f ${base}/.suspended) { return 503; }"
    fi

    touch "${base}/.suspended"
    nginx_test && systemctl reload nginx
    success "Domain bakım modunda: ${domain}"
    log_action "DOMAIN SUSPEND: ${domain}"
}

# ───────────────────────────────────────────────────────────────
#  domain unsuspend <domain>
# ───────────────────────────────────────────────────────────────
_domain_unsuspend() {
    local domain="$1"
    [[ -z "$domain" ]] && error "Kullanım: srvctl domain unsuspend <domain>"
    domain_exists "$domain" || error "Domain bulunamadı: ${domain}"
    local base="${WEB_ROOT}/${domain}"
    rm -f "${base}/.suspended"
    nginx_test && systemctl reload nginx
    success "Domain tekrar aktif: ${domain}"
    log_action "DOMAIN UNSUSPEND: ${domain}"
}

# ───────────────────────────────────────────────────────────────
#  domain php-switch <domain> <versiyon>
# ───────────────────────────────────────────────────────────────
_domain_php_switch() {
    local domain="$1" new_ver="$2"
    [[ -z "$domain" || -z "$new_ver" ]] && error "Kullanım: srvctl domain php-switch <domain> <versiyon>"
    assert_php_version "$new_ver" || error "Geçersiz PHP sürümü: ${new_ver} (beklenen biçim: 8.3)"
    domain_exists "$domain" || error "Domain bulunamadı: ${domain}"
    php_version_exists "$new_ver" || error "PHP ${new_ver} kurulu değil. Önce: apt install php${new_ver}-fpm"

    local sname; sname=$(safe_name "$domain")
    local base="${WEB_ROOT}/${domain}"
    local PHP_VERSION="${DEFAULT_PHP_VERSION}"
    read_credentials "$domain"
    local old_ver="${PHP_VERSION:-${DEFAULT_PHP_VERSION}}"
    # old_ver .credentials'tan geliyor (untrusted); sed/systemctl'e gitmeden doğrula.
    assert_php_version "$old_ver" || old_ver="${DEFAULT_PHP_VERSION}"
    [[ "$old_ver" == "$new_ver" ]] && { info "Domain zaten PHP ${new_ver} kullanıyor."; return; }

    # HOST BULGUSU (gerçek Laravel deploy'u, Ubuntu 22.04): bu fonksiyon
    # TAMAMEN paylaşılan havuz varsayımıyla yazılmıştı ve izole domainlerde
    # "Mevcut pool bulunamadı: /etc/php/8.3/fpm/pool.d/<sname>.conf" ile
    # ölüyordu. DOMAIN_ISOLATED_FPM=true (varsayılan) ile havuz artık
    # /etc/srvctl/fpm/<sname>.conf'ta ve PHP sürümü unit'in ExecStart'ında
    # gömülü — yani İZOLE BİR DOMAİNİN PHP SÜRÜMÜ HİÇ DEĞİŞTİRİLEMİYORDU.
    # (audit ve harden-fpm'de düzelttiğimiz "eski yola bakan kod" sınıfının
    #  üçüncü örneği.)
    local isolated_unit="srvctl-fpm-${sname}.service"
    local isolated_conf="${SRVCTL_FPM_DIR:-/etc/srvctl/fpm}/${sname}.conf"
    local is_isolated=false
    [[ -f "$isolated_conf" ]] && is_isolated=true

    local old_pool="/etc/php/${old_ver}/fpm/pool.d/${sname}.conf"
    local new_pool="/etc/php/${new_ver}/fpm/pool.d/${sname}.conf"
    if ! $is_isolated && [[ ! -f "$old_pool" ]]; then
        error "Mevcut pool bulunamadı: ${old_pool} (izole unit de yok: ${isolated_conf})"
    fi

    header "PHP Sürüm Değişimi: ${old_ver} → ${new_ver} (${domain})"
    $is_isolated && info "Domain izole FPM unit'inde (${isolated_unit}) — config+unit yeniden üretilecek"
    if $is_isolated; then
        _domain_fpm_precheck "$domain" "$new_ver" \
            || error "PHP ${new_ver} geçişi BAŞLATILMADI: yeni FPM yapılandırması doğrulanamadı — FPM'e DOKUNULMADI (${domain} php${old_ver}'te çalışıyor); yukarıdaki hatayı düzeltip tekrar deneyin"
    fi

    step "1/5" "Chroot kütüphaneleri (php${new_ver}-fpm)..."
    # PHP-FPM, Eklentiler (Extensions) ve Shared Libraries
    _apply_chroot_php_deps "${base}" "${new_ver}" \
        || error "Chroot kütüphane kopyası reddedildi: ${domain} — 'srvctl security harden-fs ${domain} --apply' sonrası tekrar deneyin"
    success "Chroot kütüphaneleri güncellendi"

    step "2/5" "PHP-FPM pool taşınıyor..."
    if $is_isolated; then
        # Unit'i durdur → config+unit'i YENİ sürümle yeniden render et →
        # fail-closed aktive et. _domain_render_fpm_unit hem
        # /etc/srvctl/fpm/<sname>.conf'u hem systemd unit'ini (ExecStart'taki
        # php-fpm<ver> dahil) üretir; socket adı pool.conf.tpl'den geldiği için
        # otomatik olarak php<new_ver>-fpm-<sname>.sock olur.
        systemctl stop "$isolated_unit" 2>/dev/null || true
        # AppArmor profilleri ÖNCE: socket/binary yolu sürüme bağlı, profil
        # yenilenmezse yeni unit socket'i bind edemez (Permission denied).
        _domain_render_apparmor_profiles "$domain" "$new_ver" \
            || warn "AppArmor profilleri php${new_ver} için enforce edilemedi"
        _domain_render_fpm_unit "$domain" "$new_ver"
        if _domain_activate_fpm_unit "$domain"; then
            success "İzole unit yeni sürümde: ${isolated_unit} (php${new_ver})"
        else
            # Geri al: profil + config + unit'i ESKİ sürümle yeniden üret.
            warn "Yeni sürümle başlatılamadı — ${old_ver} sürümüne GERİ DÖNÜLÜYOR"
            _domain_render_apparmor_profiles "$domain" "$old_ver" || true
            _domain_render_fpm_unit "$domain" "$old_ver"
            _domain_activate_fpm_unit "$domain" \
                || warn "Geri dönüş de başarısız — 'srvctl domain repair ${domain}' çalıştırın"
            error "PHP ${new_ver} geçişi başarısız: ${domain} (php${old_ver}'te bırakıldı)"
        fi
    else
        sed "s|php${old_ver}-fpm-${sname}.sock|php${new_ver}-fpm-${sname}.sock|g" "$old_pool" > "$new_pool"
        rm -f "$old_pool"
        systemctl reload "php${old_ver}-fpm" 2>/dev/null || true
        systemctl reload "php${new_ver}-fpm" 2>/dev/null || systemctl restart "php${new_ver}-fpm"
        success "Pool: php${new_ver}-fpm-${sname}"
    fi

    step "3/5" "Seccomp hardening (yeni sürüm)..."
    _apply_seccomp_hardening "$new_ver"
    success "Seccomp uygulandı"

    step "4/5" "Nginx fastcgi_pass güncelleniyor..."
    # KARAR 2: atomik/portable _sed_inplace (bkz. core.sh).
    _sed_inplace "/etc/nginx/sites-available/${domain}.conf" \
        "s|php${old_ver}-fpm-${sname}.sock|php${new_ver}-fpm-${sname}.sock|g"
    # fm-auth açıksa custom.d/<sname>/90-srvctl-fm-auth.conf bu alanın KENDİ
    # soketini taşır; eski havuz silindiği için güncellenmezse '/__fm_auth'
    # 502 verir ve her yükleme parçası 500 alır (status "AÇIK" derdi).
    if _domain_load_conf_lib; then
        local fm_rc=0
        _domconf_fm_auth_sock_sync "$domain" "$new_ver" || fm_rc=$?
        case "$fm_rc" in
            0)  ;;
            10) if [[ "${_DOMCONF_FM_SWITCH_CLOSED:-0}" == "1" ]]; then
                    warn "fm-auth alanı KAPATILDI (403 kökü): ${domain} — soket güncellenmedi; kayıt/disk 'açık' ya da tanınmayan bir durumdaydı. Yalnız açık 'srvctl domain fm-auth ${domain} on --script=…' açar"
                else
                    info "fm-auth soketi php${new_ver}'e çekildi"
                fi ;;
            *)  warn "fm-auth soketi güncellenemedi — 'srvctl domain repair ${domain}' çalıştırın" ;;
        esac
    else
        warn "domconf modülü yüklenemedi — fm-auth soketi güncellenmedi ('srvctl domain repair ${domain}')"
    fi
    nginx_test && systemctl reload nginx
    success "Nginx güncellendi"

    step "5/5" "Kayıt güncelleniyor..."
    # KARAR 2: .credentials SIR içerir — atomik yazım + mod/sahiplik (600
    # root:root) korunumu için _sed_inplace (çıplak 'sed -i' YERİNE).
    _sed_inplace "${base}/.credentials" "s|^PHP_VERSION=.*|PHP_VERSION=${new_ver}|"
    success "Domain artık PHP ${new_ver}"
    log_action "DOMAIN PHP-SWITCH: ${domain} (${old_ver} -> ${new_ver})"
}

# systemd bellek değeri: tamsayı + isteğe bağlı K/M/G/T soneki, ya da 'infinity'.
# (PREDİKAT: 0=geçerli 1=geçersiz; exit YOK — çağıran karar verir.)
_domain_valid_mem_value() {
    [[ "$1" == "infinity" ]] && return 0
    [[ "$1" =~ ^[0-9]+[KMGT]?$ ]]
}

# systemd bellek değerini MB tamsayısına çevirir (stdout).
# PREDİKAT: 0=çevrildi, 1=çevrilemez ('infinity' ve geçersiz biçim dahil).
#
# TUZAK: systemd'de SONEKSİZ değer BAYT'tır, MB DEĞİL — '_domain_valid_mem_value'
# soneksiz değere izin verdiği için burada da doğru yorumlanmalı, aksi halde
# 'MemoryMax=2048' (2 KB'lık bir limit) yanlışlıkla 2 GB sanılırdı.
# Taban 1M: aşağı yuvarlama 0 üretirse cgroup'a '0M' yazmak yerine 1M'ye çekilir.
_domain_mem_to_mb() {
    local num unit mb
    [[ "$1" =~ ^([0-9]+)([KMGT]?)$ ]] || return 1
    num="${BASH_REMATCH[1]}"; unit="${BASH_REMATCH[2]}"
    case "$unit" in
        "") mb=$(( num / 1048576 )) ;;
        K)  mb=$(( num / 1024 )) ;;
        M)  mb=$num ;;
        G)  mb=$(( num * 1024 )) ;;
        T)  mb=$(( num * 1048576 )) ;;
        *)  return 1 ;;
    esac
    (( mb >= 1 )) || mb=1
    printf '%s' "$mb"
}

# systemd CPUQuota değeri: tamsayı yüzde, sonunda '%' zorunlu (örn. 50%, 150%).
_domain_valid_cpu_value() {
    [[ "$1" =~ ^[0-9]+%$ ]]
}

# ───────────────────────────────────────────────────────────────
#  domain resources <domain> [--memory=512M] [--cpu=50%] [--io=100] [--show]
# ───────────────────────────────────────────────────────────────
_domain_resources() {
    local domain="$1"; shift || true
    [[ -z "$domain" ]] && error "Kullanım: srvctl domain resources <domain> [--memory=512M] [--cpu=50%] [--io=100] [--show]"
    domain_exists "$domain" || error "Domain bulunamadı: ${domain}"

    local sname; sname=$(safe_name "$domain")
    local slice="srvctl-${sname}.slice"
    # Komşu render fonksiyonlarıyla aynı test-seam'i kullan. Sabit host yolu
    # olduğunda fonksiyon root olmayan ortamda hiçbir şey yazmadan sessizce
    # "başarılı" dönüyordu — alan-koruma regresyonu test edilemez hale geliyordu.
    local slice_path="${SRVCTL_SYSTEMD_DIR:-/etc/systemd/system}/${slice}"
    local mem="" cpu="" io="" show=0 reset=0

    for arg in "$@"; do
        case "$arg" in
            --memory=*) mem="${arg#--memory=}" ;;
            --cpu=*)    cpu="${arg#--cpu=}" ;;
            --io=*)     io="${arg#--io=}" ;;
            --show)     show=1 ;;
            --reset)    reset=1 ;;
            *) warn "Bilinmeyen seçenek: ${arg}" ;;
        esac
    done

    if [[ "$show" == "1" ]]; then
        header "Kaynak Durumu: ${domain}"
        if systemctl show "$slice" >/dev/null 2>&1; then
            # MemoryHigh ve MemorySwapMax da GÖSTERİLİR: ikisi de sessiz OOM
            # kaynağıdır (High==Max → throttle aşaması atlanır; SwapMax=0 →
            # eşzamanlı ağır isteklerde kill). Yalnız MemoryMax'a bakan operatör
            # slice'ın sağlıklı olduğunu sanabilirdi.
            systemctl show "$slice" \
                -p MemoryMax -p MemoryHigh -p MemorySwapMax \
                -p CPUQuotaPerSecUSec -p TasksMax -p MemoryCurrent 2>/dev/null | sed 's/^/  /'
        else
            echo "  (Henüz kaynak limiti tanımlı değil)"
        fi
        echo ""
        return
    fi

    [[ -z "$mem$cpu$io" && "$reset" != "1" ]] && \
        error "En az bir limit verin: --memory=512M / --cpu=50% / --io=100 / --reset"

    # ─── Doğrulama — unit dosyasına yazılmadan ÖNCE ───
    # systemd'nin anlamadığı bir değer TÜM slice'ı reddedebilir (bkz.
    # .claude/ubuntu-compat.md: "bilinmeyen yönerge unit'i tamamen bozar") —
    # yani domain'in cgroups koruması sessizce düşer. Eskiden bu değerler
    # doğrulanmadan doğrudan unit dosyasına yazılıyordu.
    [[ -n "$mem" ]] && { _domain_valid_mem_value "$mem" || error "Geçersiz --memory değeri: ${mem} (örn. 512M, 1G, 50K, infinity)"; }
    [[ -n "$cpu" ]] && { _domain_valid_cpu_value "$cpu" || error "Geçersiz --cpu değeri: ${cpu} (örn. 50%, 150%)"; }
    [[ -n "$io"  ]] && { (validate_uint "$io" 10000 && [[ "$io" != "0" ]]) || error "Geçersiz --io değeri: ${io} (1-10000 arası tamsayı — IOWeight)"; }

    info "Kaynak limitleri uygulanıyor: ${domain}"

    # ─── Mevcut değerleri koru (drift düzeltmesi) ───
    # Eski davranış: slice dosyası SIFIRDAN heredoc ile yeniden yazılıyor ve
    # yalnız verilen bayraklar yazılıyordu → TasksMax/MemorySwapMax/CPUWeight/
    # IOWeight satırları SESSİZCE SİLİNİYORDU (kullanılabilirlik komutu
    # sertleştirmeyi geri alıyordu). Artık _apply_cgroups_slice ile AYNI
    # template render edilir; yalnız verilen bayraklar üzerine yazılır, geri
    # kalan anahtarlar mevcut dosyadan (yoksa _domain_cgroups_defaults'tan) korunur.
    # Varsayılan artık domain'in KENDİ kaynak profilinden (.srvctl-meta
    # RESOURCE_PROFILE) gelir — sabit değil (GÖREV 2).
    local resources_profile; resources_profile=$(_domain_read_resource_profile "$domain")
    local mem_high_def mem_max_def mem_swap_def tasks_def
    read -r mem_high_def mem_max_def mem_swap_def tasks_def <<< "$(_domain_cgroups_defaults "$resources_profile")"

    local cur_mem_max cur_mem_high cur_swap cur_tasks cur_cpu cur_io
    cur_mem_max=$(grep -m1  '^MemoryMax='      "$slice_path" 2>/dev/null | cut -d= -f2)
    cur_mem_high=$(grep -m1 '^MemoryHigh='     "$slice_path" 2>/dev/null | cut -d= -f2)
    cur_swap=$(grep -m1     '^MemorySwapMax=' "$slice_path" 2>/dev/null | cut -d= -f2)
    cur_tasks=$(grep -m1    '^TasksMax='      "$slice_path" 2>/dev/null | cut -d= -f2)
    cur_cpu=$(grep -m1      '^CPUQuota='      "$slice_path" 2>/dev/null | cut -d= -f2)
    cur_io=$(grep -m1       '^IOWeight='      "$slice_path" 2>/dev/null | cut -d= -f2)

    # ─── --reset: bellek üçlüsü + TasksMax'ı PROFİLE geri döndürür ───
    # Mevcut dosyayı otorite sayan alan-koruma mantığının kaçınılmaz yan etkisi
    # şuydu: eski bir sürümden kalma YANLIŞ bir değer (ör. MemorySwapMax=0)
    # sonsuza kadar "korunuyordu" — hiçbir komut onu profile geri getiremiyordu.
    # 'domain repair' bu tür bozuklukları artık raporluyor ve düzeltme yolu
    # olarak burayı gösteriyor.
    # CPUQuota ve IOWeight BİLİNÇLİ OLARAK sıfırlanmaz: ikisi de
    # conf/resource-profiles.conf'ta YOKTUR (profil sözleşmesi 5 alan:
    # pm_mode/max_children/memory_limit_mb/tasks_max), yani "profil değeri"
    # diye dönülecek bir kaynakları yok — operatör tercihi olarak korunurlar.
    # Aynı komutta verilen açık bayraklar (--memory/--cpu/--io) reset'in
    # ÜSTÜNE yazar; sıra bu yüzden önemlidir.
    if [[ "$reset" == "1" ]]; then
        cur_mem_high="$mem_high_def"
        cur_mem_max="$mem_max_def"
        cur_swap="$mem_swap_def"
        cur_tasks="$tasks_def"
        info "Kaynak limitleri '${resources_profile}' profiline döndürülüyor (CPU/IO korunur)"
    fi

    # ─── Manuel --memory override: High/Max AYRIMI KORUNUR ───
    # ESKİ DAVRANIŞ (BUG): Max ve High AYNI değere ayarlanıyor, MemorySwapMax ise
    # dosyadaki eski değeriyle bırakılıyordu. İkisi de sessiz bir OOM tuzağıydı:
    #  - MemoryHigh == MemoryMax olduğunda kernel'in throttle/reclaim AŞAMASI
    #    TAMAMEN ATLANIR. MemoryHigh "yavaşlat ve geri kazan" eşiği, MemoryMax
    #    "hard kill" eşiğidir; eşitlenirse süreç yavaşlamadan doğrudan OOM-kill
    #    yer. conf/resource-profiles.conf'un %12,5'lik payı tam bunun içindir ve
    #    profil yolunda uygulanıyordu — kullanılabilirlik komutu onu geri alıyordu.
    #  - MemorySwapMax dosyadan korunduğu için, eski sürümlerde '0' yazılmış bir
    #    slice'ta '0' SONSUZA KADAR kalıyordu. O dosyanın kendi yorumu
    #    (conf/resource-profiles.conf) MemorySwapMax=0 iken iki eşzamanlı ağır
    #    isteğin OOM-kill ürettiğini HOST'ta doğrulanmış olarak not ediyor.
    #
    # YENİ DAVRANIŞ: verilen değer TAVAN (MemoryMax) olarak KORUNUR — operatör
    # "512M'yi geçme" dediğinde tavanın sessizce 576M'ye çıkması sürpriz olurdu.
    # High ve Swap bu tavandan TÜRETİLİR (profil formülünün tersten uygulanması;
    # sonuç aynı oran: High ≈ Max×8/9, yani Max ≈ High×9/8 ve Swap = High/8).
    # 'infinity' özel değerdir: türetme yapılmaz, mevcut swap korunur.
    local mem_max mem_high mem_swap
    if [[ -n "$mem" ]]; then
        if [[ "$mem" == "infinity" ]]; then
            mem_max="infinity"
            mem_high="infinity"
            mem_swap="${cur_swap:-$mem_swap_def}"
        else
            local mem_mb high_mb swap_mb
            mem_mb=$(_domain_mem_to_mb "$mem") \
                || error "--memory değeri MB'a çevrilemedi: ${mem}"
            high_mb=$(( mem_mb * 8 / 9 )); (( high_mb >= 1 )) || high_mb=1
            swap_mb=$(( high_mb / 8 ));    (( swap_mb >= 1 )) || swap_mb=1
            # MemoryMax operatörün YAZDIĞI biçimde kalır ('1G' → '1G', '1024M'
            # değil): systemd için eşdeğer olsa da dosyaya bakan insan kendi
            # yazdığı değeri görmeli. Türetilenler MB olarak basılır.
            mem_max="$mem"
            mem_high="${high_mb}M"
            mem_swap="${swap_mb}M"
        fi
    else
        mem_max="${cur_mem_max:-$mem_max_def}"
        mem_high="${cur_mem_high:-$mem_high_def}"
        mem_swap="${cur_swap:-$mem_swap_def}"
    fi
    local tasks="${cur_tasks:-$tasks_def}"
    local cpu_q="${cpu:-${cur_cpu:-100%}}"
    local io_weight="${io:-${cur_io:-100}}"

    render_template "${SRVCTL_TEMPLATES}/cgroups/domain.slice.tpl" \
        "DOMAIN=${domain}" \
        "CPU_QUOTA=${cpu_q}" \
        "MEMORY_MAX=${mem_max}" \
        "MEMORY_HIGH=${mem_high}" \
        "MEMORY_SWAP_MAX=${mem_swap}" \
        "IO_READ_MAX=" \
        "IO_WRITE_MAX=" \
        "IO_WEIGHT=${io_weight}" \
        "TASKS_MAX=${tasks}" \
        > "${slice_path}.tmp"
    grep -vE 'IO(Read|Write)BandwidthMax=\s*$' "${slice_path}.tmp" > "$slice_path"
    rm -f "${slice_path}.tmp"

    systemctl daemon-reload
    systemctl start "$slice" 2>/dev/null || true

    # Türetilen değerler AÇIKÇA yazdırılır: operatör yalnız '--memory=2048M'
    # yazdı ama slice'a üç ayrı anahtar gitti — hangi eşiklerin yürürlüğe
    # girdiğini 'systemctl show' çalıştırmadan görebilmeli.
    if [[ -n "$mem" || "$reset" == "1" ]]; then
        success "Bellek limiti: Max=${mem_max}  High=${mem_high}  SwapMax=${mem_swap}"
        [[ -n "$mem" && "$mem" != "infinity" ]] && \
            info "  (High ve SwapMax --memory tavanından türetildi — throttle payı korunur)"
        [[ "$reset" == "1" ]] && success "TasksMax:      ${tasks}"
    fi
    [[ -n "$cpu" ]] && success "CPU limiti:    ${cpu}"
    [[ -n "$io"  ]] && success "IO ağırlığı:   ${io}"
    log_action "DOMAIN RESOURCES: ${domain} (mem=${mem} max=${mem_max} high=${mem_high} swap=${mem_swap} cpu=${cpu} io=${io})"
}

# ───────────────────────────────────────────────────────────────
#  domain staging <domain> [--skip-custom-d]  — staging.<domain> klonu
#  'clone' ile AYNI custom.d kapısı: kaynağın 00-custom.conf'u izin listesine
#  uymuyorsa varsayılan DUR; --skip-custom-d açıkça atlar (clone'a aynen geçer).
# ───────────────────────────────────────────────────────────────
_domain_staging() {
    local domain="" skip_flag=() arg
    for arg in "$@"; do
        case "$arg" in
            --skip-custom-d) skip_flag=(--skip-custom-d) ;;
            -*)              error "Bilinmeyen seçenek: ${arg} (kullanım: srvctl domain staging <domain> [--skip-custom-d])" ;;
            *)               if [[ -z "$domain" ]]; then domain="$arg"; else error "Fazla argüman: ${arg}"; fi ;;
        esac
    done
    [[ -z "$domain" ]] && error "Kullanım: srvctl domain staging <domain> [--skip-custom-d]"
    domain_exists "$domain" || error "Domain bulunamadı: ${domain}"
    local staging="staging.${domain}"
    domain_exists "$staging" && error "Staging zaten mevcut: ${staging}"

    info "Staging ortamı oluşturuluyor: ${staging}"
    _domain_clone "$domain" "$staging" ${skip_flag[@]+"${skip_flag[@]}"}
    echo ""
    success "Staging hazır: https://${staging}"
    warn "DNS: ${staging} A kaydı + 'srvctl ssl renew' gerekebilir."
    log_action "DOMAIN STAGING: ${domain} -> ${staging}"
}

# ───────────────────────────────────────────────────────────────
#  domain migrate <domain> <user@host> [--auto]
# ───────────────────────────────────────────────────────────────
_domain_migrate() {
    local domain="$1" remote="$2" auto=0
    [[ "${3:-}" == "--auto" ]] && auto=1
    [[ -z "$domain" || -z "$remote" ]] && error "Kullanım: srvctl domain migrate <domain> <user@host> [--auto]"
    domain_exists "$domain" || error "Domain bulunamadı: ${domain}"

    local sname; sname=$(safe_name "$domain")
    local base="${WEB_ROOT}/${domain}"
    # Identifier'ları safe_name'den türet; PHP'yi doğrula (dosyaya güvenme)
    local db="db_${sname}"
    local php; php=$(_derive_php "$domain" "${DEFAULT_PHP_VERSION}")

    local stamp; stamp=$(date +%Y%m%d_%H%M%S)
    local bundle="${BACKUP_DIR}/migrate-${domain}-${stamp}"
    mkdir -p "$bundle"

    header "Migrasyon: ${domain} → ${remote}"

    step "1/3" "Dosyalar arşivleniyor..."
    # NOT: .credentials/.srvctl-meta tarball'a girmez (sır sızıntısı); credentials
    # ayrı 0600 dosya olarak taşınır. Relatif yol → karşı uçta safe_extract uyumlu.
    source "${SRVCTL_ROOT}/lib/backup.sh" 2>/dev/null || true
    _backup_files_tar "${domain}" "${WEB_ROOT}" "${bundle}/files.tar.gz" 2>/dev/null
    cp "${base}/.credentials" "${bundle}/credentials" 2>/dev/null || true
    secure_file "${bundle}/credentials" 600

    step "2/3" "Veritabanı dökümü (${db})..."
    mysqldump --single-transaction --routines --triggers "${db}" 2>/dev/null | gzip > "${bundle}/db.sql.gz" \
        || warn "DB dökümü alınamadı"

    step "3/3" "Karşı sunucuya kopyalanıyor (${remote})..."
    # ─── Y3 DÜZELTMESİ (haftalık denetim 2026-09) ───
    # ESKİ: 'scp -r "$bundle" "$remote:/tmp/"' — '-p' YOK. OpenSSH ≥ 9.0
    # (Ubuntu 24.04 = 9.6) scp'yi SFTP ile çalıştırır ve '-p' yokken kaynak
    # modunu TAŞIMAZ: 'credentials' (DB/Redis parolaları) ve tam 'db.sql.gz'
    # dökümü karşı sunucunun DÜNYA-OKUNUR /tmp'sinde 0644 oluşuyor, üstelik
    # hiçbir dal temizlemiyordu (yerel ${BACKUP_DIR}/migrate-* de kalıyordu).
    # YENİ: hedefte /root altında 0700 özel dizin (umask 077), 'scp -p',
    # sonrasında açık chmod; uzak komut argümanları printf %q ile tırnaklanır;
    # yerel paket işin sonunda silinir; uzak dizin için temizlik talimatı.
    local remote_dir
    remote_dir="/root/.srvctl-migrate/$(basename "$bundle")"
    local q_remote_dir q_domain q_php q_webroot q_db
    printf -v q_remote_dir '%q' "$remote_dir"
    printf -v q_domain '%q' "$domain"
    printf -v q_php '%q' "$php"
    printf -v q_webroot '%q' "$WEB_ROOT"
    printf -v q_db '%q' "$db"

    # shellcheck disable=SC2029  # uzak tarafta genişlemesi KASITLI; değerler %q ile tırnaklı
    ssh "$remote" "umask 077 && mkdir -p -- ${q_remote_dir} && chmod 700 -- ${q_remote_dir}" \
        || error "Uzak dizin oluşturulamadı (${remote}:${remote_dir}) — SSH erişimini kontrol edin."
    scp -p -r "${bundle}/." "${remote}:${remote_dir}/" \
        || error "scp başarısız — SSH erişimini kontrol edin."
    # shellcheck disable=SC2029
    ssh "$remote" "chmod 700 -- ${q_remote_dir} && chmod 600 -- ${q_remote_dir}/* 2>/dev/null; true" || true
    success "Paket kopyalandı: ${remote}:${remote_dir} (0700, yalnız root)"

    # Yerel paket artık gerekli değil (credentials + DB dökümü içeriyor).
    rm -rf -- "$bundle"

    echo ""
    if [[ "$auto" == "1" ]]; then
        warn "--auto: karşı sunucuda içe aktarma deneniyor..."
        # shellcheck disable=SC2029
        ssh "$remote" "command -v srvctl >/dev/null && srvctl domain add ${q_domain} --php=${q_php} && tar xzf ${q_remote_dir}/files.tar.gz -C ${q_webroot} && zcat ${q_remote_dir}/db.sql.gz | mysql ${q_db}" \
            && success "Karşı sunucuda içe aktarıldı." || warn "Otomatik aktarma başarısız — manuel adımları izleyin."
    else
        echo -e "  ${BOLD}Karşı sunucuda çalıştırın:${NC}"
        echo "    cd ${remote_dir}"
        echo "    srvctl domain add ${domain} --php=${php}"
        echo "    tar xzf files.tar.gz -C ${WEB_ROOT}"
        echo "    zcat db.sql.gz | mysql ${db}"
        echo ""
    fi
    warn "Aktarım tamamlanınca karşı sunucuda paketi SİLİN (credentials + DB dökümü içerir): rm -rf ${remote_dir}"
    log_action "DOMAIN MIGRATE: ${domain} -> ${remote} (auto=${auto})"
}

# ═══════════════════════════════════════════════
#  DOMAIN RATE-LIMIT — per-domain profil yönetimi
# ═══════════════════════════════════════════════
_rate_limit_list() {
    header "Rate-Limit Profilleri"
    printf "  %-10s %-12s %-6s %-15s %-6s %s\n" "PROFİL" "REQ_ZONE" "BURST" "LOGIN_ZONE" "BURST" "CONN"
    divider
    local p
    for p in $(rate_profile_names); do
        printf "  %-10s %-12s %-6s %-15s %-6s %s\n" \
            "$p" \
            "$(rate_profile_field "$p" 2)" \
            "$(rate_profile_field "$p" 3)" \
            "$(rate_profile_field "$p" 4)" \
            "$(rate_profile_field "$p" 5)" \
            "$(rate_profile_field "$p" 6)"
    done
}

_domain_rate_limit() {
    # require_root yalnızca yazma (profil değiştirme) için; --show/--list salt-okunur.
    local domain="" profile="" action="set" arg
    for arg in "$@"; do
        case "$arg" in
            --show) action="show" ;;
            --list) action="list" ;;
            -*)     warn "Bilinmeyen seçenek: ${arg}" ;;
            *)      if [[ -z "$domain" ]]; then domain="$arg"; else profile="$arg"; fi ;;
        esac
    done

    if [[ "$action" == "list" ]]; then
        _rate_limit_list
        return
    fi

    [[ -z "$domain" ]] && error "Kullanım: srvctl domain rate-limit <domain> <profil> | --show | --list"
    domain_exists "$domain" || error "Domain bulunamadı: ${domain}"

    if [[ "$action" == "show" ]]; then
        read_meta "$domain"
        rate_profile_load "${RATE_PROFILE:-standard}"
        info "Domain: ${domain}"
        echo "  Profil:        ${RL_PROFILE}"
        echo "  İstek zone:    ${RL_REQ_ZONE} (burst ${RL_REQ_BURST})"
        echo "  Login zone:    ${RL_LOGIN_ZONE} (burst ${RL_LOGIN_BURST})"
        echo "  Bağlantı/IP:   ${RL_CONN}"
        return
    fi

    # ─── Profil değiştir (root gerekir) ───
    require_root
    [[ -z "$profile" ]] && error "Profil belirtilmedi. Kullanım: srvctl domain rate-limit ${domain} <profil>"
    [[ -z "$(rate_profile_line "$profile")" ]] && error "Geçersiz profil: ${profile} (srvctl domain rate-limit --list)"

    read_credentials "$domain"
    local php_version="${PHP_VERSION:-${DEFAULT_PHP_VERSION}}"
    local conf="/etc/nginx/sites-available/${domain}.conf"
    local mode="http"
    grep -q 'listen 443' "$conf" 2>/dev/null && mode="ssl"

    # Mevcut config'i yedekle (atomic geri dönüş)
    local backup="${conf}.bak.$$"
    cp "$conf" "$backup"

    _domain_write_vhost "$domain" "$php_version" "$profile" "$mode"

    if nginx -t 2>/dev/null; then
        if ! write_meta "$domain" "RATE_PROFILE" "$profile"; then
            mv "$backup" "$conf"
            error "Meta yazılamadı (alan dizini kök-yalnız değil olabilir) — vhost geri alındı. Profil değişmedi."
        fi
        rm -f "$backup"
        systemctl reload nginx
        log_action "domain rate-limit ${domain} → ${profile}"
        success "Rate-limit profili güncellendi: ${domain} → ${profile}"
    else
        mv "$backup" "$conf"
        error "Nginx testi başarısız — değişiklik geri alındı. Profil değişmedi."
    fi
}

# ═══════════════════════════════════════════════════════════════
#  DOMAIN FRAMEWORK — mevcut bir domain'in framework beyanını DEĞİŞTİR
#
#  GÜVENLİK DENETİMİ EKİ (MADDE 2 — HOST'ta ölçülen KESİNTİ, Ubuntu 24.04,
#  v1.0.0→v2.0.0 yükseltmesi): v1.0.0'da 'FRAMEWORK' anahtarı hiç YOKTU; bu
#  yüzden yükseltme sonrası HİÇBİR eski domain'in '.srvctl-meta'sında bu
#  anahtar yoktu. '_domain_framework_declared' beyan yokken BOŞ döner ve
#  '_domain_disable_functions_for ""' SIKI listeyi (putenv DAHİL) uygular.
#  CodeIgniter 4'ün DotEnv sınıfı (system/Config/DotEnv.php) putenv()
#  KULLANIR, alternatifi YOKTUR — ölçülen sonuç:
#    PHP Fatal error: Uncaught Error: Call to undefined function
#    CodeIgniter\Config\putenv() ... DotEnv.php:98
#  Site geri gelsin diye '.srvctl-meta'ya ELLE 'FRAMEWORK=ci4' yazmak
#  ZORUNDA kalındı — 'domain' alt komutları arasında BUNU YAPAN bir komut
#  YOKTU (add zaten 'add' anında sorar; mevcut bir domain için beyanı
#  SONRADAN değiştirecek/düzeltecek hiçbir yol yoktu). Bu komut o boşluğu
#  kapatır.
#
#  KARAR — repair'i BURADAN OTOMATİK ÇAĞIRMA: beyan değişikliği TEK BAŞINA
#  hiçbir şeyi YENİDEN RENDER ETMEZ ('.srvctl-meta' yazmak pool.conf'u
#  değiştirmez) — pool'un 'disable_functions'ının GERÇEKTEN uygulanması için
#  'srvctl domain repair <domain>' ÇALIŞTIRILMALIDIR. Bu komut BUNU KENDİSİ
#  yapmaz (yalnız AÇIKÇA önerir): 'domain repair' PHP-FPM'i (izole unit ya da
#  paylaşılan master) YENİDEN BAŞLATIR — bir metadata komutunun operatörün
#  hiç beklemediği bir anda servis kesintisine yol açması SÜRPRİZ olur (aynı
#  'rate-limit'in nginx reload'ı GİBİ görünse de, o komut zaten sonunda
#  KENDİSİ reload ediyor çünkü rate-limit değişikliği doğrudan vhost'a
#  yazılıyor — burada ise iki ayrı komut/iki ayrı karar anı bilinçli olarak
#  AYRILDI: "beyanı değiştir" ve "servisi yeniden başlat" operatörün AYRI
#  AYRI onayladığı iki eylem olmalı).
_domain_framework() {
    local domain="${1:-}" value="${2:-}"
    if [[ -z "$domain" || -z "$value" ]]; then
        error "Kullanım: srvctl domain framework <domain> <ci4|laravel|symfony|none>"
    fi
    domain_exists "$domain" || error "Domain bulunamadı: ${domain}"

    case "$value" in
        ci4|laravel|symfony)
            write_meta "$domain" "FRAMEWORK" "$value"
            log_action "domain framework ${domain} → ${value}"
            success "Framework beyanı güncellendi: ${domain} → ${value}"
            if [[ "$value" == "ci4" ]]; then
                warn "GÜVENLİK ÖDÜNÜ: 'ci4' beyanı bu domain'in PHP-FPM pool'unda 'putenv' fonksiyonunu AÇAR (disable_functions listesinden ÇIKARILIR) — bkz. _domain_disable_functions_for başlık yorumu: CodeIgniter 4'ün DotEnv sınıfı putenv() olmadan boot edemez, alternatifi yoktur. Bu BİLİNÇLİ bir ödün olarak kabul edilmiştir (process-spawn primitifleri framework fark etmeksizin HER ZAMAN kapalı kalır) — domain GERÇEKTEN CI4 ÇALIŞTIRMIYORSA bu beyanı yapmayın."
            fi
            ;;
        none)
            write_meta "$domain" "FRAMEWORK" ""
            log_action "domain framework ${domain} → (temizlendi)"
            success "Framework beyanı TEMİZLENDİ: ${domain} (artık AÇIK bir beyan YOK)"
            warn "Beyan yokken 'disable_functions' SIKI listeye döner (putenv DAHİL kapalı) — domain gerçekten CI4 çalıştırıyorsa boot HATASI verebilir; bu durumda 'srvctl domain framework ${domain} ci4' ile yeniden beyan edin."
            ;;
        *)
            error "Geçersiz framework: '${value}' (ci4|laravel|symfony|none olmalı)"
            ;;
    esac

    warn "Bu beyan yalnız '.srvctl-meta'ya yazıldı — PHP-FPM pool'undaki 'disable_functions' listesinin fiilen değişmesi için YENİDEN RENDER edilmesi gerekiyor: 'srvctl domain repair ${domain}' çalıştırın. NOT: 'repair' PHP-FPM'i YENİDEN BAŞLATIR (kısa kesinti) — bu yüzden burada OTOMATİK çağrılmadı, operatör AYRI bir adımda onaylamalı."
}

# ═══════════════════════════════════════════════════════════════
#  DOMAIN WORKER / SCHEDULER — kuyruk + zamanlanmış görev yönetimi (Faz 2)
#  ops-infra şablonları: templates/systemd/srvctl-worker.service.tpl (@ instance
#  template unit), srvctl-scheduler.service.tpl (oneshot), srvctl-scheduler.timer.tpl.
# ═══════════════════════════════════════════════════════════════

# Fail-closed doğrulama: _domain_activate_fpm_unit ile AYNI sözleşme — 0=unit
# gerçekten is-active, 1=değil. Başarısızlıkta unit disable --now edilir ki
# systemd Restart=on-failure ile döngüye girmesin.
_domain_unit_verify_active() {
    local unit="$1"
    if ! systemctl is-active --quiet "$unit"; then
        warn "Unit aktif değil: ${unit}"
        systemctl status "$unit" --no-pager -l 2>/dev/null | tail -20 >&2 || true
        systemctl disable --now "$unit" >/dev/null 2>&1 || true
        return 1
    fi
    return 0
}

# Release KÖKÜ için STABİL referans (public_html'in AKSİNE 'public/' alt
# dizinine değil release köküne işaret eder — artisan/bin/console orada
# yaşar). WorkingDirectory systemd tarafından süreç başlarken BİR KEZ chdir()
# ile çözülür; bu yüzden bu isim SABİT kalmalı ve her deploy'da sembolik bağın
# HEDEFİ güncellenmelidir (bkz. rapor — deploy-specialist sözleşmesi). Bu
# symlink'in oluşturulması/güncellenmesi lib/deploy.sh'ın sorumluluğundadır;
# burada yalnızca ADI/yolu sabitlenir.
_domain_working_dir() {
    printf '%s/%s/current\n' "${WEB_ROOT}" "$1"
}

# Komutu alanın WEB KULLANICISI olarak çalıştırır (ayrıcalık düşürme).
# Dönüş: komutun çıkış kodu; kullanıcı yok ya da hiçbir düşürme aracı
# (setpriv/runuser/su) yoksa 1 — çağıran bunu "güvenli geri çekilme" sayar
# (root olarak tenant ağacında ASLA çalışılmaz). Test seam'i: bu fonksiyon
# testlerde geçersiz kılınır.
_domain_run_as_web_user() {
    local user="$1"; shift
    local uid gid
    # Yalnız srvctl'in ürettiği web kullanıcı biçimi (web_<safe_name>); root/
    # başka hesaba "düşürme" asla yapılmaz.
    [[ "$user" =~ ^web_[a-z0-9_]+$ ]] || return 1
    uid=$(id -u "$user" 2>/dev/null) || return 1
    gid=$(id -g "$user" 2>/dev/null) || return 1
    # uid/gid SAYISAL ve 0 DEĞİL olmalı (kullanıcı kaydı bozuk/uid 0 ise
    # 'düşürme' root kalırdı → tenant ağacında root olarak çalışmak).
    [[ "$uid" =~ ^[1-9][0-9]*$ && "$gid" =~ ^[1-9][0-9]*$ ]] || return 1
    if command -v setpriv >/dev/null 2>&1; then
        setpriv --reuid="$uid" --regid="$gid" --clear-groups -- "$@"
    elif command -v runuser >/dev/null 2>&1; then
        runuser -u "$user" -- "$@"
    elif command -v su >/dev/null 2>&1; then
        local q="" a
        for a in "$@"; do q+="$(printf '%q' "$a") "; done
        su -s /bin/bash "$user" -c "$q"
    else
        return 1
    fi
}

# 'timeout' (GNU coreutils; macOS'ta gtimeout). Yoksa boş basar.
_domain_timeout_bin() {
    command -v timeout 2>/dev/null || command -v gtimeout 2>/dev/null || true
}

# Release içindeki modüllerin 'Commands/*.php' dosyalarında '<komut>' adının
# TANIMLI olup olmadığını STATİK olarak yoklar (0=var, 1=yok/yoklanamadı).
# Uygulama kodu ASLA çalıştırılmaz ('php spark list' root olarak kullanıcı
# kodu yürütmek olurdu).
#
# TEHDİT MODELİ: srvctl root'tur, release ağacı ise KİRACININ (web_<sname>).
# Bu yüzden arama root olarak DEĞİL alanın web kullanıcısıyla yapılır
# (_domain_run_as_web_user): sembolik bağla başka kiracının dosyasına
# yönlendirmek ya da FIFO ile asmak yalnız o kullanıcının yetkisine takılır.
# Ayrıca:
#   - 'modules' kök dizini sembolik bağsa REDDEDİLİR ([[ -L ]]);
#   - find -P + -type f: dizin ağacında sembolik bağ izlenmez, FIFO/aygıt atlanır;
#   - grep -D skip, -size tavanı (512k) ve timeout (10 sn) tavanı;
#   - YALNIZ Commands/*.php ve YALNIZ `$name = 'komut'` / `$name = "komut"`
#     atamasının satır başında (yorum satırı ve `$usage` eşleşmez).
# Düşürme aracı ya da timeout yoksa 1 döner (güvenli geri çekilme: worker
# varyantı seçilmez, eski davranış korunur).
_domain_ci4_has_command() {
    local domain="$1" cmd="$2"
    [[ "$cmd" =~ ^[a-z0-9:_-]+$ ]] || return 1
    local mods; mods="$(_domain_working_dir "$domain")/modules"
    [[ -L "$mods" ]] && return 1
    [[ -d "$mods" ]] || return 1
    local tmo; tmo=$(_domain_timeout_bin)
    [[ -n "$tmo" ]] || return 1
    local web_user; web_user="web_$(safe_name "$domain")"
    local pat="^[[:space:]]*((public|protected|private)[[:space:]]+)?\\\$name[[:space:]]*=[[:space:]]*(['\"]${cmd}['\"])"
    local hits
    hits=$(_domain_run_as_web_user "$web_user" "$tmo" 10 \
        find -P "$mods" -type f -name '*.php' -path '*/Commands/*' -size -512k \
        -exec grep -lEs -D skip -e "$pat" {} + 2>/dev/null) || true
    # find'ın çıkış kodu BİLİNÇLİ yok sayılır ('+' ile bir toplu çağrıda eşleşme
    # olmaması find'ı sıfırdan farklı yapar); karar yalnız eşleşen dosya var mı.
    [[ -n "$hits" ]]
}

# Framework'e göre TAM worker komutunu üretir (PHP CLI mutlak yol + framework
# komutu — komut satırı argümanları WorkingDirectory'e GÖRELİ çözülür).
# Çıktı boşsa (framework worker desteklemiyor) 1 döner; warn() zaten stderr'e
# yazar (KARAR 1) — stdout çağıran tarafta $() ile temiz yakalanır.
#
# 3. argüman (opsiyonel) "varyant": yalnız framework=ci4 için anlamlı.
#   ci4ms → 'spark ci4ms:worker' (ci4ms Backend modülünün genel worker
#           dağıtıcısı; modüller worker'larını config ile kaydeder, srvctl
#           modül adını BİLMEZ). Varyantı çağıran STATİK tespitle verir
#           (_domain_ci4_has_command) — komut release'de yoksa unit
#           crash-loop'a girerdi, o yüzden varsayılan ci4 davranışı DEĞİŞMEZ.
#   boş   → eski davranış: ci4 için worker YOK (genel CI4'ün kuyruğu yok).
# 4. argüman (opsiyonel) "custom": ci4 için .srvctl-meta WORKER_COMMAND
# ('srvctl domain worker <d> command' ile beyan edilen); varyanttan ÖNCE gelir ve
# okuma anında DA doğrulanır — bozuk/oynanmış değer fail-closed.
_domain_worker_cmd() {
    local framework="$1" php_bin="$2" variant="${3:-}" custom="${4:-}"
    case "$framework" in
        laravel) echo "${php_bin} artisan queue:work --sleep=3 --tries=3" ;;
        symfony) echo "${php_bin} bin/console messenger:consume async" ;;
        ci4)
            if [[ -n "$custom" ]]; then
                if ! validate_worker_command "$custom"; then
                    warn "Geçersiz worker komutu (.srvctl-meta WORKER_COMMAND) — REDDEDİLDİ (fail-closed); düzeltin ya da 'srvctl domain worker <domain> command --clear'"
                    return 1
                fi
                echo "${php_bin} ${custom}"
            elif [[ "$variant" == "ci4ms" ]]; then
                echo "${php_bin} spark ci4ms:worker"
            else
                warn "Framework 'ci4' için varsayılan worker komutu tanımlı değil (release'de 'ci4ms:worker' komutu bulunamadı; yalnız laravel/symfony ve ci4ms destekleniyor) — özel komutu 'srvctl domain worker <domain> command \"spark <komut-adı> [--bayrak ...]\"' ile beyan edin"
                return 1
            fi
            ;;
        *)
            warn "Framework '${framework}' için varsayılan worker komutu tanımlı değil (yalnız laravel/symfony destekleniyor)"
            return 1
            ;;
    esac
}

# Framework'e göre TAM scheduler komutunu üretir (bkz. _domain_worker_cmd notu).
#
# ci4 için iki farklı dünya vardır: genel CI4 (codeigniter4/tasks paketi →
# 'tasks:run') ve ci4ms ('cronjobs:run', modules/Cronjobs). Körlemesine
# değiştirmek genel CI4 sitelerini kırardı; bu yüzden 3. argüman "varyant":
# 'cronjobs' verilirse (release'de komut STATİK olarak bulunduysa) ci4ms
# komutu, aksi halde eski 'tasks:run' (geriye uyum).
_domain_scheduler_cmd() {
    local framework="$1" php_bin="$2" variant="${3:-}"
    case "$framework" in
        laravel) echo "${php_bin} artisan schedule:run" ;;
        ci4)
            if [[ "$variant" == "cronjobs" ]]; then
                echo "${php_bin} spark cronjobs:run"
            else
                echo "${php_bin} spark tasks:run"
            fi
            ;;
        *)
            warn "Framework '${framework}' için yerleşik scheduler komutu yok (Symfony: messenger worker'a devredilir, ci4/laravel destekleniyor)"
            return 1
            ;;
    esac
}

# Worker/scheduler render için ORTAK ön koşullar (domain var mı, PHP CLI
# binary'si kurulu mu). Çıktı: "sname web_user php_bin framework" (tek satır,
# 'read' ile parse edilir). Framework whitelist'ten geçmiş biçimde döner
# (_domain_read_framework zaten normalize eder).
_domain_unit_common_ctx() {
    local domain="$1"
    local sname; sname=$(safe_name "$domain")
    local web_user="web_${sname}"
    local php_version; php_version=$(_derive_php "$domain" "${DEFAULT_PHP_VERSION}")
    local php_bin="/usr/bin/php${php_version}"
    [[ -x "$php_bin" ]] || { warn "PHP CLI bulunamadı: ${php_bin} (php${php_version}-cli kurulu mu?)"; return 1; }
    local framework; framework=$(_domain_read_framework "$domain")
    printf '%s %s %s %s\n' "$sname" "$web_user" "$php_bin" "$framework"
}

# ─── Render: worker template unit (srvctl-worker-<sname>@.service) ───
_domain_render_worker_unit() {
    local domain="$1"
    local ctx; ctx=$(_domain_unit_common_ctx "$domain") || return 1
    local sname web_user php_bin framework
    read -r sname web_user php_bin framework <<< "$ctx"

    # ci4: beyan edilen komut (meta) varsa o; yoksa release'de statik bulunan ci4ms:worker.
    # Beyan edilen uzun ömürlü daemon temiz çıkışta da yeniden başlar; diğerleri 'on-failure'.
    local variant="" custom="" restart_policy="on-failure"
    if [[ "$framework" == "ci4" ]]; then
        if _domain_worker_command_declared "$domain"; then
            custom=$(_domain_read_worker_command "$domain") || return 1
            restart_policy="always"
        elif _domain_ci4_has_command "$domain" "ci4ms:worker"; then
            variant="ci4ms"
        fi
    fi
    local app_cmd; app_cmd=$(_domain_worker_cmd "$framework" "$php_bin" "$variant" "$custom") || return 1

    local sysd_dir="${SRVCTL_SYSTEMD_DIR:-/etc/systemd/system}"
    mkdir -p "$sysd_dir"
    local unit_file="${sysd_dir}/srvctl-worker-${sname}@.service"
    # DOMAIN_ROOT: ops-infra'nın systemd sandbox'ı (ProtectSystem=strict +
    # ReadWritePaths=-{{DOMAIN_ROOT}}) domain'in TÜM ağacını (WEB_ROOT/domain —
    # current/releases/shared/logs/tmp/sessions hepsi bunun ALTINDA) yazılabilir
    # kılmayı bekler. WORKING_DIR (WEB_ROOT/domain/current) YETERSİZ — yalnız
    # release sembolik linkini kapsar, kardeş dizinleri (shared/, logs/, tmp/,
    # sessions/) KAPSAMAZ (bkz. templates/systemd/srvctl-worker.service.tpl
    # başlıktaki DALGA 5 notu). Beslenmezse render_template SESSİZCE literal
    # '{{DOMAIN_ROOT}}' bırakırdı — bu yüzden aşağıdaki guard zorunlu.
    render_template "${SRVCTL_TEMPLATES}/systemd/srvctl-worker.service.tpl" \
        "DOMAIN=${domain}" "SAFE_NAME=${sname}" "WEB_USER=${web_user}" \
        "WORKING_DIR=$(_domain_working_dir "$domain")" \
        "DOMAIN_ROOT=${WEB_ROOT}/${domain}" \
        "WORKER_CMD=${app_cmd}" \
        "RESTART_POLICY=${restart_policy}" \
        > "$unit_file"
    _domain_assert_no_leftover_tokens "$unit_file"
    systemctl daemon-reload 2>/dev/null || true
    return 0
}

# ─── Render: scheduler unit + timer (srvctl-scheduler-<sname>.service/.timer) ───
_domain_render_scheduler_unit() {
    local domain="$1"
    local ctx; ctx=$(_domain_unit_common_ctx "$domain") || return 1
    local sname web_user php_bin framework
    read -r sname web_user php_bin framework <<< "$ctx"

    local variant=""
    if [[ "$framework" == "ci4" ]] && _domain_ci4_has_command "$domain" "cronjobs:run"; then
        variant="cronjobs"
    fi
    local app_cmd; app_cmd=$(_domain_scheduler_cmd "$framework" "$php_bin" "$variant") || return 1

    local sysd_dir="${SRVCTL_SYSTEMD_DIR:-/etc/systemd/system}"
    mkdir -p "$sysd_dir"
    local svc_file="${sysd_dir}/srvctl-scheduler-${sname}.service"
    local timer_file="${sysd_dir}/srvctl-scheduler-${sname}.timer"
    # DOMAIN_ROOT: worker unit'teki AYNI gerekçe (bkz. _domain_render_worker_unit
    # yorumu) — scheduler da ProtectSystem=strict altında domain'in TÜM
    # ağacına ReadWritePaths= ihtiyacı duyar.
    render_template "${SRVCTL_TEMPLATES}/systemd/srvctl-scheduler.service.tpl" \
        "DOMAIN=${domain}" "SAFE_NAME=${sname}" "WEB_USER=${web_user}" \
        "WORKING_DIR=$(_domain_working_dir "$domain")" \
        "DOMAIN_ROOT=${WEB_ROOT}/${domain}" \
        "SCHEDULER_CMD=${app_cmd}" \
        > "$svc_file"
    _domain_assert_no_leftover_tokens "$svc_file"
    render_template "${SRVCTL_TEMPLATES}/systemd/srvctl-scheduler.timer.tpl" \
        "DOMAIN=${domain}" "SAFE_NAME=${sname}" \
        > "$timer_file"
    _domain_assert_no_leftover_tokens "$timer_file"
    systemctl daemon-reload 2>/dev/null || true
    return 0
}

# .srvctl-meta'da dolu bir WORKER_COMMAND beyanı var mı (yalnız varlık; değer kullanılmaz).
# Sahiplik kapısı beyan okunurken _domain_read_worker_command'da uygulanır; beyan yoksa
# kapı gerekmez (hardened olmayan alanda ci4ms statik worker bugünkü gibi çalışır).
_domain_worker_command_declared() {
    local WORKER_COMMAND=""
    read_kv_file "${WEB_ROOT}/${1}/.srvctl-meta" WORKER_COMMAND
    [[ -n "$WORKER_COMMAND" ]]
}

# Domain'in CI4 özel worker komutunu (.srvctl-meta WORKER_COMMAND) HAM okur;
# beyan yoksa boş basar. Komut systemd ExecStart= satırına girdiğinden sahiplik
# kapısı hardened olsun olmasın KATIDIR (_require_owned_or_warn'ın hardened-değil
# → yalnız uyarı yolu YOK): alan dizini ve meta kök sahipli, grup/diğer yazılamaz,
# sembolik bağ değil olmalı; yoksa error. Dizin de denetlenir çünkü dizin sahibi
# dosyayı silip yerine kendi dosyasını ya da (sarkan) sembolik bağ koyabilir.
# Değeri BURADA doğrulamaz: okuma anı doğrulaması _domain_worker_cmd'de.
_domain_read_worker_command() {
    local domain="$1"
    local base="${WEB_ROOT}/${domain}"
    local meta_file="${base}/.srvctl-meta"
    local WORKER_COMMAND=""
    assert_root_owned_path "$base" \
        || error "Güvenlik: ${base} root-owned değil (tamper). WORKER_COMMAND okuma/yazma reddedildi — 'srvctl security harden-fs ${domain} --apply' gerekir."
    if [[ -e "$meta_file" || -L "$meta_file" ]]; then
        assert_root_owned_path "$meta_file" \
            || error "Güvenlik: ${meta_file} root-owned değil (tamper). Okuma reddedildi."
        read_kv_file "$meta_file" WORKER_COMMAND
    fi
    printf '%s\n' "$WORKER_COMMAND"
}

# domain worker <domain> command "spark <komut-adı> [--bayrak[=değer] ...]" | --show | --clear
# Yalnız .srvctl-meta'ya yazar/okur; çalışan servisi ETKİLEMEZ (birim, 'worker
# enable/start' sırasında yeniden render edilir).
_domain_worker_command() {
    local domain="$1" arg="${2:-}"
    [[ $# -le 2 && -n "$arg" ]] \
        || error "Kullanım: srvctl domain worker ${domain} command \"spark <komut-adı> [--bayrak[=değer] ...]\" | --show | --clear (komutu TEK argüman olarak tırnaklayın)"

    # Her kipte önce sahiplik kapısı: tamper'da ne okuma ne yazma yapılır.
    local current
    current=$(_domain_read_worker_command "$domain") || return 1
    case "$arg" in
        --show)
            if [[ -z "$current" ]]; then
                info "Özel worker komutu beyan edilmemiş: ${domain}"
            elif validate_worker_command "$current"; then
                info "Worker komutu (${domain}): ${current}"
            else
                warn "GEÇERSİZ worker komutu (${domain}) — render'da reddedilir (fail-closed); düzeltin ya da --clear"
                return 1
            fi
            ;;
        --clear)
            write_meta "$domain" "WORKER_COMMAND" ""
            log_action "domain worker command ${domain} → (temizlendi)"
            success "Özel worker komutu TEMİZLENDİ: ${domain}"
            ;;
        *)
            validate_worker_command "$arg" \
                || error "Geçersiz worker komutu. İzin verilen biçim: spark <komut-adı> [--bayrak[=değer] ...] — komut adı ^[a-z][a-z0-9:_-]{0,63}\$, bayrak ^--[a-z][a-z0-9-]{0,31}(=[A-Za-z0-9._:-]{1,64})?\$, en çok 4 bayrak; boşluk-içi değer, tırnak, \$, %, kabuk karakteri ve yol YASAK"
            [[ "$(_domain_read_framework "$domain")" == "ci4" ]] \
                || error "Özel worker komutu yalnız framework=ci4 domain'ler içindir (laravel/symfony varsayılan komutu kullanır)"
            write_meta "$domain" "WORKER_COMMAND" "$arg"
            log_action "domain worker command ${domain} → ${arg}"
            success "Worker komutu kaydedildi: ${domain} → ${arg}"
            info "Birim 'srvctl domain worker ${domain} enable' ile (çalışıyorsa 'stop' + 'start') yeniden render edilir; bu komut servisi ETKİLEMEZ."
            ;;
    esac
}

# ═══════════════════════════════════════════════
#  domain worker <domain> <start|stop|status|enable|disable> [instance]
#  domain worker <domain> command "spark ..." | --show | --clear   (yalnız ci4)
#  instance: aynı domain için birden fazla worker'ı (ör. farklı kuyruklar)
#  paralel çalıştırmak için systemd template-unit instance adı (varsayılan:
#  'default'). Yalnız güvenli tanımlayıcı karakterleri kabul edilir (unit adı
#  enjeksiyonu/glob'dan kaçınmak için — assert_safe_ident, core.sh).
# ═══════════════════════════════════════════════
_domain_worker() {
    local domain="${1:-}" action="${2:-status}" instance="${3:-default}"
    [[ -z "$domain" ]] && error "Kullanım: srvctl domain worker <domain> <start|stop|status|enable|disable> [instance] | command <\"spark ...\"|--show|--clear>"
    domain_exists "$domain" || error "Domain bulunamadı: ${domain}"
    if [[ "$action" == "command" ]]; then
        _domain_worker_command "$domain" "${@:3}"
        return
    fi
    assert_safe_ident "$instance" || error "Geçersiz worker instance adı: ${instance}"

    local sname; sname=$(safe_name "$domain")
    local unit="srvctl-worker-${sname}@${instance}.service"
    local unit_glob="srvctl-worker-${sname}@*.service"

    case "$action" in
        start|enable)
            require_root
            _domain_render_worker_unit "$domain" \
                || error "Worker unit render edilemedi (framework/PHP CLI kontrolü — yukarıdaki uyarıya bakın)."
            local wd; wd=$(_domain_working_dir "$domain")
            [[ -d "$wd" ]] || warn "WorkingDirectory henüz yok: ${wd} (ilk 'srvctl deploy ${domain}' bekleniyor — unit başlamayabilir)"
            # AppArmor CLI profili yüklü mü? Unit AppArmorProfile=srvctl-<sname>-cli
            # referans veriyor — yüklü değilse systemd start'ı REDDEDER (aynı
            # ön-kontrol deseni: _domain_activate_fpm_unit).
            if command -v aa-status &>/dev/null; then
                _domain_aa_profile_loaded "srvctl-${sname}-cli" \
                    || warn "AppArmor CLI profili yüklü değil: srvctl-${sname}-cli (unit başlamayacak — 'srvctl domain repair ${domain}' ile yükleyin)"
            fi
            if [[ "$action" == "enable" ]]; then
                systemctl enable --now "$unit" >/dev/null 2>&1 || true
            else
                systemctl start "$unit" >/dev/null 2>&1 || true
            fi
            _domain_unit_verify_active "$unit" || return 1
            success "Worker aktif: ${unit}"
            log_action "DOMAIN WORKER ${action}: ${domain} (${unit})"
            ;;
        stop|disable)
            require_root
            if [[ "$action" == "disable" ]]; then
                systemctl disable --now "$unit" 2>/dev/null || true
            else
                systemctl stop "$unit" 2>/dev/null || true
            fi
            success "Worker durduruldu: ${unit}"
            log_action "DOMAIN WORKER ${action}: ${domain} (${unit})"
            ;;
        status)
            systemctl status "$unit_glob" --no-pager 2>/dev/null \
                || info "Worker unit bulunamadı/aktif değil: ${unit_glob}"
            ;;
        *)
            error "Bilinmeyen eylem: ${action}. Kullanım: srvctl domain worker <domain> <start|stop|status|enable|disable> [instance] | command <\"spark ...\"|--show|--clear>"
            ;;
    esac
}

# ═══════════════════════════════════════════════
#  domain scheduler <domain> <start|stop|status|enable|disable>
#  Aktivasyon hedefi TIMER'dır (oneshot service kendisi tetiklenip bitince
#  'inactive (dead)' görünür — is-active kontrolü bu yüzden timer'a uygulanır).
# ═══════════════════════════════════════════════
_domain_scheduler() {
    local domain="${1:-}" action="${2:-status}"
    [[ -z "$domain" ]] && error "Kullanım: srvctl domain scheduler <domain> <start|stop|status|enable|disable>"
    domain_exists "$domain" || error "Domain bulunamadı: ${domain}"

    local sname; sname=$(safe_name "$domain")
    local timer="srvctl-scheduler-${sname}.timer"
    local svc="srvctl-scheduler-${sname}.service"

    case "$action" in
        start|enable)
            require_root
            _domain_render_scheduler_unit "$domain" \
                || error "Scheduler unit render edilemedi (framework/PHP CLI kontrolü — yukarıdaki uyarıya bakın)."
            local wd; wd=$(_domain_working_dir "$domain")
            [[ -d "$wd" ]] || warn "WorkingDirectory henüz yok: ${wd} (ilk 'srvctl deploy ${domain}' bekleniyor — timer tetiklendiğinde çalışmayabilir)"
            # AppArmor CLI profili yüklü mü? (bkz. _domain_worker aynı kontrol)
            if command -v aa-status &>/dev/null; then
                _domain_aa_profile_loaded "srvctl-${sname}-cli" \
                    || warn "AppArmor CLI profili yüklü değil: srvctl-${sname}-cli (unit başlamayacak — 'srvctl domain repair ${domain}' ile yükleyin)"
            fi
            if [[ "$action" == "enable" ]]; then
                systemctl enable --now "$timer" >/dev/null 2>&1 || true
            else
                systemctl start "$timer" >/dev/null 2>&1 || true
            fi
            _domain_unit_verify_active "$timer" || return 1
            success "Scheduler aktif: ${timer}"
            log_action "DOMAIN SCHEDULER ${action}: ${domain} (${timer})"
            ;;
        stop|disable)
            require_root
            if [[ "$action" == "disable" ]]; then
                systemctl disable --now "$timer" 2>/dev/null || true
            else
                systemctl stop "$timer" 2>/dev/null || true
            fi
            success "Scheduler durduruldu: ${timer}"
            log_action "DOMAIN SCHEDULER ${action}: ${domain} (${timer})"
            ;;
        status)
            systemctl status "$timer" "$svc" --no-pager 2>/dev/null \
                || info "Scheduler unit bulunamadı/aktif değil: ${timer}"
            ;;
        *)
            error "Bilinmeyen eylem: ${action}. Kullanım: srvctl domain scheduler <domain> <start|stop|status|enable|disable>"
            ;;
    esac
}
