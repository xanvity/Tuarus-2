# Taurus 2 MCP

Remote Model Context Protocol server for Gemini and the Taurus 2 GitLab repository.

- Repository: https://gitlab.com/useriscoolb/taurus-3
- GitLab project ID: 89550765
- Render service: https://taurus-34.onrender.com
- MCP endpoint: https://taurus-34.onrender.com/mcp
- Runtime: Node.js 22 on Render
- Authentication: Gemini OAuth 2.1 + PKCE, linked to GitLab OAuth
- Persistence: PostgreSQL (Neon or another hosted PostgreSQL provider)
- No Firebase project or Gemini API key is required.

## Storage

OAuth state, one-time authorization codes, encrypted access and refresh credentials, and pending human-approved file edits are stored in PostgreSQL. Data is encrypted with AES-256-GCM before being written. The database table and index are created automatically at startup.

The server requires a persistent hosted PostgreSQL database. Render's ephemeral filesystem is not used for application state.

## Render setup

Configure the Render web service with Root Directory `mcp`, Runtime Docker, and Dockerfile Path `./Dockerfile`.

Required environment variables:

| Name | Required | Description |
|---|---|---|
| `BASE_URL` | Yes | Public HTTPS Render URL. `RENDER_EXTERNAL_URL` is used as fallback. |
| `DATABASE_URL` | Yes | PostgreSQL connection string from Neon or another hosted provider. |
| `GITLAB_PROJECT_ID` | No | Defaults to `89550765`. |
| `GITLAB_API_URL` | No | Defaults to GitLab.com API. |
| `GITLAB_OAUTH_CLIENT_ID` | Yes | GitLab OAuth application ID. |
| `GITLAB_OAUTH_CLIENT_SECRET` | Yes | GitLab OAuth application secret. |
| `APP_ENCRYPTION_KEY` | Yes | 32-byte AES-256-GCM key encoded as exactly 64 hexadecimal characters. |
| `PORT` | No | Render supplies this automatically; defaults to 8080. |

### Create PostgreSQL storage

1. Create a PostgreSQL project with Neon or use an existing hosted PostgreSQL database.
2. Copy its connection string. It should begin with `postgresql://` or `postgres://`.
3. In Render, open the `taurus-34` service → Environment.
4. Add `DATABASE_URL` with the connection string as its value.
5. Save the environment changes and deploy.

Use a database that persists between Render deploys. Do not use SQLite or the container filesystem for OAuth state.

### GitLab OAuth

Create a GitLab OAuth application:

- Name: Taurus 2 MCP
- Redirect URI: `https://taurus-34.onrender.com/oauth/gitlab/callback`
- Confidential: enabled
- Scope: `api`

Add the resulting application ID and secret to Render as `GITLAB_OAUTH_CLIENT_ID` and `GITLAB_OAUTH_CLIENT_SECRET`.

Generate `APP_ENCRYPTION_KEY` as 32 random bytes encoded in hexadecimal. It must be exactly 64 hexadecimal characters. Keep it private and stable: changing it makes previously stored encrypted credentials unreadable.

### Connect Gemini

In Gemini web, open Settings → Connected Apps → Custom apps and add:

```
https://taurus-34.onrender.com/mcp
```

Gemini discovers the OAuth authorization server from the well-known metadata endpoints. During account linking, approve the GitLab OAuth request with the `api` scope. No Gemini API key is used.

## Engineering tools

Gemini receives evidence-first tools for understanding and diagnosing Taurus 2:

- `search_taurus`: repository blob search.
- `list_files` and `read_file`: inspect tracked source on `main`.
- `inspect_commits`: recent commit history.
- `trace_symbol`: find declarations, references, Logos hooks, and implementations for a symbol.
- `analyze_feature`: collect repository evidence for a feature across likely source locations.
- `inspect_pipeline`: inspect the latest main pipeline or a specified pipeline, its jobs, raw traces, and extracted compiler errors/warnings.
- `commit_files_to_main`: create one atomic direct commit to `main` with up to 20 create/update/delete actions.

## Commit safety

The review-link workflow stores proposed edits in PostgreSQL. A proposal is not committed until the user opens its approval URL and explicitly presses **Approve commit to main**. PostgreSQL atomically claims each proposal to prevent simultaneous duplicate approvals.

The separate direct-write tool can commit directly to `main`; use it only when the user explicitly authorizes that action. A successful commit is not proof of a passing build. Inspect the resulting pipeline and report pipeline status separately from device/runtime verification.

## Endpoints

- `GET /` and `GET /healthz`: service status
- `GET /.well-known/oauth-authorization-server`: OAuth discovery
- `GET /.well-known/oauth-protected-resource`: protected-resource discovery
- `POST /oauth/register`: Dynamic Client Registration
- `GET /oauth/authorize`: OAuth authorization entry
- `GET /oauth/gitlab/callback`: GitLab account-link callback
- `POST /oauth/token`: authorization-code and refresh-token grants
- `POST /oauth/revoke`: token revocation
- `POST /mcp`: Streamable HTTP MCP endpoint
- `GET /approve/:proposalId` and `POST /approve/:proposalId`: human review and commit approval

## Notes

- Google Connected Apps requires a public HTTPS MCP endpoint and supports OAuth authorization code with PKCE.
- GitLab OAuth's `api` scope permits repository commits. Keep the OAuth secret private.
- OAuth credentials and pending proposals are encrypted before being stored in PostgreSQL.
- The root GitLab CI and Codemagic workflows are intentionally untouched.
