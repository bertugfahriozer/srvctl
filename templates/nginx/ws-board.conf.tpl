# TOKENS: WS_SOCKET LOG_DIR WS_CONN_IP
# Besleyen: lib/edge.sh — yalnız 'srvctl domain ws-proxy <alan> on' (OPT-IN). SRVCTL ÜRETİR — elle düzenlemeyin; 'off' siler.
# Soket yolu alan adından TÜRETİLİR; komut satırından ya da kiracıdan değer girmez. add_header ve error_log KASITLI YOK.
# Bağlantı sınırı AYRI bölgede (conn_per_ip_ws; conf.d/srvctl-ws.conf tanımlar): WS bağlantıları vhost geneli conn_per_ip sayacını tüketmez. WS_CONN_IP: conf/srvctl.conf.
location = /ws/board {
    limit_except GET { deny all; }

    limit_conn conn_per_ip_ws {{WS_CONN_IP}};

    access_log {{LOG_DIR}}/access.log srvctl_ws;

    proxy_pass http://unix:{{WS_SOCKET}};
    proxy_http_version 1.1;
    proxy_set_header Upgrade $srvctl_ws_upgrade;
    proxy_set_header Connection $srvctl_ws_connection;
    proxy_set_header Host $host;
    proxy_set_header X-Forwarded-For $remote_addr;
    proxy_set_header X-Real-IP $remote_addr;
    proxy_set_header X-Forwarded-Proto $scheme;
    proxy_set_header Cookie "";
    proxy_set_header Authorization "";
    proxy_hide_header X-Powered-By;
    proxy_buffering off;
    proxy_connect_timeout 5s;
    proxy_send_timeout 75s;
    proxy_read_timeout 75s;
}
