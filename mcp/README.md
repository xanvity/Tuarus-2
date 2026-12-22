# Taurus 2 MCP

Remote Model Context Protocol server for Gemini and the Taurus 2 GitLab repository.

- Repository: https://gitlab.com/useriscoolb/taurus-3
- GitLab project ID: 89550765
- MCP endpoint: https://YOUR-CLOUD-RUN-URL/mcp
- Runtime: Node.js 22 on Google Cloud Run
- Authentication: Gemini OAuth 2.1 + PKCE, linked to GitLab OAuth
- Persistence: Firestore
- No Gemini API key is used.

## Engineering tools

Gemini receives evidence-first tools for understanding and diagnosing Taurus 2:

- `search_taurus`: repository blob search.
- `list_files` and `read_file`: inspect tracked source on `main`.
- `inspect_commits`: recent commit history.
- `trace_symbol`: find declarations, references, Logos hooks, and implementations for a symbol.
- `analyze_feature`: collect repository evidence for a feature across likely source locations.
- `inspect_pipeline`: inspect the latest main pipeline or a specified pipeline, its jobs, raw traces, and extracted compiler errors/warnings.
- `commit_files_to_main`: create one atomic direct commit to `main` with up to 20 create/update/delete actions, including approved MCP source/package/documentation files.

## Direct commit and safety model

`commit_files_to_main` pushes directly to `main`. It does not create a merge request and does not require a separate human approval page. Gemini should read all affected files, trace dependencies, explain the intended change, and review the complete change set before calling it. The server re-reads current files and supplies GitLab `last_commit_id` values to detect concurrent edits.

The direct-write allowlist includes:
- `tweak/Sources/`, `tweak/Resources/`, `docs/`, `harness/`, `tests/`, `extension/`, `wallpapers/`, and `scripts/`.
- Specific MCP files: `mcp/src/index.js`, `mcp/package.json`, `mcp/README.md`, `mcp/Dockerfile`, and `mcp/.dockerignore`.

The server blocks signing assets, secrets and environment files, hidden paths, version/release files, root build files, GitLab CI configuration, and Codemagic configuration. Multi-file changes are committed atomically. The older `request_file_edit` review-link workflow remains available for edits that should use an explicit approval page.

A successful commit is not proof of a passing build. Gemini must inspect the resulting pipeline and report pipeline status separately from device/runtime verification. The MCP runs on Cloud Run and cannot itself compile the iOS tweak unless a configured external build pipeline does so.

## Setup

### 1. Create a Google Cloud project first

In Google Cloud Console:
1. Create or select a project.
2. Enable Cloud Run, Cloud Build, Artifact Registry, Firestore, and Secret Manager APIs.
3. Create a Firestore database in Native mode.
4. Create or select a runtime service account for Cloud Run.
5. Grant that service account Cloud Datastore User (roles/datastore.user) and Secret Manager Secret Accessor (roles/secretmanager.secretAccessor).

### 2. Create the encryption secret

Generate a key in Cloud Shell with: openssl rand -hex 32

Create a Secret Manager secret named taurus-mcp-encryption-key and store the 64-character output. Never put it in GitLab.

### 3. Deploy once to obtain the Cloud Run URL

Open Cloud Shell, clone the public Taurus 2 repository, and enter its root:

    git clone https://gitlab.com/useriscoolb/taurus-3.git
    cd taurus-3

From the repository root, run:

    gcloud run deploy taurus-2-gemini-mcp \
      --source mcp \
      --region us-east1 \
      --allow-unauthenticated \
      --set-env-vars BASE_URL=https://placeholder.invalid,GITLAB_PROJECT_ID=89550765,GOOGLE_CLOUD_PROJECT=YOUR_PROJECT_ID \
      --set-secrets APP_ENCRYPTION_KEY=taurus-mcp-encryption-key:latest

The placeholder BASE_URL is temporary. The service can start before GitLab OAuth is configured, but OAuth sign-in will remain disabled until the next step.

Copy the Cloud Run service URL from the deployment result.

### 4. Create a GitLab OAuth application

In GitLab, open Preferences → Applications (or User Settings → Applications) and create an OAuth application:

- Name: Taurus 2 Gemini MCP
- Redirect URI: https://YOUR-CLOUD-RUN-URL/oauth/gitlab/callback
- Confidential: enabled
- Scope: api

Save the OAuth Application ID and Secret. These are GitLab OAuth credentials, not a Gemini API key. Do not commit them.

Create two Secret Manager secrets:
- taurus-gitlab-oauth-id: the GitLab OAuth Application ID
- taurus-gitlab-oauth-secret: the GitLab OAuth Application Secret

### 5. Update Cloud Run configuration

Update the existing Cloud Run service with its real URL and the two GitLab secrets:

    gcloud run deploy taurus-2-gemini-mcp \
      --source mcp \
      --region us-east1 \
      --allow-unauthenticated \
      --set-env-vars BASE_URL=https://YOUR-CLOUD-RUN-URL,GITLAB_PROJECT_ID=89550765,GOOGLE_CLOUD_PROJECT=YOUR_PROJECT_ID \
      --set-secrets GITLAB_OAUTH_CLIENT_ID=taurus-gitlab-oauth-id:latest,GITLAB_OAUTH_CLIENT_SECRET=taurus-gitlab-oauth-secret:latest,APP_ENCRYPTION_KEY=taurus-mcp-encryption-key:latest

The Cloud Run service must allow unauthenticated HTTP invocation so Gemini can reach OAuth discovery and MCP endpoints. The MCP tools themselves require a valid OAuth bearer token. Do not remove the OAuth checks.

### 6. Connect Gemini

In Gemini web, open Settings → Connected Apps → Custom apps and add:

    https://YOUR-CLOUD-RUN-URL/mcp

Gemini discovers the OAuth authorization server from the well-known metadata endpoints. During account linking, approve the GitLab OAuth request with the api scope. Once connected on the web, the custom app is available in the Gemini mobile app.

For initial testing, Gemini Apps Developer Mode can connect to the public HTTPS MCP endpoint and inspect tool schemas and execution logs.

## Environment variables

| Name | Required | Description |
|---|---|---|
| BASE_URL | Yes | Public HTTPS Cloud Run URL, no trailing slash |
| GITLAB_PROJECT_ID | Yes | Taurus 2 project ID (89550765) |
| GITLAB_API_URL | No | Defaults to GitLab.com API |
| GITLAB_OAUTH_CLIENT_ID | Yes | GitLab OAuth application ID |
| GITLAB_OAUTH_CLIENT_SECRET | Yes | GitLab OAuth application secret |
| APP_ENCRYPTION_KEY | Yes | 32-byte AES-256-GCM key encoded as hex |
| GOOGLE_CLOUD_PROJECT | Yes on Cloud Run | Firestore project ID |
| PORT | No | Defaults to 8080 |

## Endpoints

- GET / and /healthz: service status
- GET /.well-known/oauth-authorization-server: OAuth discovery
- GET /.well-known/oauth-protected-resource: protected-resource discovery
- POST /oauth/register: Dynamic Client Registration
- GET /oauth/authorize: OAuth authorization entry
- GET /oauth/gitlab/callback: GitLab account-link callback
- POST /oauth/token: authorization-code and refresh-token grants
- POST /oauth/revoke: token revocation
- POST /mcp: Streamable HTTP MCP endpoint
- GET and POST /approve/:proposalId: legacy optional human review and commit approval

## Notes

- Google Connected Apps requires a public HTTPS MCP endpoint and supports OAuth authorization code with PKCE. This server implements OAuth discovery, dynamic client registration, authorization code exchange, refresh, and revocation.
- The GitLab OAuth api scope is required to create repository commits. Treat this as powerful access and disconnect the custom app when no longer needed.
- Firestore stores encrypted OAuth credentials and pending proposals. The encryption key is held in Secret Manager, not in the repository.
- Direct commits are powerful because they write to main without a merge request. Keep GitLab OAuth credentials private and use the allowlist as the server-side boundary.
- The root .gitlab-ci.yml and Codemagic build workflow are intentionally untouched.
- After changing the MCP source, redeploy the existing Cloud Run service from the mcp/ directory before expecting Gemini to discover the new tool definitions. Run npm install and npm run check, then test OAuth and every new tool in Gemini Developer Mode. Do not treat a GitLab source commit as a deployed service update.
