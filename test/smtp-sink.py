# A mail server that keeps what it is sent, for the email scenario: run with
# the Python of the Synapse image (standard library only), as a container on
# the scenario's network.
#
#   python -u smtp-sink.py <cert> <key> <out folder> <user> <password file>
#
# It listens on three ports: 2525 (plain, offers STARTTLS), 2526 (plain, no
# STARTTLS) and 4650 (TLS from the first byte). It speaks EHLO/HELO,
# STARTTLS, AUTH PLAIN and LOGIN (<user> and <password>; with <user> '-' no
# sign-in is asked for; the password is read from a file, so that it is on
# no command line), MAIL, RCPT, DATA, RSET, NOOP and QUIT. Each message
# it takes is written to <out folder>/<n>.eml, with lines in front saying how
# it came: X-Sink-Port, X-Sink-TLS (yes or no), X-Sink-Auth (the user signed
# in as, or none), X-Sink-From, X-Sink-To. A sign-in with a wrong password is
# answered 535 and noted in <out folder>/auth-failures. It prints each
# connection and each command it reads (only the command: never an
# argument, a credential or a line of a message).
import base64, os, socket, ssl, sys, threading

cert, key, out, user, pwfile = sys.argv[1:6]
password = open(pwfile).read().strip()
ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
ctx.load_cert_chain(cert, key)
lock = threading.Lock()
count = [0]

def serve(conn, port):
    print("connection on %d" % port, flush=True)
    tls = port == 4650
    if tls:
        try:
            conn = ctx.wrap_socket(conn, server_side=True)
        except (ssl.SSLError, OSError):
            conn.close()
            return
    f = conn.makefile("rwb")
    authed, sender, rcpts = None, None, []

    def send(line):
        f.write(line.encode() + b"\r\n")
        f.flush()

    def read():
        line = f.readline(65536)
        if not line:
            raise EOFError
        cmd = line.split(b" ", 1)[0].strip().upper()
        if cmd in (b"EHLO", b"HELO", b"STARTTLS", b"AUTH", b"MAIL", b"RCPT", b"DATA", b"RSET", b"NOOP", b"QUIT"):
            print("  %d < %s" % (port, cmd.decode()), flush=True)
        return line.rstrip(b"\r\n").decode("utf-8", "replace")

    def check(u, p):
        nonlocal authed
        if u == user and p == password:
            authed = u
            send("235 2.7.0 Authentication successful")
        else:
            with lock:
                with open(os.path.join(out, "auth-failures"), "a") as fh:
                    fh.write("%s\n" % u)
            send("535 5.7.8 Authentication credentials invalid")

    try:
        send("220 mailsink ESMTP ready")
        while True:
            line = read()
            cmd = line.split(" ", 1)[0].upper()
            arg = line[len(cmd):].strip()
            if cmd == "EHLO":
                send("250-mailsink")
                if not tls and port == 2525:
                    send("250-STARTTLS")
                send("250-AUTH PLAIN LOGIN")
                send("250 8BITMIME")
            elif cmd == "HELO":
                send("250 mailsink")
            elif cmd == "STARTTLS" and not tls and port == 2525:
                send("220 2.0.0 Ready to start TLS")
                f.close()
                try:
                    conn = ctx.wrap_socket(conn, server_side=True)
                except (ssl.SSLError, OSError) as e:
                    print("  %d STARTTLS failed: %s" % (port, type(e).__name__), flush=True)
                    conn.close()
                    return
                f = conn.makefile("rwb")
                tls, authed, sender, rcpts = True, None, None, []
            elif cmd == "AUTH":
                parts = arg.split()
                mech = parts[0].upper() if parts else ""
                if mech == "PLAIN":
                    data = parts[1] if len(parts) > 1 else None
                    if data is None:
                        send("334 ")
                        data = read()
                    try:
                        _, u, p = base64.b64decode(data).decode().split("\0")
                    except Exception:
                        send("501 5.5.2 Cannot decode")
                        continue
                    check(u, p)
                elif mech == "LOGIN":
                    if len(parts) > 1:
                        u = base64.b64decode(parts[1]).decode()
                    else:
                        send("334 VXNlcm5hbWU6")
                        u = base64.b64decode(read()).decode()
                    send("334 UGFzc3dvcmQ6")
                    p = base64.b64decode(read()).decode()
                    check(u, p)
                else:
                    send("504 5.5.4 Unrecognized authentication type")
            elif cmd == "MAIL":
                if user != "-" and not authed:
                    send("530 5.7.0 Authentication required")
                    continue
                sender, rcpts = arg.split(":", 1)[1].strip() if ":" in arg else arg, []
                send("250 2.1.0 Ok")
            elif cmd == "RCPT":
                if sender is None:
                    send("503 5.5.1 MAIL first")
                    continue
                rcpts.append(arg.split(":", 1)[1].strip() if ":" in arg else arg)
                send("250 2.1.5 Ok")
            elif cmd == "DATA":
                if not rcpts:
                    send("503 5.5.1 RCPT first")
                    continue
                send("354 End data with <CR><LF>.<CR><LF>")
                body = []
                while True:
                    l = f.readline(1 << 20)
                    if not l or l.rstrip(b"\r\n") == b".":
                        break
                    if l.startswith(b".."):
                        l = l[1:]
                    body.append(l)
                with lock:
                    count[0] += 1
                    n = count[0]
                    path = os.path.join(out, "%d.eml" % n)
                    with open(path + ".part", "wb") as fh:
                        fh.write(("X-Sink-Port: %d\r\nX-Sink-TLS: %s\r\nX-Sink-Auth: %s\r\nX-Sink-From: %s\r\nX-Sink-To: %s\r\n"
                                  % (port, "yes" if tls else "no", authed or "none", sender, ", ".join(rcpts))).encode())
                        fh.write(b"".join(body))
                    os.rename(path + ".part", path)
                sender, rcpts = None, []
                send("250 2.0.0 Ok: queued as SINK%d" % n)
            elif cmd in ("RSET", "NOOP"):
                if cmd == "RSET":
                    sender, rcpts = None, []
                send("250 2.0.0 Ok")
            elif cmd == "QUIT":
                send("221 2.0.0 Bye")
                break
            else:
                send("502 5.5.2 Command not recognized")
    except (EOFError, OSError, ssl.SSLError, UnicodeDecodeError, ValueError):
        pass
    finally:
        try:
            conn.close()
        except OSError:
            pass

def listen(port):
    s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    s.bind(("0.0.0.0", port))
    s.listen(16)
    while True:
        c, _ = s.accept()
        threading.Thread(target=serve, args=(c, port), daemon=True).start()

for p in (2525, 2526):
    threading.Thread(target=listen, args=(p,), daemon=True).start()
print("listening", flush=True)
listen(4650)
