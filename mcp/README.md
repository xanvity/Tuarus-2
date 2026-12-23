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
| `TAURUS_MCP_BUILD_TOKEN` | Yes for build ingestion | Separate high-entropy shared secret used only by the GitHub Actions failure-report endpoint. |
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
- `commit_files_to_main`: stage one coordinated approval proposal for up to 20 create/update/delete actions; it never commits directly.

## Evidence-led debugging and commit safety

Gemini is instructed to investigate bugs end to end rather than guess from a single error line. It should correlate the exact report and build trace with repository search, feature analysis, symbol/call-site tracing, complete source files, dependencies, and recent commits. It should identify the earliest meaningful failure, trace the affected execution path, distinguish root causes from cascades and warnings, and test competing explanations against the available evidence.

The agent should prepare the smallest complete fix supported by the evidence, reread changed files, inspect neighboring call sites, and run available targeted checks. It must clearly separate checks actually performed from device/runtime behavior that cannot be verified remotely. It should not call a bug fixed merely because code was edited.

`commit_files_to_main` is retained for coordinated multi-file work, but it only stages a review proposal. The proposal page displays every file's current and proposed contents and all create/update/delete actions. No commit is made until the user explicitly presses **Approve all changes and commit to main**. Approval rechecks every file against the version captured during staging; if any file changed, the entire proposal is rejected as stale. A successful approval creates one atomic commit for the complete batch.

The original `request_file_edit` single-file review-link workflow remains supported. PostgreSQL atomically claims each proposal to prevent simultaneous duplicate approvals. A successful commit is not proof of a passing build; inspect the resulting pipeline and report build status separately from device/runtime verification.


## GitHub Actions build failure ingestion

The GitHub Actions IPA workflow sends compiler/linker error lines to the Render MCP service after a failed build. Render validates a dedicated shared secret and stores each report in the existing PostgreSQL database; it also updates a latest-report pointer.

Configure the same high-entropy value in both places:

1. Render service \`taurus-34\` → Environment → add \`TAURUS_MCP_BUILD_TOKEN\`.
2. GitHub repository \`xanvity/Tuarus-2\` → Settings → Secrets and variables → Actions → New repository secret → name it \`TAURUS_MCP_BUILD_TOKEN\`.
3. Save the Render environment change and allow the service to redeploy.

The workflow posts to \`/internal/github-actions/build-report\`. If the token is missing or the endpoint is temporarily unavailable, the IPA job remains failed and the existing \`Taurus-2-Errors\` artifact is still uploaded.

ChatGPT can retrieve the stored report through the MCP tools \`get_latest_github_actions_build\` and \`get_github_actions_build_report\`. The connection is pull-based: the assistant calls the tool during a conversation; an HTTP upload cannot push data directly into an already-running chat.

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

## Evidence-first bug diagnosis

Taurus 2 MCP instructs the debugging agent to prove diagnoses against repository evidence rather than infer a root cause from a search snippet.

Every material finding must be labeled **CONFIRMED**, **LIKELY**, or **UNVERIFIED**. In particular:

- A build or test may be called **FAILED** only when an actual compiler, test runner, CI job, or build tool reports failure. Source-only predictions must be labeled **SOURCE-IDENTIFIED / NOT BUILD-VERIFIED**.
- Duplicate symbols must be checked across the complete file, scope, linkage, macros, conditional compilation, and the actual translation unit.
- Suspected regressions must be checked against the introducing commit and its parent, including later changes.
- Build inclusion must be established from the actual build scripts, project files, and target configuration.
- Reports must cite current file paths and line numbers, commit SHAs, and job IDs or relevant log evidence.
- Observed facts, reasoned conclusions, assumptions, and missing evidence must be kept separate.
- After edits, the agent must reread complete changed files and report which checks actually ran and whether device/runtime behavior was tested.

Static inspection is not a compiler result, CI success is not device verification, and missing evidence must never be fabricated.

## Advanced engineering tools (13 additions)

The MCP now exposes 13 additional tools while retaining the original nine:

1. `diagnose_root_cause` — multi-term source and latest-pipeline evidence collection for a reported symptom.
2. `investigate_build_failure` — job-level traces and compiler-versus-infrastructure failure classification.
3. `detect_regressions` — GitLab ref comparison with changed-file diffs and commit history.
4. `map_dependencies` — cross-file symbol, hook, import, and implementation discovery.
5. `generate_targeted_tests` — feature-specific regression test plan and cases (draft only).
6. `analyze_crash_log` — exception, thread, stack-frame extraction and source matching.
7. `check_feature_integrity` — source evidence grouped into UI, persistence, runtime, and test candidates.
8. `validate_candidate_changes` — source hygiene checks that explicitly do not claim compiler validation.
9. `scan_repository_health` — bounded scan for conflict markers, unfinished markers, fragile APIs, and empty files.
10. `check_runtime_compatibility` — API/SDK/runtime compatibility evidence for a supplied target environment.
11. `draft_feature_documentation` — source-linked documentation outline without editing files.
12. `predict_change_impact` — related-file and symbol discovery before a change.
13. `refresh_project_intelligence` — persist a branch file-tree index in PostgreSQL for future repository orientation.

These tools are evidence collectors and bounded static analyzers, not a remote Xcode/Theos compiler. They must report unavailable checks honestly. The project intelligence index stores file paths and counts only; it does not store source contents or OAuth credentials. All source changes still use the existing human-reviewed proposal workflow.

