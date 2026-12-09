"""tests/test_domain_ws_proxy_real.sh için laboratuvar yardımcısı (yalnız 127.0.0.1 / unix soketi; dış ağa istek YOK).

  spawn <pidfile> <logfile> <alt-mod ...>   alt modu yeni oturumda başlatır, PID'ini yazar (kabuk: hs_kill_pidfile ile durdurur)
  upstream <soket> <istek-günlüğü>          sahte pano WebSocket süreci: istek başlıklarını günlüğe yazar;
                                            Upgrade: websocket ise 101 + ham yankı, değilse 200 'plain'
  greeter <soket> <bağlantı-günlüğü>        HTTP KONUŞMAYAN sahte süreç: bağlanınca hemen GREETING baytlarını basar (isteği okumaz), FIN yollar
  client <port> <mod> <yol> [N]             sahte tarayıcı: hs | plain | foo | post | root | hold (N eşzamanlı tünel) | rawhs | rawplain (ham bayt)
                                            | holdmix (N tünel AÇIKKEN: NORMAL = GET /, EXTRA = N+1. tünel, NORMAL2 = GET /)
Çıktı satırları: STATUS <kod>, H <başlık>: <değer>, ECHO ok|yok, HOLD <kodlar>, NORMAL|EXTRA|NORMAL2 <kod>, RAW <bayt-sayısı> <ilk baytlar>.
"""
import base64
import hashlib
import os
import socket
import subprocess
import sys
import threading

MAGIC = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"


def read_head(conn):
    buf = b""
    while b"\r\n\r\n" not in buf and len(buf) < 65536:
        chunk = conn.recv(4096)
        if not chunk:
            break
        buf += chunk
    head, _, rest = buf.partition(b"\r\n\r\n")
    return head.decode("latin-1"), rest


def parse(head):
    lines = head.split("\r\n")
    hdr = {}
    for ln in lines[1:]:
        if ":" in ln:
            k, v = ln.split(":", 1)
            hdr[k.strip().lower()] = v.strip()
    return lines[0], hdr


def upstream_main(sock_path, log_path):
    if os.path.exists(sock_path) or os.path.islink(sock_path):
        os.unlink(sock_path)
    srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    srv.bind(sock_path)
    srv.listen(64)
    print("HAZIR", flush=True)
    lock = threading.Lock()

    def handle(conn):
        try:
            head, rest = read_head(conn)
            line, h = parse(head)
            parts = line.split(" ")
            rec = "REQ %s %s" % (parts[0], parts[1] if len(parts) > 1 else "?")
            for name, key in (("upgrade", "upgrade"), ("connection", "connection"), ("cookie", "cookie"),
                              ("authorization", "authorization"), ("xff", "x-forwarded-for"), ("xri", "x-real-ip"),
                              ("host", "host"), ("xfp", "x-forwarded-proto")):
                rec += " %s=%s" % (name, h.get(key, "-").replace(" ", "_"))
            with lock:
                with open(log_path, "a") as f:
                    f.write(rec + "\n")
            if h.get("upgrade", "").lower() == "websocket":
                acc = base64.b64encode(hashlib.sha1((h.get("sec-websocket-key", "") + MAGIC).encode()).digest()).decode()
                conn.sendall(("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                              "Sec-WebSocket-Accept: %s\r\n\r\n" % acc).encode())
                if rest:
                    conn.sendall(rest)
                while True:
                    d = conn.recv(4096)
                    if not d:
                        break
                    conn.sendall(d)
            else:
                conn.sendall(b"HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: 5\r\nConnection: close\r\n\r\nplain")
        except OSError:
            pass
        finally:
            conn.close()

    while True:
        c, _ = srv.accept()
        threading.Thread(target=handle, args=(c,), daemon=True).start()


GREETING = b"UPSTREAM-SELAM-7f3a\r\n"


def greeter_main(sock_path, log_path):
    if os.path.exists(sock_path) or os.path.islink(sock_path):
        os.unlink(sock_path)
    srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    srv.bind(sock_path)
    srv.listen(64)
    print("HAZIR", flush=True)

    def handle(conn):
        try:
            with open(log_path, "a") as f:
                f.write("CONN\n")
            conn.sendall(GREETING)
            conn.shutdown(socket.SHUT_WR)
            while conn.recv(4096):
                pass
        except OSError:
            pass
        finally:
            conn.close()

    while True:
        c, _ = srv.accept()
        threading.Thread(target=handle, args=(c,), daemon=True).start()


def request(port, method, path, extra, body=b""):
    s = socket.create_connection(("127.0.0.1", port), timeout=5)
    req = "%s %s HTTP/1.1\r\nHost: example.com\r\n%s" % (method, path, extra)
    if body:
        req += "Content-Length: %d\r\n" % len(body)
    s.sendall((req + "\r\n").encode() + body)
    head, rest = read_head(s)
    line, h = parse(head)
    return s, line, h, rest


def show(line, h):
    print("STATUS %s" % line.split(" ")[1])
    for k in sorted(h):
        print("H %s: %s" % (k, h[k]))


WS_HEAD = ("Upgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\n"
           "Cookie: sid=GIZLI\r\nAuthorization: Bearer GIZLI\r\nX-Forwarded-For: 6.6.6.6\r\n")


def raw_main(port, path, upgrade):
    s = socket.create_connection(("127.0.0.1", port), timeout=5)
    s.sendall(("GET %s HTTP/1.1\r\nHost: example.com\r\n%s\r\n" % (path, WS_HEAD if upgrade else "")).encode())
    s.settimeout(3)
    got = b""
    try:
        while len(got) < 4096:
            d = s.recv(1024)
            if not d:
                break
            got += d
    except OSError:
        pass
    s.close()
    print("RAW %d %r" % (len(got), got[:200]))


def client_main(port, mode, path, n):
    if mode in ("rawhs", "rawplain"):
        raw_main(port, path, mode == "rawhs")
    elif mode == "hs":
        s, line, h, rest = request(port, "GET", path, WS_HEAD)
        show(line, h)
        if line.split(" ")[1] == "101":
            s.sendall(b"merhaba")
            got = b""
            while len(got) < 7:
                d = s.recv(64)
                if not d:
                    break
                got += d
            print("ECHO %s" % ("ok" if got == b"merhaba" else "yok"))
        s.close()
    elif mode == "plain":
        s, line, h, rest = request(port, "GET", path, "Cookie: sid=GIZLI\r\n")
        show(line, h)
        s.close()
    elif mode == "foo":
        s, line, h, rest = request(port, "GET", path, "Upgrade: foo\r\nConnection: Upgrade\r\nCookie: sid=GIZLI\r\n")
        show(line, h)
        s.close()
    elif mode == "post":
        s, line, h, rest = request(port, "POST", path, WS_HEAD, b"x")
        show(line, h)
        s.close()
    elif mode == "root":
        s, line, h, rest = request(port, "GET", path, "")
        show(line, h)
        s.close()
    elif mode == "hold":
        socks, codes = [], []
        for _ in range(n):
            s, line, h, rest = request(port, "GET", path, WS_HEAD)
            codes.append(line.split(" ")[1])
            socks.append(s)
        print("HOLD %s" % ",".join(codes))
        for s in socks:
            s.close()
    elif mode == "holdmix":
        socks, codes = [], []
        for _ in range(n):
            s, line, h, rest = request(port, "GET", path, WS_HEAD)
            codes.append(line.split(" ")[1])
            socks.append(s)
        print("HOLD %s" % ",".join(codes))
        for tag, p, extra in (("NORMAL", "/", ""), ("EXTRA", path, WS_HEAD), ("NORMAL2", "/", "")):
            s, line, h, rest = request(port, "GET", p, extra)
            print("%s %s" % (tag, line.split(" ")[1]))
            socks.append(s)
        for s in socks:
            s.close()
    else:
        sys.exit(2)


if __name__ == "__main__":
    mode = sys.argv[1]
    if mode == "spawn":
        lg = open(sys.argv[3], "ab")
        pr = subprocess.Popen([sys.executable, "-I", __file__] + sys.argv[4:], stdin=subprocess.DEVNULL, stdout=lg, stderr=lg,
                              start_new_session=True)
        with open(sys.argv[2], "w") as f:
            f.write("%d\n" % pr.pid)
        sys.exit(0)
    if mode == "upstream":
        upstream_main(sys.argv[2], sys.argv[3])
    elif mode == "greeter":
        greeter_main(sys.argv[2], sys.argv[3])
    elif mode == "client":
        client_main(int(sys.argv[2]), sys.argv[3], sys.argv[4], int(sys.argv[5]) if len(sys.argv) > 5 else 0)
    else:
        sys.exit(2)
