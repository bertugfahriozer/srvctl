# TOKENS: DOMAIN WEB_ROOT WEB_USER PHP_VERSION SAFE_NAME
# Besleyen: lib/domain.sh — domain add akışı ve domain repair.
# Kök stanza'sı: kökün açtığı günlükler kök-yalnız dizinde; 'su' YOK.
/var/log/srvctl/{{DOMAIN}}/*.log {
    daily
    missingok
    rotate 30
    compress
    delaycompress
    notifempty
    create 640 root {{WEB_USER}}
    sharedscripts
    postrotate
        systemctl reload php{{PHP_VERSION}}-fpm > /dev/null 2>&1 || true
        systemctl reload nginx > /dev/null 2>&1 || true
        systemctl kill -s USR1 --kill-whom=main srvctl-fpm-{{SAFE_NAME}}.service > /dev/null 2>&1 || true
    endscript
}
# Web kullanıcısı stanza'sı: kiracının yazdığı iki dosya; web kullanıcısı kimliğiyle, betiksiz, glob yok.
{{WEB_ROOT}}/{{DOMAIN}}/logs/php-error.log {{WEB_ROOT}}/{{DOMAIN}}/logs/php-mail.log {
    su {{WEB_USER}} {{WEB_USER}}
    daily
    missingok
    rotate 30
    compress
    delaycompress
    notifempty
    create 640 {{WEB_USER}} {{WEB_USER}}
}
