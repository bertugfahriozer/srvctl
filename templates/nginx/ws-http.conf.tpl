# srvctl: ws-proxy ortak http tanımları. SRVCTL ÜRETİR. Sabit içerik.
map $http_upgrade $srvctl_ws_upgrade {
    default         "";
    "~*^websocket$" websocket;
}
map $http_upgrade $srvctl_ws_connection {
    default         close;
    "~*^websocket$" upgrade;
}
log_format srvctl_ws '$remote_addr - [$time_local] "$request_method $uri" $status $body_bytes_sent $request_time $upstream_status';
# /ws/board'a ÖZEL bağlantı bölgesi: açık WebSocket bağlantıları vhost geneli conn_per_ip sayacını tüketmesin (limit_conn sayısı ws-board.conf.tpl'de).
limit_conn_zone $binary_remote_addr zone=conn_per_ip_ws:10m;
