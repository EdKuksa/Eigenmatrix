# Google Voice

The bridge is mautrix-gvoice (mautrix bridgev2). Its bot is
`@gvoicebot:example.com` and its command prefix, for rooms other than your
management room, is `!gv`.
What is the same for every bridge is in
[README.md](README.md#what-every-bridge-page-leaves-out).

## What it bridges

The bridge connects to your Google Voice account using browser session cookies
and bridges your Google Voice messages into Matrix rooms.

Bridged:

- Google Voice SMS and MMS one-to-one conversations and group threads.
- Text, images, and attachments in both directions.
- Voicemail and missed-call notifications from Google Voice.
- Managed end-to-bridge encryption (`msc4190`), double puppeting, relay mode,
  and message history backfill.

Not bridged:

- Live voice calls (Google Voice calling stays in the Google Voice app or
  browser).

## Switch it on

Add `BRIDGE_GVOICE=true` to `integrations.env`, then run `./eigenmatrix up`.
It needs no extra bridge-specific settings and gets its own PostgreSQL role
and database (`synapse_bridge_gvoice`) automatically.

- **History:** `BRIDGE_GVOICE_HISTORY` (`none` by default; `recent` imports up
  to 50 messages per new room) fills newly bridged rooms with recent messages;
  set it before logging in ([README.md](README.md#message-history)).
- **Custom YAML:** extra mautrix keys go in `custom/bridges/gvoice.yaml`
  ([customizing.md](../customizing.md#the-bridges-custombridges)).

## Log in

Google Voice authentication uses session cookies captured from a private
browser session:

1. Start a direct chat with `@gvoicebot:example.com`.
2. Send `login` to start the cookie login flow.
3. Open <https://voice.google.com> in a **private** browser window and sign in
   to the Google account that holds your Google Voice number. (A private window
   avoids mixing multiple Google accounts and prevents normal browsing from
   rotating the cookies immediately.)
4. Open the browser developer tools (`F12`), select the **Network** tab, and
   reload the page.
5. Find an authenticated request to `voice.google.com` or
   `clients6.google.com`, right-click it, and copy the request as cURL (or copy
   the cookie values the bot asks for). On Windows, choose **Copy as cURL
   (bash)** or **(POSIX)**, not **(cmd)**.
6. Paste the copied text into your direct chat with `@gvoicebot:example.com`
   and follow any remaining prompts.
7. Close the private browser window without signing out of Google Voice. The
   bot confirms when the login succeeds.

## Using it

### How chats appear

After login, the bridge creates Matrix rooms for your recent SMS/MMS threads
and invites you. New threads get rooms as messages arrive. Each remote phone
number or contact appears as a ghost user.

### Start a new chat

- Send `start-chat <phone number>` (or `pm <phone number>`) in your management
  room using international format (for example `+15550100`).
- You can also invite an existing Google Voice ghost user to a new Matrix room.

### Useful commands

Sent in your management room (**not confirmed against a live Google Voice
login**; send `help` to see every command offered by your running version):

| Command | What it does |
|---|---|
| `help` | Lists available commands |
| `version` | Shows the bridge version |
| `cancel` | Cancels a login or other action in progress |
| `login` | Starts the Google Voice cookie login flow |
| `list-logins` | Lists your logins and their IDs |
| `logout <login ID>` | Logs out and forgets the stored session |
| `start-chat <phone number>` (or `pm`) | Starts a new SMS/MMS chat |
| `bridge [login ID] <chat ID>` | Links the current room to an existing thread |
| `id` | Shows the current room's thread ID |
| `unbridge` | Unlinks the current room |
| `set-relay`, `unset-relay` | Turns relay mode on or off for the current room |

Run `./eigenmatrix bridge health` (or `--json`) to check container state,
registration validity, and Synapse appservice ping.

## Log out and disconnect

Send `list-logins` to `@gvoicebot:example.com`, then send
`logout <login ID>`.

To revoke the session on Google's side as well, sign out the corresponding
browser session in your Google Account security settings.

## Limits and risks

- **Session cookie expiry:** Google periodically invalidates browser session
  cookies, requiring you to repeat the `login` step.
- **No live voice calls:** only SMS, MMS, and call/voicemail notifications are
  bridged; live phone calls require the official Google Voice app or website.
- **Region and account restrictions:** Google Voice availability depends on
  your Google account and region (primarily US personal accounts or supported
  Google Workspace plans).
- **Third-party client risk:** Google does not publish an official third-party
  messaging API for Google Voice; weigh the risk of automated session use on
  your Google account.

## Tested with this tool

Started in the automated test suite (`new-bridges`): dedicated PostgreSQL
database (`synapse_bridge_gvoice`), hardened container bounds, appservice
registration, `./eigenmatrix bridge health --json` appservice ping, and
`doctor` checks pass. It has not been logged in to a live Google Voice account
through this tool.

Sources:

- <https://github.com/mautrix/gvoice>
- <https://docs.mau.fi/bridges/general/authentication.html>
