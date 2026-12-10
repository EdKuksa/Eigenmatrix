# shellcheck shell=bash
# ----------------------------------------------------------------- users ----
#
# Accounts and invite codes, through Synapse's admin API. eigenmatrix uses an
# account of its own for that (EIGENMATRIX_ADMIN_USER, default eigenmatrix-admin):
# created on first use with the shared-secret registration API, as an admin of
# user type "support" (kept out of the user directory), with no password
# anybody knows; its access token is kept in the secrets folder and never
# printed, and a new one comes from eigenmatrix's own registration
# (admin_token). See docs/users.md.
#
# The API calls run in a small Python program inside the homeserver's
# container (users_py), so nothing beyond Docker is needed on the host and
# the homeserver is reached on its own port whatever BIND_ADDRESS is. Tokens
# and passwords go to it on standard input, never on a command line.
#
# With AUTH=mas the accounts are the sign-in service's: the same commands
# work on them through its admin API (reached from the same container, on
# the stack's network), and through Synapse's for what only Synapse knows
# (last seen, user types, suspension). See admin_token_mas for eigenmatrix's
# credentials then, and docs/authentication.md for the differences.

USER_USAGE="usage: eigenmatrix user <command>
  user list [--all]                          accounts on this server (--all: with bridged accounts)
  user show <name>                           one account: state, admin, email addresses, link to the sign-in provider
  user add <name> [--admin] [--generate]     create an account (--generate: make up a password)
  user password <name> [--generate] [--keep-sessions]
                                             set a new password (logs out every device unless --keep-sessions)
  user lock <name> | unlock <name>           stop or allow logging in, keeping everything
  user suspend <name> | unsuspend <name>     read-only: may log in and read, not send or join
  user devices <name> [--json]               list devices of an account
  user logout-device <name> <device_id>      sign out one device of an account
  user logout-all <name> [--yes]             sign out every device of an account
  user deactivate <name> [--erase] [--yes]   close the account (for good with AUTH=synapse)
  user reactivate <name>                  open a deactivated account again (AUTH=mas only)
  user admin <name> on|off                   make or stop making it a server admin
  user email <name> [<address> | --remove <address>]
                                             list its email addresses, add one (counted as confirmed) or remove one
  user link <name> <subject>                 sign in to it through the sign-in provider as the person with that subject
  user link --from-file <file>               the same for many: one '<name> <subject>' per line, all or none
  user unlink <name>                         remove its link to the sign-in provider
  user unlink --all [--yes]                  remove every account's link (for another provider)
  user sign-out <name>                       end every session of the account
  user offboard <name> [--deactivate [--erase]] [--dry-run] [--yes]
                                             log out of enabled bridges, end sessions, lock (or deactivate), drop double puppeting and report
A name is 'alice' or '@alice:<your server name>'. See docs/users.md."

INVITE_USAGE="usage: eigenmatrix invite <command>
  invite create [--uses N] [--expires DAYS|never]   a sign-up code (default: one use, 7 days)
  invite list                                       codes and how often each was used
  invite revoke <code>                              delete a code
  invite revoke --all-unused                         withdraw every code that can still be used
Needs REGISTRATION=invite in config.env. See docs/users.md."

users_py() {
  cat <<'PY'
import sys, os, json, re, time, calendar, base64, hmac, hashlib, urllib.request, urllib.error, urllib.parse
import yaml

HS = "http://localhost:8008"
# AUTH=mas: the sign-in service on the stack's network, its OAuth endpoints
# and its admin API (on a listener of its own, not published).
INTERNAL_LP, MODE, MAS_CLIENT, MAS_API_PORT, OP, ARGS = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5], sys.argv[6:]
MAS_WEB = "http://mas:8080"
MAS_API = "http://mas:%s/api/admin/v1" % MAS_API_PORT
_in = sys.stdin.read().split("\n", 3)
TOKEN = _in[0].strip() if _in else ""
SECRET = _in[1] if len(_in) > 1 else ""
MAS_SECRET = _in[2].strip() if len(_in) > 2 else ""
EXTRA = _in[3] if len(_in) > 3 else ""
CONF = yaml.safe_load(open("/data/homeserver.yaml"))
SERVER = CONF["server_name"]
INTERNAL = "@%s:%s" % (INTERNAL_LP, SERVER)
MEDIA_HS = HS
if CONF.get("enable_media_repo") is False and isinstance(CONF.get("instance_map"), dict):
    _mr = CONF["instance_map"].get("media_repository")
    if isinstance(_mr, dict) and _mr.get("host"):
        MEDIA_HS = "http://%s:8085" % _mr["host"]

def out(*fields):
    print("\t".join(str(f) for f in fields))

def call(method, path, body=None, token=None, tries=6, base=None):
    data = None if body is None else json.dumps(body).encode()
    tok = TOKEN if token is None else token
    headers = {"Content-Type": "application/json"}
    if tok:
        headers["Authorization"] = "Bearer " + tok
    return request((base or HS) + path, method, data, headers, tries)

def call_media(method, path, body=None, token=None, tries=6):
    return call(method, path, body=body, token=token, tries=tries, base=MEDIA_HS)

MAX_RESP_BYTES = 16 * 1024 * 1024

class _NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None

_OPENER = urllib.request.build_opener(_NoRedirect())

def request(url, method, data, headers, tries=6):
    for attempt in range(tries):
        req = urllib.request.Request(url, data=data, method=method)
        for k, v in headers.items():
            req.add_header(k, v)
        try:
            with _OPENER.open(req, timeout=120) as r:
                raw = r.read(MAX_RESP_BYTES + 1)
                if len(raw) > MAX_RESP_BYTES:
                    return 0, {"errcode": "M_TOO_LARGE", "error": "response exceeded 16 MiB limit"}
                return r.status, (json.loads(raw) if raw else {})
        except urllib.error.HTTPError as e:
            raw = e.read(MAX_RESP_BYTES)
            try:
                j = json.loads(raw) if raw else {}
            except ValueError:
                j = {"error": raw.decode(errors="replace")[:200]}
            if e.code == 429 and attempt < tries - 1:
                time.sleep(min(j.get("retry_after_ms", 2000), 10000) / 1000.0 + 0.2)
                continue
            return e.code, j
        except (urllib.error.URLError, OSError) as e:
            if attempt < tries - 1:
                time.sleep(2)
                continue
            return 0, {"errcode": "M_UNREACHABLE", "error": str(e)}

def q(s):
    return urllib.parse.quote(s, safe="")

def q_seg(s):
    if not s or s in (".", ".."):
        fail(400, {"errcode": "M_INVALID_PARAM", "error": "invalid path segment"})
    return urllib.parse.quote(s, safe="")

def fail(status, j):
    out("error", status, j.get("errcode", "-"), j.get("error", "-"))
    sys.exit(1)

def need(status, j, ok=(200,)):
    if status not in ok:
        fail(status, j)
    return j

# --- the sign-in service (AUTH=mas)
# Its admin API takes a token of eigenmatrix's client (client credentials,
# valid five minutes): fetched by each run of this program when first
# needed, kept in memory only. Its errors are {"errors": [{"title": ...}]};
# they are printed as "error <status> MAS <title>" (MAS_UNREACHABLE when it
# did not answer, MAS_CLIENT when it refused the client).
def mas_title(j):
    if isinstance(j, dict):
        e = j.get("errors")
        if isinstance(e, list) and e and isinstance(e[0], dict) and e[0].get("title"):
            return e[0]["title"]
        return j.get("error_description") or j.get("error") or "-"
    return "-"

def mas_fail(status, j, code="MAS"):
    out("error", status, "MAS_UNREACHABLE" if status == 0 else code, mas_title(j))
    sys.exit(1)

_MAS_TOKEN = []
def mas_token():
    if not _MAS_TOKEN:
        if not MAS_SECRET:
            mas_fail(401, {"error": "eigenmatrix has no client secret for it"}, "MAS_CLIENT")
        basic = base64.b64encode(("%s:%s" % (q(MAS_CLIENT), q(MAS_SECRET))).encode()).decode()
        s, j = request(MAS_WEB + "/oauth2/token", "POST",
                       urllib.parse.urlencode({"grant_type": "client_credentials", "scope": "urn:mas:admin"}).encode(),
                       {"Content-Type": "application/x-www-form-urlencoded", "Authorization": "Basic " + basic})
        if s != 200 or not isinstance(j, dict) or not j.get("access_token"):
            mas_fail(s, j, "MAS_CLIENT")
        _MAS_TOKEN.append(j["access_token"])
    return _MAS_TOKEN[0]

def mas_raw(method, path, body=None):
    data = None if body is None else json.dumps(body).encode()
    return request(MAS_API + path, method, data,
                   {"Content-Type": "application/json", "Authorization": "Bearer " + mas_token()})

def mas(method, path, body=None, ok=(200,)):
    s, j = mas_raw(method, path, body)
    if s not in ok:
        mas_fail(s, j)
    return j

def qs(params):
    return "?" + urllib.parse.urlencode(params)

def mas_all(path, params=None):
    """Every item of a list, page by page."""
    items, p = [], dict(params or {})
    p["page[first]"] = 100
    while True:
        j = mas("GET", path + qs(p))
        data = j.get("data") or []
        items.extend(data)
        if not data or not (j.get("links") or {}).get("next"):
            return items
        p["page[after]"] = data[-1]["id"]

def localpart(name):
    return name[1:].split(":", 1)[0]

def mas_user(name):
    """The sign-in service's record of a local account, or None."""
    if not name.endswith(":" + SERVER):
        return None
    s, j = mas_raw("GET", "/users/by-username/" + q(localpart(name)))
    if s == 404:
        return None
    if s != 200:
        mas_fail(s, j)
    return j["data"]

def mas_need_user(name):
    m = mas_user(name)
    if m is None:
        out("error", 404, "MAS", "the sign-in service has no account %s (it is only in Synapse's database)" % name)
        sys.exit(1)
    return m

def overlay(u, m):
    """A Synapse account record with what the sign-in service decides (its
    admin flag, locked, deactivated); the record as it is without one."""
    if m is None:
        return u
    a = m["attributes"]
    r = dict(u)
    r["hs_admin"] = bool(u.get("admin"))
    r["admin"] = bool(a.get("admin"))
    r["deactivated"] = bool(a.get("deactivated_at"))
    r["locked"] = bool(a.get("locked_at"))
    # (Synapse's own flags, kept: double puppeting counts an account locked
    # or deactivated by either, the homeserver's appservice path by neither.)
    r["hs_deactivated"] = bool(u.get("deactivated"))
    r["hs_locked"] = bool(u.get("locked"))
    return r

def mas_users_by_name():
    return {"@%s:%s" % (m["attributes"]["username"], SERVER): m for m in mas_all("/users")}

def mas_admin(name, m, flag):
    """Admin in both: the sign-in service's flag (who may ask for admin
    access, which is what makes a token an admin's) and Synapse's own
    column (what Synapse's admin API and its own checks read)."""
    # (The service makes an account in Synapse as it makes it, so Synapse
    # has it; Synapse refuses to make one through its admin API anyway.)
    mas("POST", "/users/%s/set-admin" % m["id"], {"admin": flag})
    need(*call("PUT", "/_synapse/admin/v2/users/" + q(name), {"admin": flag}))

def mas_time(ms):
    return None if ms is None else time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(ms / 1000))

def mas_ms(t):
    return None if not t else calendar.timegm(time.strptime(t[:19], "%Y-%m-%dT%H:%M:%S")) * 1000

def mas_tokens():
    """The sign-in service's registration tokens that are not revoked, as
    Synapse lists its own."""
    return [{"id": t["id"], "token": t["attributes"]["token"], "uses_allowed": t["attributes"].get("usage_limit"),
             "completed": t["attributes"].get("times_used") or 0, "pending": 0,
             "expiry_time": mas_ms(t["attributes"].get("expires_at"))}
            for t in mas_all("/user-registration-tokens", {"filter[revoked]": "false"})]

# Application services (bridges, the call service, the webhook bot): the
# registrations the homeserver uses, plus those of bridges switched off (on
# standard input), whose accounts are still there.
def registrations():
    docs = []
    for f in CONF.get("app_service_config_files") or []:
        try:
            docs.append(yaml.safe_load(open(f)))
        except Exception:
            pass
    if EXTRA.strip():
        try:
            docs.extend(yaml.safe_load_all(EXTRA))
        except Exception:
            pass
    regs, seen = [], set()
    for d in docs:
        if not isinstance(d, dict) or str(d.get("id")) in seen:
            continue
        rid = str(d.get("id"))
        seen.add(rid)
        label = {"matrix-rtc-authorisation": "the call service",
                 "matrix-hookshot": "the webhook service",
                 "eigenmatrix": "eigenmatrix's own registration",
                 "doublepuppet": "double puppeting's registration"}.get(rid, "the %s bridge" % rid)
        users = []
        for u in ((d.get("namespaces") or {}).get("users") or []):
            if isinstance(u, dict) and u.get("exclusive") and u.get("regex"):
                rx = str(u["regex"])
                bare = rx.replace("\\.", "").lstrip("^").rstrip("$")
                users.append((re.compile(rx), not re.search(r"[.*+?\[\](){}|\\]", bare)))
        regs.append({"label": label, "sender": "@%s:%s" % (d.get("sender_localpart"), SERVER), "users": users})
    return regs

REGS = None
def classify(name, user_type=None):
    """(type, reason it is protected or '', note) for an account."""
    global REGS
    if REGS is None:
        REGS = registrations()
    if name == INTERNAL:
        return "internal", "it is eigenmatrix's own account for the admin API", "eigenmatrix"
    for r in REGS:
        if name == r["sender"]:
            return "bot", "it belongs to %s" % r["label"], r["label"]
        for rx, literal in r["users"]:
            if rx.match(name):
                if literal:
                    return "bot", "it is the bot of %s" % r["label"], r["label"]
                return "bridge", "it is a bridged account of %s (it stands for someone on another network)" % r["label"], r["label"]
    if user_type in ("bot", "support"):
        return "bot", "", "user type " + user_type
    return "person", "", ""

def state(u):
    if u.get("deactivated"):
        return "deactivated"
    if u.get("locked"):
        return "locked"
    if u.get("suspended"):
        return "suspended"
    return "active"

def get_user(name):
    s, j = call("GET", "/_synapse/admin/v2/users/" + q(name))
    if s == 404:
        return None
    return need(s, j)

def all_users():
    users, start = [], 0
    while True:
        s, j = call("GET", "/_synapse/admin/v2/users?from=%d&limit=500&guests=false&deactivated=true&locked=true" % start)
        need(s, j)
        users.extend(j.get("users", []))
        if "next_token" not in j:
            return users
        start = int(j["next_token"])

def when(ts):
    return time.strftime("%Y-%m-%d %H:%M", time.gmtime(ts / 1000)) if ts else "-"

_ANSI_RE = re.compile(r"\x1b\[[0-9:;<=>?]*[ -/]*[@-~]|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)|\x1b[@-Z\\-_]|\x9b[0-9:;<=>?]*[ -/]*[@-~]|\x9d[^\x07\x1b\x9c]*(?:\x07|\x1b\\|\x9c)")
_CTRL_RE = re.compile(r"[\x00-\x1f\x7f-\x9f]+")
def clean_text(s):
    if s is None:
        return ""
    s = _ANSI_RE.sub("", str(s))
    return _CTRL_RE.sub(" ", s).strip()

def human_bytes(b):
    if b is None:
        return "-"
    n = float(b)
    for u in ("bytes", "KB", "MB", "GB", "TB", "PB"):
        if n < 1024 or u == "PB":
            return "%d %s" % (int(n), u) if u == "bytes" else "%.1f %s" % (n, u)
        n /= 1024.0

# --- links to the sign-in provider ('eigenmatrix user link'): with
# Synapse's own sign-in its external ids (auth_provider = the provider's
# idp_id), with the sign-in service its upstream links (to the provider's
# id there). The provider is the first argument after the name.

def links_of(name, prov):
    """The subjects the account is linked to at the provider."""
    if MODE == "mas":
        m = mas_user(name)
        if m is None:
            return []
        return [l["attributes"]["subject"] for l in mas_all("/upstream-oauth-links", {"filter[user]": m["id"], "filter[provider]": prov})]
    u = get_user(name) or {}
    return [e["external_id"] for e in (u.get("external_ids") or []) if e.get("auth_provider") == prov]

def unlink_ids(name, ids, keep):
    """An account's links set to <keep>. Synapse forgets in its cache only the
    links it is given, not those it removes (which would go on signing in
    until it restarts): the whole list is given again first."""
    need(*call("PUT", "/_synapse/admin/v2/users/" + q(name), {"external_ids": ids}))
    need(*call("PUT", "/_synapse/admin/v2/users/" + q(name), {"external_ids": keep}))

def linked_to(prov, sub):
    """The account linked to <sub> at the provider, or None."""
    if MODE == "mas":
        ls = mas_all("/upstream-oauth-links", {"filter[provider]": prov, "filter[subject]": sub})
        uid = next((l["attributes"].get("user_id") for l in ls if l["attributes"].get("user_id")), None)
        if uid is None:
            return None
        return "@%s:%s" % (mas("GET", "/users/" + uid)["data"]["attributes"]["username"], SERVER)
    s, j = call("GET", "/_synapse/admin/v1/auth_providers/%s/users/%s" % (q(prov), q(sub)))
    if s == 404:
        return None
    return need(s, j)["user_id"]

# A request asked again while the homeserver gives no answer or a 5xx one
# (starting, or getting its database connections back after the database
# server restarted), for up to a minute; then its last answer.
def steady(method, path):
    deadline = time.time() + 60
    while True:
        s, j = call(method, path)
        if not (s == 0 or 500 <= s <= 599) or time.time() >= deadline:
            return s, j
        time.sleep(2)

# The credential: invalid only when the homeserver says so (401), not an
# admin only when it says so (403); any other answer is an error (exit 1),
# never taken for either.
if OP == "whoami":
    s, j = steady("GET", "/_matrix/client/v3/account/whoami")
    if s == 401:
        out("invalid", j.get("errcode", s), s)
        sys.exit(0)
    if s != 200:
        fail(s, {"errcode": j.get("errcode", "-"), "error": "the homeserver did not answer as it should for a minute: %s" % j.get("error", "-")})
    s2, j2 = steady("GET", "/_synapse/admin/v2/users/" + q(j["user_id"]))
    if s2 not in (200, 403):
        fail(s2, {"errcode": j2.get("errcode", "-"), "error": "the homeserver did not answer as it should for a minute: %s" % j2.get("error", "-")})
    out("ok" if s2 == 200 else "notadmin", j["user_id"])

elif OP == "logout":
    s, j = call("POST", "/_matrix/client/v3/logout", {})
    if s in (200, 401):
        out("ok", s)
        sys.exit(0)
    fail(s, j)

elif OP == "register":   # localpart admin(0/1) user_type(-) displayname(-); password on stdin
    lp, admin, utype, dname = ARGS
    s, j = call("GET", "/_synapse/admin/v1/register", token="")
    nonce = need(s, j)["nonce"]
    # The shared secret: from its file.
    shared = open(CONF["registration_shared_secret_path"]).read().strip()
    mac = hmac.new(shared.encode(), digestmod=hashlib.sha1)
    mac.update(nonce.encode() + b"\x00" + lp.encode() + b"\x00" + SECRET.encode() + b"\x00" + (b"admin" if admin == "1" else b"notadmin"))
    body = {"nonce": nonce, "username": lp, "password": SECRET, "admin": admin == "1"}
    if utype != "-":
        mac.update(b"\x00" + utype.encode())
        body["user_type"] = utype
    if dname != "-":
        body["displayname"] = dname
    body["mac"] = mac.hexdigest()
    s, j = call("POST", "/_synapse/admin/v1/register", body, token="")
    need(s, j)
    out("ok", j.get("access_token", ""))

elif OP == "internal-access":   # check|login; the token on stdin is eigenmatrix's registration's
    # -> unregistered (the homeserver does not have that registration) | missing (no such account)
    #    | notadmin | notours (not of user type "support": not made by eigenmatrix)
    #    | ok (check) | ok <a new access token of the account> (login)
    # The registration's token acts as the account itself (user_id), which
    # changes nothing; only the login makes something, a device.
    s, j = call("GET", "/_matrix/client/v3/account/whoami?user_id=" + q(INTERNAL))
    if s == 401:
        out("unregistered", j.get("errcode", "-"))
        sys.exit(0)
    if s == 403 and "has not registered" in str(j.get("error", "")):
        out("missing")
        sys.exit(0)
    need(s, j)
    s, u = call("GET", "/_synapse/admin/v2/users/%s?user_id=%s" % (q(INTERNAL), q(INTERNAL)))
    if s == 403:
        out("notadmin")
        sys.exit(0)
    need(s, u)
    if u.get("user_type") != "support":
        out("notours")
        sys.exit(0)
    if u.get("deactivated") or u.get("locked"):
        out("deactivated" if u.get("deactivated") else "locked")
        sys.exit(0)
    if ARGS[0] == "check":
        out("ok")
        sys.exit(0)
    s, j = call("POST", "/_matrix/client/v3/login", {"type": "m.login.application_service",
        "identifier": {"type": "m.id.user", "user": INTERNAL},
        "initial_device_display_name": "eigenmatrix"})
    need(s, j)
    # Its earlier devices (eigenmatrix's: named so, or the unnamed one the
    # shared-secret registration made) end: their tokens stop working.
    tok, mine = j["access_token"], j.get("device_id")
    # (If that fails, the new token is still handed over, and the earlier
    # ones are said to be left: "kept".)
    s, d = call("GET", "/_synapse/admin/v2/users/%s/devices" % q(INTERNAL), token=tok)
    left = "kept"
    if s == 200:
        old = [x["device_id"] for x in d.get("devices", [])
               if x.get("device_id") != mine and (x.get("display_name") or "eigenmatrix") == "eigenmatrix"]
        if not old or call("POST", "/_synapse/admin/v2/users/%s/delete_devices" % q(INTERNAL), {"devices": old}, token=tok)[0] == 200:
            left = "ended"
    out("ok", tok, left)

elif OP == "classify":
    out(*classify(ARGS[0]))

elif OP == "info":       # name -> state admin type reason note erased admin-in-Synapse
    u = get_user(ARGS[0])
    if MODE == "mas":
        m = mas_user(ARGS[0])
        if u is None and m is not None:
            u = {"name": ARGS[0]}   # (not in Synapse yet)
        u = None if u is None else overlay(u, m)
    if u is None:
        out("missing")
    else:
        t, why, note = classify(u["name"], u.get("user_type"))
        out("user", state(u), "yes" if u.get("admin") else "no", t, why or "-", note or "-", "yes" if u.get("erased") else "no",
            "yes" if u.get("hs_admin", u.get("admin")) else "no",
            "deactivated" if u.get("deactivated") or u.get("hs_deactivated") else "locked" if u.get("locked") or u.get("hs_locked") else state(u))

elif OP == "admins" and MODE == "mas":   # the same, admins being the sign-in service's
    for m in mas_all("/users", {"filter[admin]": "true", "filter[status]": "active"}):
        name = "@%s:%s" % (m["attributes"]["username"], SERVER)
        d = get_user(name) or {}
        if classify(name, d.get("user_type"))[0] == "person" and not d.get("suspended"):
            print(name)

elif OP == "admins":     # active people who are admins, one per line
    for u in all_users():
        if u.get("admin") and not u.get("deactivated") and not u.get("locked") \
                and classify(u["name"], u.get("user_type"))[0] == "person":
            d = get_user(u["name"]) or {}
            if not d.get("suspended"):
                print(u["name"])

elif OP == "list":       # all(0/1) provider(-: no column for it)
    rows, hidden = [], {}
    prov = ARGS[1] if len(ARGS) > 1 and ARGS[1] != "-" else None
    # (Which accounts are linked to the provider, with the sign-in service.)
    mas_linked = set(l["attributes"].get("user_id") for l in mas_all("/upstream-oauth-links", {"filter[provider]": prov})) if prov and MODE == "mas" else set()
    def linked(u, m):
        if MODE == "mas":
            return "yes" if m is not None and m["id"] in mas_linked else "-"
        return "yes" if any(e.get("auth_provider") == prov for e in (u.get("external_ids") or [])) else "-"
    order = {"person": 0, "bot": 1, "internal": 2, "bridge": 3}
    # With AUTH=mas: admin, locked and deactivated as the sign-in service has
    # them; accounts it has that Synapse does not list yet, too.
    masu = mas_users_by_name() if MODE == "mas" else {}
    seen = set()
    for u in all_users():
        seen.add(u["name"])
        t, why, note = classify(u["name"], u.get("user_type"))
        if t == "bridge" and ARGS[0] != "1":
            hidden[note] = hidden.get(note, 0) + 1
            continue
        u = overlay(u, masu.get(u["name"]))
        if t != "bridge" and (not u.get("deactivated") or prov):
            u = overlay(get_user(u["name"]) or u, masu.get(u["name"]))   # only the full record has 'suspended'
        rows.append((order[t], u["name"], "yes" if u.get("admin") else "no", state(u), t, when(u.get("last_seen_ts")), linked(u, masu.get(u["name"])), note))
    for name, m in masu.items():
        if name not in seen:
            u = overlay({"name": name}, m)
            t, why, note = classify(name)
            rows.append((order[t], name, "yes" if u.get("admin") else "no", state(u), t, "-", linked(u, m), note))
    rows.sort()
    w = max([len(r[1]) for r in rows] + [4])
    fmt = "%-" + str(w) + "s  %-5s  %-11s  %-8s  %-16s  " + ("%-8s  " if prov else "") + "%s"
    print((fmt % (("NAME", "ADMIN", "STATE", "TYPE", "LAST SEEN (UTC)") + (("PROVIDER",) if prov else ()) + ("",))).rstrip())
    for r in rows:
        print((fmt % (r[1:6] + ((r[6],) if prov else ()) + r[7:])).rstrip())
    if hidden:
        print()
        print("Not shown: %d bridged account%s (%s), which stand for people on other networks." % (
            sum(hidden.values()), "" if sum(hidden.values()) == 1 else "s",
            ", ".join("%s: %d" % (k, v) for k, v in sorted(hidden.items()))))
        print("Show them too with: eigenmatrix user list --all")

elif OP == "create":     # localpart admin(0/1): an account with no password (made for a link to the provider)
    name = "@%s:%s" % (ARGS[0], SERVER)
    if get_user(name) is not None:
        out("error", 400, "M_USER_IN_USE", "the account exists")
        sys.exit(1)
    need(*call("PUT", "/_synapse/admin/v2/users/" + q(name), {"admin": ARGS[1] == "1"}), ok=(200, 201))
    out("ok")

elif OP == "set":        # name json  (only for an existing account; PUT would create one)
    if get_user(ARGS[0]) is None:
        out("error", 404, "M_NOT_FOUND", "no such account")
        sys.exit(1)
    body = json.loads(ARGS[1])
    if SECRET:
        body["password"] = SECRET
    need(*call("PUT", "/_synapse/admin/v2/users/" + q(ARGS[0]), body))
    out("ok")

elif OP == "suspend":    # name true|false
    need(*call("PUT", "/_synapse/admin/v1/suspend/" + q(ARGS[0]), {"suspend": ARGS[1] == "true"}))
    out("ok")

elif OP == "deactivate": # name erase(0/1)
    need(*call("POST", "/_synapse/admin/v1/deactivate/" + q(ARGS[0]), {"erase": ARGS[1] == "1"}))
    out("ok")

elif OP == "registration":   # what the running homeserver offers for sign-up
    s, j = call("POST", "/_matrix/client/v3/register", {}, token="")
    flows = [st for f in j.get("flows", []) for st in f.get("stages", [])]
    out("token" if "m.login.registration_token" in flows else ("closed" if s == 403 else "other"))

elif OP == "invite-new" and MODE == "mas":   # the same, a registration token of the sign-in service
    mas("POST", "/user-registration-tokens", {"token": ARGS[0], "usage_limit": None if ARGS[1] == "-" else int(ARGS[1]),
        "expires_at": None if ARGS[2] == "-" else mas_time(int(ARGS[2]))}, ok=(201,))
    out("ok")

elif OP == "invite-new":     # code uses(-) expiry_ms(-)
    body = {"token": ARGS[0]}
    body["uses_allowed"] = None if ARGS[1] == "-" else int(ARGS[1])
    body["expiry_time"] = None if ARGS[2] == "-" else int(ARGS[2])
    need(*call("POST", "/_synapse/admin/v1/registration_tokens/new", body))
    out("ok")

elif OP == "invite-list":
    if MODE == "mas":
        toks = mas_tokens()
    else:
        toks = need(*call("GET", "/_synapse/admin/v1/registration_tokens")).get("registration_tokens", [])
    toks = sorted(toks, key=lambda t: (t.get("expiry_time") or 2**62, t["token"]))
    if not toks:
        print("No invite codes. Create one with: eigenmatrix invite create")
        sys.exit(0)
    now = time.time() * 1000
    w = max([len(t["token"]) for t in toks] + [4])
    fmt = "%-" + str(w) + "s  %-14s  %-16s  %s"
    print(fmt % ("CODE", "USED", "EXPIRES (UTC)", "STATUS"))
    for t in toks:
        allowed, done, pend = t.get("uses_allowed"), t.get("completed", 0), t.get("pending", 0)
        exp = t.get("expiry_time")
        if exp is not None and exp < now:
            st = "expired"
        elif allowed is not None and done >= allowed:
            st = "used up"
        elif allowed is not None and done + pend >= allowed:
            st = "in use (a sign-up with it is under way)"
        else:
            st = "valid"
        used = "%d of %s" % (done, "unlimited" if allowed is None else allowed)
        print(fmt % (t["token"], used, when(exp) if exp else "never", st))

elif OP == "invite-del" and MODE == "mas":   # revoked (the service keeps it, as revoked; not listed)
    ids = [t["id"] for t in mas_tokens() if t["token"] == ARGS[0]]
    if not ids:
        out("missing")
    else:
        mas("POST", "/user-registration-tokens/%s/revoke" % ids[0])
        out("ok")

elif OP == "invite-del":
    s, j = call("DELETE", "/_synapse/admin/v1/registration_tokens/" + q(ARGS[0]))
    if s == 404:
        out("missing")
    else:
        need(s, j)
        out("ok")

elif OP == "link-many":  # prov name subject [name subject ...] -> bad <name> <why> lines (and nothing written), or ok/have <name> <subject> lines
    prov, pairs = ARGS[0], list(zip(ARGS[1::2], ARGS[2::2]))
    bad, todo = [], []
    for name, sub in pairs:
        u = get_user(name)
        m = mas_user(name) if MODE == "mas" else None
        if u is None and m is None:
            bad.append((name, "there is no such account"))
            continue
        r = overlay(u or {"name": name}, m)
        why = classify(name, (u or {}).get("user_type"))[1]
        if why:
            bad.append((name, why))
            continue
        if r.get("deactivated"):
            bad.append((name, "it is deactivated"))
            continue
        who = linked_to(prov, sub)
        if who == name:
            todo.append((name, sub, "have"))
            continue
        if who is not None:
            bad.append((name, "the subject '%s' is linked to %s already" % (sub, who)))
            continue
        mine = links_of(name, prov)
        if mine:
            bad.append((name, "it is linked to another subject ('%s'); unlink it first" % mine[0]))
            continue
        todo.append((name, sub, "new"))
    if bad:
        for name, why in bad:
            out("bad", name, why)
        sys.exit(0)
    for name, sub, how in todo:
        if how == "have":
            out("have", name, sub)
            continue
        if MODE == "mas":
            mas("POST", "/upstream-oauth-links", {"user_id": mas_need_user(name)["id"], "provider_id": prov, "subject": sub}, ok=(201,))
        else:
            u = get_user(name)
            ids = [{"auth_provider": e["auth_provider"], "external_id": e["external_id"]} for e in (u.get("external_ids") or [])]
            ids.append({"auth_provider": prov, "external_id": sub})
            need(*call("PUT", "/_synapse/admin/v2/users/" + q(name), {"external_ids": ids}))
        out("ok", name, sub)

elif OP == "unlink-all": # prov -> ok <how many links removed>
    prov, n = ARGS[0], 0
    if MODE == "mas":
        for l in mas_all("/upstream-oauth-links", {"filter[provider]": prov}):
            mas("DELETE", "/upstream-oauth-links/" + l["id"], ok=(200, 204))
            n += 1
    else:
        for u in all_users():
            full = get_user(u["name"]) or {}
            ids = [{"auth_provider": e["auth_provider"], "external_id": e["external_id"]} for e in (full.get("external_ids") or [])]
            keep = [e for e in ids if e["auth_provider"] != prov]
            if len(keep) != len(ids):
                unlink_ids(u["name"], ids, keep)
                n += len(ids) - len(keep)
    out("ok", n)

elif OP == "sessions":   # since(ms) -> <account> <session> <when (UTC)> lines: with AUTH=synapse every device of people's accounts (when: last seen), with AUTH=mas the sessions made since then
    since = int(ARGS[0])
    if MODE == "mas":
        names = {m["id"]: "@%s:%s" % (m["attributes"]["username"], SERVER) for m in mas_all("/users")}
        for kind in ("compat-sessions", "oauth2-sessions", "user-sessions"):
            for x in mas_all("/" + kind, {"filter[status]": "active"}):
                a = x["attributes"]
                made = mas_ms(a.get("created_at")) or 0
                uid = a.get("user_id")
                if made >= since and uid in names and classify(names[uid])[0] == "person":
                    print("%s\t%s %s\t%s" % (names[uid], kind[:-1], a.get("device_id") or x["id"], when(made)))
    else:
        for u in all_users():
            if u.get("deactivated") or classify(u["name"], u.get("user_type"))[0] != "person":
                continue
            s, j = call("GET", "/_synapse/admin/v2/users/%s/devices" % q(u["name"]))
            for d in (j.get("devices") or []) if s == 200 else []:
                print("%s\tdevice %s\t%s" % (u["name"], d["device_id"], when(d.get("last_seen_ts"))))

elif OP == "sign-out":   # name -> ok <how many sessions ended>
    n = 0
    if MODE == "mas":
        m = mas_need_user(ARGS[0])
        for kind in ("compat-sessions", "oauth2-sessions", "user-sessions"):
            for x in mas_all("/" + kind, {"filter[user]": m["id"], "filter[status]": "active"}):
                mas("POST", "/%s/%s/finish" % (kind, x["id"]), ok=(200, 400))
                n += 1
    else:
        s, j = call("GET", "/_synapse/admin/v2/users/%s/devices" % q(ARGS[0]))
        devs = [d["device_id"] for d in need(s, j).get("devices", [])]
        if devs:
            need(*call("POST", "/_synapse/admin/v2/users/%s/delete_devices" % q(ARGS[0]), {"devices": devs}))
        n = len(devs)
    out("ok", n)

elif OP == "invite-open":    # -> the codes that can still be used, one per line
    now = time.time() * 1000
    if MODE == "mas":
        toks = mas_tokens()
    else:
        toks = need(*call("GET", "/_synapse/admin/v1/registration_tokens")).get("registration_tokens", [])
    for t in toks:
        allowed, done = t.get("uses_allowed"), t.get("completed", 0) + t.get("pending", 0)
        if (t.get("expiry_time") is None or t["expiry_time"] > now) and (allowed is None or done < allowed):
            print(t["token"])

elif OP == "links":        # name prov -> one subject per line
    for sub in links_of(ARGS[0], ARGS[1]):
        print(sub)

elif OP == "link":       # name prov subject -> ok | have | taken <account> | other <subject>
    name, prov, sub = ARGS
    who = linked_to(prov, sub)
    if who == name:
        out("have")
        sys.exit(0)
    if who is not None:
        out("taken", who)
        sys.exit(0)
    mine = links_of(name, prov)
    if mine:
        out("other", mine[0])
        sys.exit(0)
    if MODE == "mas":
        m = mas_need_user(name)
        s, j = mas_raw("POST", "/upstream-oauth-links", {"user_id": m["id"], "provider_id": prov, "subject": sub})
        if s == 409:
            out("taken", "-")
            sys.exit(0)
        if s != 201:
            mas_fail(s, j)
    else:
        # The admin API sets the whole list: the account's other links kept.
        u = get_user(name)
        ids = [{"auth_provider": e["auth_provider"], "external_id": e["external_id"]} for e in (u.get("external_ids") or [])]
        ids.append({"auth_provider": prov, "external_id": sub})
        s, j = call("PUT", "/_synapse/admin/v2/users/" + q(name), {"external_ids": ids})
        if s == 409:
            out("taken", "-")
            sys.exit(0)
        need(s, j)
    out("ok")

elif OP == "unlink":     # name prov -> ok <how many> (0: there was none)
    name, prov = ARGS
    n = 0
    if MODE == "mas":
        m = mas_user(name)
        for l in ([] if m is None else mas_all("/upstream-oauth-links", {"filter[user]": m["id"], "filter[provider]": prov})):
            mas("DELETE", "/upstream-oauth-links/" + l["id"], ok=(200, 204))
            n += 1
    else:
        u = get_user(name) or {}
        ids = [{"auth_provider": e["auth_provider"], "external_id": e["external_id"]} for e in (u.get("external_ids") or [])]
        keep = [e for e in ids if e["auth_provider"] != prov]
        n = len(ids) - len(keep)
        if n:
            unlink_ids(name, ids, keep)
    out("ok", n)

# --- the sign-in service's accounts (AUTH=mas)

elif OP == "site":       # what the running service offers: passwords, password sign-up with a code, providers, all asking for a code
    j = mas("GET", "/site-config")
    provs = mas_all("/upstream-oauth-providers", {"filter[enabled]": "true"})
    out("site", "yes" if j.get("password_login_enabled") else "no",
        "yes" if j.get("password_registration_enabled") and j.get("password_registration_token_required") else "no",
        len(provs), "yes" if provs and all(p["attributes"].get("registration_token_required") for p in provs) else "no")

elif OP == "internal-session":   # eigenmatrix's own account there, and a new admin token for it -> ok token created(0/1)
    m, created = mas_user(INTERNAL), 0
    if m is None:
        body = {"username": INTERNAL_LP, "displayname": "eigenmatrix"}
        s, j = mas_raw("POST", "/users", body)
        if s == 409 and "reserved" in mas_title(j):
            # Synapse has the name: eigenmatrix's own account from before the
            # switch (a server switches with no account but this one; see
            # mas_require_migrated), which the service takes over.
            body["skip_homeserver_check"] = True
            s, j = mas_raw("POST", "/users", body)
        if s != 201:
            mas_fail(s, j)
        m, created = j["data"], 1
    a = m["attributes"]
    if a.get("deactivated_at") or a.get("locked_at"):
        out("deactivated" if a.get("deactivated_at") else "locked")
        sys.exit(0)
    # Its earlier sessions (all eigenmatrix's: made with its client) end.
    for p in mas_all("/personal-sessions", {"filter[actor_user]": m["id"], "filter[owner_client]": MAS_CLIENT, "filter[status]": "active"}):
        mas("POST", "/personal-sessions/%s/revoke" % p["id"])
    j = mas("POST", "/personal-sessions", {"actor_user_id": m["id"], "human_name": "eigenmatrix",
            "scope": "urn:matrix:client:api:* urn:synapse:admin:*"}, ok=(201,))
    tok = j["data"]["attributes"]["access_token"]
    # In Synapse, of user type "support" (out of the user directory), as on
    # Synapse's own sign-in.
    for i in range(30):
        s, u = call("GET", "/_synapse/admin/v2/users/" + q(INTERNAL), token=tok)
        if s == 200:
            break
        time.sleep(1)
    need(s, u)
    if u.get("user_type") != "support":
        need(*call("PUT", "/_synapse/admin/v2/users/" + q(INTERNAL), {"user_type": "support"}, token=tok))
    out("ok", tok, created)

elif OP == "internal-unadmin":  # no admin flag for it there (the move copies Synapse's) -> ok | removed
    m = mas_user(INTERNAL)
    if m is None or not m["attributes"].get("admin"):
        out("ok")
        sys.exit(0)
    mas("POST", "/users/%s/set-admin" % m["id"], {"admin": False})
    out("removed")

elif OP == "mas-add":    # localpart admin(0/1); password on stdin (none: an account without one)
    name = "@%s:%s" % (ARGS[0], SERVER)
    s, j = mas_raw("POST", "/users", {"username": ARGS[0]})
    if s == 409:
        t = mas_title(j)
        out("error", s, "M_USER_IN_USE" if "exists" in t else "MAS_RESERVED", t)
        sys.exit(1)
    if s != 201:
        mas_fail(s, j)
    m = j["data"]
    if SECRET:
        mas("POST", "/users/%s/set-password" % m["id"], {"password": SECRET, "skip_password_check": True}, ok=(204,))
    if ARGS[1] == "1":
        mas_admin(name, m, True)
    out("ok")

elif OP == "mas-password":   # name logout(0/1); password on stdin
    m = mas_need_user(ARGS[0])
    mas("POST", "/users/%s/set-password" % m["id"], {"password": SECRET, "skip_password_check": True}, ok=(204,))
    if ARGS[1] == "1":
        # Signed out everywhere: apps (OAuth 2.0 and older ones) and the
        # browser sessions at the service, which could sign apps in again.
        for kind in ("compat-sessions", "oauth2-sessions", "user-sessions"):
            for x in mas_all("/" + kind, {"filter[user]": m["id"], "filter[status]": "active"}):
                mas("POST", "/%s/%s/finish" % (kind, x["id"]), ok=(200, 400))   # (400: it ended meanwhile)
    out("ok")

elif OP == "mas-lock":   # name lock|unlock
    m = mas_need_user(ARGS[0])
    mas("POST", "/users/%s/%s" % (m["id"], ARGS[1]))
    out("ok")

elif OP == "mas-admin":  # name on|off
    m = mas_need_user(ARGS[0])
    mas_admin(ARGS[0], m, ARGS[1] == "on")
    if ARGS[1] == "off":
        # A session keeps the admin scope it was given: those with it end,
        # and the older apps' (compatibility) sessions, which may have it
        # without saying so (moved from Synapse's own sign-in).
        admin_scope = {"filter[scope]": "urn:synapse:admin:*", "filter[status]": "active"}
        for x in mas_all("/oauth2-sessions", dict(admin_scope, **{"filter[user]": m["id"]})):
            mas("POST", "/oauth2-sessions/%s/finish" % x["id"], ok=(200, 400))
        for x in mas_all("/personal-sessions", dict(admin_scope, **{"filter[actor_user]": m["id"]})):
            mas("POST", "/personal-sessions/%s/revoke" % x["id"], ok=(200, 400))
        for x in mas_all("/compat-sessions", {"filter[user]": m["id"], "filter[status]": "active"}):
            mas("POST", "/compat-sessions/%s/finish" % x["id"], ok=(200, 400))
    out("ok")

elif OP == "mas-deactivate":   # name erase(0/1)
    m = mas_need_user(ARGS[0])
    mas("POST", "/users/%s/deactivate" % m["id"], {"skip_erase": ARGS[1] != "1"})
    out("ok")

elif OP == "mas-reactivate":   # name
    m = mas_need_user(ARGS[0])
    mas("POST", "/users/%s/reactivate" % m["id"])
    out("ok")
# --- email addresses on an account ('user email'): the homeserver's own
# accounts' through its admin API (an address set there counts as
# confirmed), the sign-in service's through its admin API (the same).

elif OP == "emails" and MODE == "mas":   # name -> one address per line
    m = mas_need_user(ARGS[0])
    for e in mas_all("/user-emails", {"filter[user]": m["id"]}):
        print(e["attributes"]["email"])

elif OP == "emails":
    u = get_user(ARGS[0])
    if u is None:
        out("error", 404, "M_NOT_FOUND", "no such account")
        sys.exit(1)
    for t in u.get("threepids") or []:
        if t.get("medium") == "email":
            print(t["address"])

elif OP == "email-add" and MODE == "mas":   # name address -> ok | have
    m = mas_need_user(ARGS[0])
    if any(e["attributes"]["email"].lower() == ARGS[1].lower() for e in mas_all("/user-emails", {"filter[user]": m["id"]})):
        out("have")
        sys.exit(0)
    s, j = mas_raw("POST", "/user-emails", {"user_id": m["id"], "email": ARGS[1]})
    if s == 409:
        out("error", s, "MAS_IN_USE", "another account has that address")
        sys.exit(1)
    if s != 201:
        mas_fail(s, j)
    out("ok")

elif OP == "email-add":    # name address -> ok | have
    u = get_user(ARGS[0])
    if u is None:
        out("error", 404, "M_NOT_FOUND", "no such account")
        sys.exit(1)
    tp = [{"medium": t["medium"], "address": t["address"]} for t in u.get("threepids") or []]
    if any(t["medium"] == "email" and t["address"].lower() == ARGS[1].lower() for t in tp):
        out("have")
        sys.exit(0)
    s, j = call("GET", "/_synapse/admin/v1/threepid/email/users/" + q(ARGS[1].lower()))
    if s == 200 and j.get("user_id") and j["user_id"] != ARGS[0]:
        out("error", 409, "M_THREEPID_IN_USE", "another account (%s) has that address" % j["user_id"])
        sys.exit(1)
    tp.append({"medium": "email", "address": ARGS[1]})
    need(*call("PUT", "/_synapse/admin/v2/users/" + q(ARGS[0]), {"threepids": tp}))
    out("ok")

elif OP == "email-del" and MODE == "mas":   # name address -> ok | missing
    m = mas_need_user(ARGS[0])
    ids = [e["id"] for e in mas_all("/user-emails", {"filter[user]": m["id"]}) if e["attributes"]["email"].lower() == ARGS[1].lower()]
    if not ids:
        out("missing")
        sys.exit(0)
    for i in ids:
        mas("DELETE", "/user-emails/" + i, ok=(204,))
    out("ok")

elif OP == "email-del":    # name address -> ok | missing
    u = get_user(ARGS[0])
    if u is None:
        out("error", 404, "M_NOT_FOUND", "no such account")
        sys.exit(1)
    tp = [{"medium": t["medium"], "address": t["address"]} for t in u.get("threepids") or []]
    keep = [t for t in tp if not (t["medium"] == "email" and t["address"].lower() == ARGS[1].lower())]
    if len(keep) == len(tp):
        out("missing")
        sys.exit(0)
    need(*call("PUT", "/_synapse/admin/v2/users/" + q(ARGS[0]), {"threepids": keep}))
    out("ok")

elif OP == "purge-remote":   # before_ts (ms) -> how many cached files of other servers it deleted
    j = need(*call_media("POST", "/_synapse/admin/v1/purge_media_cache?before_ts=" + q(ARGS[0])))
    out(j.get("deleted", 0))

elif OP == "bot-login":      # user_id -> ok <access_token> <device_id>
    j = need(*call("POST", "/_synapse/admin/v1/users/%s/login" % q(ARGS[0]), {}))
    out("ok", j.get("access_token", ""), j.get("device_id", ""))

elif OP == "bot-device-login":  # user_id display_name (password in SECRET) -> ok <access_token> <device_id>
    j = need(*call("POST", "/_matrix/client/v3/login", {
        "type": "m.login.password",
        "identifier": {"type": "m.id.user", "user": ARGS[0]},
        "password": SECRET,
        "initial_device_display_name": ARGS[1],
    }, token=""))
    out("ok", j.get("access_token", ""), j.get("device_id", ""))

elif OP == "room-create":    # name (bot access token on stdin) -> ok <room_id>
    # Always create a brand-new private room owned exclusively by the bot
    # (never resolve or auto-join a predictable public alias).
    j = need(*call("POST", "/_matrix/client/v3/createRoom", {
        "preset": "private_chat",
        "visibility": "private",
        "name": ARGS[0],
    }))
    out("ok", j["room_id"])

elif OP == "user-devices":   # user_id json(0/1)
    j = need(*call("GET", "/_synapse/admin/v2/users/%s/devices" % q_seg(ARGS[0])))
    devs = j.get("devices") or []
    items = [{
        "device_id": d.get("device_id") or "",
        "display_name": d.get("display_name"),
        "last_seen_ip": d.get("last_seen_ip"),
        "last_seen_ts": d.get("last_seen_ts"),
        "last_seen_user_agent": d.get("last_seen_user_agent"),
    } for d in devs]
    if ARGS[1] == "1":
        doc = {"schema": 1, "user_id": ARGS[0], "devices": items}
        if MODE == "mas":
            doc["mas_sessions_note"] = "AUTH=mas is active; sign-in sessions are also managed by the Matrix Authentication Service."
        print(json.dumps(doc))
    else:
        if not items:
            print("No devices for %s." % clean_text(ARGS[0]))
        else:
            w = max([len(clean_text(d["device_id"])) for d in items] + [9])
            fmt = "%-" + str(w) + "s  %-22s  %-16s  %-15s  %s"
            print((fmt % ("DEVICE ID", "DISPLAY NAME", "LAST SEEN (UTC)", "LAST IP", "USER AGENT")).rstrip())
            for d in items:
                dn = clean_text(d["display_name"] or "-")[:22]
                ip = clean_text(d["last_seen_ip"] or "-")
                ua = clean_text(d["last_seen_user_agent"] or "-")
                print((fmt % (clean_text(d["device_id"]), dn, when(d["last_seen_ts"]), ip, ua)).rstrip())
        if MODE == "mas":
            print()
            print("Note: AUTH=mas is active; sign-in sessions are also managed by the Matrix Authentication Service.")

elif OP == "user-logout-device":   # user_id device_id
    s, j = call("DELETE", "/_synapse/admin/v2/users/%s/devices/%s" % (q_seg(ARGS[0]), q_seg(ARGS[1])))
    if s == 404:
        out("missing")
        sys.exit(0)
    need(s, j)
    out("ok")

elif OP == "room-list":      # limit search_term json(0/1)
    p = {"limit": int(ARGS[0])}
    if ARGS[1]:
        p["search_term"] = ARGS[1]
    j = need(*call("GET", "/_synapse/admin/v1/rooms" + qs(p)))
    rooms = j.get("rooms") or []
    total = j.get("total_rooms", len(rooms))
    items = [{
        "room_id": r.get("room_id") or "",
        "name": r.get("name"),
        "canonical_alias": r.get("canonical_alias"),
        "joined_members": r.get("joined_members", 0),
        "joined_local_members": r.get("joined_local_members", 0),
        "version": r.get("version"),
        "creator": r.get("creator"),
        "encryption": r.get("encryption"),
        "federatable": bool(r.get("federatable", False)),
        "public": bool(r.get("public", False)),
    } for r in rooms]
    if ARGS[2] == "1":
        print(json.dumps({"schema": 1, "total_rooms": total, "rooms": items}))
    else:
        if not items:
            print("No rooms found.")
        else:
            w = max([len(clean_text(r["room_id"])) for r in items] + [7])
            fmt = "%-" + str(w) + "s  %7s  %5s  %-3s  %-3s  %s"
            print((fmt % ("ROOM ID", "MEMBERS", "LOCAL", "VER", "ENC", "NAME / ALIAS")).rstrip())
            for r in items:
                label = clean_text(r["name"] or r["canonical_alias"] or "-")
                if r["name"] and r["canonical_alias"]:
                    label = "%s (%s)" % (clean_text(r["name"]), clean_text(r["canonical_alias"]))
                print((fmt % (clean_text(r["room_id"]), clean_text(r["joined_members"]), clean_text(r["joined_local_members"]),
                              clean_text(r["version"] or "-"), "yes" if r["encryption"] else "no", label)).rstrip())
            print()
            print("Total rooms: %s" % clean_text(total))

elif OP == "room-show":      # room_id json(0/1)
    s, j = call("GET", "/_synapse/admin/v1/rooms/" + q_seg(ARGS[0]))
    if s == 404:
        out("missing")
        sys.exit(0)
    j = need(s, j)
    sm, jm = call("GET", "/_synapse/admin/v1/rooms/%s/members" % q_seg(ARGS[0]))
    members = (jm.get("members") or []) if sm == 200 else []
    sb, jb = call("GET", "/_synapse/admin/v1/rooms/%s/block" % q_seg(ARGS[0]))
    blocked = bool(jb.get("block", False)) if sb == 200 else False
    doc = {
        "schema": 1,
        "room_id": j.get("room_id") or ARGS[0],
        "name": j.get("name"),
        "topic": j.get("topic"),
        "canonical_alias": j.get("canonical_alias"),
        "creator": j.get("creator"),
        "version": j.get("version"),
        "encryption": j.get("encryption"),
        "federatable": bool(j.get("federatable", False)),
        "public": bool(j.get("public", False)),
        "join_rules": j.get("join_rules"),
        "guest_access": j.get("guest_access"),
        "history_visibility": j.get("history_visibility"),
        "joined_members": j.get("joined_members", len(members)),
        "joined_local_members": j.get("joined_local_members", 0),
        "state_events": j.get("state_events"),
        "blocked": blocked,
        "members": members,
    }
    if ARGS[1] == "1":
        print(json.dumps(doc))
    else:
        print("room_id           %s" % clean_text(doc["room_id"]))
        print("name              %s" % clean_text(doc["name"] or "-"))
        print("canonical_alias   %s" % clean_text(doc["canonical_alias"] or "-"))
        print("topic             %s" % clean_text(doc["topic"] or "-"))
        print("creator           %s" % clean_text(doc["creator"] or "-"))
        print("version           %s" % clean_text(doc["version"] or "-"))
        print("encryption        %s" % clean_text(doc["encryption"] or "none"))
        print("federatable       %s" % ("yes" if doc["federatable"] else "no"))
        print("public            %s" % ("yes" if doc["public"] else "no"))
        print("join_rules        %s" % clean_text(doc["join_rules"] or "-"))
        print("blocked           %s" % ("yes" if blocked else "no"))
        print("members           %s (%s local)" % (clean_text(doc["joined_members"]), clean_text(doc["joined_local_members"])))
        for m in members:
            print("  - %s" % clean_text(m))

elif OP == "room-join":      # room_id user_id
    need(*call("POST", "/_synapse/admin/v1/join/" + q_seg(ARGS[0]), {"user_id": ARGS[1]}))
    out("ok")

elif OP == "room-make-admin":  # room_id user_id
    need(*call("POST", "/_synapse/admin/v1/rooms/%s/make_room_admin" % q_seg(ARGS[0]), {"user_id": ARGS[1]}))
    out("ok")

elif OP == "room-block":     # room_id true|false
    need(*call("PUT", "/_synapse/admin/v1/rooms/%s/block" % q_seg(ARGS[0]), {"block": ARGS[1] == "true"}))
    out("ok")

elif OP == "room-delete":    # room_id purge(0/1) block(0/1)
    j = need(*call("DELETE", "/_synapse/admin/v2/rooms/" + q_seg(ARGS[0]), {"purge": ARGS[1] == "1", "block": ARGS[2] == "1"}))
    out("ok", j.get("delete_id", ""))

elif OP == "report-list":    # limit json(0/1)
    j = need(*call("GET", "/_synapse/admin/v1/event_reports" + qs({"limit": int(ARGS[0])})))
    reps = j.get("event_reports") or []
    total = j.get("total", len(reps))
    items = [{
        "id": r.get("id"),
        "received_ts": r.get("received_ts"),
        "room_id": r.get("room_id"),
        "event_id": r.get("event_id"),
        "user_id": r.get("user_id"),
        "sender": r.get("sender"),
        "reason": r.get("reason"),
        "score": r.get("score"),
        "name": r.get("name"),
    } for r in reps]
    if ARGS[1] == "1":
        print(json.dumps({"schema": 1, "total": total, "reports": items}))
    else:
        if not items:
            print("No event reports.")
        else:
            fmt = "%-6s  %-16s  %-30s  %-22s  %-22s  %s"
            print((fmt % ("ID", "RECEIVED (UTC)", "ROOM ID", "REPORTER", "SENDER", "REASON")).rstrip())
            for r in items:
                print((fmt % (clean_text(r["id"]), when(r["received_ts"]), clean_text(r["room_id"] or "-")[:30],
                              clean_text(r["user_id"] or "-")[:22], clean_text(r["sender"] or "-")[:22],
                              clean_text(r["reason"] or "-"))).rstrip())
            print()
            print("Total reports: %s" % clean_text(total))

elif OP == "report-show":    # report_id json(0/1)
    s, j = call("GET", "/_synapse/admin/v1/event_reports/" + q_seg(ARGS[0]))
    if s == 404:
        out("missing")
        sys.exit(0)
    j = need(s, j)
    doc = {
        "schema": 1,
        "id": j.get("id"),
        "received_ts": j.get("received_ts"),
        "room_id": j.get("room_id"),
        "event_id": j.get("event_id"),
        "user_id": j.get("user_id"),
        "sender": j.get("sender"),
        "reason": j.get("reason"),
        "score": j.get("score"),
        "name": j.get("name"),
        "canonical_alias": j.get("canonical_alias"),
        "event_json": j.get("event_json"),
    }
    if ARGS[1] == "1":
        print(json.dumps(doc))
    else:
        print("id                %s" % clean_text(doc["id"]))
        print("received          %s UTC" % when(doc["received_ts"]))
        print("room_id           %s" % clean_text(doc["room_id"] or "-"))
        print("room_name         %s" % clean_text(doc["name"] or "-"))
        print("event_id          %s" % clean_text(doc["event_id"] or "-"))
        print("reporter          %s" % clean_text(doc["user_id"] or "-"))
        print("sender            %s" % clean_text(doc["sender"] or "-"))
        print("score             %s" % (clean_text(doc["score"]) if doc["score"] is not None else "-"))
        print("reason            %s" % clean_text(doc["reason"] or "-"))
        ev = doc.get("event_json") or {}
        if isinstance(ev, dict):
            print("event_type        %s" % clean_text(ev.get("type") or "-"))
            body = (ev.get("content") or {}).get("body") if isinstance(ev.get("content"), dict) else None
            if body is not None:
                print("event_body        %s" % clean_text(body))

elif OP == "report-delete":  # report_id
    s, j = call("DELETE", "/_synapse/admin/v1/event_reports/" + q_seg(ARGS[0]))
    if s == 404:
        out("missing")
        sys.exit(0)
    need(s, j)
    out("ok")

elif OP == "media-list":     # scope(user|room) target limit json(0/1)
    scope, target, lim, jflag = ARGS[0], ARGS[1], int(ARGS[2]), ARGS[3]
    items = []
    if scope == "user":
        j = need(*call_media("GET", "/_synapse/admin/v1/users/%s/media" % q_seg(target) + qs({"limit": lim})))
        for m in (j.get("media") or []):
            items.append({
                "media_id": m.get("media_id") or "",
                "media_type": m.get("media_type"),
                "media_length": m.get("media_length"),
                "upload_name": m.get("upload_name"),
                "created_ts": m.get("created_ts"),
                "quarantined_by": m.get("quarantined_by"),
                "safe_from_quarantine": bool(m.get("safe_from_quarantine", False)),
            })
    else:
        j = need(*call_media("GET", "/_synapse/admin/v1/room/%s/media" % q_seg(target)))
        for origin in ("local", "remote"):
            for entry in (j.get(origin) or []):
                if len(items) >= lim:
                    break
                raw = str(entry)
                if raw.startswith("mxc://"):
                    raw = raw[6:]
                srv, mid = raw.split("/", 1) if "/" in raw else (SERVER, raw)
                items.append({
                    "media_id": mid,
                    "server_name": srv,
                    "origin": origin,
                    "media_type": None,
                    "media_length": None,
                    "upload_name": None,
                    "created_ts": None,
                    "quarantined_by": None,
                    "safe_from_quarantine": None,
                })
    if jflag == "1":
        print(json.dumps({"schema": 1, "scope": scope, "target": target, "media": items}))
    else:
        if not items:
            print("No media found for %s %s." % (clean_text(scope), clean_text(target)))
        elif scope == "user":
            w = max([len(clean_text(m["media_id"])) for m in items] + [8])
            fmt = "%-" + str(w) + "s  %-22s  %10s  %-16s  %-11s  %-9s  %s"
            print((fmt % ("MEDIA ID", "TYPE", "SIZE", "CREATED (UTC)", "QUARANTINED", "PROTECTED", "UPLOAD NAME")).rstrip())
            for m in items:
                qby = "yes" if m["quarantined_by"] else "no"
                prot = "yes" if m["safe_from_quarantine"] else "no"
                print((fmt % (clean_text(m["media_id"]), clean_text(m["media_type"] or "-")[:22],
                              human_bytes(m["media_length"]), when(m["created_ts"]), qby, prot,
                              clean_text(m["upload_name"] or "-"))).rstrip())
        else:
            fmt = "%-6s  %-28s  %s"
            print(fmt % ("ORIGIN", "SERVER", "MEDIA ID"))
            for m in items:
                print(fmt % (clean_text(m.get("origin") or "-"), clean_text(m.get("server_name") or "-"), clean_text(m["media_id"])))

elif OP == "media-quarantine":  # kind(item|room|user) arg1 [arg2]
    kind = ARGS[0]
    if kind == "item":
        need(*call_media("POST", "/_synapse/admin/v1/media/quarantine/%s/%s" % (q_seg(ARGS[1]), q_seg(ARGS[2])), {}))
        out("ok", 1)
    elif kind == "room":
        j = need(*call_media("POST", "/_synapse/admin/v1/room/%s/media/quarantine" % q_seg(ARGS[1]), {}))
        out("ok", j.get("num_quarantined", 0))
    else:
        j = need(*call_media("POST", "/_synapse/admin/v1/user/%s/media/quarantine" % q_seg(ARGS[1]), {}))
        out("ok", j.get("num_quarantined", 0))

elif OP == "media-unquarantine":  # server media_id
    need(*call_media("POST", "/_synapse/admin/v1/media/unquarantine/%s/%s" % (q_seg(ARGS[0]), q_seg(ARGS[1])), {}))
    out("ok")

elif OP == "media-protect":  # protect|unprotect media_id
    if ARGS[0] not in ("protect", "unprotect"):
        fail(400, {"errcode": "M_INVALID_PARAM", "error": "invalid protect operation"})
    need(*call_media("POST", "/_synapse/admin/v1/media/%s/%s" % (ARGS[0], q_seg(ARGS[1])), {}))
    out("ok")

elif OP == "media-delete":   # server media_id
    s, j = call_media("DELETE", "/_synapse/admin/v1/media/%s/%s" % (q_seg(ARGS[0]), q_seg(ARGS[1])))
    if s == 404 and j.get("errcode") == "M_NOT_FOUND":
        out("missing")
        sys.exit(0)
    j = need(s, j)
    out("ok", j.get("total", len(j.get("deleted_media") or [])))

elif OP == "federation-list":  # limit json(0/1)
    j = need(*call("GET", "/_synapse/admin/v1/federation/destinations" + qs({"limit": int(ARGS[0])})))
    dests = j.get("destinations") or []
    total = j.get("total", len(dests))
    items = [{
        "destination": d.get("destination") or "",
        "retry_last_ts": d.get("retry_last_ts", 0),
        "retry_interval": d.get("retry_interval", 0),
        "failure_ts": d.get("failure_ts"),
        "last_successful_stream_ordering": d.get("last_successful_stream_ordering"),
    } for d in dests]
    if ARGS[1] == "1":
        print(json.dumps({"schema": 1, "total": total, "destinations": items}))
    else:
        if not items:
            print("No federation destinations.")
        else:
            w = max([len(clean_text(d["destination"])) for d in items] + [11])
            fmt = "%-" + str(w) + "s  %-8s  %-14s  %-16s  %s"
            print((fmt % ("DESTINATION", "STATUS", "RETRY (MS)", "FAILURE (UTC)", "LAST STREAM")).rstrip())
            for d in items:
                st = "failing" if d["failure_ts"] else "ok"
                ls = "-" if d["last_successful_stream_ordering"] is None else clean_text(d["last_successful_stream_ordering"])
                print((fmt % (clean_text(d["destination"]), st, clean_text(d["retry_interval"]), when(d["failure_ts"]), ls)).rstrip())
            print()
            print("Total destinations: %s" % clean_text(total))

elif OP == "federation-show":  # dest json(0/1)
    s, j = call("GET", "/_synapse/admin/v1/federation/destinations/" + q_seg(ARGS[0]))
    if s == 404:
        out("missing")
        sys.exit(0)
    j = need(s, j)
    doc = {
        "schema": 1,
        "destination": j.get("destination") or ARGS[0],
        "retry_last_ts": j.get("retry_last_ts", 0),
        "retry_interval": j.get("retry_interval", 0),
        "failure_ts": j.get("failure_ts"),
        "last_successful_stream_ordering": j.get("last_successful_stream_ordering"),
    }
    if ARGS[1] == "1":
        print(json.dumps(doc))
    else:
        print("destination       %s" % clean_text(doc["destination"]))
        print("status            %s" % ("failing" if doc["failure_ts"] else "ok"))
        print("failure_since     %s" % (when(doc["failure_ts"]) + " UTC" if doc["failure_ts"] else "-"))
        print("retry_last        %s" % (when(doc["retry_last_ts"]) + " UTC" if doc["retry_last_ts"] else "-"))
        print("retry_interval    %s ms" % clean_text(doc["retry_interval"]))
        print("last_stream       %s" % (clean_text(doc["last_successful_stream_ordering"]) if doc["last_successful_stream_ordering"] is not None else "-"))

elif OP == "federation-reset":  # dest
    s, j = call("POST", "/_synapse/admin/v1/federation/destinations/%s/reset_connection" % q_seg(ARGS[0]), {})
    if s == 404:
        out("missing")
        sys.exit(0)
    need(s, j)
    out("ok")

elif OP == "stats":          # json(0/1)
    MAX_PAGES = 500
    ju = need(*call("GET", "/_synapse/admin/v2/users?limit=1&guests=false&deactivated=false"))
    users_total = ju.get("total", 0)
    jr = need(*call("GET", "/_synapse/admin/v1/rooms?limit=1"))
    rooms_total = jr.get("total_rooms", 0)
    media_users, media_count, media_bytes, start = 0, 0, 0, 0
    for _page in range(MAX_PAGES):
        jm = need(*call("GET", "/_synapse/admin/v1/statistics/users/media?limit=100&from=%d" % start))
        if _page == 0:
            media_users = jm.get("total", 0)
        for u in (jm.get("users") or []):
            media_count += int(u.get("media_count") or 0)
            media_bytes += int(u.get("media_length") or 0)
        nxt = jm.get("next_token")
        if nxt is None:
            break
        nxt = int(nxt)
        if nxt <= start:
            break
        start = nxt
    fed_total, fed_failing, fstart = 0, 0, 0
    for _page in range(MAX_PAGES):
        jf = need(*call("GET", "/_synapse/admin/v1/federation/destinations?limit=100&from=%d" % fstart))
        fdests = jf.get("destinations") or []
        if _page == 0:
            fed_total = jf.get("total", len(fdests))
        fed_failing += sum(1 for d in fdests if d.get("failure_ts"))
        fnxt = jf.get("next_token")
        if fnxt is None:
            break
        fnxt = int(fnxt)
        if fnxt <= fstart:
            break
        fstart = fnxt
    doc = {
        "schema": 1,
        "users": {"total": users_total, "media_users": media_users},
        "rooms": {"total": rooms_total},
        "media": {"total_count": media_count, "total_bytes": media_bytes},
        "federation": {"destinations": fed_total, "failing": fed_failing},
    }
    if ARGS[0] == "1":
        print(json.dumps(doc))
    else:
        print("Server statistics (%s):" % clean_text(SERVER))
        print("  users             %d active (%d with uploaded media)" % (users_total, media_users))
        print("  rooms             %d" % rooms_total)
        print("  media             %d file(s), %s" % (media_count, human_bytes(media_bytes)))
        print("  federation        %d destination(s) (%d failing)" % (fed_total, fed_failing))

else:
    sys.exit("unknown operation " + OP)
PY
}

# Run one operation of users_py in the homeserver's container. Standard
# input: the access token, a password or empty line, the client secret for
# the sign-in service's admin API (AUTH=mas) or empty line, then the
# registrations of bridges that are switched off (their accounts are still
# there).
users_api() { # <op> [args...]  (stdin from api_input)
  local mode=synapse; [ "$AUTH" != mas ] || mode=mas
  compose exec -T synapse python -c "$(users_py)" "$EIGENMATRIX_ADMIN_USER" "$mode" "$MAS_ADMIN_CLIENT_ID" "$MAS_ADMIN_API_PORT" "$@"
}

api_input() { # [token] [password]
  printf '%s\n%s\n' "${1:-}" "${2:-}"
  if [ "$AUTH" = mas ]; then printf '%s\n' "${MAS_ADMIN_CLIENT_SECRET:-}"; else echo; fi
  printf '%s' "$API_DISABLED_REGS"
}

# The registrations of bridges that are switched off, for api_input: read
# once, by need_homeserver, as svc_read reads them; where each bridge's
# files are used (bridge_dir: still in its own folder until the 'up' that
# moves them).
API_DISABLED_REGS=""
load_disabled_registrations() {
  local name reg rc
  API_DISABLED_REGS=""
  for name in $(bridge_folders); do
    [ -z "${BRIDGE_TROUBLE[$name]-}" ] || continue
    # A command that only reads (doctor) leaves out one it would refuse
    # and names it instead (BRIDGE_TROUBLE), as enabled_bridges does.
    rc=0
    if [ "$CMD_READS_ONLY" = 1 ] || [ "$OFFBOARD_SOFT_BRIDGES" = 1 ]; then
      SVC_SOFT=1 svc_io read "$(bridge_dir "$name")/registration.yaml.disabled" || rc=$?
      [ "$rc" != 3 ] || { BRIDGE_TROUBLE[$name]="$SVC_REFUSAL"; continue; }
      reg="$SVC_OUT"
    else
      svc_read "$(bridge_dir "$name")/registration.yaml.disabled" reg || rc=$?
    fi
    [ "$rc" != 0 ] || API_DISABLED_REGS+="---"$'\n'"$reg"
  done
}

# Run an admin API operation with eigenmatrix's own credential. Prints its
# output; an API error ends eigenmatrix with Synapse's message.
API_SECRET=""   # set by a caller for a single call, never taken from the environment
api() { # <op> [args...]   (password, if any, in API_SECRET)
  local out rc=0
  out="$(api_input "$ADMIN_TOKEN" "${API_SECRET:-}" | users_api "$@")" || rc=$?
  [ "$rc" = 0 ] || api_die "$out"
  printf '%s\n' "$out"
}

# The message for an operation's error line (or other output).
api_err_text() { # <output of users_api>
  local out="$1" st code msg txt
  case "$out" in
    error$'\t'*)
      st="$(echo "$out" | cut -f2)"; code="$(echo "$out" | cut -f3)"; msg="$(echo "$out" | cut -f4)"
      case "$code" in
        MAS_UNREACHABLE) txt="could not reach the sign-in service from the homeserver's container ($msg); is it running? ('eigenmatrix status', 'eigenmatrix logs mas')" ;;
        MAS_CLIENT) txt="the sign-in service did not accept eigenmatrix's client ($msg, HTTP $st): its secret, $(secret_file MAS_ADMIN_CLIENT_SECRET), is not the one the service runs with; 'eigenmatrix up' applies it" ;;
        MAS*) txt="the sign-in service refused: $msg (HTTP $st)" ;;
        *) txt="the homeserver refused: $msg ($code, HTTP $st)" ;;
      esac ;;
    *) txt="could not reach the homeserver's admin API${out:+: $out}" ;;
  esac
  printf '%s\n' "$txt" | term_sanitize | secret_mask
}
api_die() { die "$(api_err_text "$1")"; } # <output of users_api>

gen_password() { openssl rand -base64 30 | tr -d '/+=\n' | cut -c1-24; }

need_homeserver() {
  load_disabled_registrations
  homeserver_ready 60 || die "the homeserver is not running or not healthy ($HS_FAILURE); start it with 'eigenmatrix up'"
  [ "$AUTH" != mas ] || mas_ready 30 || die "the sign-in service is not running or not healthy (port $MAS_PORT); start it with 'eigenmatrix up', or see 'eigenmatrix logs mas'"
}

# Make sure ADMIN_TOKEN holds a working admin credential: the one in the
# secrets folder, or a new one. With Synapse's own sign-in a new one comes
# from eigenmatrix's own registration (render_internal_registration): its
# token logs in as the internal account (m.login.application_service), which
# needs no password, so a token that is lost, revoked or expired is replaced
# by the next command that needs one. The account is made on first use, with
# the shared-secret registration API, as an admin of user type "support"
# (kept out of the user directory); the password that API insists on is made
# up and forgotten at once, so the account has none anybody knows.
ADMIN_TOKEN=""
admin_token() {
  [ -z "$ADMIN_TOKEN" ] || return 0
  [ "$AUTH" != mas ] || { admin_token_mas; return 0; }
  local id="@$EIGENMATRIX_ADMIN_USER:$MATRIX_SERVER_NAME" out tok
  local fix="To start over with a new internal account, set EIGENMATRIX_ADMIN_USER in $CONFIG_FILE to another name, remove $(secret_file EIGENMATRIX_ADMIN_TOKEN) and run 'eigenmatrix up' (see docs/users.md)."
  need_homeserver
  if [ -n "${EIGENMATRIX_ADMIN_TOKEN:-}" ]; then
    out="$(api_input "$EIGENMATRIX_ADMIN_TOKEN" | users_api whoami)" || die "could not check eigenmatrix's admin credential with the homeserver: $(printf '%s' "$out" | cut -f2- | tr '\t' ' ') (see 'eigenmatrix logs synapse')"
    case "$out" in
      ok$'\t'*|notadmin$'\t'*)
        [ "${out#*$'\t'}" = "$id" ] || die "the credential in $(secret_file EIGENMATRIX_ADMIN_TOKEN) belongs to ${out#*$'\t'}, not to $id (was EIGENMATRIX_ADMIN_USER changed?). Remove that file to have one made for $id."
        [ "${out%%$'\t'*}" = ok ] || die "eigenmatrix's internal account $id is no longer a server admin, so it cannot manage accounts. $fix"
        ADMIN_TOKEN="$EIGENMATRIX_ADMIN_TOKEN"; return 0 ;;
    esac
    info "eigenmatrix's admin credential is no longer valid ($(echo "$out" | cut -f2)); getting a new one"
  fi
  [ "$CMD_READS_ONLY" = 0 ] || die "eigenmatrix has no valid admin credential yet ($(secret_file EIGENMATRIX_ADMIN_TOKEN)); run 'eigenmatrix up' or 'eigenmatrix user list' first"
  [ -n "${EIGENMATRIX_AS_TOKEN:-}" ] && [ -f "$SECRETS_DIR/appservices/$INTERNAL_REGISTRATION" ] \
    || die "eigenmatrix has no registration of its own with the homeserver yet ($SECRETS_DIR/appservices/$INTERNAL_REGISTRATION); run 'eigenmatrix up' to make it"
  out="$(api_input "$EIGENMATRIX_AS_TOKEN" | users_api internal-access login)" || true
  if [ "$out" = missing ]; then
    info "creating eigenmatrix's internal admin account $id (used for the admin API; see docs/users.md)"
    out="$(api_input "" "$(gen_password)" | users_api register "$EIGENMATRIX_ADMIN_USER" 1 support eigenmatrix)" || true
    case "$out" in
      "ok"$'\t'*) ;;
      *) die "could not create eigenmatrix's internal account $id: $(echo "$out" | cut -f4)" ;;
    esac
    # (The registration's own device ends with this login.)
    out="$(api_input "$EIGENMATRIX_AS_TOKEN" | users_api internal-access login)" || true
  fi
  local left=""
  case "$out" in
    "ok"$'\t'*) IFS=$'\t' read -r _ tok left <<<"$out" ;;
    unregistered*) die "the homeserver does not know eigenmatrix's own registration ($SECRETS_DIR/appservices/$INTERNAL_REGISTRATION) yet; run 'eigenmatrix up', which restarts it with it" ;;
    notadmin) die "the account $id is not a server admin: it is not one eigenmatrix created, or its admin rights were taken away. eigenmatrix will not take it over or give it admin rights. Set EIGENMATRIX_ADMIN_USER in $CONFIG_FILE to a name nobody uses, remove $(secret_file EIGENMATRIX_ADMIN_TOKEN) if it is there, and run 'eigenmatrix up' (see docs/users.md)." ;;
    deactivated) die "eigenmatrix's internal account $id has been deactivated. $fix" ;;
    locked) die "eigenmatrix's internal account $id has been locked (not by eigenmatrix, which refuses to). Unlock it with Synapse's admin API, or: $fix" ;;
    notours) die "the name $id is taken by an account eigenmatrix did not create. eigenmatrix will not take over an existing account. Set EIGENMATRIX_ADMIN_USER in $CONFIG_FILE to a name nobody uses and run 'eigenmatrix up' (see docs/users.md)." ;;
    *) die "could not get an admin credential for $id: $(echo "$out" | cut -f4)" ;;
  esac
  [ -n "$tok" ] || die "the homeserver returned no access token for $id"
  set_secret EIGENMATRIX_ADMIN_TOKEN "$tok"
  [ "$left" != kept ] || warn "could not end eigenmatrix's earlier sessions of $id; their tokens work until they are signed out (Synapse's admin API: the account's devices named eigenmatrix)"
  ADMIN_TOKEN="$tok"
}

# With AUTH=mas a password login never gives an admin's token, and there is
# no shared-secret registration. eigenmatrix's credentials are then:
#   - its client in the sign-in service (MAS_ADMIN_CLIENT_SECRET, made by
#     ensure_secrets, named in the service's config by render_mas): each run
#     of users_py exchanges it for a token of the service's admin API, valid
#     five minutes and kept in memory only;
#   - for Synapse's admin API, a personal session of the internal account
#     with the admin scope (EIGENMATRIX_ADMIN_TOKEN, as on Synapse's own
#     sign-in; it does not expire), made through that API when there is none
#     or the homeserver no longer takes it, the earlier ones revoked.
# The internal account is the service's like any other (made on first use
# on a new server), but has no password anybody knows and no admin flag
# there, so nobody signs in as it: the move (mas migrate) copies the admin
# flag Synapse gives it, and takes it away (mig_switch).
admin_token_mas() {
  local id="@$EIGENMATRIX_ADMIN_USER:$MATRIX_SERVER_NAME" out tok created
  local fix="To start over with a new internal account, set EIGENMATRIX_ADMIN_USER in $CONFIG_FILE to another name and remove $(secret_file EIGENMATRIX_ADMIN_TOKEN) (see docs/users.md)."
  need_homeserver
  [ -n "${MAS_ADMIN_CLIENT_SECRET:-}" ] || die "eigenmatrix has no client of its own in the sign-in service yet ($(secret_file MAS_ADMIN_CLIENT_SECRET) is missing); run 'eigenmatrix up' to make it"
  if [ -n "${EIGENMATRIX_ADMIN_TOKEN:-}" ]; then
    out="$(api_input "$EIGENMATRIX_ADMIN_TOKEN" | users_api whoami)" || die "could not check eigenmatrix's admin credential with the homeserver: $(printf '%s' "$out" | cut -f2- | tr '\t' ' ') (see 'eigenmatrix logs synapse')"
    case "$out" in
      ok$'\t'*|notadmin$'\t'*)
        [ "${out#*$'\t'}" = "$id" ] || die "the credential in $(secret_file EIGENMATRIX_ADMIN_TOKEN) belongs to ${out#*$'\t'}, not to $id (was EIGENMATRIX_ADMIN_USER changed?). Remove it to have one made for $id."
        if [ "${out%%$'\t'*}" = ok ]; then ADMIN_TOKEN="$EIGENMATRIX_ADMIN_TOKEN"; return 0; fi
        info "eigenmatrix's admin credential no longer has admin rights; getting a new one" ;;
      invalid$'\t'M_UNKNOWN_TOKEN*)
        info "eigenmatrix's admin credential is no longer valid; getting a new one from the sign-in service" ;;
      *) die "the homeserver could not check eigenmatrix's admin credential ($(echo "$out" | cut -f2), HTTP $(echo "$out" | cut -f3)); it asks the sign-in service about every credential: is that running? ('eigenmatrix status', 'eigenmatrix logs mas')" ;;
    esac
  fi
  [ "$CMD_READS_ONLY" = 0 ] || die "eigenmatrix has no valid admin credential yet ($(secret_file EIGENMATRIX_ADMIN_TOKEN)); run 'eigenmatrix up' or 'eigenmatrix user list' first"
  out="$(api internal-session)"
  case "$out" in
    ok$'\t'*) IFS=$'\t' read -r _ tok created <<<"$out" ;;
    deactivated) die "eigenmatrix's internal account $id has been deactivated in the sign-in service. Reactivate it there ('mas-cli manage unlock-user --reactivate $EIGENMATRIX_ADMIN_USER', run in the 'mas' service), or: $fix" ;;
    locked) die "eigenmatrix's internal account $id has been locked in the sign-in service (not by eigenmatrix, which refuses to). Unlock it there ('mas-cli manage unlock-user $EIGENMATRIX_ADMIN_USER', run in the 'mas' service), or: $fix" ;;
    *) die "could not get an admin credential for $id: $out" ;;
  esac
  [ -n "$tok" ] || die "the sign-in service returned no access token for $id"
  [ "$created" != 1 ] || info "created eigenmatrix's internal admin account $id in the sign-in service (used for the admin APIs; nobody signs in as it; see docs/users.md)"
  set_secret EIGENMATRIX_ADMIN_TOKEN "$tok"
  out="$(api_input "$tok" | users_api whoami)" || die "could not check eigenmatrix's admin credential with the homeserver: $(printf '%s' "$out" | cut -f2- | tr '\t' ' ') (see 'eigenmatrix logs synapse')"
  case "$out" in
    "ok"$'\t'"$id") ;;
    *) die "the homeserver does not accept the admin credential the sign-in service just made for $id ($(echo "$out" | cut -f1,2 | tr '\t' ' ')); see 'eigenmatrix logs synapse' and 'eigenmatrix logs mas'" ;;
  esac
  ADMIN_TOKEN="$tok"
}

# alice or @alice:server -> USER_LP and USER_ID; other servers are refused.
parse_user() { # <name>
  local n="$1" lp
  [ -n "$n" ] || die "no account name given"
  case "$n" in
    @*:*) lp="${n#@}"; lp="${lp%%:*}"
          [ "${n#*:}" = "$MATRIX_SERVER_NAME" ] || die "$n is an account on another server (${n#*:}); eigenmatrix manages the accounts of $MATRIX_SERVER_NAME only. People from other servers need nothing here: invite them to a room by their full name (see docs/users.md)." ;;
    @*) lp="${n#@}" ;;
    *:*) die "'$n' is not an account name; use alice or @alice:$MATRIX_SERVER_NAME" ;;
    *) lp="$n" ;;
  esac
  lp="$(printf '%s' "$lp" | tr '[:upper:]' '[:lower:]')"
  [[ "$lp" =~ ^[a-z0-9._=/+-]+$ ]] || die "'$n' is not a valid account name: use lower-case letters, digits and . _ = - / +"
  USER_LP="$lp"; USER_ID="@$lp:$MATRIX_SERVER_NAME"
}

# Look the account up: USER_STATE, USER_ADMIN, USER_TYPE, USER_WHY (why it
# is protected, or -), USER_NOTE, USER_ERASED and USER_HS_ADMIN (Synapse's
# own admin flag: with AUTH=mas USER_ADMIN is the sign-in service's).
# Stops if there is no such account.
USER_STRICT=""   # locked or deactivated in either the sign-in service or the homeserver (load_user)
load_user() {
  local out
  out="$(api info "$USER_ID")"
  [ "$out" != missing ] || die "there is no account $USER_ID (see 'eigenmatrix user list')"
  IFS=$'\t' read -r _ USER_STATE USER_ADMIN USER_TYPE USER_WHY USER_NOTE USER_ERASED USER_HS_ADMIN USER_STRICT _ <<<"$out"
}

# After 'user lock' or 'user deactivate' of an account double puppeting is
# for, or that is on its exclusion record (also when it was locked or
# deactivated already, so that running it again repairs a first attempt
# that failed): the homeserver lets the token act for an account in its
# namespace even when that account is locked or deactivated, so the
# account goes on the exclusion record (double_puppet_exclude) and out of
# the registration at once (double_puppet_drop: the homeserver alone starts
# again; nothing else is read or applied). The settings files are not
# edited: the operator is told to take it out of BRIDGE_DOUBLE_PUPPET_USERS.
# Unlocking or reactivating does not put it back ('eigenmatrix bridge
# double-puppet allow <ID>' does). Ends eigenmatrix with an error, the
# account named STILL PUPPETABLE, when that could not be done.
double_puppet_take_out() { # <locked|deactivated|removed>
  double_puppet_listed "$USER_ID" || double_puppet_is_excluded "$USER_ID" || return 0
  double_puppet_exclude "$USER_ID" "$1"
  double_puppet_drop "$USER_ID" || die "$USER_ID is $1, but double puppeting could not be taken out of acting as it (above)"
  info "$USER_ID is out of double puppeting: the homeserver refuses the bridges' token for it"
  ! double_puppet_listed "$USER_ID" \
    || info "take $USER_ID out of BRIDGE_DOUBLE_PUPPET_USERS in $(setting_source BRIDGE_DOUBLE_PUPPET_USERS) too. Unlocked or reactivated, it stays out of double puppeting until 'eigenmatrix bridge double-puppet allow $USER_ID'"
}

# Refuse accounts that are not people's: eigenmatrix's own, bots of
# application services and bridged accounts.
refuse_protected() { # <what is being done>
  [ "$USER_WHY" = - ] || die "not changing $USER_ID: $USER_WHY. $1 is only for people's accounts."
}

# Refuse to take away the last working admin (eigenmatrix's own not counted).
refuse_last_admin() { # <what would happen>
  [ "$USER_ADMIN" = yes ] && [ "$USER_STATE" = active ] || return 0
  local others
  others="$(api admins | grep -vxF "$USER_ID" || true)"
  [ -n "$others" ] || die "not changing $USER_ID: it is the only active server admin, and $1 would leave the server without one (eigenmatrix's internal account does not count). Make another account an admin first: eigenmatrix user admin <name> on"
}

read_new_password() { # <generate 0/1> [confirm]: sets NEW_PASSWORD
  local a b
  if [ "$1" = 1 ]; then NEW_PASSWORD="$(gen_password)"; return 0; fi
  if [ -t 0 ]; then
    read -rsp "New password for $USER_ID: " a; echo >&2
    read -rsp "The same again: " b; echo >&2
    [ "$a" = "$b" ] || die "the two passwords differ; nothing was changed"
  else
    IFS= read -r a || true   # without a terminal: the first line of standard input
    # (confirm: a second line, if there is one, must be the same)
    if [ "${2:-}" = confirm ] && IFS= read -r b; then
      [ "$a" = "$b" ] || die "the two passwords differ; nothing was changed"
    fi
  fi
  [ -n "$a" ] || die "no password given (type one, pipe one in, or use --generate)"
  [ ${#a} -ge 8 ] || die "the password is too short; use at least 8 characters (or --generate)"
  NEW_PASSWORD="$a"
}

show_password() {
  echo
  echo "Password for $USER_ID (shown only now; eigenmatrix does not keep it):"
  echo
  echo "    $NEW_PASSWORD"
  echo
}

confirm() { # <question> <answer that confirms> <yes flag 0/1>
  [ "$3" = 1 ] && return 0
  [ -t 0 ] || die "not confirmed: without a terminal, add --yes to go ahead"
  local ans
  read -rp "$1 " ans
  [ "$ans" = "$2" ] || die "not confirmed; nothing was changed"
}

user_add() {
  local admin=0 gen=0 name="" a out t why
  for a in "$@"; do
    case "$a" in
      --admin) admin=1 ;;
      --generate) gen=1 ;;
      -*) die "$USER_USAGE" ;;
      *) [ -z "$name" ] || die "$USER_USAGE"; name="$a" ;;
    esac
  done
  parse_user "$name"
  # (Double puppeting's token would act as it, with an admin's rights: only
  # with the explicit setting, as for 'user admin on'.)
  [ "$admin" = 0 ] || ! double_puppet_listed "$USER_ID" || [ "$BRIDGE_DOUBLE_PUPPET_ADMINS" = true ] \
    || die "not creating $USER_ID as a server admin: it is in BRIDGE_DOUBLE_PUPPET_USERS, and the bridges with double puppeting act as the accounts listed there, also with an admin's rights. Create it without --admin, take it out of BRIDGE_DOUBLE_PUPPET_USERS, or allow server admins there with BRIDGE_DOUBLE_PUPPET_ADMINS=true (docs/bridges/README.md#double-puppeting)"
  need_homeserver
  out="$(api_input | users_api classify "$USER_ID")" || die "could not reach the homeserver: $out"
  IFS=$'\t' read -r t why _ <<<"$out"
  [ -z "$why" ] || die "not creating $USER_ID: $why"
  if [ "$PASSWORDS" = false ]; then user_add_nopassword "$admin" "$gen"; return; fi
  if [ "$AUTH" = mas ]; then user_add_mas "$admin" "$gen"; return; fi
  if [ "$gen" = 0 ]; then
    # As before: Synapse's own tool asks for the password (or reads it from
    # standard input, twice, without a terminal).
    local flag=--no-admin; [ "$admin" = 0 ] || flag=--admin
    local tty=-T; [ ! -t 0 ] || tty=""
    # shellcheck disable=SC2086
    compose exec $tty synapse register_new_matrix_user -c /data/homeserver.yaml -u "$USER_LP" "$flag" http://localhost:8008
    return
  fi
  read_new_password 1
  out="$(api_input "" "$NEW_PASSWORD" | users_api register "$USER_LP" "$admin" - -)" || true
  case "$out" in
    "ok"$'\t'*) ;;
    *M_USER_IN_USE*) die "$USER_ID already exists (see 'eigenmatrix user list')" ;;
    *) die "could not create $USER_ID: $(echo "$out" | cut -f4)" ;;
  esac
  info "created $USER_ID$([ "$admin" = 0 ] || echo ' (server admin)')"
  show_password
  echo "Sign in with the name $USER_LP (or $USER_ID) on https://$MATRIX_HOMESERVER_HOST$([ "$ENABLE_ELEMENT" != true ] || echo ", for example at https://$ELEMENT_HOST")."
  echo "They can change the password themselves in their app's settings."
}

# 'user add' with PASSWORDS=false: the account is made with no password (in
# the sign-in service, with AUTH=mas), for someone who signs in through the
# provider: linked to their account there ('user link'), or, with
# OIDC_ON_CONFLICT=add, joined by its name at their first sign-in.
user_add_nopassword() { # <admin 0/1> <generate 0/1>
  local admin="$1" out
  [ "$2" = 0 ] || die "--generate makes up a password, and this server has none (PASSWORDS=false): leave it out"
  admin_token
  if [ "$AUTH" = mas ]; then
    out="$(api_input "$ADMIN_TOKEN" | users_api mas-add "$USER_LP" "$admin")" || true
  else
    out="$(api_input "$ADMIN_TOKEN" | users_api create "$USER_LP" "$admin")" || true
  fi
  case "$out" in
    ok) ;;
    *M_USER_IN_USE*) die "$USER_ID already exists (see 'eigenmatrix user list')" ;;
    *MAS_RESERVED*) die "the homeserver keeps the name $USER_LP for itself: it is an account only Synapse has (an application service's, or one from before the sign-in service), so the sign-in service cannot make it (see 'eigenmatrix user list --all')" ;;
    *) api_die "$out" ;;
  esac
  info "created $USER_ID$([ "$admin" = 0 ] || echo ' (server admin)'), with no password (PASSWORDS=false)"
  echo "Link it to the person's account at the sign-in provider, by its subject (the provider's id for them):"
  echo "    eigenmatrix user link $USER_LP <subject>"
  [ "$OIDC_ON_CONFLICT" != add ] || echo "(With OIDC_ON_CONFLICT=add, their first sign-in through the provider as '$USER_LP' joins it too.)"
}

# 'user add' with AUTH=mas: the account is made in the sign-in service (which
# makes it in Synapse too), with a password there; the password is asked for
# as Synapse's own tool asks for it (twice at a terminal; without one, the
# first line of standard input, and a second one, if any, must be the same).
user_add_mas() { # <admin 0/1> <generate 0/1>
  local admin="$1" gen="$2" out
  admin_token
  mas_need_passwords "Creating an account with a password" "An account is made here when someone first signs in through it; make it an admin afterwards with: eigenmatrix user admin <name> on"
  read_new_password "$gen" confirm
  out="$(api_input "$ADMIN_TOKEN" "$NEW_PASSWORD" | users_api mas-add "$USER_LP" "$admin")" || true
  case "$out" in
    ok) ;;
    *M_USER_IN_USE*) die "$USER_ID already exists (see 'eigenmatrix user list')" ;;
    *MAS_RESERVED*) die "the homeserver keeps the name $USER_LP for itself: it is an account only Synapse has (an application service's, or one from before the sign-in service), so the sign-in service cannot make it (see 'eigenmatrix user list --all')" ;;
    *) api_die "$out" ;;
  esac
  info "created $USER_ID$([ "$admin" = 0 ] || echo ' (server admin)')"
  [ "$gen" = 0 ] || show_password
  echo "Sign in with the name $USER_LP (or $USER_ID) on https://$MATRIX_HOMESERVER_HOST$([ "$ENABLE_ELEMENT" != true ] || echo ", for example at https://$ELEMENT_HOST")."
  echo "They can change the password themselves at https://$MAS_HOST/account/."
}

# With AUTH=mas, what needs a local password: refused when the running
# sign-in service has none (PASSWORDS=false), where people sign in
# through the provider only and their accounts are managed there.
mas_need_passwords() { # <what is being done> [what to do instead]
  local out; out="$(api site)"
  [ "$(echo "$out" | cut -f2)" != yes ] || return 0
  die "$1 does not work here: the sign-in service has no passwords (PASSWORDS=false). People sign in through the sign-in provider${OIDC_ISSUER:+ ($OIDC_ISSUER)}, where their accounts and passwords are managed.${2:+ $2} (If the provider cannot be reached: eigenmatrix auth emergency on.)"
}

user_password() {
  local gen=0 keep=0 name="" a
  for a in "$@"; do
    case "$a" in
      --generate) gen=1 ;;
      --keep-sessions) keep=1 ;;
      -*) die "$USER_USAGE" ;;
      *) [ -z "$name" ] || die "$USER_USAGE"; name="$a" ;;
    esac
  done
  [ "$PASSWORD_LOGIN" = true ] || die "a password cannot sign in here (PASSWORDS=false): people sign in through the sign-in provider${OIDC_ISSUER:+ ($OIDC_ISSUER)}. If the provider cannot be reached and someone must get in, open the way back in first: eigenmatrix auth emergency on (see docs/authentication.md)"
  parse_user "$name"; admin_token; load_user
  refuse_protected "Setting a password"
  if [ "$AUTH" = mas ]; then
    [ "$USER_STATE" != deactivated ] || die "$USER_ID is deactivated; reactivate it first (eigenmatrix user reactivate $USER_LP)"
    mas_need_passwords "Setting a password"
  fi
  [ "$USER_STATE" != deactivated ] || die "$USER_ID is deactivated; a deactivated account cannot be used again"
  if [ "$keep" = 1 ]; then
    info "setting a new password for $USER_ID; devices already signed in stay signed in (--keep-sessions)"
  else
    info "setting a new password for $USER_ID and signing it out on every device (it signs in again with the new password)"
  fi
  read_new_password "$gen"
  if [ "$AUTH" = mas ]; then
    # (Signed out of every app, and of the sign-in service's own pages.)
    API_SECRET="$NEW_PASSWORD" api mas-password "$USER_ID" "$((1 - keep))" >/dev/null
  else
    API_SECRET="$NEW_PASSWORD" api set "$USER_ID" "{\"logout_devices\": $([ "$keep" = 1 ] && echo false || echo true)}" >/dev/null
  fi
  info "the password of $USER_ID is changed"
  [ "$gen" = 0 ] || show_password
  return 0
}

user_lock() { # lock|unlock <name>
  local what="$1"; [ $# -eq 2 ] || die "$USER_USAGE"
  parse_user "$2"; admin_token; load_user
  [ "$USER_STATE" != deactivated ] || { double_puppet_take_out deactivated; die "$USER_ID is deactivated; locking does not apply"; }
  if [ "$what" = lock ]; then
    refuse_protected "Locking"
    [ "$USER_STATE" != locked ] || { info "$USER_ID is already locked"; double_puppet_take_out locked; return 0; }
    refuse_last_admin "locking it"
    if [ "$AUTH" = mas ]; then
      # (The homeserver keeps the sign-in service's answer about a token for
      # up to two minutes.)
      info "locking $USER_ID: it cannot sign in, and devices that are signed in stop working within two minutes, until unlocked. Its rooms, messages and settings stay as they are."
      api mas-lock "$USER_ID" lock >/dev/null
    else
      info "locking $USER_ID: it cannot sign in or use any device that is signed in, until unlocked. Its rooms, messages and settings stay as they are."
      api set "$USER_ID" '{"locked": true}' >/dev/null
    fi
    info "$USER_ID is locked. To undo: eigenmatrix user unlock $USER_LP"
    double_puppet_take_out locked
  else
    refuse_protected "Unlocking"
    [ "$USER_STATE" = locked ] || { info "$USER_ID is not locked"; return 0; }
    if [ "$AUTH" = mas ]; then
      api mas-lock "$USER_ID" unlock >/dev/null
      # (Apps were told their sign-in is no longer valid, not that the
      # account is locked: most have dropped it.)
      info "$USER_ID is unlocked: it can sign in again. Apps that were signed in may have signed out meanwhile; it signs in there again"
    else
      api set "$USER_ID" '{"locked": false}' >/dev/null
      info "$USER_ID is unlocked: it can sign in again, and devices that were signed in work again"
    fi
  fi
}

user_suspend() { # suspend|unsuspend <name>
  local what="$1"; [ $# -eq 2 ] || die "$USER_USAGE"
  parse_user "$2"
  [ "$USER_LP" != "$EIGENMATRIX_ADMIN_USER" ] || die "refusing to $what eigenmatrix's internal admin account ($USER_ID)"
  admin_token; load_user
  [ "$USER_STATE" != deactivated ] || die "$USER_ID is deactivated; suspending does not apply"
  if [ "$what" = suspend ]; then
    refuse_protected "Suspending"
    [ "$USER_STATE" != suspended ] || { info "$USER_ID is already suspended"; return 0; }
    [ "$USER_STATE" != locked ] || die "$USER_ID is locked, which already stops it from doing anything; unlock it first if you want it suspended instead"
    refuse_last_admin "suspending it"
    info "suspending $USER_ID: it can still sign in and read, but cannot send messages, join rooms, invite anyone or change its profile. It can still leave rooms and remove its own messages."
    api suspend "$USER_ID" true >/dev/null
    info "$USER_ID is suspended. To undo: eigenmatrix user unsuspend $USER_LP"
  else
    refuse_protected "Unsuspending"
    [ "$USER_STATE" = suspended ] || { info "$USER_ID is not suspended"; return 0; }
    api suspend "$USER_ID" false >/dev/null
    info "$USER_ID is no longer suspended"
  fi
}

user_devices() {
  local name="" a out
  for a in "$@"; do
    case "$a" in
      --json) ;;
      -*) die "$USER_USAGE" ;;
      *) [ -z "$name" ] || die "$USER_USAGE"; name="$a" ;;
    esac
  done
  parse_user "$name"; admin_token; load_user
  out="$(api user-devices "$USER_ID" "$JSON_OUT")"
  if [ "$JSON_OUT" = 1 ]; then
    json_write_masked "$out"
  else
    printf '%s\n' "$out" | secret_mask
  fi
}

user_logout_device() {
  [ $# -eq 2 ] && [ "${1#-}" = "$1" ] && [ "${2#-}" = "$2" ] || die "$USER_USAGE"
  local dev="$2" out
  parse_user "$1"
  validate_device_id "$dev"
  [ "$USER_LP" != "$EIGENMATRIX_ADMIN_USER" ] || die "refusing to sign out devices of eigenmatrix's internal admin account ($USER_ID)"
  [ "$AUTH" != mas ] || die "user logout-device is not supported when AUTH=mas (sessions and devices are managed by the Matrix Authentication Service); use 'eigenmatrix user logout-all $USER_LP' to end all sessions for $USER_ID"
  admin_token; load_user
  refuse_protected "Signing out a device of"
  out="$(api user-logout-device "$USER_ID" "$dev")"
  [ "$out" != missing ] || die "device '$dev' was not found for $USER_ID"
  info "signed out device $dev for $USER_ID"
}

user_logout_all() {
  local name="" yes=0 a out
  for a in "$@"; do
    case "$a" in
      --yes) yes=1 ;;
      -*) die "$USER_USAGE" ;;
      *) [ -z "$name" ] || die "$USER_USAGE"; name="$a" ;;
    esac
  done
  parse_user "$name"
  [ "$USER_LP" != "$EIGENMATRIX_ADMIN_USER" ] || die "refusing to sign out all devices of eigenmatrix's internal admin account ($USER_ID)"
  admin_token; load_user
  refuse_protected "Signing out all devices of"
  confirm "Sign out all devices of $USER_ID? Type $USER_LP to confirm:" "$USER_LP" "$yes"
  out="$(api sign-out "$USER_ID")"
  case "$out" in
    ok$'\t'*) info "${out#*$'\t'} device(s)/session(s) of $USER_ID signed out" ;;
    *) api_die "$out" ;;
  esac
}

user_deactivate() {
  local erase=0 yes=0 name="" a
  for a in "$@"; do
    case "$a" in
      --erase) erase=1 ;;
      --yes) yes=1 ;;
      -*) die "$USER_USAGE" ;;
      *) [ -z "$name" ] || die "$USER_USAGE"; name="$a" ;;
    esac
  done
  parse_user "$name"; admin_token; load_user
  refuse_protected "Deactivating"
  [ "$USER_STATE" != deactivated ] || { info "$USER_ID is already deactivated"; double_puppet_take_out deactivated; return 0; }
  refuse_last_admin "deactivating it"
  if [ "$AUTH" = mas ]; then user_deactivate_mas "$erase" "$yes"; return; fi
  cat <<EOF
Deactivating $USER_ID. This cannot be undone with eigenmatrix:
  - it is signed out everywhere, its password is removed and it can never sign in again
  - it leaves every room; its messages stay in those rooms
  - the name $USER_LP stays taken: nobody can create an account with it again
EOF
  if [ "$erase" = 1 ]; then
    cat <<EOF
  - --erase: its display name and picture are removed, and its messages are shown
    with their content removed to anyone who was not in the room when they were sent.
    People who were in the room still see them, other servers keep their copies,
    and its uploaded files are not deleted.
EOF
  else
    echo "  - its messages remain readable; add --erase to also hide them from people who join later"
  fi
  confirm "Type the account name ($USER_LP) to go ahead:" "$USER_LP" "$yes"
  api deactivate "$USER_ID" "$erase" >/dev/null
  info "$USER_ID is deactivated$([ "$erase" = 0 ] || echo ' and marked as erased'). The name $USER_LP cannot be used for a new account."
  double_puppet_take_out deactivated
}

# With AUTH=mas the sign-in service deactivates it (and has Synapse do the
# same, in the background), and can open it again: 'user reactivate'.
user_deactivate_mas() { # <erase 0/1> <yes 0/1>
  local erase="$1" yes="$2"
  cat <<EOF
Deactivating $USER_ID:
  - it is signed out everywhere and cannot sign in, until reactivated
    (eigenmatrix user reactivate $USER_LP); its email addresses are removed
  - it leaves every room; its messages stay in those rooms. Reactivated,
    it is in none of them
  - the name $USER_LP stays taken: nobody can create an account with it
EOF
  if [ "$erase" = 1 ]; then
    cat <<EOF
  - --erase: its display name and picture are removed, and its messages are shown
    with their content removed to anyone who was not in the room when they were sent.
    People who were in the room still see them, other servers keep their copies,
    and its uploaded files are not deleted. Reactivated, it is no longer marked as erased.
EOF
  else
    echo "  - its messages remain readable; add --erase to also hide them from people who join later"
  fi
  confirm "Type the account name ($USER_LP) to go ahead:" "$USER_LP" "$yes"
  api mas-deactivate "$USER_ID" "$erase" >/dev/null
  info "$USER_ID is deactivated$([ "$erase" = 0 ] || echo ' and marked as erased'). The name $USER_LP cannot be used for a new account; to open this one again: eigenmatrix user reactivate $USER_LP"
  double_puppet_take_out deactivated
}

user_reactivate() {
  [ $# -eq 1 ] || die "$USER_USAGE"
  [ "$AUTH" = mas ] || die "deactivation is final on Synapse's own sign-in (AUTH=synapse): eigenmatrix cannot open a deactivated account again, and its name cannot be used for a new one. Create an account with another name: eigenmatrix user add <name>"
  parse_user "$1"; admin_token; load_user
  refuse_protected "Reactivating"
  [ "$USER_STATE" = deactivated ] || { info "$USER_ID is not deactivated"; return 0; }
  api mas-reactivate "$USER_ID" >/dev/null
  info "$USER_ID is reactivated: it can sign in again, as before (its password, if it had one, is the one it had). It is in no room: it left them all when it was deactivated; invite it again."
}

user_admin() {
  [ $# -eq 2 ] || die "$USER_USAGE"
  parse_user "$1"; admin_token; load_user
  refuse_protected "Changing admin rights"
  [ "$USER_STATE" != deactivated ] || die "$USER_ID is deactivated"
  case "$2" in
    on)
      # (With AUTH=mas: the sign-in service's flag and Synapse's own, both.)
      [ "$USER_ADMIN" = no ] || [ "$USER_HS_ADMIN" = no ] || { info "$USER_ID is already a server admin"; return 0; }
      # (Double puppeting's token acts as the account, with its admin rights
      # under Synapse's own sign-in: only with the explicit setting.)
      ! double_puppet_listed "$USER_ID" || [ "$BRIDGE_DOUBLE_PUPPET_ADMINS" = true ] \
        || die "not making $USER_ID a server admin: it is in BRIDGE_DOUBLE_PUPPET_USERS, and the bridges with double puppeting act as the accounts listed there, also with an admin's rights. Take it out of BRIDGE_DOUBLE_PUPPET_USERS (then run 'eigenmatrix up'), or allow server admins there with BRIDGE_DOUBLE_PUPPET_ADMINS=true (docs/bridges/README.md#double-puppeting)"
      info "making $USER_ID a server admin: it may then manage every account and room on this server"
      if [ "$AUTH" = mas ]; then
        api mas-admin "$USER_ID" on >/dev/null
        info "$USER_ID is a server admin. With the sign-in service, admin rights come with a sign-in that asks for them (an admin tool signing in through it); apps signed in already, and sign-ins with a password in older apps, have none. To undo: eigenmatrix user admin $USER_LP off"
      else
        api set "$USER_ID" '{"admin": true}' >/dev/null
        info "$USER_ID is a server admin. To undo: eigenmatrix user admin $USER_LP off"
      fi ;;
    off)
      [ "$USER_ADMIN" = yes ] || [ "$USER_HS_ADMIN" = yes ] || { info "$USER_ID is not a server admin"; return 0; }
      refuse_last_admin "removing its admin rights"
      info "removing server admin rights from $USER_ID: it keeps its account, rooms and messages, but can no longer manage other accounts or the server"
      if [ "$AUTH" = mas ]; then
        # The sign-in service grants admin rights per session: the sessions
        # that may have them end. Those of older apps cannot be told apart.
        api mas-admin "$USER_ID" off >/dev/null
        info "$USER_ID is no longer a server admin. Its sessions with admin rights have ended, and so have those of apps that sign in the older way (which may have them); it signs in there again"
      else
        api set "$USER_ID" '{"admin": false}' >/dev/null
        info "$USER_ID is no longer a server admin"
      fi ;;
    *) die "$USER_USAGE" ;;
  esac
}

# The email addresses of an account: listed, one added, one removed. An
# address set here counts as confirmed (nothing is sent to it); it is where
# a password reset goes (docs/email.md).
user_email() {
  local name="${1:-}" addr="" remove=0 out
  case $# in
    1) ;;
    2) addr="$2" ;;
    3) [ "$2" = --remove ] || die "$USER_USAGE"; remove=1; addr="$3" ;;
    *) die "$USER_USAGE" ;;
  esac
  [ -n "$name" ] && [ "${name#-}" = "$name" ] && [ "${addr#--}" = "$addr" ] || die "$USER_USAGE"
  if [ -n "$addr" ]; then
    [[ $addr != *[\<\>\ ]* ]] && setting_value_ok mailfrom "$addr" \
      || die "'$addr' is not an email address such as alice@example.org"
  fi
  parse_user "$name"; admin_token; load_user
  if [ -z "$addr" ]; then
    out="$(api emails "$USER_ID")" || exit
    if [ -z "$out" ]; then echo "$USER_ID has no email address"; else printf '%s\n' "$out"; fi
    return 0
  fi
  refuse_protected "Changing email addresses"
  [ "$USER_STATE" != deactivated ] || die "$USER_ID is deactivated"
  if [ "$remove" = 1 ]; then
    out="$(api email-del "$USER_ID" "$addr")" || exit
    case "$out" in
      missing) info "$USER_ID does not have $addr; nothing to do" ;;
      *) info "removed $addr from $USER_ID" ;;
    esac
    return 0
  fi
  out="$(api email-add "$USER_ID" "$addr")" || exit
  case "$out" in
    have) info "$USER_ID has $addr already" ;;
    *) info "added $addr to $USER_ID (as confirmed: nothing is sent to it)" ;;
  esac
  [ -n "$SMTP_HOST" ] || info "note: SMTP_HOST is not set, so nothing sends email yet; a password reset needs it (docs/email.md)"
  return 0
}

# The provider's id where the links are kept: the homeserver's (AUTH=synapse)
# or the sign-in service's (AUTH=mas).
oidc_link_provider() { if [ "$AUTH" = mas ]; then mas_provider_id; else echo "$OIDC_IDP_ID"; fi; }

need_provider() { # <what is being done>
  [ -n "$OIDC_ISSUER" ] || die "$1 needs a sign-in provider: OIDC_ISSUER is not set in $CONFIG_FILE (see docs/authentication.md)"
}

# A subject as the provider gives it (the "sub" of its ID token): at most 255
# characters, no control character, no space at either end (the homeserver
# trims the one it gets, so a link with one would never match).
subject_ok() { # <subject>
  local s="$1"
  [ -n "$s" ] && [ ${#s} -le 255 ] && [[ $s != *[[:cntrl:]]* ]] && [[ $s != [[:space:]]* ]] && [[ $s != *[[:space:]] ]]
}
subject_why() { echo "'$1' is not a subject: the provider's id for the person (the \"sub\" of its ID token), at most 255 characters, no control character and no space at either end"; }

# 'user link <name> <subject>': the account signs in through the provider as
# the person whose subject (the provider's stable id for them, the ID
# token's "sub") it is. One subject per account, one account per subject.
# 'user link --from-file <file>': many, one "<name> <subject>" per line
# (blank lines and lines starting with # left out), all checked before any
# is made, and none made if one is wrong.
user_link() {
  [ "${1:-}" != --from-file ] || { [ $# -eq 2 ] || die "$USER_USAGE"; user_link_file "$2"; return; }
  [ $# -eq 2 ] && [ -n "$2" ] && [ "${1#-}" = "$1" ] || die "$USER_USAGE"
  need_provider "Linking an account"
  local sub="$2" out prov
  subject_ok "$sub" || die "$(subject_why "$sub")"
  parse_user "$1"; admin_token; load_user
  refuse_protected "Linking to the sign-in provider"
  [ "$USER_STATE" != deactivated ] || die "$USER_ID is deactivated"
  prov="$(oidc_link_provider)"
  out="$(api link "$USER_ID" "$prov" "$sub")"
  case "$out" in
    ok) info "linked $USER_ID to the subject '$sub' at the sign-in provider ($OIDC_ISSUER): signing in through it as that person opens this account" ;;
    have) info "$USER_ID is linked to '$sub' already; nothing to do" ;;
    taken$'\t'-) die "the subject '$sub' is linked to another account already; nothing was changed" ;;
    taken$'\t'*) die "the subject '$sub' is linked to ${out#*$'\t'} already; unlink it there first (eigenmatrix user unlink ${out#*$'\t'}); nothing was changed" ;;
    other$'\t'*) die "$USER_ID is linked to another subject ('${out#*$'\t'}') at this provider; unlink it first (eigenmatrix user unlink $USER_LP); nothing was changed" ;;
    *) api_die "$out" ;;
  esac
}

user_link_file() { # <file>
  local file="$1" line n=0 name sub rest bad="" out args=()
  declare -A seen_name=() seen_sub=()
  need_provider "Linking accounts"
  [ -f "$file" ] && [ -r "$file" ] || die "cannot read $file"
  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1)); line="${line%$'\r'}"
    [[ $line =~ ^[[:space:]]*(#|$) ]] && continue
    read -r name sub rest <<<"$line"
    if [ -z "$sub" ] || [ -n "$rest" ]; then bad+="  line $n: not '<name> <subject>'"$'\n'; continue; fi
    subject_ok "$sub" || { bad+="  line $n: $(subject_why "$sub")"$'\n'; continue; }
    ( parse_user "$name" ) >/dev/null 2>&1 || { bad+="  line $n: '$name' is not an account name of this server"$'\n'; continue; }
    parse_user "$name"
    [ -z "${seen_name[$USER_ID]:-}" ] || { bad+="  line $n: $USER_ID is on line ${seen_name[$USER_ID]} too"$'\n'; continue; }
    [ -z "${seen_sub[$sub]:-}" ] || { bad+="  line $n: the subject '$sub' is on line ${seen_sub[$sub]} too"$'\n'; continue; }
    seen_name[$USER_ID]=$n; seen_sub[$sub]=$n
    args+=("$USER_ID" "$sub")
  done < "$file"
  [ -z "$bad" ] || die "$file has lines that cannot be used; nothing was linked:
${bad%$'\n'}"
  [ ${#args[@]} -gt 0 ] || die "$file names no account to link"
  admin_token
  out="$(api link-many "$(oidc_link_provider)" "${args[@]}")"
  if grep -q '^bad' <<<"$out"; then
    die "these cannot be linked; nothing was linked:
$(grep '^bad' <<<"$out" | cut -f2- | sed 's/\t/: /; s/^/  /')"
  fi
  printf '%s\n' "$out" | awk -F'\t' '$1 == "ok" { printf "  linked   %s to %s\n", $2, $3 } $1 == "have" { printf "  had      %s, linked to %s already\n", $2, $3 }'
  info "$(grep -c '^ok' <<<"$out") account(s) linked to the sign-in provider ($OIDC_ISSUER)"
}

# 'user unlink <name>', 'user unlink --all [--yes]' (every account: for
# another provider, after which they are linked anew).
user_unlink() {
  if [ "${1:-}" = --all ]; then
    local yes=0 out
    case "$*" in "--all") ;; "--all --yes") yes=1 ;; *) die "$USER_USAGE" ;; esac
    need_provider "Unlinking every account"
    admin_token
    echo "Every account's link to the sign-in provider goes: nobody signs in through it until linked"
    echo "again ('eigenmatrix user link'), or made anew by it (OIDC_SIGNUP=anyone). Sessions stay."
    confirm "Type 'unlink' to go on:" unlink "$yes"
    out="$(api unlink-all "$(oidc_link_provider)")"
    case "$out" in ok$'\t'*) ;; *) api_die "$out" ;; esac
    [ "$AUTH" = mas ] || [ -z "$OIDC_ISSUER" ] || oidc_issuer_record
    info "${out#*$'\t'} link(s) to the sign-in provider removed"
    return 0
  fi
  [ $# -eq 1 ] && [ "${1#-}" = "$1" ] || die "$USER_USAGE"
  need_provider "Unlinking an account"
  local out
  parse_user "$1"; admin_token; load_user
  refuse_protected "Unlinking from the sign-in provider"
  out="$(api unlink "$USER_ID" "$(oidc_link_provider)")"
  case "$out" in
    ok$'\t'0) info "$USER_ID is not linked to the sign-in provider; nothing to do" ;;
    ok$'\t'*) info "$USER_ID is no longer linked to the sign-in provider: signing in through it no longer opens this account (its sessions stay until they sign out: eigenmatrix user sign-out $USER_LP)" ;;
    *) api_die "$out" ;;
  esac
}

# 'user sign-out <name>': every session of the account ends (its devices,
# and with AUTH=mas its sessions at the sign-in service too).
user_sign_out() {
  [ $# -eq 1 ] && [ "${1#-}" = "$1" ] || die "$USER_USAGE"
  local out
  parse_user "$1"; admin_token; load_user
  refuse_protected "Signing out"
  out="$(api sign-out "$USER_ID")"
  case "$out" in ok$'\t'*) info "${out#*$'\t'} session(s) of $USER_ID ended; it signs in again to go on" ;; *) api_die "$out" ;; esac
  # (Double puppeting's token is no session of the account: it goes on.)
  if [ "$BRIDGE_DOUBLE_PUPPET" = true ] && double_puppet_listed "$USER_ID" && ! double_puppet_is_excluded "$USER_ID"; then
    info "the bridges still act as $USER_ID (double puppeting is no session it signed in to): 'eigenmatrix user lock $USER_LP' takes it out of double puppeting at once, or take it out of BRIDGE_DOUBLE_PUPPET_USERS and run 'eigenmatrix up'"
  fi
}

# Query and (unless dry_run=1) log out <user ID> on one running bridge through
# its provisioning API, from a throwaway container on the stack's network.
# The bridge's config.yaml arrives on standard input (read with svc_read,
# never as root); provisioning.shared_secret never enters argv, env, files or
# output. Hardened against a compromised bridge: validates all YAML types,
# port (int 1..65535), prefix path, login_ids (no path traversal/control chars),
# refuses all HTTP redirects, caps all read sizes and login counts, strips
# control chars from untrusted strings, never prints YAML parse errors, and
# enforces both a 30s Python deadline and a 60s container timeout.
# Prints one tab-separated status line:
#   ok\t<found>\t<logged_out>
#   dryrun\t<found>\t<ids>
#   partial\t<found>\t<logged_out>\t<detail>
#   skipped\t<reason>
#   no_perm\t<reason>
#   unreachable\t<reason>
#   error\t<reason>
bridge_provision_offboard() { # <bridge name> <framework> <user ID> <dry_run 0/1>
  local name="$1" fw="$2" uid="$3" dry="$4" img py cname rc=0 out=""
  img="${SYNAPSE_IMAGE:-}"
  [ -n "$img" ] || img="$(resolve_image synapse matrixdotorg/synapse latest "$SET_SYNAPSE_IMAGE" "$SET_SYNAPSE_VERSION")"
  [ -n "$img" ] || img="$(docker inspect -f '{{.Config.Image}}' "$(compose ps -q synapse 2>/dev/null)" 2>/dev/null || true)"
  [ -n "$img" ] || { printf 'error\tSynapse image not resolved\n'; return 0; }
  cname="${COMPOSE_PROJECT}-prov-${name}-$$"
  py='
import sys, re, time, json, urllib.request, urllib.error, urllib.parse, yaml

name, fw, uid, dry = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4] == "1"
MAX_CFG = 1048576
MAX_BODY = 262144
MAX_ERR_BODY = 65536
MAX_LOGINS = 100
DEADLINE = time.monotonic() + 30.0

def clean(s, maxlen=160):
    s = "".join(c for c in str(s) if ord(c) >= 32 and not (127 <= ord(c) <= 159))
    if len(s) > maxlen:
        s = s[:maxlen] + "..."
    return s

def login_id_ok(s):
    if not isinstance(s, str) or not s or len(s) > 256:
        return False
    if s in (".", "..") or "/" in s or "\\" in s:
        return False
    if any(ord(c) < 32 or (127 <= ord(c) <= 159) for c in s):
        return False
    return True

raw_cfg = sys.stdin.read(MAX_CFG + 1)
if len(raw_cfg) > MAX_CFG:
    print("error\tconfig.yaml exceeds 1 MiB limit")
    sys.exit(0)
try:
    cfg = yaml.safe_load(raw_cfg)
except Exception:
    print("error\tcould not parse config.yaml")
    sys.exit(0)

if cfg is None:
    cfg = {}
if not isinstance(cfg, dict):
    print("error\tconfig.yaml is not a mapping")
    sys.exit(0)

appsvc = cfg.get("appservice")
if appsvc is None:
    appsvc = {}
if not isinstance(appsvc, dict):
    print("error\tinvalid appservice section in config.yaml")
    sys.exit(0)

port = appsvc.get("port")
if port is None and isinstance(appsvc.get("address"), str):
    try:
        port = urllib.parse.urlparse(appsvc["address"]).port
    except Exception:
        port = None

if fw == "discord":
    bridge_cfg = cfg.get("bridge")
    if bridge_cfg is None:
        bridge_cfg = {}
    if not isinstance(bridge_cfg, dict):
        print("error\tinvalid bridge section in config.yaml")
        sys.exit(0)
    prov = bridge_cfg.get("provisioning")
else:
    prov = cfg.get("provisioning")

if prov is None:
    prov = {}
if not isinstance(prov, dict):
    print("error\tinvalid provisioning section in config.yaml")
    sys.exit(0)

secret = prov.get("shared_secret")
if secret is None or secret == "" or (isinstance(secret, str) and secret in ("disable", "disabled")):
    print("skipped\tprovisioning API disabled on bridge-%s; log out manually or enable provisioning" % name)
    sys.exit(0)
if not isinstance(secret, str):
    print("error\tinvalid provisioning shared_secret in config.yaml")
    sys.exit(0)
if secret == "generate":
    print("skipped\tprovisioning secret not generated yet on bridge-%s; start the bridge or log out manually" % name)
    sys.exit(0)
if any(ord(c) < 32 or ord(c) == 127 for c in secret):
    print("error\tinvalid provisioning shared_secret in config.yaml")
    sys.exit(0)

if isinstance(port, bool) or not isinstance(port, int) or port < 1 or port > 65535:
    print("error\tinvalid port in config.yaml for bridge-%s" % name)
    sys.exit(0)

raw_prefix = prov.get("prefix")
if raw_prefix is None:
    prefix = "/_matrix/provision"
else:
    if not isinstance(raw_prefix, str):
        print("error\tinvalid provisioning prefix in config.yaml")
        sys.exit(0)
    prefix = raw_prefix.rstrip("/")
    if not prefix or not re.fullmatch(r"/[A-Za-z0-9._~/-]+", prefix) or "//" in prefix or ".." in prefix.split("/"):
        print("error\tinvalid provisioning prefix in config.yaml")
        sys.exit(0)

base = "http://bridge-%s:%d%s" % (name, port, prefix)
uid_q = urllib.parse.quote(uid, safe="")

class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req_obj, fp, code, msg, headers, newurl):
        raise urllib.error.HTTPError(req_obj.full_url, code, "redirect refused", headers, fp)

opener = urllib.request.build_opener(NoRedirect)

def req(method, path):
    rem = DEADLINE - time.monotonic()
    if rem <= 0.2:
        return 0, "timed out"
    url = base + path
    headers = {"Authorization": "Bearer " + secret}
    data = None
    if method != "GET":
        headers["Content-Type"] = "application/json"
        data = b"{}"
    r = urllib.request.Request(url, data=data, headers=headers, method=method)
    try:
        with opener.open(r, timeout=min(15.0, rem)) as resp:
            raw = resp.read(MAX_BODY + 1)
            if len(raw) > MAX_BODY:
                return -1, "response exceeds size limit"
            return resp.status, raw.decode("utf-8", "replace")
    except urllib.error.HTTPError as e:
        try:
            body = e.read(MAX_ERR_BODY).decode("utf-8", "replace")
        except Exception:
            body = ""
        return e.code, body
    except Exception as e:
        msg = clean(getattr(e, "reason", e))
        return 0, msg

def err_detail(body):
    try:
        j = json.loads(body)
        if isinstance(j, dict):
            val = j.get("error") or j.get("errcode") or ""
            return clean(val) if val else ""
    except Exception:
        pass
    return ""

if fw == "discord":
    code, body = req("GET", "/v1/ping?user_id=" + uid_q)
    if code == 0:
        print("unreachable\tbridge-%s not reachable (%s)" % (name, clean(body)))
        sys.exit(0)
    if code == -1:
        print("error\t%s" % clean(body))
        sys.exit(0)
    if 300 <= code < 400:
        print("error\tprovisioning API redirected (HTTP %d; redirects refused)" % code)
        sys.exit(0)
    if code == 401:
        print("error\tprovisioning API rejected the shared secret (HTTP 401)")
        sys.exit(0)
    if code == 403:
        print("no_perm\tnot permitted to log in on bridge-%s (HTTP 403)" % name)
        sys.exit(0)
    if code != 200:
        d = err_detail(body)
        print("error\tprovisioning API returned HTTP %d%s" % (code, (": " + d) if d else ""))
        sys.exit(0)
    try:
        data = json.loads(body) if body.strip() else {}
    except Exception:
        print("error\tinvalid JSON from bridge-%s provisioning API" % name)
        sys.exit(0)
    if not isinstance(data, dict):
        print("error\tunexpected JSON from bridge-%s provisioning API" % name)
        sys.exit(0)
    d_info = data.get("Discord")
    if not isinstance(d_info, dict):
        d_info = data.get("discord")
    if not isinstance(d_info, dict):
        d_info = data
    if not isinstance(d_info, dict) or "logged_in" not in d_info:
        print("error\tunexpected JSON from bridge-%s provisioning API" % name)
        sys.exit(0)
    if not d_info.get("logged_in"):
        print("ok\t0\t0")
        sys.exit(0)
    if dry:
        did = clean(d_info.get("id") or "active")
        print("dryrun\t1\t%s" % did)
        sys.exit(0)
    lcode, lbody = req("POST", "/v1/logout?user_id=" + uid_q)
    if lcode in (200, 204):
        print("ok\t1\t1")
    elif lcode == 0:
        print("partial\t1\t0\tunreachable (%s)" % clean(lbody))
    elif lcode == -1:
        print("partial\t1\t0\t%s" % clean(lbody))
    else:
        d = err_detail(lbody)
        print("partial\t1\t0\tHTTP %d%s" % (lcode, (": " + d) if d else ""))
    sys.exit(0)

code, body = req("GET", "/v3/logins?user_id=" + uid_q)
if code == 0:
    print("unreachable\tbridge-%s not reachable (%s)" % (name, clean(body)))
    sys.exit(0)
if code == -1:
    print("error\t%s" % clean(body))
    sys.exit(0)
if 300 <= code < 400:
    print("error\tprovisioning API redirected (HTTP %d; redirects refused)" % code)
    sys.exit(0)
if code == 401:
    print("error\tprovisioning API rejected the shared secret (HTTP 401)")
    sys.exit(0)
if code == 403:
    print("no_perm\tnot permitted to log in on bridge-%s (HTTP 403)" % name)
    sys.exit(0)
if code != 200:
    d = err_detail(body)
    print("error\tprovisioning API returned HTTP %d%s" % (code, (": " + d) if d else ""))
    sys.exit(0)
try:
    data = json.loads(body) if body.strip() else {}
except Exception:
    print("error\tinvalid JSON from bridge-%s provisioning API" % name)
    sys.exit(0)
if not isinstance(data, dict):
    print("error\tunexpected JSON from bridge-%s provisioning API" % name)
    sys.exit(0)
raw = data.get("login_ids")
if raw is None:
    raw = data.get("logins")
if raw is None:
    print("ok\t0\t0")
    sys.exit(0)
if not isinstance(raw, list):
    print("error\tinvalid login_ids in response from bridge-%s" % name)
    sys.exit(0)
if len(raw) > MAX_LOGINS:
    print("error\tbridge-%s returned too many logins (> %d)" % (name, MAX_LOGINS))
    sys.exit(0)
logins = []
for item in raw:
    if isinstance(item, str):
        lid = item
    elif isinstance(item, dict):
        lid = item.get("id")
    else:
        lid = None
    if not login_id_ok(lid):
        print("error\tbridge-%s returned invalid login_id" % name)
        sys.exit(0)
    logins.append(lid)
if not logins:
    print("ok\t0\t0")
    sys.exit(0)
if dry:
    ids = clean(", ".join(clean(s, 64) for s in logins), 240)
    print("dryrun\t%d\t%s" % (len(logins), ids))
    sys.exit(0)
logged_out = 0
failed = []
for lid in logins:
    lid_q = urllib.parse.quote(lid, safe="")
    lcode, lbody = req("POST", "/v3/logout/%s?user_id=%s" % (lid_q, uid_q))
    if lcode in (200, 204):
        logged_out += 1
    elif lcode == 0:
        failed.append("%s (%s)" % (clean(lid, 64), clean(lbody)))
    elif lcode == -1:
        failed.append("%s (%s)" % (clean(lid, 64), clean(lbody)))
    elif 300 <= lcode < 400:
        failed.append("%s (HTTP %d redirect refused)" % (clean(lid, 64), lcode))
    else:
        d = err_detail(lbody)
        failed.append("%s (HTTP %d%s)" % (clean(lid, 64), lcode, (": " + d) if d else ""))
if failed:
    print("partial\t%d\t%d\t%s" % (len(logins), logged_out, clean("; ".join(failed), 240)))
else:
    print("ok\t%d\t%d" % (len(logins), logged_out))
'
  out="$(ONEOFF_TIMEOUT=60 oneoff "$img" -i --name "$cname" --network "${COMPOSE_PROJECT}_default" --user "$RUN_UID:$RUN_GID" \
    --label eigenmatrix.task=bridge-provision --entrypoint python -- -c "$py" "$name" "$fw" "$uid" "$dry" 2>/dev/null)" || rc=$?
  if [ "$rc" = 124 ] || [ "$rc" = 137 ]; then
    docker rm -f "$cname" >/dev/null 2>&1 || true
    printf 'unreachable\tbridge-%s provisioning request timed out\n' "$name"
    return 0
  fi
  printf '%s\n' "$out"
}

# 'user offboard <name> [--deactivate [--erase]] [--dry-run] [--yes]':
# complete offboarding workflow. Ordering matters:
#   1. Query and log out remote-network logins on every enabled bridge FIRST,
#      while the user still has bridge Login permission.
#   2. Lock (default) or deactivate the Matrix account, end active Matrix
#      sessions, and remove it from double puppeting (fail-closed: verifies
#      the homeserver refuses the token).
#   3. Print a per-area summary (Matrix auth/sessions, double puppeting,
#      remote-network bridge logins, bridge permissions, retained data) with
#      done / not applicable / needs your action status.
# Exits non-zero if any bridge logout, Matrix API call, or double-puppet
# revocation failed.
user_offboard() {
  local deactivate=0 erase=0 dry_run=0 yes=0 name="" a
  for a in "$@"; do
    case "$a" in
      --deactivate) deactivate=1 ;;
      --erase) erase=1 ;;
      --dry-run) dry_run=1 ;;
      --yes) yes=1 ;;
      -*) die "$USER_USAGE" ;;
      *) [ -z "$name" ] || die "$USER_USAGE"; name="$a" ;;
    esac
  done
  [ -n "$name" ] || die "$USER_USAGE"
  [ "$erase" = 0 ] || [ "$deactivate" = 1 ] || die "--erase can only be used with --deactivate"
  ! store_locked || die "the secrets are kept encrypted and are not open: $(store_locked_message)"

  parse_user "$name"; admin_token; load_user
  refuse_protected "Offboarding"
  refuse_last_admin "offboarding it"

  local oidc_links=""
  if [ -n "$OIDC_ISSUER" ]; then
    oidc_links="$(api_input "$ADMIN_TOKEN" | users_api links "$USER_ID" "$(oidc_link_provider)" 2>/dev/null || true)"
  fi

  # Probe bridge folders softly so a symlink/FIFO planted by a compromised
  # bridge never aborts offboarding before Step 1/2.
  local bridges=() b seen="" rc
  for b in $(bridge_folders); do
    if [ -n "${BRIDGE_TROUBLE[$b]-}" ]; then
      case " $seen " in *" $b "*) ;; *) seen+=" $b"; bridges+=("$b") ;; esac
      continue
    fi
    rc=0
    SVC_SOFT=1 svc_io test "$(bridge_dir "$b")/registration.yaml" || rc=$?
    if [ "$rc" = 3 ]; then
      BRIDGE_TROUBLE[$b]="$SVC_REFUSAL"
      case " $seen " in *" $b "*) ;; *) seen+=" $b"; bridges+=("$b") ;; esac
    elif [ "$rc" = 0 ]; then
      case " $seen " in *" $b "*) ;; *) seen+=" $b"; bridges+=("$b") ;; esac
    fi
  done
  for b in $BRIDGES; do
    case " $seen " in *" $b "*) continue ;; esac
    seen+=" $b"
    bridges+=("$b")
  done

  local dp_reg="$SECRETS_DIR/appservices/$DOUBLE_PUPPET_REGISTRATION"
  local dp_involved=0
  if double_puppet_listed "$USER_ID" || double_puppet_is_excluded "$USER_ID" || double_puppet_reg_names "$USER_ID"; then
    dp_involved=1
  fi

  if [ "$dry_run" = 0 ]; then
    echo "Offboarding $USER_ID:"
    if [ ${#bridges[@]} -gt 0 ]; then
      echo "  - log out any active remote-network logins on enabled bridges (${bridges[*]})"
    fi
    if [ "$deactivate" = 1 ]; then
      if [ "$AUTH" = mas ]; then
        echo "  - deactivate $USER_ID in the sign-in service (signed out everywhere, leaves every room, name stays taken; reversible with 'eigenmatrix user reactivate $USER_LP')"
      else
        echo "  - deactivate $USER_ID (signed out everywhere, password removed, leaves every room, name stays taken; cannot be undone with eigenmatrix)"
      fi
      [ "$erase" = 0 ] || echo "  - --erase: remove display name and picture, and hide message content from people who join later (existing members, federated servers, uploaded files and backups are unaffected)"
    else
      echo "  - lock $USER_ID and end its active Matrix sessions (rooms and messages stay; undo with 'eigenmatrix user unlock $USER_LP')"
    fi
    [ "$dp_involved" = 0 ] || echo "  - remove $USER_ID from double puppeting (the homeserver restarts alone; verified after)"
    confirm "Type the account name ($USER_LP) to go ahead:" "$USER_LP" "$yes"
  fi

  local offboard_fail=0
  local -a bridge_lines=()
  local fw ctr cfg_text res kind f1 f2 f3

  # Step 1: inspect and log out of remote networks on every enabled bridge
  # BEFORE locking/deactivating or removing bridge permissions.
  for b in ${bridges[@]+"${bridges[@]}"}; do
    if [ -n "${BRIDGE_TROUBLE[$b]-}" ]; then
      bridge_lines+=("$b: FAILED: bridge folder refused (${BRIDGE_TROUBLE[$b]})")
      offboard_fail=1
      continue
    fi
    fw="$(bridge_framework "$b")"
    if [ "$fw" = imessage ]; then
      if [ "${BRIDGE_IMESSAGE_USER:-}" = "$USER_ID" ]; then
        bridge_lines+=("$b: needs your action: switch off BRIDGE_IMESSAGE or change BRIDGE_IMESSAGE_USER in $(setting_source BRIDGE_IMESSAGE_USER) and run 'eigenmatrix up'")
      else
        bridge_lines+=("$b: not applicable (single-user bridge for ${BRIDGE_IMESSAGE_USER:-(unset)})")
      fi
      continue
    fi
    if [ "$fw" = irc ]; then
      bridge_lines+=("$b: manual step: remove $USER_ID from IRC connections in @heisenbridge:$MATRIX_SERVER_NAME if used")
      continue
    fi
    if [ "$fw" = email ]; then
      bridge_lines+=("$b: manual step: review mailboxes and remove $USER_ID from BRIDGE_EMAIL_ADMINS / Postmoogle rooms if used")
      continue
    fi
    # shellcheck disable=SC2046
    ctr="$(docker ps -q --filter status=running $(bridge_filter "$b") 2>/dev/null || true)"
    if [ -z "$ctr" ]; then
      bridge_lines+=("$b: FAILED: unreachable (bridge-$b not running)")
      offboard_fail=1
      continue
    fi
    cfg_text=""; rc=0
    SVC_SOFT=1 svc_read "$(bridge_dir "$b")/config.yaml" cfg_text || rc=$?
    if [ "$rc" != 0 ] || [ -z "$cfg_text" ]; then
      if [ "$rc" = 3 ] && [ -n "$SVC_REFUSAL" ]; then
        bridge_lines+=("$b: FAILED: could not read config.yaml ($SVC_REFUSAL)")
      else
        bridge_lines+=("$b: FAILED: could not read config.yaml for bridge-$b")
      fi
      offboard_fail=1
      continue
    fi
    res="$(printf '%s\n' "$cfg_text" | bridge_provision_offboard "$b" "$fw" "$USER_ID" "$dry_run" || true)"
    res="${res%%$'\n'*}"
    cfg_text=""
    IFS=$'\t' read -r kind f1 f2 f3 <<<"$res"
    case "$kind" in
      ok)
        if [ "${f1:-0}" = 0 ]; then
          if [ "$dry_run" = 1 ]; then
            bridge_lines+=("$b: dry-run: 0 active logins")
          else
            bridge_lines+=("$b: done: 0 active logins")
          fi
        else
          bridge_lines+=("$b: done: logged out ${f2:-0} login(s)")
        fi ;;
      dryrun)
        bridge_lines+=("$b: dry-run: would log out ${f1:-0} active login(s)${f2:+ ($f2)}") ;;
      partial)
        bridge_lines+=("$b: FAILED: logged out ${f2:-0} of ${f1:-?} login(s)${f3:+ ($f3)}")
        offboard_fail=1 ;;
      skipped)
        bridge_lines+=("$b: skipped (${f1:-provisioning API disabled})") ;;
      no_perm)
        bridge_lines+=("$b: not applicable (${f1:-no login permission}; if it used this bridge earlier, check manually)") ;;
      unreachable)
        bridge_lines+=("$b: FAILED: unreachable (${f1:-bridge-$b not reachable})")
        offboard_fail=1 ;;
      *)
        bridge_lines+=("$b: FAILED: ${f1:-provisioning API request failed}")
        offboard_fail=1 ;;
    esac
  done

  # Step 2: lock or deactivate Matrix account, end sessions, and drop double puppeting.
  # API errors are recorded without aborting so double_puppet_drop and the
  # full 5-area report still run.
  local matrix_status="" dp_status="" out sout n_sess dpc dp_why lock_err="" sign_err=""
  if [ "$dry_run" = 1 ]; then
    if [ "$deactivate" = 1 ]; then
      if [ "$USER_STATE" = deactivated ]; then
        matrix_status="dry-run: already deactivated"
      else
        matrix_status="dry-run: account is $USER_STATE; would deactivate $USER_ID$([ "$erase" = 0 ] || echo ' and mark as erased') and end its sessions"
      fi
    else
      if [ "$USER_STATE" = deactivated ]; then
        matrix_status="dry-run: already deactivated (locking not needed)"
      elif [ "$USER_STATE" = locked ]; then
        matrix_status="dry-run: already locked; would end any remaining Matrix sessions"
      else
        matrix_status="dry-run: account is $USER_STATE; would lock $USER_ID and end its active Matrix sessions"
      fi
    fi

    if [ "$dp_involved" = 1 ] || [ -f "$dp_reg" ]; then
      dpc="$(double_puppet_probe "$USER_ID")"
      case "$dpc" in
        200) dp_status="dry-run: currently puppetable; would exclude $USER_ID and restart the homeserver to revoke double puppeting" ;;
        403)
          if [ "$dp_involved" = 1 ]; then
            dp_status="dry-run: homeserver already refuses the double-puppeting token for $USER_ID"
          else
            dp_status="not applicable (not in BRIDGE_DOUBLE_PUPPET_USERS; homeserver refuses token)"
          fi ;;
        401)
          if [ -f "$dp_reg" ]; then
            dp_status="dry-run: homeserver does not recognize current registration token (HTTP 401); would recreate the homeserver to verify revocation"
            offboard_fail=1
          else
            dp_status="not applicable (homeserver refuses token)"
          fi ;;
        none) dp_status="not applicable (double puppeting is off)" ;;
        *) dp_status="dry-run: could not probe double puppeting (HTTP $dpc)"
           offboard_fail=1 ;;
      esac
    else
      dp_status="not applicable (double puppeting is off)"
    fi
  else
    if [ "$deactivate" = 1 ]; then
      dp_why=deactivated
      if [ "$USER_STATE" = deactivated ]; then
        matrix_status="done: already deactivated"
      elif [ "$AUTH" = mas ]; then
        rc=0; out="$(api_input "$ADMIN_TOKEN" | users_api mas-deactivate "$USER_ID" "$erase")" || rc=$?
        if [ "$rc" = 0 ] && [ "$out" = ok ]; then
          matrix_status="done: deactivated $USER_ID$([ "$erase" = 0 ] || echo ' and marked as erased') (sign-in service; sessions ended)"
        else
          matrix_status="FAILED: could not deactivate $USER_ID ($(api_err_text "$out"))"
          offboard_fail=1
        fi
      else
        rc=0; out="$(api_input "$ADMIN_TOKEN" | users_api deactivate "$USER_ID" "$erase")" || rc=$?
        if [ "$rc" = 0 ] && [ "$out" = ok ]; then
          matrix_status="done: deactivated $USER_ID$([ "$erase" = 0 ] || echo ' and marked as erased') (sessions ended)"
        else
          matrix_status="FAILED: could not deactivate $USER_ID ($(api_err_text "$out"))"
          offboard_fail=1
        fi
      fi
    else
      if [ "$USER_STATE" = deactivated ]; then
        dp_why=deactivated
        matrix_status="done: already deactivated (locking not needed)"
      else
        dp_why=locked
        if [ "$USER_STATE" != locked ]; then
          rc=0
          if [ "$AUTH" = mas ]; then
            out="$(api_input "$ADMIN_TOKEN" | users_api mas-lock "$USER_ID" lock)" || rc=$?
          else
            out="$(api_input "$ADMIN_TOKEN" | users_api set "$USER_ID" '{"locked": true}')" || rc=$?
          fi
          if [ "$rc" != 0 ] || [ "$out" != ok ]; then
            lock_err="$(api_err_text "$out")"
            offboard_fail=1
          fi
        fi
        rc=0; sout="$(api_input "$ADMIN_TOKEN" | users_api sign-out "$USER_ID")" || rc=$?
        case "$rc:$sout" in
          0:ok$'\t'*) n_sess="${sout#*$'\t'}" ;;
          *) sign_err="$(api_err_text "$sout")"; offboard_fail=1 ;;
        esac
        if [ -n "$lock_err" ] && [ -n "$sign_err" ]; then
          matrix_status="FAILED: could not lock $USER_ID ($lock_err) and could not end sessions ($sign_err)"
        elif [ -n "$lock_err" ]; then
          matrix_status="FAILED: could not lock $USER_ID ($lock_err); $n_sess session(s) ended"
        elif [ -n "$sign_err" ]; then
          matrix_status="FAILED: $([ "$USER_STATE" = locked ] && echo "already locked" || echo "locked $USER_ID"), but could not end sessions ($sign_err)"
        elif [ "$USER_STATE" = locked ]; then
          matrix_status="done: already locked; $n_sess session(s) ended"
        elif [ "$AUTH" = mas ]; then
          matrix_status="done: locked $USER_ID; $n_sess session(s) ended (cached tokens stop within two minutes)"
        else
          matrix_status="done: locked $USER_ID; $n_sess session(s) ended"
        fi
      fi
    fi

    if [ "$dp_involved" = 1 ]; then
      double_puppet_exclude "$USER_ID" "$dp_why"
      if double_puppet_drop "$USER_ID"; then
        dp_status="done: removed and verified refused by homeserver"
      else
        dp_status="FAILED: STILL PUPPETABLE (see error above)"
        offboard_fail=1
      fi
    elif [ -f "$dp_reg" ]; then
      dpc="$(double_puppet_probe "$USER_ID")"
      case "$dpc" in
        403|none) dp_status="not applicable (not in BRIDGE_DOUBLE_PUPPET_USERS; homeserver refuses token)" ;;
        *) dp_status="FAILED: STILL PUPPETABLE or unclear probe (HTTP $dpc)"
           offboard_fail=1 ;;
      esac
    else
      dp_status="not applicable (double puppeting is off)"
    fi
  fi

  # Step 3: inspect bridge permissions in settings and print per-area report.
  local -a perm_lines=()
  local uvar uval avar aval
  if list_items "${BRIDGE_ADMIN:-}" | grep -qxF -- "$USER_ID"; then
    perm_lines+=("needs your action: remove $USER_ID from BRIDGE_ADMIN in $(setting_source BRIDGE_ADMIN) and run 'eigenmatrix up'")
  elif list_items "${BRIDGE_ADMIN:-}" | grep -qxF -- "*:$MATRIX_SERVER_NAME"; then
    perm_lines+=("BRIDGE_ADMIN allows *:$MATRIX_SERVER_NAME (no sign-in possible while locked/deactivated; list specific admins if you want to restrict it)")
  fi

  local b_all is_en
  for b_all in $KNOWN_BRIDGES; do
    is_en=0
    case " $seen " in *" $b_all "*) is_en=1 ;; esac
    if [ "$b_all" = imessage ]; then
      if [ "${BRIDGE_IMESSAGE_USER:-}" = "$USER_ID" ]; then
        perm_lines+=("imessage: needs your action: switch off BRIDGE_IMESSAGE or change BRIDGE_IMESSAGE_USER in $(setting_source BRIDGE_IMESSAGE_USER) and run 'eigenmatrix up'")
      fi
      continue
    fi
    if [ "$b_all" = irc ]; then
      if [ "$(bridge_irc_owner)" = "$USER_ID" ]; then
        perm_lines+=("irc: needs your action: change BRIDGE_IRC_OWNER in integrations.env and run 'eigenmatrix up'")
      fi
      continue
    fi
    uvar="$(bridge_var "$b_all" USERS)"; uval="${!uvar:-}"
    if list_items "$uval" | grep -qxF -- "$USER_ID"; then
      perm_lines+=("$b_all: needs your action: remove $USER_ID from $uvar in $(setting_source "$uvar") and run 'eigenmatrix up'")
    elif [ "$is_en" = 1 ] && { [ "$uval" = all ] || list_items "$uval" | grep -qxF -- "*:$MATRIX_SERVER_NAME"; }; then
      perm_lines+=("$b_all: allowed via $uvar=$uval (no login possible while locked/deactivated; list specific accounts in $uvar in $INTEGRATIONS_FILE to restrict access)")
    fi
    avar="$(bridge_var "$b_all" ADMINS)"; aval="${!avar:-}"
    if list_items "$aval" | grep -qxF -- "$USER_ID"; then
      perm_lines+=("$b_all: needs your action: remove $USER_ID from $avar in $(setting_source "$avar") and run 'eigenmatrix up'")
    elif [ "$is_en" = 1 ] && list_items "$aval" | grep -qxF -- "*:$MATRIX_SERVER_NAME"; then
      perm_lines+=("$b_all: allowed as admin via $avar=$aval")
    fi
  done

  echo
  if [ "$dry_run" = 1 ]; then
    echo "Offboard plan for $USER_ID (dry run; nothing was changed):"
  else
    echo "Offboard summary for $USER_ID:"
  fi

  echo
  echo "  Matrix authentication & sessions:"
  echo "    - $matrix_status"
  if [ -n "$OIDC_ISSUER" ]; then
    echo "    - needs your action: disabling the account here does not remove it from your identity provider ($OIDC_ISSUER); disable it there too"
    if [ -n "$oidc_links" ]; then
      echo "    - needs your action: linked to the sign-in provider; remove the link with 'eigenmatrix user unlink $USER_LP'"
    fi
  fi

  echo
  echo "  Double puppeting:"
  echo "    - $dp_status"
  if [ "$BRIDGE_DOUBLE_PUPPET" = true ] && double_puppet_listed "$USER_ID"; then
    echo "    - needs your action: remove $USER_ID from BRIDGE_DOUBLE_PUPPET_USERS in $(setting_source BRIDGE_DOUBLE_PUPPET_USERS) and run 'eigenmatrix up'"
  fi

  echo
  echo "  Remote-network bridge logins:"
  if [ ${#bridge_lines[@]} -eq 0 ]; then
    echo "    - not applicable (no bridges enabled)"
  else
    for a in "${bridge_lines[@]}"; do echo "    - $a"; done
  fi

  echo
  echo "  Bridge permissions:"
  if [ ${#perm_lines[@]} -eq 0 ]; then
    echo "    - not applicable (no bridge permission setting names $USER_ID)"
  else
    for a in "${perm_lines[@]}"; do echo "    - $a"; done
  fi

  echo
  echo "  Retained data:"
  echo "    - bridge database rows and portal rooms remain (bridges on the newer framework keep portal rooms on logout unless bridge.cleanup_on_logout is set in custom/bridges/<name>.yaml)"
  echo "    - messages in Matrix rooms and uploaded media in Synapse remain (even with --erase, existing room members still see messages and uploaded files are not deleted)"
  echo "    - copies held by federated servers and existing backups remain unchanged"

  return "$offboard_fail"
}

# Whether the account has a password: yes, no, or nothing when that cannot
# be read.
user_has_password() {
  local n
  if [ "$AUTH" = mas ]; then
    n="$(mas_db_sql "$MAS_DB" "SELECT count(*) FROM user_passwords p JOIN users u USING (user_id) WHERE u.username = $(sql_str "$USER_LP")" 2>/dev/null)" || return 0
  else
    n="$(db_psql -tAc "SELECT count(*) FROM users WHERE name = $(sql_str "$USER_ID") AND password_hash IS NOT NULL" 2>/dev/null)" || return 0
  fi
  n="${n//[!0-9]/}"; [ -n "$n" ] || return 0
  if [ "$n" -gt 0 ]; then echo yes; else echo no; fi
}

# 'user show <name>': one account, with its email addresses and its link to
# the provider.
user_show() {
  [ $# -eq 1 ] && [ "${1#-}" = "$1" ] || die "$USER_USAGE"
  local out pw links=""
  parse_user "$1"; admin_token; load_user
  echo "account           $USER_ID"
  echo "state             $USER_STATE"
  echo "server admin      $USER_ADMIN"
  echo "type              $USER_TYPE$([ "$USER_NOTE" = - ] || echo " ($USER_NOTE)")"
  pw="$(user_has_password)"
  [ -z "$pw" ] || echo "password          $pw$([ "$pw" = no ] || [ "$PASSWORD_LOGIN" = true ] || echo ' (it does not sign in: PASSWORDS=false)')"
  out="$(api emails "$USER_ID")"
  if [ -z "$out" ]; then echo "email             none"
  else printf '%s\n' "$out" | sed '1s/^/email             /; 2,$s/^/                  /'; fi
  if [ -n "$OIDC_ISSUER" ]; then
    links="$(api links "$USER_ID" "$(oidc_link_provider)")"
    if [ -z "$links" ]; then echo "sign-in provider  not linked"
    else printf '%s\n' "$links" | sed "1s/^/sign-in provider  linked: subject /; 2,\$s/^/                  linked: subject /"; fi
  fi
  # Double puppeting: what the homeserver answers for the token acting as
  # it (not what the files say), with the setting and the record.
  local dpc dpw="" dpex="" dp_bad=0 dpreg="$SECRETS_DIR/appservices/$DOUBLE_PUPPET_REGISTRATION"
  dpc="$(double_puppet_probe "$USER_ID")"
  double_puppet_is_excluded "$USER_ID" && dpex="$(awk -v u="$USER_ID" '$1 == u { print $2 " " $3; exit }' "$(double_puppet_excluded_file)")"
  if [ "$BRIDGE_DOUBLE_PUPPET" = true ] && double_puppet_listed "$USER_ID"; then dpw="BRIDGE_DOUBLE_PUPPET_USERS names it"; else dpw="BRIDGE_DOUBLE_PUPPET_USERS does not name it"; fi
  [ -z "$dpex" ] || dpw="$dpw; taken out ($dpex)"
  case "$dpc" in
    200) if [ -n "$dpex" ] || [ "$BRIDGE_DOUBLE_PUPPET" != true ] || ! double_puppet_listed "$USER_ID" \
            || [ "$USER_WHY" != - ] || [ "$USER_STRICT" = locked ] || [ "$USER_STRICT" = deactivated ] \
            || { [ "$USER_ADMIN" = yes ] && [ "$BRIDGE_DOUBLE_PUPPET_ADMINS" != true ]; }; then
           echo "double puppeting  STILL PUPPETABLE: the homeserver lets the bridges' token act as it ($dpw): 'eigenmatrix bridge double-puppet remove $USER_ID'"
         else
           echo "double puppeting  yes: the homeserver lets the bridges' token act as it ($dpw)"
         fi ;;
    403) echo "double puppeting  no: the homeserver refuses the bridges' token for it ($dpw)$([ -z "$dpex" ] || echo "; 'eigenmatrix bridge double-puppet allow $USER_ID' lets it back")" ;;
    401) if [ -f "$dpreg" ]; then
           echo "double puppeting  $USER_ID: not known whether the homeserver still accepts an earlier token (it does not know the current registration's token, HTTP 401): treat it as STILL PUPPETABLE ($dpw)"
           dp_bad=1
         else
           echo "double puppeting  no: the homeserver refuses the bridges' token for it ($dpw)$([ -z "$dpex" ] || echo "; 'eigenmatrix bridge double-puppet allow $USER_ID' lets it back")"
         fi ;;
    none) echo "double puppeting  no ($dpw; there is no token)" ;;
    *) echo "double puppeting  $USER_ID: not known whether the homeserver still accepts the token for it (HTTP $dpc): treat it as STILL PUPPETABLE ($dpw)"
       dp_bad=1 ;;
  esac
  if [ "$pw" = no ] && [ -z "$links" ] && [ "$USER_WHY" = - ]; then
    echo "note              it has neither a password nor a link to the provider: nobody signs in to it, and if"
    echo "                  signed in it cannot confirm removing a device or resetting cross-signing."
    echo "                  $([ -n "$OIDC_ISSUER" ] && echo "Link it: eigenmatrix user link $USER_LP <subject>" || echo "Give it a password: eigenmatrix user password $USER_LP")"
  fi
  return "$dp_bad"
}

user_list() {
  local all=0
  case "${1:-}" in "") ;; --all) all=1 ;; *) die "$USER_USAGE" ;; esac
  [ $# -le 1 ] || die "$USER_USAGE"
  admin_token
  api list "$all" "$([ -n "$OIDC_ISSUER" ] && oidc_link_provider || echo -)"
}

cmd_user() {
  # (Its help, asked for after a subcommand, before anything is opened.)
  case " $* " in *" -h "*|*" --help "*) die "$USER_USAGE" ;; esac
  hs_require_rest_admin user
  check_tools; require_init; account_mode_check
  local sub="${1:-}"; [ $# -eq 0 ] || shift
  case "$sub" in
    list)        user_list "$@" ;;
    add)         user_add "$@" ;;
    password)    user_password "$@" ;;
    lock|unlock) user_lock "$sub" "$@" ;;
    suspend|unsuspend) user_suspend "$sub" "$@" ;;
    devices)     user_devices "$@" ;;
    logout-device) user_logout_device "$@" ;;
    logout-all)  user_logout_all "$@" ;;
    deactivate)  user_deactivate "$@" ;;
    reactivate)  user_reactivate "$@" ;;
    admin)       user_admin "$@" ;;
    email)       user_email "$@" ;;
    show)        user_show "$@" ;;
    link)        user_link "$@" ;;
    unlink)      user_unlink "$@" ;;
    sign-out)    user_sign_out "$@" ;;
    offboard)    user_offboard "$@" ;;
    *)           die "$USER_USAGE" ;;
  esac
}

# -------------------------------------- admin input validation & commands ----

validate_limit() {
  [[ "${1:-}" =~ ^[1-9][0-9]{0,5}$ ]] && (( 10#$1 <= 100000 )) \
    || die "invalid --limit '$1': must be a positive integer (1..100000)"
}

validate_search() {
  local q="$1"
  [[ $q != *[[:cntrl:]]* ]] || die "invalid --search value: control characters are not allowed"
}

validate_room_id() {
  local r="$1"
  [ -n "$r" ] || die "room ID is required (e.g. !roomid or !roomid:$MATRIX_SERVER_NAME)"
  [ ${#r} -le 255 ] || die "invalid room ID: exceeds maximum length of 255 characters"
  [[ $r != *[[:cntrl:]]* ]] || die "invalid room ID: control characters are not allowed"
  case "$r" in *..*|*/*) die "invalid room ID '$r'" ;; esac
  [[ $r =~ ^![A-Za-z0-9._=~+-]+(:[A-Za-z0-9._:\[\]-]+)?$ ]] \
    || die "invalid room ID '$r' (expected !id or !id:server)"
}

validate_device_id() {
  local d="$1"
  [ -n "$d" ] && [ ${#d} -le 255 ] || die "invalid device ID"
  [[ $d != *[[:cntrl:]]* ]] || die "invalid device ID: control characters are not allowed"
  case "$d" in .|..|*..*|*/*|*" "*|*$'\t'*|*\?*|*\#*|*%*|*\\*) die "invalid device ID '$d'" ;; esac
}

validate_report_id() {
  [[ "${1:-}" =~ ^[0-9]{1,19}$ ]] || die "invalid report ID '$1': must be a non-negative integer"
}

MEDIA_REF_SERVER=""; MEDIA_REF_ID=""
validate_media_ref() {
  local ref="$1" srv mid rest
  [ -n "$ref" ] || die "media reference is required (<server>/<media_id>)"
  [[ $ref != *[[:cntrl:]]* ]] || die "invalid media reference: control characters are not allowed"
  case "$ref" in *..*|*/*/*) die "invalid media reference '$ref' (expected <server>/<media_id>)" ;; esac
  [[ $ref == */* ]] || die "invalid media reference '$ref' (expected <server>/<media_id>)"
  srv="${ref%%/*}"; mid="${ref#*/}"
  rest="${mid#*/}"
  [ "$rest" = "$mid" ] || die "invalid media reference '$ref' (expected <server>/<media_id>)"
  [ "$srv" != "." ] && [ "$mid" != "." ] \
    && [[ $srv =~ ^[A-Za-z0-9._-]+(:[0-9]{1,5})?$ ]] \
    && [[ $mid =~ ^[A-Za-z0-9._-]+$ ]] \
    || die "invalid media reference '$ref' (expected <server>/<media_id>)"
  MEDIA_REF_SERVER="$srv"; MEDIA_REF_ID="$mid"
}

validate_media_id() {
  local mid="$1"
  [ -n "$mid" ] || die "media ID is required"
  [[ $mid != *[[:cntrl:]]* ]] || die "invalid media ID: control characters are not allowed"
  case "$mid" in *..*|*/*|.) die "invalid media ID '$mid'" ;; esac
  [[ $mid =~ ^[A-Za-z0-9._-]+$ ]] || die "invalid media ID '$mid'"
}

validate_destination() {
  local d="$1"
  [ -n "$d" ] && [ ${#d} -le 255 ] || die "federation destination is required (e.g. example.com)"
  [[ $d != *[[:cntrl:]]* ]] || die "invalid destination: control characters are not allowed"
  case "$d" in .|..|*..*|*/*|*" "*|*$'\t'*) die "invalid destination '$d'" ;; esac
  [[ $d =~ ^[A-Za-z0-9._:\[\]-]+$ ]] || die "invalid destination '$d'"
}

ROOM_USAGE="usage: eigenmatrix room <command>
  room list [--search <q>] [--limit <n>] [--json]   list rooms on this server
  room show <room_id> [--json]                      show room details, members and block state
  room join <room_id> <user>                        join a local user to a room
  room make-admin <room_id> <user>                  grant room admin (power level 100) to a local user
  room block <room_id> | unblock <room_id>          block or unblock a room
  room delete <room_id> [--purge] [--block] [--yes] delete a room (asks first; --yes without a terminal)
See docs/admin.md."

cmd_room() {
  local sub="${1:-}"; [ $# -eq 0 ] || shift
  case "$sub" in
    ""|-h|--help|help) echo "$ROOM_USAGE"; return 0 ;;
  esac
  hs_require_rest_admin room
  case "$sub" in
    list)
      local search="" limit=100 out
      while [ $# -gt 0 ]; do
        case "$1" in
          --search) [ $# -ge 2 ] || die "$ROOM_USAGE"; search="$2"; shift 2 ;;
          --limit) [ $# -ge 2 ] || die "$ROOM_USAGE"; limit="$2"; shift 2 ;;
          --json) shift ;;
          -h|--help) echo "$ROOM_USAGE"; return 0 ;;
          *) die "$ROOM_USAGE" ;;
        esac
      done
      validate_limit "$limit"
      [ -z "$search" ] || validate_search "$search"
      check_tools; require_init; admin_token
      out="$(api room-list "$limit" "$search" "$JSON_OUT")"
      if [ "$JSON_OUT" = 1 ]; then json_write_masked "$out"; else printf '%s\n' "$out" | secret_mask; fi ;;
    show)
      local rid="" a out
      for a in "$@"; do
        case "$a" in
          --json) ;;
          -h|--help) echo "$ROOM_USAGE"; return 0 ;;
          -*) die "$ROOM_USAGE" ;;
          *) [ -z "$rid" ] || die "$ROOM_USAGE"; rid="$a" ;;
        esac
      done
      validate_room_id "$rid"
      check_tools; require_init; admin_token
      out="$(api room-show "$rid" "$JSON_OUT")"
      [ "$out" != missing ] || die "room '$rid' was not found"
      if [ "$JSON_OUT" = 1 ]; then json_write_masked "$out"; else printf '%s\n' "$out" | secret_mask; fi ;;
    join)
      [ $# -eq 2 ] && [ "${1#-}" = "$1" ] && [ "${2#-}" = "$2" ] || die "$ROOM_USAGE"
      validate_room_id "$1"; parse_user "$2"
      check_tools; require_init; admin_token
      api room-join "$1" "$USER_ID" >/dev/null
      info "$USER_ID joined $1" ;;
    make-admin)
      [ $# -eq 2 ] && [ "${1#-}" = "$1" ] && [ "${2#-}" = "$2" ] || die "$ROOM_USAGE"
      validate_room_id "$1"; parse_user "$2"
      check_tools; require_init; admin_token
      api room-make-admin "$1" "$USER_ID" >/dev/null
      info "$USER_ID is a room admin in $1" ;;
    block|unblock)
      [ $# -eq 1 ] && [ "${1#-}" = "$1" ] || die "$ROOM_USAGE"
      validate_room_id "$1"
      check_tools; require_init; admin_token
      api room-block "$1" "$([ "$sub" = block ] && echo true || echo false)" >/dev/null
      info "room $1 is $([ "$sub" = block ] && echo blocked || echo unblocked)" ;;
    delete)
      local rid="" purge=0 block=0 yes=0 a out del_id
      for a in "$@"; do
        case "$a" in
          --purge) purge=1 ;;
          --block) block=1 ;;
          --yes) yes=1 ;;
          -h|--help) echo "$ROOM_USAGE"; return 0 ;;
          -*) die "$ROOM_USAGE" ;;
          *) [ -z "$rid" ] || die "$ROOM_USAGE"; rid="$a" ;;
        esac
      done
      validate_room_id "$rid"
      check_tools; require_init; admin_token
      confirm "Delete room $rid? Type $rid to confirm:" "$rid" "$yes"
      out="$(api room-delete "$rid" "$purge" "$block")"
      del_id="${out#*$'\t'}"
      info "scheduled deletion of room $rid${del_id:+ (delete_id: $del_id)}" ;;
    *) die "$ROOM_USAGE" ;;
  esac
}

REPORT_USAGE="usage: eigenmatrix report <command>
  report list [--limit <n>] [--json]    list user-submitted abuse / event reports
  report show <report_id> [--json]      show full details of one event report
  report delete <report_id> [--yes]     delete an event report (asks first; --yes without a terminal)
See docs/admin.md."

cmd_report() {
  local sub="${1:-}"; [ $# -eq 0 ] || shift
  case "$sub" in
    ""|-h|--help|help) echo "$REPORT_USAGE"; return 0 ;;
  esac
  hs_require_rest_admin report
  case "$sub" in
    list)
      local limit=100 out
      while [ $# -gt 0 ]; do
        case "$1" in
          --limit) [ $# -ge 2 ] || die "$REPORT_USAGE"; limit="$2"; shift 2 ;;
          --json) shift ;;
          -h|--help) echo "$REPORT_USAGE"; return 0 ;;
          *) die "$REPORT_USAGE" ;;
        esac
      done
      validate_limit "$limit"
      check_tools; require_init; admin_token
      out="$(api report-list "$limit" "$JSON_OUT")"
      if [ "$JSON_OUT" = 1 ]; then json_write_masked "$out"; else printf '%s\n' "$out" | secret_mask; fi ;;
    show)
      local id="" a out
      for a in "$@"; do
        case "$a" in
          --json) ;;
          -h|--help) echo "$REPORT_USAGE"; return 0 ;;
          -*) die "$REPORT_USAGE" ;;
          *) [ -z "$id" ] || die "$REPORT_USAGE"; id="$a" ;;
        esac
      done
      validate_report_id "$id"
      check_tools; require_init; admin_token
      out="$(api report-show "$id" "$JSON_OUT")"
      [ "$out" != missing ] || die "event report '$id' was not found"
      if [ "$JSON_OUT" = 1 ]; then json_write_masked "$out"; else printf '%s\n' "$out" | secret_mask; fi ;;
    delete)
      local id="" yes=0 a out
      for a in "$@"; do
        case "$a" in
          --yes) yes=1 ;;
          -h|--help) echo "$REPORT_USAGE"; return 0 ;;
          -*) die "$REPORT_USAGE" ;;
          *) [ -z "$id" ] || die "$REPORT_USAGE"; id="$a" ;;
        esac
      done
      validate_report_id "$id"
      check_tools; require_init; admin_token
      confirm "Delete event report $id? Type $id to confirm:" "$id" "$yes"
      out="$(api report-delete "$id")"
      [ "$out" != missing ] || die "event report '$id' was not found"
      info "deleted event report $id" ;;
    *) die "$REPORT_USAGE" ;;
  esac
}

FEDERATION_USAGE="usage: eigenmatrix federation <command>
  federation list [--limit <n>] [--json]  list remote federation destinations and retry state
  federation show <destination> [--json]  show federation state for one remote server
  federation reset <destination>          reset retry backoff for a remote server
See docs/admin.md."

cmd_federation() {
  local sub="${1:-}"; [ $# -eq 0 ] || shift
  case "$sub" in
    ""|-h|--help|help) echo "$FEDERATION_USAGE"; return 0 ;;
  esac
  hs_require_rest_admin federation
  case "$sub" in
    list)
      local limit=100 out
      while [ $# -gt 0 ]; do
        case "$1" in
          --limit) [ $# -ge 2 ] || die "$FEDERATION_USAGE"; limit="$2"; shift 2 ;;
          --json) shift ;;
          -h|--help) echo "$FEDERATION_USAGE"; return 0 ;;
          *) die "$FEDERATION_USAGE" ;;
        esac
      done
      validate_limit "$limit"
      check_tools; require_init; admin_token
      out="$(api federation-list "$limit" "$JSON_OUT")"
      if [ "$JSON_OUT" = 1 ]; then json_write_masked "$out"; else printf '%s\n' "$out" | secret_mask; fi ;;
    show)
      local dest="" a out
      for a in "$@"; do
        case "$a" in
          --json) ;;
          -h|--help) echo "$FEDERATION_USAGE"; return 0 ;;
          -*) die "$FEDERATION_USAGE" ;;
          *) [ -z "$dest" ] || die "$FEDERATION_USAGE"; dest="$a" ;;
        esac
      done
      validate_destination "$dest"
      check_tools; require_init; admin_token
      out="$(api federation-show "$dest" "$JSON_OUT")"
      [ "$out" != missing ] || die "federation destination '$dest' was not found"
      if [ "$JSON_OUT" = 1 ]; then json_write_masked "$out"; else printf '%s\n' "$out" | secret_mask; fi ;;
    reset)
      [ $# -eq 1 ] && [ "${1#-}" = "$1" ] || die "$FEDERATION_USAGE"
      validate_destination "$1"
      check_tools; require_init; admin_token
      local out; out="$(api federation-reset "$1")"
      [ "$out" != missing ] || die "federation destination '$1' was not found"
      info "reset federation retry backoff for $1" ;;
    *) die "$FEDERATION_USAGE" ;;
  esac
}

cmd_stats() {
  case "$*" in
    ""|--json) ;;
    -h|--help|help) echo "usage: eigenmatrix stats [--json]"; return 0 ;;
    *) die "usage: eigenmatrix stats [--json]" ;;
  esac
  hs_require_rest_admin stats
  check_tools; require_init; admin_token
  local out; out="$(api stats "$JSON_OUT")"
  if [ "$JSON_OUT" = 1 ]; then
    json_write_masked "$out"
  else
    printf '%s\n' "$out" | secret_mask
  fi
}

troubleshoot_hosts() {
  local c h
  [ -z "${MATRIX_HOMESERVER_HOST:-}" ] || printf 'homeserver %s\n' "$MATRIX_HOMESERVER_HOST"
  [ -z "${MATRIX_SERVER_NAME:-}" ] || printf 'server_name %s\n' "$MATRIX_SERVER_NAME"
  [ "${ENABLE_ELEMENT:-false}" != true ] || [ -z "${ELEMENT_HOST:-}" ] || printf 'element %s\n' "$ELEMENT_HOST"
  for c in $EXTRA_CLIENTS; do
    if client_enabled "$c"; then
      h="$(client_host "$c")"
      [ -z "$h" ] || printf '%s %s\n' "$c" "$h"
    fi
  done
  [ "${AUTH:-synapse}" != mas ] || [ -z "${MAS_HOST:-}" ] || printf 'mas %s\n' "$MAS_HOST"
  [ "${ENABLE_CALLS:-false}" != true ] || [ -z "${CALLS_HOST:-}" ] || printf 'calls %s\n' "$CALLS_HOST"
  [ "${ENABLE_COTURN:-false}" != true ] || [ -z "${COTURN_HOST:-}" ] || printf 'coturn %s\n' "$COTURN_HOST"
  [ "${ENABLE_WEBHOOKS:-false}" != true ] || [ -z "${WEBHOOKS_HOST:-}" ] || printf 'webhooks %s\n' "$WEBHOOKS_HOST"
  [ "${ENABLE_SYGNAL:-false}" != true ] || [ -z "${SYGNAL_HOST:-}" ] || printf 'sygnal %s\n' "$SYGNAL_HOST"
  [ "${ENABLE_NTFY:-false}" != true ] || [ -z "${NTFY_HOST:-}" ] || printf 'ntfy %s\n' "$NTFY_HOST"
  [ "${ENABLE_MAUBOT:-false}" != true ] || [ -z "${MAUBOT_HOST:-}" ] || printf 'maubot %s\n' "$MAUBOT_HOST"
}

cmd_troubleshoot() {
  case "$*" in
    ""|--json) ;;
    -h|--help|help) echo "usage: eigenmatrix troubleshoot [--json]"; return 0 ;;
    *) die "usage: eigenmatrix troubleshoot [--json]" ;;
  esac
  local dns_json="" cert_json="" errs_json="" fed_json=""
  local role h addrs addr resolved addr_json
  local -a dns_human=() cert_human=() errs_human=()
  local seen_hosts=" "
  mask_load

  # 1. DNS resolution for every configured public host (<= 3s per host).
  while read -r role h; do
    [ -n "$role" ] && [ -n "$h" ] && [[ "$h" != -* ]] || continue
    addrs="$(timeout 3 getent ahosts -- "$h" 2>/dev/null | awk '{print $1}' | awk '!seen[$0]++' || true)"
    addr_json=""
    if [ -n "$addrs" ]; then
      resolved=1
      while IFS= read -r addr; do
        [ -n "$addr" ] || continue
        addr_json+="${addr_json:+, }$(json_str "$addr")"
      done <<<"$addrs"
      dns_human+=("$(printf '  %-14s %-34s ok (%s)' "$role" "$h" "$(printf '%s\n' "$addrs" | paste -sd, -)")")
    else
      resolved=0
      dns_human+=("$(printf '  %-14s %-34s unresolved' "$role" "$h")")
    fi
    dns_json+="${dns_json:+,}"$'\n'"    {\"host\": $(json_str "$h"), \"role\": $(json_str "$role"), \"resolved\": $(json_bool "$resolved"), \"addresses\": [$addr_json]}"
    case "$seen_hosts" in *" $h "*) ;; *) seen_hosts="$seen_hosts$h " ;; esac
  done < <(troubleshoot_hosts)

  # 2. Federation probe (bounded <= 3s per endpoint, response capped at 64 KiB).
  local fed_en=0 wk_ok=0 ver_ok=0 keys_ok=0 fed_detail="" fed_fail=""
  if [ "${ENABLE_FEDERATION:-false}" = true ]; then
    fed_en=1
    local wk_b ver_b key_b
    wk_b="$({ curl -sS --connect-timeout 3 -m 3 "https://$MATRIX_SERVER_NAME/.well-known/matrix/server" 2>/dev/null | head -c 65536; } || true)"
    if printf '%s' "$wk_b" | grep -qF -- "$MATRIX_HOMESERVER_HOST"; then wk_ok=1; else fed_fail+="${fed_fail:+, }.well-known/matrix/server"; fi
    ver_b="$({ curl -sS --connect-timeout 3 -m 3 "https://$MATRIX_HOMESERVER_HOST/_matrix/federation/v1/version" 2>/dev/null | head -c 65536; } || true)"
    if printf '%s' "$ver_b" | grep -qF '"server"'; then ver_ok=1; else fed_fail+="${fed_fail:+, }/_matrix/federation/v1/version"; fi
    key_b="$({ curl -sS --connect-timeout 3 -m 3 "https://$MATRIX_HOMESERVER_HOST/_matrix/key/v2/server" 2>/dev/null | head -c 65536; } || true)"
    if printf '%s' "$key_b" | grep -qF '"server_name"'; then keys_ok=1; else fed_fail+="${fed_fail:+, }/_matrix/key/v2/server"; fi
    if [ -z "$fed_fail" ]; then
      fed_detail="all federation endpoints responded"
    else
      fed_detail="failed: $fed_fail"
    fi
  else
    fed_detail="federation is disabled (ENABLE_FEDERATION=false)"
  fi
  fed_json="{\"enabled\": $(json_bool "$fed_en"), \"wellknown_ok\": $(json_bool "$wk_ok"), \"version_ok\": $(json_bool "$ver_ok"), \"keys_ok\": $(json_bool "$keys_ok"), \"detail\": $(json_mstr "$fed_detail")}"

  # 3. TLS certificate probe per unique public host (timeout 4s).
  local raw cert_info subj iss not_after days_rem ok cerr vline end_ep now_ep
  now_ep="$(date -u +%s)"
  for h in $seen_hosts; do
    [ -n "$h" ] && [[ "$h" != -* ]] || continue
    subj=""; iss=""; not_after=""; days_rem=""; ok=0; cerr=""
    raw="$(timeout 4 openssl s_client -servername "$h" -verify_hostname "$h" -connect "$h:443" </dev/null 2>&1 || true)"
    if printf '%s\n' "$raw" | grep -qF -- "-----BEGIN CERTIFICATE-----"; then
      cert_info="$(printf '%s\n' "$raw" | openssl x509 -noout -subject -issuer -enddate 2>/dev/null || true)"
      subj="$(printf '%s\n' "$cert_info" | sed -n 's/^subject=[[:space:]]*//p' | head -n 1 | term_sanitize | secret_mask)"
      iss="$(printf '%s\n' "$cert_info" | sed -n 's/^issuer=[[:space:]]*//p' | head -n 1 | term_sanitize | secret_mask)"
      not_after="$(printf '%s\n' "$cert_info" | sed -n 's/^notAfter=[[:space:]]*//p' | head -n 1 | term_sanitize)"
      if [ -n "$not_after" ]; then
        end_ep="$(date -u -d "$not_after" +%s 2>/dev/null || true)"
        if [[ $end_ep =~ ^[0-9]+$ ]]; then
          days_rem=$(( (end_ep - now_ep) / 86400 ))
        fi
      fi
      vline="$(printf '%s\n' "$raw" | grep -m1 'Verify return code:' | sed 's/^[[:space:]]*//' | term_sanitize | secret_mask || true)"
      if [[ $vline == *"Verify return code: 0 (ok)"* ]] && { [ -z "$days_rem" ] || [ "$days_rem" -gt 0 ]; }; then
        ok=1
      elif [ -n "$days_rem" ] && [ "$days_rem" -le 0 ]; then
        cerr="certificate expired ($not_after)"
      else
        cerr="${vline:-TLS verification failed}"
      fi
      cert_human+=("$(printf '  %-34s %s (expires: %s, %s days%s)' "$h" "$([ "$ok" = 1 ] && echo ok || echo FAIL)" "${not_after:-unknown}" "${days_rem:-?}" "${cerr:+; $cerr}")")
    else
      cerr="$(printf '%s\n' "$raw" | grep -v '^[[:space:]]*$' | head -n 1 | cut -c1-200 | term_sanitize | secret_mask || true)"
      [ -n "$cerr" ] || cerr="could not connect to $h:443"
      cert_human+=("$(printf '  %-34s FAIL (%s)' "$h" "$cerr")")
    fi
    cert_json+="${cert_json:+,}"$'\n'"    {\"host\": $(json_str "$h"), \"ok\": $(json_bool "$ok"), \"subject\": $([ -n "$subj" ] && json_mstr "$subj" || echo null), \"issuer\": $([ -n "$iss" ] && json_mstr "$iss" || echo null), \"not_after\": $([ -n "$not_after" ] && json_str "$not_after" || echo null), \"days_remaining\": $(json_num "$days_rem"), \"error\": $([ -n "$cerr" ] && json_mstr "$cerr" || echo null)}"
  done

  # 4. Recent error/critical/fatal lines per running stack container (sanitized).
  if command -v docker >/dev/null 2>&1 && initialised; then
    local svcs svc raw_logs err_lines line clean_line lines_json lcount
    svcs="$(timeout 5 docker compose -p "$COMPOSE_PROJECT" -f "$COMPOSE_FILE" ps --services --status running 2>/dev/null | LC_ALL=C sort -u || true)"
    while IFS= read -r svc; do
      [ -n "$svc" ] || continue
      raw_logs="$(timeout 4 docker compose -p "$COMPOSE_PROJECT" -f "$COMPOSE_FILE" logs --no-color --tail=200 -- "$svc" 2>&1 || true)"
      err_lines="$(printf '%s\n' "$raw_logs" | grep -iE '(^|[^a-z])(error|critical|fatal|traceback|panic)([^a-z]|$)' | tail -n 10 || true)"
      lines_json=""; lcount=0
      if [ -n "$err_lines" ]; then
        while IFS= read -r line; do
          [ -n "$line" ] || continue
          clean_line="$(printf '%s\n' "$line" | term_sanitize | secret_mask | cut -c1-400)"
          lines_json+="${lines_json:+, }$(json_mstr "$clean_line")"
          lcount=$((lcount + 1))
          [ "$lcount" = 1 ] && errs_human+=("  $svc:")
          errs_human+=("    $clean_line")
        done <<<"$err_lines"
      fi
      errs_json+="${errs_json:+,}"$'\n'"    {\"service\": $(json_str "$svc"), \"lines\": [$lines_json]}"
    done <<<"$svcs"
  fi

  if [ "$JSON_OUT" = 1 ]; then
    json_write "{
  \"schema\": $JSON_SCHEMA,
  \"dns\": [$dns_json
  ],
  \"federation\": $fed_json,
  \"certificates\": [$cert_json
  ],
  \"recent_errors\": [$errs_json
  ]
}"
    return 0
  fi

  echo "Troubleshooting report ($MATRIX_SERVER_NAME):"
  echo
  echo "DNS:"
  if [ "${#dns_human[@]}" -eq 0 ]; then echo "  (no hosts configured)"; else printf '%s\n' "${dns_human[@]}"; fi
  echo
  echo "Federation:"
  if [ "$fed_en" = 1 ]; then
    echo "  enabled        yes"
    echo "  .well-known    $([ "$wk_ok" = 1 ] && echo ok || echo FAIL)"
    echo "  version API    $([ "$ver_ok" = 1 ] && echo ok || echo FAIL)"
    echo "  signing keys   $([ "$keys_ok" = 1 ] && echo ok || echo FAIL)"
    echo "  detail         $fed_detail"
  else
    echo "  enabled        no ($fed_detail)"
  fi
  echo
  echo "Certificates:"
  if [ "${#cert_human[@]}" -eq 0 ]; then echo "  (no hosts configured)"; else printf '%s\n' "${cert_human[@]}"; fi
  echo
  echo "Recent container errors:"
  if [ "${#errs_human[@]}" -eq 0 ]; then
    echo "  none"
  else
    printf '%s\n' "${errs_human[@]}"
  fi
}

# Where a new account is created with an invite code.
signup_address() {
  if [ "$AUTH" = mas ]; then
    # The sign-in service's own page, whatever app they use afterwards.
    if [ "$PASSWORDS" = true ]; then echo "https://$MAS_HOST/register"; else echo "https://$MAS_HOST/login"; fi
  elif [ "$ENABLE_ELEMENT" = true ]; then
    echo "https://$ELEMENT_HOST/#/register"
  else
    echo "any Matrix app that supports invite (registration) codes, with the homeserver https://$MATRIX_HOMESERVER_HOST"
  fi
}

# A code that is easy to read out and type: three groups of five letters and
# digits, without the ones that are easy to confuse (about 70 bits).
invite_code() {
  local chars=abcdefghjkmnpqrstuvwxyz23456789 code="" b i
  for b in $(openssl rand 15 | od -An -tu1); do
    code+="${chars:b % ${#chars}:1}"; i=${#code}
    [ "$i" != 5 ] && [ "$i" != 11 ] || code+="-"
  done
  echo "$code"
}

invite_create() {
  local uses=1 days=7 expiry=- code a
  while [ $# -gt 0 ]; do
    case "$1" in
      --uses) [ $# -ge 2 ] || die "$INVITE_USAGE"; uses="$2"; shift ;;
      --expires) [ $# -ge 2 ] || die "$INVITE_USAGE"; days="$2"; shift ;;
      *) die "$INVITE_USAGE" ;;
    esac
    shift
  done
  [[ "$uses" =~ ^[0-9]+$ ]] && [ "$uses" -ge 1 ] || die "--uses must be a whole number of at least 1"
  case "$days" in
    never) ;;
    *) [[ "$days" =~ ^[0-9]+$ ]] && [ "$days" -ge 1 ] || die "--expires must be a number of days (at least 1) or 'never'"
       expiry=$(( ($(date +%s) + days * 86400) * 1000 )) ;;
  esac
  if [ "$REGISTRATION" != invite ] && [ "$AUTH" = mas ] && [ -n "$OIDC_ISSUER" ]; then
    die "invite codes are switched off (REGISTRATION=closed): nobody signs up here with a password, and anyone with an account at the sign-in provider ($OIDC_ISSUER) gets one here when they first sign in through it. To ask for a code at sign-up, set REGISTRATION=invite in $CONFIG_FILE and run 'eigenmatrix up' (see docs/users.md).$([ "$PASSWORDS" != true ] || echo " To create an account yourself instead: eigenmatrix user add <name>")"
  fi
  [ "$REGISTRATION" = invite ] || die "invite codes are switched off: nobody can sign up on this server (REGISTRATION=closed). To let people sign up with a code, set REGISTRATION=invite in $CONFIG_FILE and run 'eigenmatrix up' (see docs/users.md). To create an account yourself instead: eigenmatrix user add <name>"
  admin_token
  if [ "$AUTH" = mas ]; then
    # Asked for where the running sign-in service lets people sign up: with a
    # password (PASSWORDS=true) and at a first sign-in with the provider.
    local pw reg nprov provtok
    a="$(api site)"; IFS=$'\t' read -r _ pw reg nprov provtok <<<"$a"
    { [ "$pw" != yes ] || [ "$reg" = yes ]; } && { [ "$nprov" = 0 ] || [ "$provtok" = yes ]; } && { [ "$reg" = yes ] || [ "$nprov" != 0 ]; } \
      || die "REGISTRATION=invite is set in $CONFIG_FILE, but the running sign-in service does not ask for invite codes yet; run 'eigenmatrix up' first"
  else
    a="$(api_input | users_api registration)" || die "could not reach the homeserver: $a"
    [ "$a" = token ] || die "REGISTRATION=invite is set in $CONFIG_FILE, but the running homeserver does not ask for invite codes yet; run 'eigenmatrix up' first"
  fi
  code="$(invite_code)"
  api invite-new "$code" "$uses" "$expiry" >/dev/null
  echo
  echo "Invite code:  $code"
  echo "Valid for:    $([ "$uses" = 1 ] && echo "one account" || echo "$uses accounts"), $([ "$days" = never ] && echo "with no expiry date" || echo "until $(date -u -d "@$((expiry / 1000))" '+%Y-%m-%d %H:%M') UTC ($days days)")"
  echo "Sign up at:   $(signup_address)"
  echo
  if [ "$AUTH" = mas ] && [ "$PASSWORDS" != true ]; then
    echo "Send both to the person. They sign in there through the sign-in provider and"
    echo "enter the code when asked. Withdraw it with: eigenmatrix invite revoke $code"
  else
    echo "Send both to the person. They choose a name and password there and enter the"
    echo "code when asked. Withdraw it with: eigenmatrix invite revoke $code"
    [ "$AUTH" != mas ] || [ -z "$OIDC_ISSUER" ] \
      || echo "(Signing up through the sign-in provider there asks for the code too.)"
  fi
}

# 'invite revoke --all-unused': every code that can still be used (not used
# up, not expired) is withdrawn.
invite_revoke_open() {
  local codes c n=0
  admin_token
  codes="$(api invite-open)"
  for c in $codes; do api invite-del "$c" >/dev/null; n=$((n + 1)); done
  if [ "$n" = 0 ]; then info "no invite code can be used; nothing to do"
  else info "$n invite code(s) withdrawn; none can be used to sign up now (accounts already made with them stay)"; fi
}

cmd_invite() {
  case " $* " in *" -h "*|*" --help "*) die "$INVITE_USAGE" ;; esac
  hs_require_rest_admin invite
  check_tools; require_init; account_mode_check
  local sub="${1:-}" out; [ $# -eq 0 ] || shift
  case "$sub" in
    create) invite_create "$@" ;;
    list)   [ $# -eq 0 ] || die "$INVITE_USAGE"; admin_token; api invite-list
            [ "$REGISTRATION" = invite ] || { echo; echo "Note: REGISTRATION=closed, so these codes cannot be used to sign up at the moment."; } ;;
    revoke) [ $# -eq 1 ] && [ -n "$1" ] || die "$INVITE_USAGE"
            if [ "$1" = --all-unused ]; then invite_revoke_open; return; fi
            [[ "$1" =~ ^[A-Za-z0-9._~-]+$ ]] || die "'$1' is not an invite code"
            admin_token
            out="$(api invite-del "$1")"
            [ "$out" != missing ] || die "there is no invite code '$1' (see 'eigenmatrix invite list')"
            info "invite code $1 is revoked; it can no longer be used to sign up (accounts already created with it stay)" ;;
    *) die "$INVITE_USAGE" ;;
  esac
}

