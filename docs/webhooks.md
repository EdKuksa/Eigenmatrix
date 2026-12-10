# Webhooks into rooms

Other systems can post messages into your Matrix rooms: a CI pipeline that
failed, pushes to a git repository, a monitoring alert, anything that can
send an HTTP POST. Each webhook is a secret URL that belongs to one room.
Whatever is posted to that URL appears in the room as a message from a bot.

This is optional and off by default. It uses
[matrix-hookshot](https://github.com/matrix-org/matrix-hookshot), the
Matrix project's webhook and integration bot. Generic webhooks are always
enabled when `ENABLE_WEBHOOKS=true`, and native GitHub, GitLab, and Jira
integrations can each be switched on in `integrations.env`.

## What runs

- **`hookshot`**, one more container in the stack, from
  `ghcr.io/matrix-org/matrix-hookshot`. It runs as `RUN_UID:RUN_GID` like the
  rest of the stack.
- It is registered with the homeserver as an application service. Its bot is
  `@hookshot:<your server name>`, shown with the name "Webhooks". When native
  integrations are enabled, Hookshot also claims exclusive user namespaces for
  bridged forge accounts (`@_github_.*:<MATRIX_SERVER_NAME>`,
  `@_gitlab_.*:<MATRIX_SERVER_NAME>`, and `@_jira_.*:<MATRIX_SERVER_NAME>`).
- Its webhook listener is reached on `WEBHOOKS_PORT` (default `8084`)
  through `edge`, published on `BIND_ADDRESS` or on `PROXY_NETWORK`
  ([reverse-proxy.md](reverse-proxy.md#between-the-proxy-and-the-stack)).
  Your reverse proxy serves it as `https://WEBHOOKS_HOST`. Internal
  appservice port `9993` is never exposed publicly.

Hookshot keeps no local database; webhooks are stored on the homeserver as
room state and in the bot's account data.

- **Generic webhooks only:** generated config lives at
  `DATA_DIR/hookshot/config.yml` (mounted read-only at `/data/config.yml`).
- **With any native integration (`WEBHOOKS_GITHUB`, `WEBHOOKS_GITLAB`, or
  `WEBHOOKS_JIRA`):** generated config contains webhook/OAuth secrets, so
  Eigenmatrix writes it to `SECRETS_DIR/hookshot_config.yml` (mode `0600`,
  mounted read-only at `/run/secrets/hookshot_config`) and removes
  `DATA_DIR/hookshot/config.yml`.

Hookshot's private passkey (`SECRETS_DIR/hookshot_passkey.pem`), its
appservice registration, and any staged GitHub App private key
(`SECRETS_DIR/hookshot_github.pem`) stay in `SECRETS_DIR`
([security.md](security.md#secrets)).

## Settings

In `integrations.env` (see [concepts.md](concepts.md#the-two-settings-files)):

    ENABLE_WEBHOOKS=true
    WEBHOOKS_HOST=hooks.example.com

| Setting | Meaning |
|---|---|
| `ENABLE_WEBHOOKS` | `true` or `false` |
| `WEBHOOKS_HOST` | Public hostname for webhook and native integration URLs (`https://hooks.example.com/webhook/<id>`) |
| `WEBHOOKS_PORT` | Local port the reverse proxy forwards to (default `8084`) |
| `WEBHOOKS_ALLOW_JS` | `true` allows per-webhook JavaScript payload transformation functions (see [Forgejo and Gitea](#forgejo-and-gitea)) |
| `WEBHOOKS_GITHUB` | `true` enables native GitHub App integration (`WEBHOOKS_GITHUB_APP_ID`, `WEBHOOKS_GITHUB_KEY_FILE`, and `WEBHOOKS_GITHUB_WEBHOOK_SECRET` via `secrets set`) |
| `WEBHOOKS_GITHUB_KEY_FILE` | Path to a regular PEM file containing the GitHub App private key; staged into `SECRETS_DIR/hookshot_github.pem` (you can also place that file directly in `SECRETS_DIR`) |
| `WEBHOOKS_GITHUB_OAUTH_CLIENT_ID` | Optional GitHub App OAuth client ID (requires `WEBHOOKS_GITHUB_OAUTH_SECRET` via `secrets set`) |
| `WEBHOOKS_GITLAB` | `true` enables native GitLab integration (`WEBHOOKS_GITLAB_URL`, default `https://gitlab.com`, and `WEBHOOKS_GITLAB_WEBHOOK_SECRET` via `secrets set`) |
| `WEBHOOKS_JIRA` | `true` enables native Jira integration (`WEBHOOKS_JIRA_WEBHOOK_SECRET` via `secrets set`, optional `WEBHOOKS_JIRA_OAUTH_CLIENT_ID` and `WEBHOOKS_JIRA_OAUTH_SECRET`) |
| `WEBHOOKS_VERSION` | Pin hookshot to a version tag |
| `WEBHOOKS_IMAGE` | Override the full container image reference |

Defaults and value kinds: [reference.md](reference.md#webhooks-into-rooms).

### Native integration endpoints

When native integrations are enabled, configure the forge or OAuth app with:

| Integration | Callback / webhook URL |
|---|---|
| GitHub OAuth redirect | `https://<WEBHOOKS_HOST>/bridge_oauth/github/oauth` |
| GitLab webhook public URL | `https://<WEBHOOKS_HOST>/gitlab/webhook` |
| Jira OAuth redirect | `https://<WEBHOOKS_HOST>/bridge_oauth/jira/oauth` |

`edge` exposes `/bridge_oauth/` only when `WEBHOOKS_GITHUB_OAUTH_CLIENT_ID`
or `WEBHOOKS_JIRA_OAUTH_CLIENT_ID` is set (and returns 404 otherwise).

Run `./eigenmatrix up` to register hookshot with Synapse (which restarts
once) and start the container. `./eigenmatrix status` reports its health;
`versions`, `update`, `update --check`, and `rollback` manage it as
`hookshot` (pinned from `components.lock` under `UPDATE_CHANNEL=release`, or
looked up upstream under `UPDATE_CHANNEL=latest`, and recorded in
`versions.lock`).

## DNS and reverse proxy

1. **DNS:** add an `A`/`CNAME` record for `WEBHOOKS_HOST`
   ([setup.md](setup.md#step-1-dns)) and verify with `getent hosts hooks.example.com`.
2. **Reverse proxy:** add a host entry forwarding `https://hooks.example.com`
   to `WEBHOOKS_PORT` ([reverse-proxy.md](reverse-proxy.md)). Safe to proxy
   behind Cloudflare or another CDN.

Then run `./eigenmatrix doctor`, which verifies DNS resolution,
`https://hooks.example.com/live`, and that a POST to an unknown webhook
returns hookshot's own 404 response.

## Creating a webhook in a room

Use an **unencrypted** room (see [Limitations](#limitations)). Encryption is
chosen when a room is created and cannot be turned off later.

1. Create or pick an unencrypted room.
2. Invite `@hookshot:example.com` (it joins automatically).
3. Grant it **Moderator** (power level 50) so it can store webhook room state.
4. Send `!hookshot webhook ci` (replace `ci` with any 3–64 character name).
5. Accept the bot's DM invite to receive the secret URL
   (`https://hooks.example.com/webhook/<id>`).

Every local account with permission to edit room state can create webhooks;
remote users cannot. Use `!hookshot webhook list` and
`!hookshot webhook remove <name>` to manage existing webhooks.

## What a webhook accepts

Send a `POST` (or `PUT`) with a JSON body:

    curl -fsS -X POST -H 'Content-Type: application/json' \
      -d '{"text": "Backup on host-a **failed**"}' \
      https://hooks.example.com/webhook/<id>

- `text`: Markdown-formatted message body (`html` overrides formatting if set;
  `username` prefixes the message in bold).
- Without `text`, hookshot posts the raw JSON unless a JavaScript
  transformation function handles it.
- Eigenmatrix sets `waitForComplete: true`, so hookshot returns `200`
  (`{"ok":true}`) only after posting to the room, `500` on delivery failure,
  and `404` for an unknown webhook.

## Forgejo and Gitea

Hookshot has no built-in Forgejo or Gitea connector; use generic webhooks
instead (or see [ecosystem.md](ecosystem.md#maubot-and-forgejo-bot) for
non-webhook Forgejo OAuth via Maubot).

In the repository under **Settings -> Webhooks -> Add webhook** (type
**Forgejo** or **Gitea**), set Target URL to your webhook URL, HTTP method
`POST`, content type `application/json`, and choose the trigger events.

To turn raw JSON push payloads into concise messages, enable
`WEBHOOKS_ALLOW_JS=true` in `integrations.env` and run `./eigenmatrix up`
(only enable this if you trust all local users who can create webhooks, as
transformation code runs inside hookshot's sandbox with a 2-second limit).
Save a transformation script (for example `forgejo.js`):

```javascript
if (Array.isArray(data.commits) && data.repository) {
  const branch = String(data.ref || "").replace("refs/heads/", "");
  const who = (data.pusher && (data.pusher.login || data.pusher.username)) || "someone";
  const lines = data.commits.slice(0, 5).map(c =>
    `- [${String(c.id).slice(0, 8)}](${c.url}) ${String(c.message).split("\n")[0]}`);
  result = {
    version: "v2",
    plain: `**${who}** pushed ${data.commits.length} commit(s) to **${data.repository.full_name}** \`${branch}\`\n` + lines.join("\n"),
  };
} else {
  result = { version: "v2", empty: true };
}
```

Attach it to the room's `uk.half-shot.matrix-hookshot.generic.hook` state
event (state key matching the webhook name) using your access token:

    jq -n --rawfile f forgejo.js '{name: "ci", transformationFunction: $f}' \
      | curl -fsS -X PUT -H "Authorization: Bearer <your access token>" \
          -H 'Content-Type: application/json' --data @- \
          'https://matrix.example.com/_matrix/client/v3/rooms/<room id>/state/uk.half-shot.matrix-hookshot.generic.hook/ci'

For CI failure alerts without `WEBHOOKS_ALLOW_JS`, store the webhook URL in a
repository secret (such as `MATRIX_WEBHOOK_URL`) and post a `{"text": "..."}`
payload with `curl` from a workflow step running on `if: failure()`.

## Switching it off

Set `ENABLE_WEBHOOKS=false` and run `./eigenmatrix up`. The container and its
registration are removed and Synapse restarts once; keys/tokens in
`SECRETS_DIR` and webhook state in rooms are preserved so re-enabling keeps
the same URLs.

## Backups

`./eigenmatrix backup` saves `SECRETS_DIR` (passkey, tokens, registration,
and `hookshot_config.yml` when native integrations are enabled), and webhook
state lives in Synapse's database.

## Limitations

- **No encryption.** Hookshot's encryption support requires a dedicated Redis
  integration in Hookshot plus experimental homeserver features. Eigenmatrix
  does not wire Redis/Valkey into Hookshot (Redis/Valkey is used for Synapse
  workers only), so use unencrypted rooms for webhooks.
- **Supported forge integrations:** Generic webhooks plus native GitHub,
  GitLab, and Jira (`WEBHOOKS_GITHUB`, `WEBHOOKS_GITLAB`, `WEBHOOKS_JIRA`).
  Feeds and widgets are not configured. For Forgejo without webhooks, see
  [ecosystem.md](ecosystem.md#maubot-and-forgejo-bot).
- **Messages come from the bot.** Per-webhook ghost users are not configured
  for generic webhooks.
- **The URL is the only protection.** Treat each generic webhook URL like a
  password; delete and recreate it if it leaks.
