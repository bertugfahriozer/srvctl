; TOKENS: DOMAIN SAFE_NAME
; Besleyen: lib/domain.sh — _domain_render_fpm_unit (satır ~516).
; ═══════════════════════════════════════════════
;  srvctl per-domain FPM master — {{DOMAIN}}
;  (pool bölümü pool.conf.tpl'den eklenir)
; ═══════════════════════════════════════════════
[global]
pid = /run/srvctl/fpm-{{SAFE_NAME}}.pid
error_log = /var/log/srvctl/{{DOMAIN}}/php-fpm-master.log
daemonize = no
