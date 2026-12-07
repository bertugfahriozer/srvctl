# ═══════════════════════════════════════════════
#  srvctl Bash Auto-Completion
#  Kurulum: cp completions/srvctl.bash /etc/bash_completion.d/srvctl
# ═══════════════════════════════════════════════

# SC2207 bu dosyada kasıtlıdır: `COMPREPLY=($(compgen -W "…" -- "$cur"))` bash-completion'ın standart kalıbıdır; compgen -W çıktısı
# boşluksuz sözcüklerdir ve sözcük bölme istenen davranıştır. `mapfile` bash 4+ gerektirir (macOS yönetici kabuğu 3.2'dir; bu dosya
# etkileşimli kabuklarda source edilir). Dosyada 36 kullanım vardı, FM komut ağacı 6 tane ekledi (toplam 42): hepsi aynı kalıp.
# shellcheck disable=SC2207

_srvctl_completions() {
    local cur prev commands
    COMPREPLY=()
    cur="${COMP_WORDS[COMP_CWORD]}"
    prev="${COMP_WORDS[COMP_CWORD-1]}"

    # Ana komutlar
    commands="init domain cron deploy backup ssl security status monitor notify cloudflare ip trusted tls-default user plugin webhook changelog version help"

    # 1. seviye
    if [[ ${COMP_CWORD} -eq 1 ]]; then
        COMPREPLY=($(compgen -W "$commands" -- "$cur"))
        return
    fi

    # 2. seviye — alt komutlar
    case "${COMP_WORDS[1]}" in
        domain)
            local domain_cmds="add remove list info clone suspend unsuspend php-switch resources reload ini nginx nginx-audit fm-auth fm-up origin-lock ws-proxy fm-root open-basedir staging migrate rate-limit framework repair bootid-restore worker scheduler"
            if [[ ${COMP_CWORD} -eq 2 ]]; then
                COMPREPLY=($(compgen -W "$domain_cmds" -- "$cur"))
            elif [[ ${COMP_CWORD} -eq 3 ]]; then
                # Domain adı tamamlama ('reload' ve 'open-basedir' ayrıca --all kabul eder)
                [[ "${COMP_WORDS[2]}" == "reload" || "${COMP_WORDS[2]}" == "open-basedir" || "${COMP_WORDS[2]}" == "nginx-audit" || "${COMP_WORDS[2]}" == "fm-root" ]] \
                    && COMPREPLY=($(compgen -W "--all" -- "$cur"))
                _srvctl_complete_domains
            elif [[ ${COMP_CWORD} -ge 4 && "${COMP_WORDS[2]}" == "reload" ]]; then
                COMPREPLY=($(compgen -W "--fpm --nginx" -- "$cur"))
            elif [[ ${COMP_CWORD} -ge 4 && "${COMP_WORDS[2]}" == "open-basedir" ]]; then
                COMPREPLY=($(compgen -W "on off --show --all" -- "$cur"))
            elif [[ ${COMP_CWORD} -eq 4 && "${COMP_WORDS[2]}" == "fm-auth" ]]; then
                COMPREPLY=($(compgen -W "on off status" -- "$cur"))
            elif [[ ${COMP_CWORD} -ge 5 && "${COMP_WORDS[2]}" == "fm-auth" ]]; then
                COMPREPLY=($(compgen -W "--script= --region= --force --dry --emergency" -- "$cur"))
            elif [[ ${COMP_CWORD} -eq 4 && ( "${COMP_WORDS[2]}" == "fm-up" || "${COMP_WORDS[2]}" == "origin-lock" || "${COMP_WORDS[2]}" == "ws-proxy" ) ]]; then
                COMPREPLY=($(compgen -W "on off status" -- "$cur"))
            elif [[ ${COMP_CWORD} -ge 5 && "${COMP_WORDS[2]}" == "fm-up" ]]; then
                COMPREPLY=($(compgen -W "--host= --origin= --adopt-cert --dry --purge-cert" -- "$cur"))
            elif [[ ${COMP_CWORD} -ge 5 && ( "${COMP_WORDS[2]}" == "origin-lock" || "${COMP_WORDS[2]}" == "ws-proxy" ) ]]; then
                COMPREPLY=($(compgen -W "--dry" -- "$cur"))
            elif [[ ${COMP_CWORD} -ge 4 && "${COMP_WORDS[2]}" == "nginx-audit" ]]; then
                COMPREPLY=($(compgen -W "--quarantine" -- "$cur"))
            elif [[ ${COMP_CWORD} -ge 4 && "${COMP_WORDS[2]}" == "fm-root" ]]; then
                # shellcheck disable=SC2207  # dosyanın geri kalanıyla aynı desen (sabit sözcük listesi)
                COMPREPLY=($(compgen -W "--apply" -- "$cur"))
            elif [[ ${COMP_CWORD} -ge 5 && "${COMP_WORDS[2]}" == "clone" ]]; then
                COMPREPLY=($(compgen -W "--skip-custom-d" -- "$cur"))
            elif [[ ${COMP_CWORD} -ge 4 && "${COMP_WORDS[2]}" == "staging" ]]; then
                COMPREPLY=($(compgen -W "--skip-custom-d" -- "$cur"))
            elif [[ ${COMP_CWORD} -ge 4 && "${COMP_WORDS[2]}" == "resources" ]]; then
                COMPREPLY=($(compgen -W "--memory= --cpu= --io= --reset --show" -- "$cur"))
            elif [[ ${COMP_CWORD} -ge 4 && "${COMP_WORDS[2]}" == "ini" ]]; then
                COMPREPLY=($(compgen -W "--show --file= --force" -- "$cur"))
            elif [[ ${COMP_CWORD} -ge 4 && "${COMP_WORDS[2]}" == "nginx" ]]; then
                # 'domain nginx': --force YOK (izin listesinin baypası yok)
                COMPREPLY=($(compgen -W "--show --file=" -- "$cur"))
            elif [[ ${COMP_CWORD} -ge 4 && "${COMP_WORDS[2]}" == "add" ]]; then
                # 'domain add' bayrak tamamlama (--redis-queue dahil)
                COMPREPLY=($(compgen -W "--php= --rate= --sensitive= --framework= --resources= --no-ssl --redis-queue" -- "$cur"))
            elif [[ ${COMP_CWORD} -eq 4 && "${COMP_WORDS[2]}" == "framework" ]]; then
                # 'domain framework <domain> <deger>' — beyan değeri tamamlama
                COMPREPLY=($(compgen -W "ci4 laravel symfony none" -- "$cur"))
            elif [[ ${COMP_CWORD} -eq 4 && "${COMP_WORDS[2]}" == "worker" ]]; then
                # 'domain worker <domain> <eylem>' — eylem tamamlama
                # shellcheck disable=SC2207
                COMPREPLY=($(compgen -W "start stop status enable disable command" -- "$cur"))
            elif [[ ${COMP_CWORD} -eq 5 && "${COMP_WORDS[2]}" == "worker" && "${COMP_WORDS[4]}" == "command" ]]; then
                # shellcheck disable=SC2207
                COMPREPLY=($(compgen -W "--show --clear" -- "$cur"))
            fi
            ;;
        cron)
            local cron_cmds="add list show run enable disable remove logs"
            if [[ ${COMP_CWORD} -eq 2 ]]; then
                COMPREPLY=($(compgen -W "$cron_cmds" -- "$cur"))
            elif [[ ${COMP_CWORD} -eq 3 ]]; then
                # <domain>|--system tamamlama
                COMPREPLY=($(compgen -W "--system" -- "$cur"))
                _srvctl_complete_domains
            elif [[ ${COMP_CWORD} -ge 4 && "${COMP_WORDS[2]}" == "add" ]]; then
                # 'cron add' bayrak tamamlama
                COMPREPLY=($(compgen -W "--name= --schedule= --command= --description= --timeout= --catch-up-on-boot --utc" -- "$cur"))
            fi
            ;;
        deploy)
            if [[ ${COMP_CWORD} -eq 2 ]]; then
                COMPREPLY=($(compgen -W "rollback health list prune" -- "$cur"))
                _srvctl_complete_domains
            elif [[ ${COMP_CWORD} -eq 3 ]]; then
                case "${COMP_WORDS[2]}" in
                    rollback|health|list) _srvctl_complete_domains ;;
                    prune)
                        COMPREPLY=($(compgen -W "--all" -- "$cur"))
                        _srvctl_complete_domains
                        ;;
                    *) COMPREPLY=($(compgen -W "main staging develop --dry-run" -- "$cur")) ;;
                esac
            elif [[ "${COMP_WORDS[2]}" == "prune" ]]; then
                COMPREPLY=($(compgen -W "--apply --include-bak --keep=" -- "$cur"))
            fi
            ;;
        backup)
            local backup_cmds="run list restore"
            if [[ ${COMP_CWORD} -eq 2 ]]; then
                COMPREPLY=($(compgen -W "$backup_cmds" -- "$cur"))
            elif [[ ${COMP_CWORD} -eq 3 && "$prev" == "run" ]]; then
                _srvctl_complete_domains
            fi
            ;;
        ssl)
            COMPREPLY=($(compgen -W "renew status" -- "$cur"))
            ;;
        security)
            COMPREPLY=($(compgen -W "audit harden-fs harden-fpm" -- "$cur"))
            ;;
        monitor)
            COMPREPLY=($(compgen -W "live domains uptime check traffic" -- "$cur"))
            ;;
        notify)
            COMPREPLY=($(compgen -W "test setup" -- "$cur"))
            ;;
        cloudflare)
            local cf_cmds="setup dns purge waf ddos status"
            if [[ ${COMP_CWORD} -eq 2 ]]; then
                COMPREPLY=($(compgen -W "$cf_cmds" -- "$cur"))
            elif [[ ${COMP_CWORD} -eq 3 ]]; then
                case "$prev" in
                    dns)    COMPREPLY=($(compgen -W "list add remove" -- "$cur")) ;;
                    waf)    COMPREPLY=($(compgen -W "enable disable" -- "$cur")) ;;
                    ddos)   COMPREPLY=($(compgen -W "on off" -- "$cur")) ;;
                    purge|status)  _srvctl_complete_domains ;;
                esac
            elif [[ ${COMP_CWORD} -eq 4 ]]; then
                _srvctl_complete_domains
            fi
            ;;
        ip)
            local ip_cmds="ban unban whitelist blacklist list geoblock reapply"
            if [[ ${COMP_CWORD} -eq 2 ]]; then
                COMPREPLY=($(compgen -W "$ip_cmds" -- "$cur"))
            elif [[ ${COMP_CWORD} -eq 3 ]]; then
                case "$prev" in
                    whitelist|blacklist) COMPREPLY=($(compgen -W "add remove" -- "$cur")) ;;
                    geoblock)            COMPREPLY=($(compgen -W "add remove list" -- "$cur")) ;;
                esac
            fi
            ;;
        trusted)
            local trusted_cmds="sync list"
            if [[ ${COMP_CWORD} -eq 2 ]]; then
                COMPREPLY=($(compgen -W "$trusted_cmds" -- "$cur"))
            fi
            ;;
        tls-default)
            if [[ ${COMP_CWORD} -eq 2 ]]; then
                COMPREPLY=($(compgen -W "on off status" -- "$cur"))
            else
                COMPREPLY=($(compgen -W "--dry" -- "$cur"))
            fi
            ;;
        user)
            local user_cmds="add remove list info grant revoke key 2fa audit"
            if [[ ${COMP_CWORD} -eq 2 ]]; then
                COMPREPLY=($(compgen -W "$user_cmds" -- "$cur"))
            elif [[ ${COMP_CWORD} -eq 3 ]]; then
                case "$prev" in
                    key)  COMPREPLY=($(compgen -W "add remove" -- "$cur")) ;;
                    2fa)  COMPREPLY=($(compgen -W "setup disable" -- "$cur")) ;;
                esac
            fi
            ;;
        plugin)
            local plugin_cmds="install remove list enable disable create"
            COMPREPLY=($(compgen -W "$plugin_cmds" -- "$cur"))
            ;;
        webhook)
            COMPREPLY=($(compgen -W "start stop status setup" -- "$cur"))
            ;;
        changelog)
            COMPREPLY=($(compgen -W "show tail search export" -- "$cur"))
            ;;
    esac
}

_srvctl_complete_domains() {
    local web_root="/var/www"
    if [[ -d "$web_root" ]]; then
        local domains
        domains=$(find "$web_root" -maxdepth 1 -type d ! -name "$(basename "$web_root")" -printf "%f\n" 2>/dev/null)
        COMPREPLY=($(compgen -W "$domains" -- "$cur"))
    fi
}

complete -F _srvctl_completions srvctl
