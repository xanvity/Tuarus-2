# Taurus 2 MCP

Remote Model Context Protocol server for Gemini and the Taurus 2 GitLab repository.

- Repository: https://gitlab.com/useriscoolb/taurus-3
- GitLab project ID: 89550765
- MCP endpoint: https://YOUR-CLOUD-RUN-URL/mcp
- Runtime: Node.js 22 on Google Cloud Run
- Authentication: Gemini OAuth 2.1 + PKCE, linked to GitLab OAuth
- Persistence: Firestore
- No Gemini API key is used.

## Safety model

Read tools: search_taurus, list_files, read_file, inspect_commits.

Write workflow:
1. Gemini calls request_file_edit with the complete proposed file content.
2. The server stores an encrypted, short-lived proposal in Firestore and returns a private review URL.
3. The server does not create a GitLab commit at this stage.
4. The user opens the URL, reviews the before/after contents, and presses Approve commit to main.
5. The server rechecks the file's last commit ID and creates one GitLab commit only if the reviewed version is still current.

Edits are limited to source, resources, documentation, harness, tests, extension, wallpapers, and scripts folders. The MCP server, CI configuration, Codemagic configuration, signing files, release version files, and root build files are protected. There is no delete tool.

## Setup

### 1. Create a GitLab OAuth application

In GitLab, open Preferences → Applications (or User Settings → Applications) and create an OAuth application:

- Name: Taurus 2 Gemini MCP
- Redirect URI: https://YOUR-CLOUD-RUN-URL/oauth/gitlab/callback
- Confidential: enabled
- Scope: api

Save the OAuth Application ID and Secret. These are GitLab OAuth credentials, not a Gemini API key. Do not commit them.

### 2. Create a Google Cloud project

In Google Cloud Console:
1. Create or select a project.
2. Enable Cloud Run, Cloud Build, Artifact Registry, and Firestore APIs.
3. Create a Firestore database in Native mode.
4. Create or select a runtime service account for Cloud Run.
5. Grant that service account Cloud Datastore User (roles/datastore.user) on the project.

### 3. Create Secret Manager secrets

Create these three secrets:
- taurus-gitlab-oauth-id: GitLab OAuth Application ID
- taurus-gitlab-oauth-secret: GitLab OAuth Application Secret
- taurus-mcp-encryption-key: 32 random bytes encoded as 64 hexadecimal characters

Generate the encryption key in Cloud Shell with: openssl rand -hex 32

Store the output as the Secret Manager secret value. Never put it in GitLab.

### 4. Deploy from this directory

Use Google Cloud Shell in the browser. From the repository root run:

    gcloud run deploy taurus-2-gemini-mcp \
      --source mcp \
      --region us-east1 \
      --allow-unauthenticated \
      --set-env-vars GITLAB_PROJECT_ID=89550765,GOOGLE_CLOUD_PROJECT=YOUR_PROJECT_ID \
      --set-secrets GITLAB_OAUTH_CLIENT_ID=taurus-gitlab-oauth-id:latest,GITLAB_OAUTH_CLIENT_SECRET=taurus-gitlab-oauth-secret:latest,APP_ENCRYPTION_KEY=taurus-mcp-encryption-key:latest

The Cloud Run service must allow unauthenticated HTTP invocation so Gemini can reach OAuth discovery and MCP endpoints. The MCP tools themselves require a valid OAuth bearer token. Do not remove the OAuth checks.

After the first deployment, copy the Cloud Run service URL. Set the Cloud Run environment variable BASE_URL to that exact URL and redeploy.

Then update the GitLab OAuth application's Redirect URI to exactly:

    https://YOUR-CLOUD-RUN-URL/oauth/gitlab/callback

### 5. Connect Gemini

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
- GET and POST /approve/:proposalId: human review and commit approval

## Notes

- Google Connected Apps requires a public HTTPS MCP endpoint and supports OAuth authorization code with PKCE. This server implements OAuth discovery, dynamic client registration, authorization code exchange, refresh, and revocation.
- The GitLab OAuth api scope is required to create repository commits. Treat this as powerful access and disconnect the custom app when no longer needed.
- Firestore stores encrypted OAuth credentials and pending proposals. The encryption key is held in Secret Manager, not in the repository.
- The approval URL is a bearer link. Keep it private and only approve changes you requested.
- The root .gitlab-ci.yml and Codemagic build workflow are intentionally untouched.
- This is an initial implementation. Run npm install and npm run check, then test OAuth and MCP in Gemini Developer Mode before relying on it for production changes.
