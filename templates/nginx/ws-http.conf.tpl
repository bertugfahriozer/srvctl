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
