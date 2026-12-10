# Email

> **Looking to bridge an email mailbox into Matrix rooms?** This page covers
> **outbound server email** (password resets, email confirmation, and
> missed-message notifications via SMTP). For bidirectional email bridging
> with Postmoogle (`BRIDGE_EMAIL=true`), see
> [bridges/email.md](bridges/email.md).

    SMTP_HOST=smtp.example.com
    SMTP_USER=matrix@example.com
    SMTP_FROM=Matrix <matrix@example.com>

    ./eigenmatrix email password            # asks for the mail server's password (not shown)
    ./eigenmatrix email test you@example.com
    ./eigenmatrix up

The server can send email through a mail server you have an account with
(your mail provider's, or one on your network). Without `SMTP_HOST` it
sends none: nobody can reset a forgotten password by email, and no email
address can be confirmed. That is the default.

## Who sends what

The homeserver (Synapse) and, with `AUTH=mas`, the sign-in service each
send their own mail, through the same account.

| Email | `AUTH=synapse` | `AUTH=mas` |
|---|---|---|
| Confirming an email address someone adds to their account | the homeserver | the sign-in service |
| Resetting a forgotten password | the homeserver, to the address on the account | the sign-in service, with `PASSWORDS=true`; with `PASSWORDS=false` nobody (the sign-in provider keeps the passwords) |
| Messages someone missed (`EMAIL_NOTIFICATIONS=true`) | the homeserver | the homeserver |

`./eigenmatrix email` shows this for your server, with the mail server and
whether its password is set.

Element Web follows the same facts: its "Forgot password?" link is shown only
when a reset can be sent (`SMTP_HOST` set, and with `AUTH=mas`
`PASSWORDS=true`; see [clients.md](clients.md#the-sign-in-page)). Other web
clients manage their own sign-in UI. With `AUTH=mas`, people sign in on MAS's
own page, which shows its own link.

## A reset needs an address on the account

A password reset goes to an email address the account already has. Nobody
can add one by email reset itself.

- **`AUTH=synapse`:** each person adds their address in Element Web under
  Settings -> General -> Email addresses; the homeserver sends a mail to
  confirm it, and only a confirmed address is used. With `SMTP_HOST` set,
  Element Web shows that section (without it, the section is hidden). The same
  section offers phone numbers, which are not supported (no SMS). Element X
  has no such section.
- **`AUTH=mas`:** on the sign-in service's account page (`https://MAS_HOST/account/`),
  which sends the confirmation itself. With a sign-in provider, the address
  can come from it (`OIDC_EMAIL_CLAIM`). Without `SMTP_HOST` the account
  page offers no way to add or change one, as none could be confirmed.
- **An admin**, in either case:

      ./eigenmatrix user email alice                          # its addresses
      ./eigenmatrix user email alice alice@example.org        # add one
      ./eigenmatrix user email alice --remove alice@example.org

  An address added this way counts as confirmed: nothing is sent to it,
  so check it is the person's. One that another account has is refused.
  See [users.md](users.md#email-addresses).

## The settings

| Setting | What it is |
|---|---|
| `SMTP_HOST` | The mail server: a host name or an IP address. Empty: no email at all. |
| `SMTP_TLS` | `starttls` (the default): a plain connection that switches to TLS before anything is sent, which must be offered. `tls`: TLS from the first byte. `none`: no TLS at all, only for a mail server on a private network: `SMTP_HOST` must then be an address of a private network (10.x, 172.16 to 31.x, 192.168.x, `fc00::/7`) or a name without dots: a container on the stack's network, or a machine your local network's DNS knows; anything else is refused. This is a rule of thumb, not a proof: a name without dots that Docker does not know is passed to the host's resolver, with its search domains. A loopback address (127.x, `::1`) is the container itself, never a mail server on the host. |
| `SMTP_PORT` | Only when it is not the usual one: 587 for `starttls`, 465 for `tls`, 25 for `none`. |
| `SMTP_USER` | The account to sign in with. Empty: the mail server takes mail without signing in (a relay on your network). |
| `SMTP_FROM` | The address the mail comes from, as `matrix@example.com` or `Matrix <matrix@example.com>` (no quotes, `%` or `\`). Needed with `SMTP_HOST`. Many providers only send from an address of the account itself. |
| `EMAIL_NOTIFICATIONS` | `true`: the homeserver emails people about messages they have not read for a while (each person can still switch it off for their address). Off by default: such a mail shows who wrote, in which room and when, and in a room without end-to-end encryption also what they wrote, to every mail server on its way and to the mailbox. |

Every certificate is checked: it must be valid for `SMTP_HOST` and issued
by an authority the system trusts. For a mail server whose certificate
comes from an authority of your own, see
[Your own certificate authority](#your-own-certificate-authority).

## The password

The mail server's password is never in `config.env`, and `eigenmatrix`
refuses it there:

    ./eigenmatrix email password                    # asks for it, not shown
    ./eigenmatrix email password < file             # or reads one line from standard input
    ./eigenmatrix email password --remove           # takes it out (refused while SMTP_USER is set)

It is kept in the secrets folder (`smtp_password`; encrypted with the rest
while the [secrets are kept encrypted](security.md#secrets-kept-encrypted-on-disk)),
travels in [backups](backups.md) with the other secrets, and is never on a
command line, in a container's environment or in a file outside that
folder. Before it is kept, `email password` signs in with it at the mail
server (no message is sent): a sign-in the server refuses stops, with its
answer, and nothing changes; a server that cannot be reached is a warning.
`up` does the same whenever the mail server, the account or the password
changed since the last sign-in that worked. A new password is applied at
once if the server runs: what uses it starts again (the homeserver while
it sends email, the sign-in service with `AUTH=mas`). With `SMTP_USER` set
and no password, `up` refuses and names the command. It may not start or end with a space
(the sign-in service drops them). `eigenmatrix secrets set SMTP_PASSWORD`
does the same as `email password`.

Where it goes:

- **The homeserver** has no option to read the password from a file. Its
  `email` section is in `homeserver.yaml` without the password, and once
  more, with it, in a second configuration file in the secrets folder,
  `synapse_email.yaml` (the homeserver's own, 600), which the homeserver is
  started with as well (`--config-path`). That file holds the `email`
  section and nothing else.
- **The sign-in service** reads it from the file itself
  (`email.password_file: /run/secrets/smtp_password`); its `config.yaml`
  holds none.

### The logs

The homeserver's mail client keeps a transcript of what it sent, and when
the mail server refuses the sign-in (a wrong password, or a provider that
wants an app password or has locked the account), the homeserver logs that
transcript: the password in base64, or the account and password together
(`AUTH PLAIN`). So while it has a password, its log configuration gets a
filter of `eigenmatrix`'s own (`DATA_DIR/synapse-filter/`, mounted
read-only): every line it logs, error details included, is searched for
the password as it is, in base64, and in the `AUTH PLAIN` and `AUTH LOGIN`
forms (with the account in base64 too), and each is replaced with
`[smtp password]`. It reads them from `synapse_email.yaml` when the
homeserver starts. The test suite makes the mail server refuse the
homeserver's sign-in and finds none of them in its log. What the filter
cannot cover: a line Synapse writes past its logging (a crash before
logging is set up), and anything outside this server, the mail server's
own logs above all, which may record what was sent to it.

The sign-in service logs only the mail server's answer to a refused
sign-in, not what it sent (the test suite checks its log the same way).

To keep a refused sign-in from happening at all, `email password` and
`up` sign in first (see above).

## Testing it

    ./eigenmatrix email test you@example.com

sends one message through the mail server, the way the server does: the
same host, port, TLS and account, from a container of the homeserver's
image, which gets the password on its standard input. It prints the mail
server's answer (`250 ... queued as ...`) or what failed, and exits 0 or 1.
It needs no running server, only the homeserver's image chosen (`SYNAPSE_IMAGE`
or `SYNAPSE_VERSION` set in `config.env`, or recorded in `versions.lock` after
the first `up`). A mail server named by a container's name (a name without
dots on the stack's network) is found only while that network exists (after
the first `up`). Whether the message arrives depends on the receiving mail
servers: check the spam folder too.

What it says when it fails:

| It says | What to do |
|---|---|
| refused the sign-in (`535`) | the password (`email password`) or `SMTP_USER` is wrong; some providers want an app password |
| does not offer STARTTLS | the port is for `SMTP_TLS=tls` (465), or the server offers no TLS |
| the certificate does not verify | the name in `SMTP_HOST` is not the certificate's, or its authority is your own (below) |
| refused the connection, did not answer | the port, or a firewall; many networks block outgoing port 25 |
| refused the sender | `SMTP_FROM` is not an address the account may send from |

`doctor` checks the mail server too, without signing in or sending: that
its name resolves and its port answers with the TLS `SMTP_TLS` says.

## Your own certificate authority

    EXTRA_CA_FILE=/etc/ssl/private-ca.pem

A mail server (or sign-in provider) with a certificate from an authority of
your own: put that authority's certificate (PEM, one or more) in a file
and name it in `EXTRA_CA_FILE`. The homeserver and the sign-in service then
trust it in addition to the authorities their images trust for outbound
HTTPS and SMTP connections (email, the sign-in provider, federation, link
previews). External PostgreSQL database TLS uses `DB_SSL_CA` separately
([database.md](database.md)). See
[security.md](security.md#your-own-certificate-authority) for what is checked
and how it reaches them.

## Changing it

`up` applies a change. Only what uses a setting starts again: the
homeserver for every email setting (with `AUTH=mas` only while it sends
notifications), the sign-in service for `SMTP_*` with `AUTH=mas`, and the
web client when `SMTP_HOST` is set or emptied (its "Forgot password?" link).
Taking `SMTP_HOST` out again leaves every generated file exactly as it was
before email was set up; the password stays kept until `email password
--remove`.

`custom/synapse.yaml` may change the rest of the homeserver's `email`
section, such as `subjects`, and `app_name` (the name in the subjects) while
`ELEMENT_BRAND` is not set; set, it names the mail too ([customizing.md](customizing.md#the-email-section)).
