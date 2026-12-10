# A stand-in for container registries that have used up this address's
# allowance, for the test suite (see start_fakereg in test/lib.sh).
#
# It is an HTTPS proxy: it accepts CONNECT for any host, answers TLS with the
# certificate in /w (signed by a throwaway test CA) and then replies the way
# Docker Hub does once its rate limit is reached: an anonymous request gets
# 401 with a token service, the token service hands out a token, and a
# request with a token gets 429 Too Many Requests. Nothing is forwarded.
# A manifest named in /w/digests (lines "<host> <path> <digest>", read at
# each request) is answered instead, with that digest and an empty image
# index: a registry that has that release.
# Each request is logged as "<host> <method> <path> <anon|token>".
import json
import socket
import ssl
import threading

ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
ctx.load_cert_chain("/w/leaf.pem", "/w/leaf.key")


def read_head(f):
    lines = []
    while True:
        line = f.readline()
        if not line or line in (b"\r\n", b"\n"):
            return lines
        lines.append(line.decode("latin1").rstrip("\r\n"))


def reply(conn, method, status, headers, body):
    head = "HTTP/1.1 %s\r\n%sContent-Length: %d\r\nConnection: close\r\n\r\n" % (
        status, "".join("%s: %s\r\n" % h for h in headers), len(body))
    conn.sendall(head.encode() + (b"" if method == "HEAD" else body))


def known_digest(host, path):
    try:
        with open("/w/digests") as f:
            for line in f:
                p = line.split()
                if len(p) == 3 and p[0] == host and p[1] == path:
                    return p[2]
    except OSError:
        pass
    return None


def handle(conn):
    try:
        head = read_head(conn.makefile("rb"))
        if not head or not head[0].startswith("CONNECT "):
            conn.close()
            return
        host = head[0].split()[1].rsplit(":", 1)[0]
        conn.sendall(b"HTTP/1.1 200 Connection established\r\n\r\n")
        tls = ctx.wrap_socket(conn, server_side=True)
        req = read_head(tls.makefile("rb"))
        if not req:
            tls.close()
            return
        method, path = req[0].split()[:2]
        authorised = any(h.lower().startswith("authorization:") for h in req[1:])
        print(host, method, path, "token" if authorised else "anon", flush=True)
        if host == "auth.docker.io" or "/token" in path or "/jwt/auth" in path:
            reply(tls, method, "200 OK", [("Content-Type", "application/json")],
                  json.dumps({"token": "test", "access_token": "test"}).encode())
        elif authorised and known_digest(host, path):
            reply(tls, method, "200 OK",
                  [("Content-Type", "application/vnd.oci.image.index.v1+json"),
                   ("Docker-Content-Digest", known_digest(host, path))],
                  json.dumps({"schemaVersion": 2, "mediaType": "application/vnd.oci.image.index.v1+json",
                              "manifests": []}).encode())
        elif not authorised:
            repo = path.split("/v2/", 1)[-1].rsplit("/manifests/", 1)[0]
            reply(tls, method, "401 Unauthorized",
                  [("Content-Type", "application/json"),
                   ("Www-Authenticate", 'Bearer realm="https://auth.docker.io/token",'
                    'service="registry.docker.io",scope="repository:%s:pull"' % repo)],
                  b'{"errors":[{"code":"UNAUTHORIZED"}]}')
        else:
            reply(tls, method, "429 Too Many Requests",
                  [("Content-Type", "application/json"),
                   ("Ratelimit-Limit", "100;w=21600"), ("Ratelimit-Remaining", "0;w=21600")],
                  b'{"errors":[{"code":"TOOMANYREQUESTS","message":"You have reached your pull rate limit."}]}')
        tls.close()
    except Exception as e:  # a client that gave up, a TLS error: log and go on
        print("error", e, flush=True)
        try:
            conn.close()
        except Exception:
            pass


srv = socket.socket()
srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
srv.bind(("0.0.0.0", 8080))
srv.listen(64)
print("listening", flush=True)
while True:
    c, _ = srv.accept()
    threading.Thread(target=handle, args=(c,), daemon=True).start()
