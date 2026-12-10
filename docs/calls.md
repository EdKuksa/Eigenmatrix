# Group calls and Element X calls

With `ENABLE_CALLS=true` the stack also runs what the newer calling system
needs: [MatrixRTC](https://github.com/matrix-org/matrix-spec-proposals/pull/4143)
with a [LiveKit](https://github.com/livekit/livekit) media server. This is
what Element Call uses, and it is how Element Web and the Element X apps
place calls.

## What works with it

| Client | Calls with `ENABLE_CALLS=true` |
|---|---|
| Element Web (the bundled one) | Group calls and one-to-one calls, through Element Call. Video rooms are switched on too. |
| Element X (iOS, Android) | All calls. Element X has no other way to call, so without this it cannot call at all. |
| Element Desktop | The same as Element Web, when it is set up to use this server's settings. |
| Other web clients (Hydrogen, Cinny, Sable, SchildiChat, FluffyChat, Commet, WizardChat) | MatrixRTC / Element Call support varies by client; clients without MatrixRTC fall back to classic one-to-one calls over TURN (or have no calling). |
| Classic Element apps (the older mobile apps) and other clients that only do one-to-one calls | Their old one-to-one calls, through the TURN relay in [turn.md](turn.md) if you have one. They cannot join MatrixRTC calls. |
| Users on other servers | They can join calls in rooms your server is in. Their client gets a media token from your server, through their homeserver. Only users on your own server can start a call on your media server. |

With calls on, the bundled Element Web places **every** call, one-to-one
included, through Element Call (`element_call.use_exclusively`), so that its
calls reach Element X users. Someone on a classic client calling an Element
Web user still uses the old system, which needs TURN. The optional Matrix
Music Bot (`ENABLE_MUSIC_BOT=true`) also requires `ENABLE_CALLS=true` so it
can join MatrixRTC rooms via `CALLS_HOST`
([ecosystem.md](ecosystem.md#matrix-music-bot-matrix-music-bot)).

Without calls on, the bundled Element Web offers no group calls unless
`ELEMENT_JITSI_DOMAIN` names a Jitsi server: see
[clients.md](clients.md#calls).

Not included: the standalone Element Call web app (`call.element.io`-style
links for guests without an account), recording, and dial-in.

## How it fits together

    clients --HTTPS--> your reverse proxy --> edge (CALLS_PORT) --> rtc-proxy:8080
                         /livekit/jwt/ --> lk-jwt:8080   (the endpoints clients use)
                         /livekit/sfu/ --> livekit:7880  (the signalling WebSocket, the room API)

    clients --TCP CALLS_TCP_PORT, UDP CALLS_UDP_PORT--> livekit
                         (straight in, not through the proxy)

    synapse --> lk-jwt   (Synapse passes token requests on to it too)
    lk-jwt  --> synapse  (it looks up users and their rooms)
    livekit --> lk-jwt   (participant events, for ending stuck calls)
    lk-jwt  --> livekit  (to create the call room, at its public URL
                          wss://CALLS_HOST/livekit/sfu: out and back in
                          through your reverse proxy and rtc-proxy)

`CALLS_PORT` is served by `edge`, the stack's one way in, which passes
every request on to `rtc-proxy:8080`: published on `BIND_ADDRESS`, or on
the proxy's network as `matrix-calls` by default, or over HTTPS
([reverse-proxy.md](reverse-proxy.md#between-the-proxy-and-the-stack)).
The media ports are the same in every layout.

`rtc-proxy` passes only what call clients use: the authorisation service's
endpoints (`/livekit/jwt/sfu/get`, `get_token`, `delegate_delayed_leave`,
`healthz`) and the media server's signalling connection (`/livekit/sfu/rtc`
and `/livekit/sfu/rtc/v1`, each with its `/validate` check), its health
answer (`/livekit/sfu/`), and its room API
(`/livekit/sfu/twirp/livekit.RoomService/`), which `lk-jwt` reaches at the
public address with the server's key. The media server's other APIs
(recording, streaming in, phone calls, agents) answer 404.

Three containers are added:

| Service | What it is |
|---|---|
| `livekit` | The LiveKit media server (an SFU). Media from every participant goes to it and is forwarded to the others. |
| `lk-jwt` | Element's MatrixRTC authorisation service. It checks that a user is on your server and in the room, and hands out a LiveKit access token. It runs as an application service of the homeserver. |
| `rtc-proxy` | A small nginx that puts both behind one port, `CALLS_PORT` on `edge`, so your reverse proxy needs only one entry. |

The LiveKit key and secret and the application service tokens are generated
into the secrets folder (`DATA_DIR/secrets`, see
[security.md](security.md#secrets)) the first time calls are switched on,
and kept from then on. Both services read them from files mounted there:
the media server its key file (`livekit_keys.yaml`), the authorisation
service the same key file and its registration, which the homeserver reads
too. Neither has them in its environment.

The homeserver gets the settings Element Call needs: the MatrixRTC transports
endpoint (`/_matrix/client/v1/rtc/transports`, which tells clients where the
media server is), delayed events (so calls of a client that vanished end on
their own), the experimental features the authorisation service relies on,
and higher rate limits for call signalling. The client lookup file
`/.well-known/matrix/client` also names the authorisation service, for
clients that look there instead of asking the homeserver:

    {
      "m.homeserver": {"base_url": "https://matrix.example.com"},
      "org.matrix.msc4143.rtc_foci": [
        {"type": "livekit", "livekit_service_url": "https://rtc.example.com/livekit/jwt"}
      ],
      "io.element.voip": {"disable_fallback_ice": true}
    }

## What the authorisation service may do

The authorisation service's registration lets it act as other accounts of
your server. It needs that for one thing: it keeps up each participant's
delayed "left the call" event and sends it when that participant's client
vanishes, which only that account may do. It checks room membership
without acting as anyone, and it receives no room events.

The homeserver does not limit this to calls: the registration's token can
act as every account the registration names, through every API that
account has. `eigenmatrix` names every account of your server except:

- its own admin account (`EIGENMATRIX_ADMIN_USER`)
- the accounts of every other application service: each registration in
  the secrets folder's `appservices/` names its own (its sender and its
  user namespace), one you put there yourself too. That covers every
  bridge's bot and the users it bridges, also of a bridge switched off,
  and the webhook service's bot, also while webhooks are switched off.
  `eigenmatrix` reads each registration as the homeserver does (with
  Synapse's own YAML reader and regular expressions, in a container of its
  image without a network, run again only when a registration changed).
  `eigenmatrix up` (and `restore`, before it replaces anything) stops,
  naming the file and what to change, at a registration it cannot leave
  out: one that is not valid YAML or has no sender, a user namespace that
  sets flags for the whole expression (`(?i)`; write `(?i:...)`), has a
  named group or refers back to a group, or matches every account of the
  server (`@.*`), which would leave the call service none.

Your own accounts are named, server administrators among them: anyone may
start a call. So whoever has the token can act as any of your
administrators:

- With `AUTH=synapse`, through the admin API too: deactivate accounts, set
  their passwords, make other accounts administrators, read any room.
- With `AUTH=mas`, the homeserver refuses the token the admin API (the
  sign-in service grants that, and the token has no such grant), but it
  can use the rest of that account: read its rooms and send as it.

The token is in the registration in the secrets folder (and in its
backups), and two services read it: the homeserver and the authorisation
service, whose endpoints are reachable from the internet through
`CALLS_HOST`. Guard it like an administrator's password.

A new registration (a bridge switched on for the first time, say) changes
this one; the homeserver restarts once to load both.

## Settings

In `config.env`:

    ENABLE_CALLS=true
    CALLS_HOST=rtc.example.com

| Setting | Meaning |
|---|---|
| `ENABLE_CALLS` | Run the call services |
| `CALLS_HOST` | The public host name for the call services |
| `CALLS_PORT` | The local plain-HTTP port your reverse proxy forwards `https://CALLS_HOST` to (by name, or over HTTPS, with `PROXY_NETWORK` or `PROXY_TLS`: [reverse-proxy.md](reverse-proxy.md#between-the-proxy-and-the-stack)) |
| `CALLS_TCP_PORT` | Media over TCP. Forward it on your router. |
| `CALLS_UDP_PORT` | Media over UDP. Forward it on your router. |
| `CALLS_PUBLIC_IP` | Your public address. Leave empty and the media server finds it when it starts (with a STUN request). Set it if that finds the wrong one. |
| `CALLS_PROXY_ADDRESS` | Only for routers without NAT loopback; see [Without NAT loopback](#without-nat-loopback). |
| `LIVEKIT_VERSION`, `LK_JWT_VERSION` | Pin the version tag of `livekit` or `lk-jwt`. |
| `LIVEKIT_IMAGE`, `LK_JWT_IMAGE` | Override the full container image reference for `livekit` or `lk-jwt`. |

Their defaults, and the kind of value each takes:
[reference.md](reference.md#group-calls-and-element-x-calls).

The media ports are LiveKit's own defaults: one TCP and one UDP port, well
below the 49152-65535 range TURN relays usually use, so they never collide
with a relay on the same machine. All UDP media shares the single UDP port;
there is no port range to forward. Use another pair if those are taken,
keeping them below 49152 and at 1024 or above (the media server runs as
`RUN_UID`, not as root, so it cannot open lower ports). The same number is
used inside and outside the container, so pick ports that are free on the
host.

Then run `./eigenmatrix up`. The first time calls come up it prints the three
things still to do outside the stack, which are described next.

## DNS

Add the record for `rtc.example.com`, like the one for `matrix`
([setup.md](setup.md#step-1-dns)). Creating the proxy host below does not
create it. Check it before going on:

    getent hosts rtc.example.com

It must print an address.

This name carries HTTPS and WebSocket traffic only, so behind a CDN it may be
proxied. The media ports are not reached through this name's CDN: clients
send media to the address the media server announces (`CALLS_PUBLIC_IP`, or
the one it discovered), which is your real public address. As with a TURN
relay, that address becomes visible to call participants.

## Reverse proxy

One more entry, `https://rtc.example.com/` to `CALLS_PORT`, with WebSocket
upgrades allowed and a read timeout of at least two minutes. It is spelled
out for nginx, Caddy and Nginx Proxy Manager in
[reverse-proxy.md](reverse-proxy.md).

## Router

Forward `CALLS_TCP_PORT` (`7881/TCP`) and `CALLS_UDP_PORT` (`7882/UDP`) to the
server (identical external and internal port numbers) and allow both in any
host firewall; HTTPS traffic goes through your reverse proxy on `443`. See
[ports.md](ports.md#1-forward-on-your-router) for router steps.

## How this relates to the TURN relay

They are separate systems and you can run both; how they differ is in
[concepts.md](concepts.md#the-turn-relay-and-group-calls). The homeserver
hands the clients of classic calls relay credentials. The LiveKit media
server already sits at a public address with forwarded ports, so MatrixRTC
calls do not use your TURN relay. Clients that cannot use UDP fall back to
`CALLS_TCP_PORT`.

The default media ports stay out of 49152-65535 on purpose, so a relay with
the usual range and the media server can run on the same host and be
forwarded side by side. With the bundled relay (`ENABLE_COTURN=true`),
`eigenmatrix` refuses media ports that fall on `COTURN_PORT` or inside
`COTURN_RELAY_PORTS`.

## Backups and updates

`eigenmatrix backup` includes the secrets folder, which holds the LiveKit key
and secret, the tokens the homeserver and the authorisation service share,
and the registration of that service. The media
server's and proxy's configuration under `DATA_DIR/calls/` is generated and
is rebuilt on `restore`. Calls in progress are not saved: both call services
keep their state in memory, so a restart ends running calls and clients
rejoin.

Under `UPDATE_CHANNEL=release` (the default), `eigenmatrix update` moves
`livekit` and `lk-jwt` to the versions pinned in `components.lock` (under
`UPDATE_CHANNEL=latest`, it checks upstream registries), unless
`LIVEKIT_VERSION`/`LK_JWT_VERSION` or `LIVEKIT_IMAGE`/`LK_JWT_IMAGE` pin them.
`update --check` reports available updates, and `rollback` restores previous
versions with the rest of the stack.

## Checking it

    ./eigenmatrix status     # local: media server and authorisation service answer, announced address
    ./eigenmatrix doctor     # from outside: lookup file, both services, the homeserver, the media ports

`doctor` checks HTTPS through `CALLS_HOST` and probes `CALLS_TCP_PORT` at the
address the media server announces to clients (never `CALLS_HOST`, which may
sit behind a CDN), resolved in order from:

1. `CALLS_PUBLIC_IP`, when set;
2. the address LiveKit logged at start (`using external IPs`);
3. the multi-source public-IP lookup described in
   [turn.md](turn.md#detecting-the-address).

The output names the address tried and its source (`ok`, `FAIL` with
`connection refused` or `timeout`, or `skip` when no public IP could be
confirmed — set `CALLS_PUBLIC_IP` to check it). Because this probe runs from
the host itself, routers without NAT loopback may reject or drop it even when
the port forward works; verify from outside your network
([ports.md](ports.md#checking-from-outside)).

`doctor` also says when:

- `CALLS_HOST` does not resolve from the server (see
  [troubleshooting.md](troubleshooting.md#a-name-does-not-resolve));
- `CALLS_HOST` points straight at your public address and its certificate
  is not trusted: with a certificate only your CDN trusts, the name has to
  be proxied by the CDN ([setup.md](setup.md#behind-cloudflare-or-another-cdn));
- `CALLS_HOST` resolves to another address than the media server's (a CDN
  or a local DNS entry), which is fine for that name;
- `CALLS_PUBLIC_IP` is a private address, which clients on the internet
  cannot reach;
- the media server's address found at start differs from the current
  public address (your address changed: restart it);
- `CALLS_PROXY_ADDRESS` is set, so the authorisation service reaches the
  names through it while `doctor`, like clients, uses DNS.

Nothing can probe the UDP port from outside a call: the media server only
answers on it inside one (a plain STUN request gets no answer). After a
call, `doctor` reads from the media server's log how the participants
connected since it started: an `ok` line when at least one participant from
outside your network connected over UDP; a note when they all came from
inside your network (which does not test the forward), or when all of them
used TCP (the UDP forward may be missing).

To test everything at once, place a call between two accounts on different
networks, for example Element X on a phone on mobile data and Element Web
at home. If you see and hear each other, everything works. If it connects
but stays silent or black, media is not getting through: check the UDP and
TCP forwards, then run `doctor` again to see how the call connected.

The community [testmatrix](https://codeberg.org/spaetz/testmatrix) tool can
also check a MatrixRTC setup from outside.

## Switching it off

Set `ENABLE_CALLS=false` and run `./eigenmatrix up`. The three containers are
removed, the homeserver goes back to its settings without calls (and
restarts once), the client lookup file loses its `rtc_foci` entry and Element
Web returns to its previous call options. The keys stay in the secrets folder, so
switching back on later uses the same ones. Remove the reverse-proxy host and
the port forwards yourself.

## Without NAT loopback

The authorisation service talks to the media server at its public URL
(`wss://CALLS_HOST/livekit/sfu`) to create the call room, and checks users
of the older token endpoint at `https://<server name>`. From inside the
stack those requests leave towards your public address and must come back
in through the router. Many home routers do this ("NAT loopback" or
"hairpin NAT"); some do not. If yours does not, either point the names at
your reverse proxy in your local DNS, or set

    CALLS_PROXY_ADDRESS=<address of your reverse proxy, as seen from containers>

and run `up`. The authorisation service then reaches `CALLS_HOST`, the
server name and the homeserver host through that address directly. If the
proxy runs on the same host and listens on port 443 there, `host-gateway`
works as the value.

What a call that fails usually means, and what to do when `CALLS_HOST` does
not resolve: [troubleshooting.md](troubleshooting.md#group-calls-and-element-x-calls).
