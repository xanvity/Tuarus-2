import express from 'express';
import pg from 'pg';
import { McpServer } from '@modelcontextprotocol/sdk/server/mcp.js';
import { StreamableHTTPServerTransport } from '@modelcontextprotocol/sdk/server/streamableHttp.js';
import { z } from 'zod';
import { registerAdvancedEngineeringTools } from './advanced-tools.js';
import { createCipheriv, createDecipheriv, createHash, createHmac, randomBytes, timingSafeEqual } from 'node:crypto';

const PORT = Number(process.env.PORT || 8080);
const BASE_URL = String(process.env.BASE_URL || process.env.RENDER_EXTERNAL_URL || '').replace(/\/+$/, '');
const PROJECT_ID = String(process.env.GITLAB_PROJECT_ID || '89550765');
const GITLAB_API = String(process.env.GITLAB_API_URL || 'https://gitlab.com/api/v4').replace(/\/+$/, '');
const GITLAB_OAUTH_ID = process.env.GITLAB_OAUTH_CLIENT_ID || '';
const GITLAB_OAUTH_SECRET = process.env.GITLAB_OAUTH_CLIENT_SECRET || '';
const KEY_HEX = process.env.APP_ENCRYPTION_KEY || '';
const BUILD_REPORT_TOKEN = String(process.env.TAURUS_MCP_BUILD_TOKEN || '').trim();

if (!BASE_URL.startsWith('https://')) throw new Error('Set BASE_URL to this service public HTTPS URL, or allow Render to provide RENDER_EXTERNAL_URL.');
function requireGitLabOAuthConfig() {
  if (!GITLAB_OAUTH_ID || !GITLAB_OAUTH_SECRET) throw new Error('GitLab OAuth is not configured. Add GITLAB_OAUTH_CLIENT_ID and GITLAB_OAUTH_CLIENT_SECRET in the Render environment settings.');
}
if (!/^[a-fA-F0-9]{64}$/.test(KEY_HEX)) throw new Error('APP_ENCRYPTION_KEY must be 64 hexadecimal characters.');
const ENCRYPTION_KEY = Buffer.from(KEY_HEX, 'hex');
const DATABASE_URL = String(process.env.DATABASE_URL || '').trim();
if (!DATABASE_URL) throw new Error('DATABASE_URL is required. Add a persistent PostgreSQL connection string in the Render environment settings.');
const { Pool } = pg;
const db = new Pool({
  connectionString: DATABASE_URL,
  max: Number(process.env.PG_POOL_MAX || 10),
  idleTimeoutMillis: 30000,
  connectionTimeoutMillis: 10000,
  ...(process.env.PGSSL === 'disable' ? {} : { ssl: { rejectUnauthorized: false } })
});

async function initializeDatabase() {
  await db.query(`
    CREATE TABLE IF NOT EXISTS mcp_documents (
      collection_name TEXT NOT NULL,
      document_id TEXT NOT NULL,
      data JSONB NOT NULL,
      updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
      PRIMARY KEY (collection_name, document_id)
    )
  `);
  await db.query(`
    CREATE INDEX IF NOT EXISTS mcp_documents_collection_client_idx
    ON mcp_documents (collection_name, (data->>'clientId'))
  `);
}

async function getRecord(collection, id) {
  const result = await db.query(
    'SELECT data FROM mcp_documents WHERE collection_name = $1 AND document_id = $2',
    [collection, id]
  );
  return result.rows[0]?.data ?? null;
}

async function setRecord(collection, id, data) {
  await db.query(
    `INSERT INTO mcp_documents (collection_name, document_id, data, updated_at)
     VALUES ($1, $2, $3::jsonb, NOW())
     ON CONFLICT (collection_name, document_id)
     DO UPDATE SET data = EXCLUDED.data, updated_at = NOW()`,
    [collection, id, JSON.stringify(data)]
  );
}

async function deleteRecord(collection, id) {
  await db.query(
    'DELETE FROM mcp_documents WHERE collection_name = $1 AND document_id = $2',
    [collection, id]
  );
}

async function updateRecord(collection, id, patch) {
  const result = await db.query(
    `UPDATE mcp_documents
     SET data = data || $3::jsonb, updated_at = NOW()
     WHERE collection_name = $1 AND document_id = $2
     RETURNING data`,
    [collection, id, JSON.stringify(patch)]
  );
  if (!result.rowCount) throw new Error('Persistent record not found.');
  return result.rows[0].data;
}

async function listRecordsByField(collection, field, value) {
  const result = await db.query(
    `SELECT document_id, data FROM mcp_documents
     WHERE collection_name = $1 AND data->>$2 = $3`,
    [collection, field, String(value)]
  );
  return result.rows;
}

async function claimPendingRecord(id) {
  const result = await db.query(
    `UPDATE mcp_documents
     SET data = jsonb_set(data, '{status}', '"processing"'::jsonb), updated_at = NOW()
     WHERE collection_name = 'pending_commits'
       AND document_id = $1
       AND data->>'status' = 'pending'
     RETURNING data`,
    [id]
  );
  return result.rows[0]?.data ?? null;
}
const app = express();

app.disable('x-powered-by');
app.use(express.json({ limit: '2mb' }));
app.use(express.urlencoded({ extended: false, limit: '2mb' }));

const sha = (value) => createHash('sha256').update(String(value)).digest('hex');
const hmac = (value) => createHmac('sha256', ENCRYPTION_KEY).update(String(value)).digest('base64url');
const randomId = (bytes = 32) => randomBytes(bytes).toString('base64url');

function seal(value) {
  const iv = randomBytes(12);
  const cipher = createCipheriv('aes-256-gcm', ENCRYPTION_KEY, iv);
  const encrypted = Buffer.concat([cipher.update(JSON.stringify(value), 'utf8'), cipher.final()]);
  return Buffer.concat([iv, cipher.getAuthTag(), encrypted]).toString('base64url');
}

function unseal(value) {
  const raw = Buffer.from(String(value), 'base64url');
  if (raw.length < 29) throw new Error('Invalid encrypted payload.');
  const decipher = createDecipheriv('aes-256-gcm', ENCRYPTION_KEY, raw.subarray(0, 12));
  decipher.setAuthTag(raw.subarray(12, 28));
  return JSON.parse(Buffer.concat([decipher.update(raw.subarray(28)), decipher.final()]).toString('utf8'));
}

function safeEqual(a, b) {
  const left = Buffer.from(String(a));
  const right = Buffer.from(String(b));
  return left.length === right.length && timingSafeEqual(left, right);
}

function htmlEscape(value) {
  return String(value ?? '').replace(/[&<>"']/g, (character) => ({
    '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;'
  })[character]);
}

function page(title, body) {
  return '<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="robots" content="noindex,nofollow"><title>' +
    htmlEscape(title) +
    '</title><style>body{font:16px -apple-system,BlinkMacSystemFont,Segoe UI,sans-serif;background:#111;color:#f5f5f5;margin:0;padding:24px}main{max-width:900px;margin:0 auto}h1{font-size:25px}p{line-height:1.5;color:#c8c8c8}.panel{background:#1c1c1c;border:1px solid #393939;border-radius:12px;padding:16px;margin:16px 0}pre{white-space:pre-wrap;overflow-wrap:anywhere;max-height:45vh;overflow:auto;background:#090909;padding:12px;border-radius:8px;font:13px ui-monospace,monospace}.warning{color:#ffd166}button{background:#1db954;color:#07150b;border:0;border-radius:999px;padding:14px 22px;font-weight:700;font-size:16px}button:focus{outline:3px solid #fff}a{color:#9ed6ff}</style></head><body><main>' +
    body + '</main></body></html>';
}

function setSecureHeaders(res) {
  res.set({
    'Cache-Control': 'no-store',
    'X-Content-Type-Options': 'nosniff',
    'Referrer-Policy': 'no-referrer',
    'Content-Security-Policy': "default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; base-uri 'none'; frame-ancestors 'none'"
  });
}

function geminiRedirectUriAllowed(uri) {
  try {
    const parsed = new URL(uri);
    return parsed.protocol === 'https:' &&
      /^oauth-redirect(?:-sandbox|-test)?\.googleusercontent\.com$/.test(parsed.hostname) &&
      /^\/(?:r|a)\/[^/]+\/?$/.test(parsed.pathname);
  } catch { return false; }
}

function chatGptRedirectUriAllowed(uri) {
  try {
    const parsed = new URL(uri);
    return parsed.protocol === 'https:' && parsed.hostname === 'chatgpt.com' &&
      (parsed.pathname === '/connector_platform_oauth_redirect' ||
       /^\/connector\/oauth\/[A-Za-z0-9_-]+$/.test(parsed.pathname));
  } catch { return false; }
}

function redirectUriAllowed(uri) {
  return geminiRedirectUriAllowed(uri) || chatGptRedirectUriAllowed(uri);
}

function clientSecret(clientId) {
  return hmac('gemini-client:' + clientId);
}

function validateClient(clientId, secret, authMethod) {
  if (typeof clientId !== 'string' || !/^taurus_[A-Za-z0-9_-]{20,}$/.test(clientId)) return false;
  if (authMethod === 'none') return true;
  return typeof secret === 'string' && safeEqual(clientSecret(clientId), secret);
}

async function validateOAuthClient(clientId, secret, authMethod) {
  if (validateClient(clientId, secret, authMethod)) return { valid: true, clientType: 'dcr' };
  if (typeof clientId !== 'string' || authMethod !== 'none') return { valid: false };
  let metadataUrl;
  try {
    metadataUrl = new URL(clientId);
  } catch { return { valid: false }; }
  const pathParts = metadataUrl.pathname.split('/').filter(Boolean);
  const validMetadataPath = (pathParts.length === 2 && pathParts[0] === 'oauth' && pathParts[1] === 'client.json') ||
    (pathParts.length === 3 && pathParts[0] === 'oauth' && /^[A-Za-z0-9_-]+$/.test(pathParts[1]) && pathParts[2] === 'client.json');
  if (metadataUrl.protocol !== 'https:' || metadataUrl.hostname !== 'chatgpt.com' || !validMetadataPath) {
    return { valid: false };
  }
  try {
    const response = await fetch(clientId, {
      headers: { Accept: 'application/json' },
      redirect: 'error',
      signal: AbortSignal.timeout(5000)
    });
    if (!response.ok) return { valid: false };
    const metadata = await response.json();
    const redirects = Array.isArray(metadata.redirect_uris) ? metadata.redirect_uris : [];
    const valid = metadata.client_id === clientId && redirects.length > 0 &&
      redirects.length <= 10 && redirects.every(chatGptRedirectUriAllowed);
    return valid ? { valid: true, clientType: 'cimd', redirectUris: redirects } : { valid: false };
  } catch {
    return { valid: false };
  }
}

function validResource(resource) {
  return !resource || resource === BASE_URL || resource === BASE_URL + '/mcp';
}

function readClientCredentials(req) {
  const header = String(req.headers.authorization || '');
  if (header.startsWith('Basic ')) {
    const decoded = Buffer.from(header.slice(6), 'base64').toString('utf8');
    const separator = decoded.indexOf(':');
    if (separator >= 0) return { clientId: decoded.slice(0, separator), secret: decoded.slice(separator + 1), method: 'client_secret_basic' };
  }
  return {
    clientId: String(req.body?.client_id || ''),
    secret: String(req.body?.client_secret || ''),
    method: String(req.body?.client_assertion ? 'private_key_jwt' : (req.body?.client_secret ? 'client_secret_post' : 'none'))
  };
}

async function gitlabRequest(accessToken, path, options = {}) {
  const response = await fetch(GITLAB_API + path, {
    ...options,
    headers: {
      Accept: 'application/json',
      Authorization: 'Bearer ' + accessToken,
      ...(options.body ? { 'Content-Type': 'application/json' } : {}),
      ...(options.headers || {})
    }
  });
  const text = await response.text();
  let data;
  try { data = text ? JSON.parse(text) : {}; } catch { data = { message: text }; }
  if (!response.ok) {
    const message = typeof data.message === 'string' ? data.message : JSON.stringify(data.message || data);
    const error = new Error('GitLab returned HTTP ' + response.status + ': ' + message.slice(0, 500));
    error.status = response.status;
    throw error;
  }
  return data;
}

async function exchangeGitLabCode(code) {
  requireGitLabOAuthConfig();
  const body = new URLSearchParams({
    client_id: GITLAB_OAUTH_ID,
    client_secret: GITLAB_OAUTH_SECRET,
    code,
    grant_type: 'authorization_code',
    redirect_uri: BASE_URL + '/oauth/gitlab/callback'
  });
  const response = await fetch('https://gitlab.com/oauth/token', {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded', Accept: 'application/json' },
    body
  });
  const data = await response.json().catch(() => ({}));
  if (!response.ok || !data.access_token || !data.refresh_token) throw new Error('GitLab OAuth code exchange failed: ' + JSON.stringify(data).slice(0, 400));
  return data;
}

async function refreshGitLabToken(refreshToken) {
  requireGitLabOAuthConfig();
  const body = new URLSearchParams({
    client_id: GITLAB_OAUTH_ID,
    client_secret: GITLAB_OAUTH_SECRET,
    refresh_token: refreshToken,
    grant_type: 'refresh_token'
  });
  const response = await fetch('https://gitlab.com/oauth/token', {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded', Accept: 'application/json' },
    body
  });
  const data = await response.json().catch(() => ({}));
  if (!response.ok || !data.access_token || !data.refresh_token) throw new Error('GitLab token refresh failed. Reconnect the Taurus 2 MCP app.');
  return data;
}

async function issueMcpAccessToken(gitlabToken, expiresIn, clientId, resource = BASE_URL + '/mcp') {
  const token = randomId(32);
  const expiresAt = Date.now() + Math.max(60, Number(expiresIn || 7200) - 60) * 1000;
  await setRecord('oauth_access', sha(token), {
    sealed: seal({ gitlabAccessToken: gitlabToken, clientId, resource, expiresAt }),
    clientId,
    resource,
    expiresAt
  });
  return { access_token: token, token_type: 'Bearer', expires_in: Math.max(60, Math.floor((expiresAt - Date.now()) / 1000)) };
}

function authChallenge(res) {
  res.set('WWW-Authenticate', 'Bearer resource_metadata="' + BASE_URL + '/.well-known/oauth-protected-resource"');
  return res.status(401).json({ error: 'unauthorized', error_description: 'Connect your GitLab account to Taurus 2 MCP.' });
}

async function getGitLabAccessToken(req, res) {
  const match = String(req.headers.authorization || '').match(/^Bearer\s+(.+)$/i);
  if (!match) { authChallenge(res); return null; }
  const record = await getRecord('oauth_access', sha(match[1]));
  if (!record) { authChallenge(res); return null; }
  const payload = unseal(record.sealed);
  if (payload.resource && !validResource(payload.resource)) {
    authChallenge(res);
    return null;
  }
  if (payload.expiresAt <= Date.now()) {
    await deleteRecord('oauth_access', sha(match[1])).catch(() => {});
    authChallenge(res);
    return null;
  }
  return payload.gitlabAccessToken;
}

app.get('/healthz', (_req, res) => res.status(200).json({ ok: true, service: 'taurus-2-gemini-mcp' }));
app.get('/', (_req, res) => res.status(200).json({
  name: 'Taurus 2 MCP',
  endpoint: BASE_URL + '/mcp',
  status: 'ready',
  authentication: 'GitLab OAuth 2.1 with PKCE',
  repository: 'useriscoolb/taurus-3'
}));

app.get('/.well-known/oauth-authorization-server', (_req, res) => res.json({
  issuer: BASE_URL,
  authorization_endpoint: BASE_URL + '/oauth/authorize',
  token_endpoint: BASE_URL + '/oauth/token',
  registration_endpoint: BASE_URL + '/oauth/register',
  revocation_endpoint: BASE_URL + '/oauth/revoke',
  response_types_supported: ['code'],
  grant_types_supported: ['authorization_code', 'refresh_token'],
  authorization_response_iss_parameter_supported: true,
  client_id_metadata_document_supported: true,
  code_challenge_methods_supported: ['S256'],
  token_endpoint_auth_methods_supported: ['none', 'client_secret_post', 'client_secret_basic'],
  scopes_supported: ['gitlab']
}));

app.get('/.well-known/oauth-protected-resource', (_req, res) => res.json({
  resource: BASE_URL + '/mcp',
  authorization_servers: [BASE_URL],
  scopes_supported: ['gitlab'],
  bearer_methods_supported: ['header']
}));

app.post('/oauth/register', (req, res) => {
  const input = req.body || {};
  const redirects = Array.isArray(input.redirect_uris) ? input.redirect_uris : [];
  if (!redirects.length || redirects.length > 10 || redirects.some((uri) => !redirectUriAllowed(uri))) {
    return res.status(400).json({ error: 'invalid_client_metadata', error_description: 'Redirect URIs must use an approved Gemini or ChatGPT HTTPS callback.' });
  }
  const method = ['none', 'client_secret_post', 'client_secret_basic'].includes(input.token_endpoint_auth_method)
    ? input.token_endpoint_auth_method : 'client_secret_post';
  const clientId = 'taurus_' + randomId(24);
  const result = {
    client_id: clientId,
    client_id_issued_at: Math.floor(Date.now() / 1000),
    client_name: String(input.client_name || 'Taurus 2 MCP').slice(0, 100),
    redirect_uris: redirects,
    grant_types: ['authorization_code', 'refresh_token'],
    response_types: ['code'],
    token_endpoint_auth_method: method
  };
  if (method !== 'none') {
    result.client_secret = clientSecret(clientId);
    result.client_secret_expires_at = 0;
  }
  return res.status(201).json(result);
});

app.get('/oauth/authorize', async (req, res) => {
  try { requireGitLabOAuthConfig(); } catch (error) { return res.status(503).send(error.message); }
  const clientId = String(req.query.client_id || '');
  const redirectUri = String(req.query.redirect_uri || '');
  const state = String(req.query.state || '');
  const challenge = String(req.query.code_challenge || '');
  const method = String(req.query.code_challenge_method || '');
  const client = await validateOAuthClient(clientId, '', 'none');
  const resource = String(req.query.resource || '');
  const authorizationChecks = {
    clientIdValid: client.valid,
    redirectUriValid: redirectUriAllowed(redirectUri) &&
      (client.clientType !== 'cimd' || client.redirectUris.includes(redirectUri)),
    stateValid: Boolean(state) && state.length <= 8192,
    pkceChallengeValid: /^[A-Za-z0-9_-]{43,128}$/.test(challenge),
    pkceMethodValid: method === 'S256',
    responseTypeValid: req.query.response_type === 'code',
    resourceValid: validResource(resource)
  };
  if (Object.values(authorizationChecks).some((valid) => !valid)) {
    console.warn('Rejected OAuth authorization request:', authorizationChecks);
    if (client.valid && redirectUriAllowed(redirectUri) && state) {
      const redirect = new URL(redirectUri);
      redirect.searchParams.set('error', 'invalid_request');
      redirect.searchParams.set('state', state);
      redirect.searchParams.set('iss', BASE_URL);
      return res.redirect(302, redirect.toString());
    }
    return res.status(400).send('Invalid OAuth authorization request.');
  }
  const stateId = randomId(24);
  await setRecord('oauth_states', stateId, {
    sealed: seal({ clientId, redirectUri, state, challenge, resource: resource || BASE_URL + '/mcp', scope: String(req.query.scope || 'gitlab') }),
    expiresAt: Date.now() + 10 * 60 * 1000
  });
  const url = new URL('https://gitlab.com/oauth/authorize');
  url.searchParams.set('client_id', GITLAB_OAUTH_ID);
  url.searchParams.set('redirect_uri', BASE_URL + '/oauth/gitlab/callback');
  url.searchParams.set('response_type', 'code');
  url.searchParams.set('state', stateId);
  url.searchParams.set('scope', 'api');
  return res.redirect(302, url.toString());
});

app.get('/oauth/gitlab/callback', async (req, res) => {
  try {
    const stateId = String(req.query.state || '');
    const stateRecord = await getRecord('oauth_states', stateId);
    if (!stateRecord) return res.status(400).send('This sign-in link expired. Start the Taurus 2 connection again.');
    const state = unseal(stateRecord.sealed);
    await deleteRecord('oauth_states', stateId);
    if (Number(stateRecord.expiresAt) < Date.now()) return res.status(400).send('This sign-in link expired. Start again.');
    if (req.query.error) {
      const redirect = new URL(state.redirectUri);
      redirect.searchParams.set('error', 'access_denied');
      redirect.searchParams.set('state', state.state);
      redirect.searchParams.set('iss', BASE_URL);
      return res.redirect(302, redirect.toString());
    }
    const tokens = await exchangeGitLabCode(String(req.query.code || ''));
    const code = randomId(32);
    await setRecord('oauth_codes', sha(code), {
      sealed: seal({
        clientId: state.clientId,
        redirectUri: state.redirectUri,
        challenge: state.challenge,
        resource: state.resource || BASE_URL + '/mcp',
        gitlabAccessToken: tokens.access_token,
        gitlabRefreshToken: tokens.refresh_token,
        expiresIn: tokens.expires_in || 7200
      }),
      expiresAt: Date.now() + 5 * 60 * 1000
    });
    const redirect = new URL(state.redirectUri);
    redirect.searchParams.set('code', code);
    redirect.searchParams.set('state', state.state);
    redirect.searchParams.set('iss', BASE_URL);
    return res.redirect(302, redirect.toString());
  } catch (error) {
    console.error('GitLab OAuth callback failed:', error.message);
    return res.status(500).send('GitLab sign-in failed. Return to Gemini and try connecting again.');
  }
});

app.post('/oauth/token', async (req, res) => {
  try {
    const body = req.body || {};
    const credentials = readClientCredentials(req);
    const grant = String(body.grant_type || '');
    let clientId = credentials.clientId;
    if (grant === 'authorization_code') {
      const code = String(body.code || '');
      const codeRecord = await getRecord('oauth_codes', sha(code));
      if (!codeRecord) return res.status(400).json({ error: 'invalid_grant' });
      const data = unseal(codeRecord.sealed);
      if (Number(codeRecord.expiresAt) < Date.now() || data.clientId !== clientId ||
          data.redirectUri !== String(body.redirect_uri || '') || !body.code_verifier ||
          !safeEqual(createHash('sha256').update(String(body.code_verifier)).digest('base64url'), data.challenge)) {
        return res.status(400).json({ error: 'invalid_grant' });
      }
      const client = await validateOAuthClient(clientId, credentials.secret, credentials.method);
      if (!client.valid || !validResource(String(body.resource || data.resource || ''))) {
        return res.status(401).json({ error: 'invalid_client' });
      }
      if (String(body.resource || data.resource || '') !== String(data.resource || BASE_URL + '/mcp')) {
        return res.status(400).json({ error: 'invalid_target' });
      }
      await deleteRecord('oauth_codes', sha(code));
      const access = await issueMcpAccessToken(data.gitlabAccessToken, data.expiresIn, clientId, data.resource || BASE_URL + '/mcp');
      const refreshToken = randomId(32);
      await setRecord('oauth_refresh', sha(refreshToken), {
        sealed: seal({ clientId, resource: data.resource || BASE_URL + '/mcp', gitlabRefreshToken: data.gitlabRefreshToken }),
        clientId,
        createdAt: Date.now()
      });
      return res.json({ ...access, refresh_token: refreshToken, scope: 'gitlab' });
    }

    if (grant === 'refresh_token') {
      const refreshToken = String(body.refresh_token || '');
      const refreshRecord = await getRecord('oauth_refresh', sha(refreshToken));
      if (!refreshRecord) return res.status(400).json({ error: 'invalid_grant' });
      const refreshData = unseal(refreshRecord.sealed);
      clientId = credentials.clientId || refreshData.clientId;
      const client = await validateOAuthClient(clientId, credentials.secret, credentials.method);
      if (refreshData.clientId !== clientId || !client.valid) {
        return res.status(401).json({ error: 'invalid_client' });
      }
      if (body.resource && String(body.resource) !== String(refreshData.resource || BASE_URL + '/mcp')) {
        return res.status(400).json({ error: 'invalid_target' });
      }
      const rotated = await refreshGitLabToken(refreshData.gitlabRefreshToken);
      await setRecord('oauth_refresh', sha(refreshToken), {
        sealed: seal({ clientId, resource: refreshData.resource || BASE_URL + '/mcp', gitlabRefreshToken: rotated.refresh_token }),
        clientId,
        createdAt: refreshRecord.createdAt || Date.now()
      });
      const access = await issueMcpAccessToken(rotated.access_token, rotated.expires_in || 7200, clientId, refreshData.resource || BASE_URL + '/mcp');
      return res.json({ ...access, refresh_token: refreshToken, scope: 'gitlab' });
    }
    return res.status(400).json({ error: 'unsupported_grant_type' });
  } catch (error) {
    console.error('OAuth token endpoint failed:', error.message);
    return res.status(500).json({ error: 'server_error', error_description: 'OAuth token exchange failed.' });
  }
});

app.post('/oauth/revoke', async (req, res) => {
  const token = String(req.body?.token || '');
  if (token) {
    const [accessRecord, refreshRecord] = await Promise.all([
      getRecord('oauth_access', sha(token)),
      getRecord('oauth_refresh', sha(token))
    ]);
    const clientId = accessRecord?.clientId || refreshRecord?.clientId || null;
    await Promise.all([
      deleteRecord('oauth_access', sha(token)).catch(() => {}),
      deleteRecord('oauth_refresh', sha(token)).catch(() => {})
    ]);
    if (clientId) {
      const [accessTokens, refreshTokens] = await Promise.all([
        listRecordsByField('oauth_access', 'clientId', clientId),
        listRecordsByField('oauth_refresh', 'clientId', clientId)
      ]);
      await Promise.all([
        ...accessTokens.map((row) => deleteRecord('oauth_access', row.document_id)),
        ...refreshTokens.map((row) => deleteRecord('oauth_refresh', row.document_id))
      ]);
    }
  }
  return res.status(200).json({});
});

app.post('/internal/github-actions/build-report', async (req, res) => {
  if (!BUILD_REPORT_TOKEN) {
    return res.status(503).json({ error: 'Build report ingestion is not configured on this Render service.' });
  }
  const suppliedToken = String(req.get('x-taurus-build-token') || '');
  if (!suppliedToken || !safeEqual(suppliedToken, BUILD_REPORT_TOKEN)) {
    return res.status(401).json({ error: 'Unauthorized build report request.' });
  }

  const input = req.body || {};
  const repository = String(input.repository || '');
  const runId = String(input.run_id || '');
  const runAttempt = Number(input.run_attempt || 1);
  const branch = String(input.branch || '');
  const conclusion = String(input.conclusion || '');
  const errors = String(input.errors || '').slice(0, 12000);

  if (repository !== 'xanvity/Tuarus-2' ||
      !/^\d{1,24}$/.test(runId) ||
      !Number.isSafeInteger(runAttempt) || runAttempt < 1 || runAttempt > 100 ||
      branch !== 'main' || conclusion !== 'failure' || !errors.trim()) {
    return res.status(400).json({ error: 'Invalid or incomplete GitHub Actions build report.' });
  }

  const report = {
    source: 'github_actions',
    repository,
    run_id: runId,
    run_attempt: runAttempt,
    run_number: String(input.run_number || '').slice(0, 32),
    workflow_name: String(input.workflow_name || '').slice(0, 160),
    branch,
    commit_sha: String(input.commit_sha || '').slice(0, 64),
    conclusion,
    job_name: String(input.job_name || '').slice(0, 160),
    run_url: String(input.run_url || '').slice(0, 500),
    received_at: new Date().toISOString(),
    errors,
    errors_truncated: String(input.errors || '').length > 12000
  };

  const reportId = runId + '-' + runAttempt;
  await setRecord('github_actions_build_reports', reportId, report);
  await setRecord('github_actions_build_reports', 'latest', report);
  return res.status(202).json({
    ok: true,
    stored: true,
    run_id: runId,
    run_attempt: runAttempt,
    mcp_tool: 'get_latest_github_actions_build'
  });
});

function allowedEditPath(path) {
  if (path === '.github/workflows/build-ipa.yml') return true;
  if (typeof path !== 'string' || !path || path.length > 240 || path.startsWith('/') ||
      path.includes('..') || path.includes('\\') || path.startsWith('mcp/') ||
      path.startsWith('.') || /(?:^|\/)\.env(?:\.|$)/i.test(path) ||
      /\.(?:p12|mobileprovision|ipa|deb|key|pem)$/i.test(path)) return false;
  if (['.gitlab-ci.yml', 'codemagic.yaml', 'version.txt', '.release-please-manifest.json', 'Makefile'].includes(path)) return false;
  return ['tweak/Sources/', 'tweak/Resources/', 'docs/', 'harness/', 'tests/', 'extension/', 'wallpapers/', 'scripts/']
    .some((prefix) => path.startsWith(prefix));
}

async function getRepositoryFile(accessToken, path) {
  const url = '/projects/' + encodeURIComponent(PROJECT_ID) + '/repository/files/' + encodeURIComponent(path) + '?ref=main';
  return gitlabRequest(accessToken, url);
}

function decodeGitLabFile(file) {
  return Buffer.from(String(file.content || ''), 'base64').toString('utf8');
}

function resultText(value) {
  const text = typeof value === 'string' ? value : JSON.stringify(value, null, 2);
  // MCP clients differ in how they surface tool output. Keep the canonical text
  // content for compatibility and also provide structuredContent for clients
  // that consume structured tool results instead of parsing content blocks.
  const structuredContent = value !== null && typeof value === 'object' && !Array.isArray(value)
    ? value
    : { result: value };
  return {
    content: [{ type: 'text', text }],
    structuredContent
  };
}


function editableMainPath(path) {
  if (path === '.github/workflows/build-ipa.yml') return true;
  if (typeof path !== 'string' || !path || path.length > 240 || path.startsWith('/') ||
      path.includes('..') || path.includes('\\') || path.startsWith('.') ||
      /(?:^|\/)\.env(?:\.|$)/i.test(path) ||
      /\.(?:p12|mobileprovision|ipa|deb|key|pem|p8)$/i.test(path)) return false;
  if (['.gitlab-ci.yml', 'codemagic.yaml', 'version.txt', '.release-please-manifest.json', 'Makefile'].includes(path)) return false;
  if (path.startsWith('mcp/')) {
    return ['mcp/src/index.js', 'mcp/package.json', 'mcp/README.md', 'mcp/Dockerfile', 'mcp/.dockerignore'].includes(path);
  }
  return ['tweak/Sources/', 'tweak/Resources/', 'docs/', 'harness/', 'tests/', 'extension/', 'wallpapers/', 'scripts/']
    .some((prefix) => path.startsWith(prefix));
}

async function gitlabText(accessToken, path) {
  const response = await fetch(GITLAB_API + path, {
    headers: { Accept: 'text/plain', Authorization: 'Bearer ' + accessToken },
    signal: AbortSignal.timeout(20000),
    redirect: 'error'
  });
  const text = await response.text();
  if (!response.ok) {
    const error = new Error('GitLab returned HTTP ' + response.status + ': ' + text.slice(0, 800));
    error.status = response.status;
    throw error;
  }
  const contentType = response.headers.get('content-type') || '';
  if (contentType.toLowerCase().includes('text/html')) {
    throw new Error('GitLab returned HTML instead of repository text; request may have been redirected or blocked.');
  }
  return text;
}

function extractBuildDiagnostics(log) {
  const lines = String(log || '').split(/\r?\n/);
  const patterns = [
    /(^|:|\s)(fatal error:|error:|undefined reference|No such file or directory|not found|failed|error C\d{4}|ld:)/i,
    /warning:/i,
    /error:.*(?:undeclared|incompatible|unknown|duplicate|conflicting|missing)/i
  ];
  const errors = [];
  const warnings = [];
  for (let i = 0; i < lines.length; i += 1) {
    const line = lines[i];
    if (patterns[0].test(line) || patterns[2].test(line)) errors.push({ line: i + 1, text: line.slice(0, 1200) });
    else if (patterns[1].test(line)) warnings.push({ line: i + 1, text: line.slice(0, 800) });
  }
  return {
    error_count: errors.length,
    warning_count: warnings.length,
    errors: errors.slice(0, 200),
    warnings: warnings.slice(0, 100),
    truncated: errors.length > 200 || warnings.length > 100
  };
}

function createMcpServer(gitlabToken) {
  const server = new McpServer({
    name: 'taurus-2-mcp',
    version: '1.0.0',
    instructions: `You are the autonomous evidence-led debugging and engineering agent for Taurus 2 (useriscoolb/taurus-3), working on main. The user should not have to manually hunt for files or diagnose errors: take ownership of investigation using the available repository and pipeline tools. For every bug, capture the exact reported behavior, error, reproduction context, and available build/device context. Inspect the earliest meaningful failure, not merely the last visible symptom. Search the repository, analyze the affected feature, trace symbols and call sites, read complete relevant files, inspect dependencies and recent commits, and inspect pipeline job traces when available. For GitHub Actions failures, always call get_latest_github_actions_build first; use get_github_actions_build_report when the user supplies a specific run ID. Correlate the returned commit SHA and error lines with the exact source revision before proposing a fix. Follow the execution path across files to locate the earliest incorrect assumption, state transition, API call, lifecycle event, or failing operation. Correlate logs with exact source lines. Separate root cause, contributing conditions, cascading errors, warnings, and unrelated noise. Compare last-known-good and failing revisions for regressions. Do not stop at the first matching search result. Form and test competing explanations against actual source, configuration, history, and logs; reject explanations that do not fit.\n\nMANDATORY EVIDENCE AND VERIFICATION RULES:\n1. Label every material finding CONFIRMED, LIKELY, or UNVERIFIED. Explain what evidence supports that label.\n2. Never report a build or test as FAILED unless an actual compiler, test runner, CI job, or build tool returned a failing result. If the conclusion comes only from reading source, label it SOURCE-IDENTIFIED / NOT BUILD-VERIFIED and say a compile failure is predicted, not observed. Never invent compiler output, test results, line numbers, or execution.\n3. Before declaring duplicate definitions or symbols, read the complete relevant file and count every definition. Check lexical scope, static/internal linkage, namespaces, macros, conditional compilation, generated sources, and whether the definitions are active in the same translation unit and build configuration.\n4. Before declaring malformed syntax or brace imbalance, inspect the complete surrounding implementation and account for preprocessor branches and language syntax. Use an actual parser/compiler when available; otherwise label the result source-inspected and unverified by compilation.\n5. For a suspected regression, inspect the suspected commit diff and its parent revision. Compare the relevant file before and after, identify the exact introduced change, and verify whether later commits modified or reverted it.\n6. Verify build integration from the actual build scripts, project files, target membership, and relevant configuration. Do not infer that a file is compiled merely because it exists in a source folder.\n7. Trace relevant callers, callees, hooks, lifecycle paths, and neighboring implementations. Check whether another implementation or guard changes the conclusion.\n8. Cite exact repository paths and line numbers for source findings, commit SHAs for history claims, and job IDs or concise raw log excerpts for build claims. Recheck line numbers against the current revision before reporting.\n9. Explicitly distinguish observed facts, reasoned conclusions, assumptions, and missing evidence. If evidence is insufficient, state what is missing and do not force a root-cause conclusion.\n10. Test competing hypotheses and explain briefly why the strongest alternative does or does not fit the evidence. Prefer the earliest demonstrated cause over downstream symptoms.\n11. Recommend the smallest complete fix supported by evidence. Do not edit until the cause is sufficiently established; if uncertain, continue investigating or ask only for the missing evidence that materially blocks progress.\n12. After editing, reread every complete changed file, inspect relevant call sites and neighboring behavior, and run available targeted syntax checks, tests, harnesses, and build diagnostics. Report each check as passed, failed, blocked, or not run, with its actual evidence.\n13. Never claim device/runtime verification unless it was actually performed on the target environment. CI success, static inspection, or a clean diff does not prove the tweak works inside Spotify on the user's iPhone.\n14. For every final diagnosis, include: concise root cause; evidence and exact locations; confidence/status; contributing conditions and cascades; build/test verification status; runtime verification status; proposed fix and remaining unknowns.\n15. The user should not have to manually locate files or interpret routine logs. Perform all investigation available through MCP tools and ask for input only when a required reproduction detail, private device log, or unavailable execution environment genuinely blocks proof.\n\nADVANCED TOOL WORKFLOW: Use diagnose_root_cause for broad symptoms; investigate_build_failure for CI/compiler reports; detect_regressions for before/after revisions; map_dependencies and predict_change_impact before touching shared symbols or files; analyze_crash_log for device crash reports; check_feature_integrity before claiming a feature is complete; validate_candidate_changes after preparing candidate content; scan_repository_health for broad maintenance checks; check_runtime_compatibility for target SDK/Spotify questions; generate_targeted_tests before changing bug-prone behavior; draft_feature_documentation only after reading source; and refresh_project_intelligence when the repository map is stale. These tools provide evidence and plans, not proof of compilation or runtime behavior. Follow their findings with read_file, trace_symbol, analyze_feature, and inspect_pipeline as appropriate. Never describe a generated test plan or source-hygiene result as an executed test.

GitLab repository tools are also available: get_repository_file_raw supports offset/limit chunks for complete large-file reads; get_repository_file returns metadata; update_repository_file, create_repository_file, delete_repository_file, and create_commit perform branch-scoped mutations with protected-path checks; compare_refs, list_pipelines, get_pipeline, get_pipeline_jobs, get_job_trace, list_merge_requests, get_merge_request, create_merge_request, and merge_merge_request cover GitLab workflows. Use a feature branch and review merge request for nontrivial changes; never merge without explicit user approval. For coordinated edits, use commit_files_to_main to stage one batch review proposal; it NEVER commits directly. The user must explicitly approve the complete review page before one atomic commit is made. Keep existing tools and single-file request_file_edit compatibility. Preserve version, signing, deployment, and CI configuration files.`,
  });

  server.registerTool('search_taurus', {
    title: 'Search Taurus 2 source',
    description: 'Search tracked GitLab repository blobs for code, symbols, settings, selectors, and documentation. Read matching files before proposing edits.',
    inputSchema: { query: z.string().min(2).max(200) },
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: true }
  }, async ({ query }) => {
    const results = await gitlabRequest(gitlabToken,
      '/projects/' + encodeURIComponent(PROJECT_ID) + '/search?scope=blobs&search=' + encodeURIComponent(query) + '&per_page=20');
    return resultText(results.map((item) => ({
      filename: item.filename, path: item.path, ref: item.ref,
      startline: item.startline, data: String(item.data || '').slice(0, 4000)
    })));
  });

  server.registerTool('list_files', {
    title: 'List Taurus 2 files',
    description: 'List repository files and directories on main. Optionally limit results to a repository folder path. Returns up to 300 entries.',
    inputSchema: { path: z.string().max(200).optional() },
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: true }
  }, async ({ path }) => {
    const all = [];
    for (let pageNumber = 1; pageNumber <= 3; pageNumber += 1) {
      let url = '/projects/' + encodeURIComponent(PROJECT_ID) + '/repository/tree?ref=main&recursive=true&per_page=100&page=' + pageNumber;
      if (path) url += '&path=' + encodeURIComponent(path);
      const batch = await gitlabRequest(gitlabToken, url);
      all.push(...batch);
      if (batch.length < 100) break;
    }
    return resultText(all.slice(0, 300).map((item) => ({ type: item.type, path: item.path })));
  });

  server.registerTool('read_file', {
    title: 'Read Taurus 2 file',
    description: 'Read a text file from the main branch. Binary assets are not returned. Large files are truncated at 30,000 characters.',
    inputSchema: { path: z.string().min(1).max(240) },
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: true }
  }, async ({ path }) => {
    try {
      if (typeof path !== 'string' || !path || path.startsWith('/') || path.includes('..') ||
          path.includes('\\\\') || /\\.(?:p12|mobileprovision|ipa|deb|key|pem)$/i.test(path)) {
        return resultText({ error: 'That path cannot be read through Taurus 2 MCP.', path: String(path || '') });
      }
      const response = await fetch(GITLAB_API + '/projects/' + encodeURIComponent(PROJECT_ID) +
        '/repository/files/' + encodeURIComponent(path) + '/raw?ref=main', {
        headers: { Accept: 'text/plain', Authorization: 'Bearer ' + gitlabToken },
        signal: AbortSignal.timeout(20000)
      });
      const content = await response.text();
      if (!response.ok) {
        console.error('read_file GitLab request failed:', response.status, path, content.slice(0, 500));
        return resultText({ error: 'GitLab file read failed', status: response.status, path, detail: content.slice(0, 500) });
      }
      const limit = 30000;
      const output = {
        path, branch: 'main',
        content: content.length > limit
          ? content.slice(0, limit) + '\n\n[Truncated at 30,000 characters]'
          : content
      };
      return { ...resultText(output), structuredContent: output };
    } catch (error) {
      console.error('read_file handler failed:', path, error?.status || '', error?.message || String(error));
      return resultText({ error: 'read_file handler failed', path, status: error?.status || null, detail: String(error?.message || error).slice(0, 500) });
    }
  });

  server.registerTool('inspect_commits', {
    title: 'Inspect Taurus 2 commits',
    description: 'Inspect recent commit history on main, including SHA, message, author, and timestamp.',
    inputSchema: { limit: z.number().int().min(1).max(20).optional() },
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: true }
  }, async ({ limit = 10 }) => {
    const commits = await gitlabRequest(gitlabToken,
      '/projects/' + encodeURIComponent(PROJECT_ID) + '/repository/commits?ref_name=main&per_page=' + limit);
    return resultText(commits.map((commit) => ({
      id: commit.id, short_id: commit.short_id, title: commit.title, message: commit.message,
      author_name: commit.author_name, committed_date: commit.committed_date, web_url: commit.web_url
    })));
  });

  server.registerTool('request_file_edit', {
    title: 'Prepare Taurus 2 file edit for approval',
    description: 'Prepare a complete file replacement and create a private review link. This does not commit anything. The user must open the approval link and press Approve commit. Edits are limited to source, resource, docs, harness, tests, extension, wallpapers, and scripts folders; deployment, signing, version, and MCP files are protected.',
    inputSchema: {
      path: z.string().min(1).max(240),
      content: z.string().max(200000),
      commit_message: z.string().min(3).max(120)
    },
    annotations: { readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: true }
  }, async ({ path, content, commit_message }) => {
    if (!allowedEditPath(path)) throw new Error('This path is protected or outside the editable Taurus source folders.');
    const existing = await getRepositoryFile(gitlabToken, path).catch((error) => {
      if (error.status === 404) return null;
      throw error;
    });
    if (existing && existing.encoding !== 'base64') throw new Error('Only text files can be edited.');
    const before = existing ? decodeGitLabFile(existing) : '';
    if (before.length > 200000) throw new Error('The current file is too large to stage safely.');
    const proposalId = randomId(32);
    const proposal = {
      path, content, before, action: existing ? 'update' : 'create',
      expectedLastCommitId: existing?.last_commit_id || null,
      commitMessage: commit_message, gitlabAccessToken: gitlabToken,
      createdAt: Date.now(), expiresAt: Date.now() + 15 * 60 * 1000
    };
    await setRecord('pending_commits', sha(proposalId), {
      sealed: seal(proposal), status: 'pending', expiresAt: proposal.expiresAt
    });
    return resultText({
      status: 'awaiting_human_approval', path, action: proposal.action,
      commit_message, approval_url: BASE_URL + '/approve/' + proposalId,
      expires_in_minutes: 15,
      note: 'No repository commit has been made. The human must open approval_url and press Approve commit to main.'
    });
  });


  server.registerTool('trace_symbol', {
    title: 'Trace a Taurus 2 symbol',
    description: 'Search the repository for every visible declaration, reference, hook, and implementation of a class, selector, function, setting key, or Logos symbol. Use before editing shared or runtime code; then read every relevant file.',
    inputSchema: { symbol: z.string().min(2).max(200) },
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: true }
  }, async ({ symbol }) => {
    const results = await gitlabRequest(gitlabToken,
      '/projects/' + encodeURIComponent(PROJECT_ID) + '/search?scope=blobs&search=' + encodeURIComponent(symbol) + '&per_page=100');
    return resultText({
      symbol,
      match_count: results.length,
      matches: results.map((item) => ({
        path: item.path, filename: item.filename, ref: item.ref,
        startline: item.startline, context: String(item.data || '').slice(0, 6000)
      }))
    });
  });

  server.registerTool('analyze_feature', {
    title: 'Analyze a Taurus 2 feature',
    description: 'Build an evidence-based feature map from GitLab blob search. Returns matching paths and source context; it does not infer that a feature works at runtime. Follow up by reading the relevant files and tracing important symbols.',
    inputSchema: { feature: z.string().min(2).max(160) },
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: true }
  }, async ({ feature }) => {
    const terms = [...new Set([feature, ...feature.split(/[\s/_-]+/).filter((part) => part.length >= 4)].slice(0, 5))];
    const batches = await Promise.all(terms.map(async (term) => ({
      term,
      results: await gitlabRequest(gitlabToken,
        '/projects/' + encodeURIComponent(PROJECT_ID) + '/search?scope=blobs&search=' + encodeURIComponent(term) + '&per_page=50')
    })));
    const matches = new Map();
    for (const batch of batches) for (const item of batch.results) {
      const key = item.path + ':' + item.startline;
      if (!matches.has(key)) matches.set(key, {
        path: item.path, filename: item.filename, startline: item.startline,
        matched_terms: [], context: String(item.data || '').slice(0, 5000)
      });
      matches.get(key).matched_terms.push(batch.term);
    }
    return resultText({
      feature, searched_terms: terms, matched_locations: matches.size,
      evidence: [...matches.values()].slice(0, 150),
      next_step: 'Read the complete relevant files and trace their symbols before drawing implementation conclusions.'
    });
  });

  server.registerTool('inspect_pipeline', {
    title: 'Inspect Taurus 2 build pipeline',
    description: 'Inspect a specified pipeline or the latest main pipeline, retrieve its jobs and available raw job traces, and extract compiler errors and warnings. Pipeline success does not establish runtime/device correctness.',
    inputSchema: { pipeline_id: z.number().int().positive().optional() },
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: true }
  }, async ({ pipeline_id }) => {
    const base = '/projects/' + encodeURIComponent(PROJECT_ID);
    const pipeline = pipeline_id
      ? await gitlabRequest(gitlabToken, base + '/pipelines/' + pipeline_id)
      : (await gitlabRequest(gitlabToken, base + '/pipelines?ref=main&per_page=1&order_by=id&sort=desc'))[0];
    if (!pipeline) return resultText({ status: 'no_pipeline_found', ref: 'main' });
    const jobs = await gitlabRequest(gitlabToken, base + '/pipelines/' + pipeline.id + '/jobs?per_page=100');
    const jobResults = await Promise.all(jobs.map(async (job) => {
      let diagnostics = { error_count: 0, warning_count: 0, errors: [], warnings: [], unavailable: true };
      if (['failed', 'success', 'canceled'].includes(job.status)) {
        try {
          const trace = await gitlabText(gitlabToken, base + '/jobs/' + job.id + '/trace');
          diagnostics = { ...extractBuildDiagnostics(trace), unavailable: false };
        } catch (error) {
          diagnostics = { ...diagnostics, trace_error: error.message };
        }
      }
      return {
        id: job.id, name: job.name, stage: job.stage, status: job.status,
        failure_reason: job.failure_reason || null, web_url: job.web_url || null,
        duration: job.duration || null, diagnostics
      };
    }));
    const totals = jobResults.reduce((acc, job) => {
      acc.errors += job.diagnostics.error_count || 0;
      acc.warnings += job.diagnostics.warning_count || 0;
      return acc;
    }, { errors: 0, warnings: 0 });
    return resultText({
      pipeline: {
        id: pipeline.id, status: pipeline.status, ref: pipeline.ref, sha: pipeline.sha,
        created_at: pipeline.created_at, updated_at: pipeline.updated_at, web_url: pipeline.web_url
      },
      jobs: jobResults, diagnostic_totals: totals,
      interpretation: pipeline.status === 'success'
        ? 'GitLab reports pipeline success. This does not prove the tweak works on a device.'
        : 'Pipeline is not successful. Inspect every failed job and its extracted diagnostics before proposing a fix.'
    });
  });

  server.registerTool('commit_files_to_main', {
    title: 'Prepare coordinated Taurus 2 changes for approval',
    description: 'Prepare one coordinated proposal containing up to 20 create, update, or delete actions. This tool NEVER commits. It reads every current file, captures before versions and GitLab commit IDs, and returns one review URL showing every file. The user must open that page and explicitly approve before one atomic commit is created on main. Diagnose from source and logs before proposing changes; do not guess. After approval, inspect the resulting pipeline and report build and runtime verification separately.',
    inputSchema: {
      commit_message: z.string().min(3).max(120),
      changes: z.array(z.object({
        path: z.string().min(1).max(240),
        action: z.enum(['create', 'update', 'delete']),
        content: z.string().max(200000).optional()
      })).min(1).max(20)
    },
    annotations: { readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: true }
  }, async ({ commit_message, changes }) => {
    const seen = new Set();
    const staged = [];
    for (const change of changes) {
      if (!editableMainPath(change.path)) throw new Error('Protected or unsupported path: ' + change.path);
      if (seen.has(change.path)) throw new Error('Duplicate path in one proposal: ' + change.path);
      seen.add(change.path);
      if (change.action !== 'delete' && typeof change.content !== 'string') {
        throw new Error('Content is required for create/update: ' + change.path);
      }
      if (change.action === 'delete' && change.content !== undefined) {
        throw new Error('Delete actions must not include content: ' + change.path);
      }
      const current = await getRepositoryFile(gitlabToken, change.path).catch((error) => {
        if (error.status === 404) return null;
        throw error;
      });
      if (change.action === 'create' && current) throw new Error('File already exists; use update instead: ' + change.path);
      if (change.action !== 'create' && !current) throw new Error('File does not exist; cannot ' + change.action + ': ' + change.path);
      if (current && current.encoding !== 'base64') throw new Error('Only text files can be changed: ' + change.path);
      const before = current ? decodeGitLabFile(current) : '';
      if (before.length > 200000) throw new Error('Current file is too large to stage safely: ' + change.path);
      staged.push({
        path: change.path,
        action: change.action,
        before,
        content: change.action === 'delete' ? null : change.content,
        expectedLastCommitId: current?.last_commit_id || null
      });
    }
    const proposalId = randomId(32);
    const proposal = {
      changes: staged,
      commitMessage: commit_message,
      gitlabAccessToken: gitlabToken,
      createdAt: Date.now(),
      expiresAt: Date.now() + 15 * 60 * 1000
    };
    await setRecord('pending_commits', sha(proposalId), {
      sealed: seal(proposal), status: 'pending', expiresAt: proposal.expiresAt
    });
    return resultText({
      status: 'awaiting_human_approval',
      files: staged.map(({ path, action }) => ({ path, action })),
      file_count: staged.length,
      commit_message,
      approval_url: BASE_URL + '/approve/' + proposalId,
      expires_in_minutes: 15,
      note: 'No repository commit has been made. The review page shows every before/proposed file. One atomic commit is created only after the user explicitly approves.'
    });
  });


  // GitLab repository operations. Raw file reads are paginated so large source files
  // can be retrieved safely without relying on a single oversized MCP response.
  server.registerTool('get_repository_file_raw', {
    title: 'Read raw GitLab repository file',
    description: 'Read raw text from a GitLab repository file at a branch, tag, or commit. Supports offset/limit pagination; errors are returned with GitLab status details.',
    inputSchema: {
      file_path: z.string().min(1).max(500),
      ref: z.string().min(1).max(200).optional(),
      offset: z.number().int().min(0).optional(),
      limit: z.number().int().min(1).max(24000).optional()
    },
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: true }
  }, async ({ file_path, ref = 'main', offset = 0, limit = 20000 }) => {
    const endpoint = '/projects/' + encodeURIComponent(PROJECT_ID) + '/repository/files/' +
      encodeURIComponent(file_path) + '/raw?ref=' + encodeURIComponent(ref);
    try {
      if (file_path.startsWith('/') || file_path.includes('..') || file_path.includes('\\\\') ||
          /\\.(?:p12|mobileprovision|ipa|deb|key|pem|p8)$/i.test(file_path)) {
        throw new Error('That path is not allowed for raw text retrieval.');
      }
      const raw = await gitlabText(gitlabToken, endpoint);
      const content = raw.slice(offset, offset + limit);
      const nextOffset = offset + content.length;
      return resultText({
        ok: true, file_path, ref, offset, returned_characters: content.length,
        total_characters: raw.length, next_offset: nextOffset < raw.length ? nextOffset : null,
        complete: nextOffset >= raw.length, content
      });
    } catch (error) {
      return resultText({ ok: false, operation: 'raw_file_read', file_path, ref,
        status: error.status || null, error: String(error.message || error).slice(0, 1200),
        hint: 'Check the GitLab path, ref, repository permissions, and HTTP status.' });
    }
  });
  server.registerTool('get_repository_file', {
    title: 'Get GitLab repository file metadata',
    description: 'Retrieve GitLab file metadata and Base64 content for a file at a specified ref. Returns readable error details on failure.',
    inputSchema: {
      file_path: z.string().min(1).max(500),
      ref: z.string().min(1).max(200).optional()
    },
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: true }
  }, async ({ file_path, ref = 'main' }) => {
    try {
      if (file_path.startsWith('/') || file_path.includes('..') || file_path.includes('\\\\')) {
        throw new Error('Invalid repository file path.');
      }
      const file = await gitlabRequest(gitlabToken,
        '/projects/' + encodeURIComponent(PROJECT_ID) + '/repository/files/' +
        encodeURIComponent(file_path) + '?ref=' + encodeURIComponent(ref));
      return resultText({
        ok: true, file_path: file.file_path, file_name: file.file_name, size: file.size,
        encoding: file.encoding, content: file.content, content_sha256: file.content_sha256,
        last_commit_id: file.last_commit_id, ref
      });
    } catch (error) {
      return resultText({ ok: false, operation: 'file_metadata_read', file_path, ref,
        status: error.status || null, error: String(error.message || error).slice(0, 1200) });
    }
  });
  server.registerTool('update_repository_file', {
    title: 'Update GitLab repository file',
    description: 'Update a text file and commit it to the specified branch. Protected deployment, signing, version, and secret files are rejected. Use last_commit_id for optimistic concurrency.',
    inputSchema: {
      file_path: z.string().min(1).max(240),
      branch: z.string().min(1).max(200),
      content: z.string().max(200000),
      commit_message: z.string().min(3).max(120),
      last_commit_id: z.string().optional()
    },
    annotations: { readOnlyHint: false, destructiveHint: true, idempotentHint: false, openWorldHint: true }
  }, async ({ file_path, branch, content, commit_message, last_commit_id }) => {
    if (!editableMainPath(file_path)) throw new Error('Protected or unsupported repository path: ' + file_path);
    const body = { branch, content, commit_message };
    if (last_commit_id) body.last_commit_id = last_commit_id;
    const updated = await gitlabRequest(gitlabToken,
      '/projects/' + encodeURIComponent(PROJECT_ID) + '/repository/files/' + encodeURIComponent(file_path),
      { method: 'PUT', body: JSON.stringify(body) });
    return resultText({ status: 'updated', file_path, branch, commit_message, file_path_returned: updated.file_path || file_path });
  });

  server.registerTool('create_repository_file', {
    title: 'Create GitLab repository file',
    description: 'Create a text file and commit it to the specified branch. Protected deployment, signing, version, and secret files are rejected.',
    inputSchema: {
      file_path: z.string().min(1).max(240),
      branch: z.string().min(1).max(200),
      content: z.string().max(200000),
      commit_message: z.string().min(3).max(120)
    },
    annotations: { readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: true }
  }, async ({ file_path, branch, content, commit_message }) => {
    if (!editableMainPath(file_path)) throw new Error('Protected or unsupported repository path: ' + file_path);
    const created = await gitlabRequest(gitlabToken,
      '/projects/' + encodeURIComponent(PROJECT_ID) + '/repository/files/' + encodeURIComponent(file_path),
      { method: 'POST', body: JSON.stringify({ branch, content, commit_message }) });
    return resultText({ status: 'created', file_path, branch, commit_message, file_path_returned: created.file_path || file_path });
  });

  server.registerTool('delete_repository_file', {
    title: 'Delete GitLab repository file',
    description: 'Delete a file and commit the deletion to the specified branch. Protected deployment, signing, version, and secret files are rejected.',
    inputSchema: {
      file_path: z.string().min(1).max(240),
      branch: z.string().min(1).max(200),
      commit_message: z.string().min(3).max(120),
      last_commit_id: z.string().optional()
    },
    annotations: { readOnlyHint: false, destructiveHint: true, idempotentHint: false, openWorldHint: true }
  }, async ({ file_path, branch, commit_message, last_commit_id }) => {
    if (!editableMainPath(file_path)) throw new Error('Protected or unsupported repository path: ' + file_path);
    const body = { branch, commit_message };
    if (last_commit_id) body.last_commit_id = last_commit_id;
    await gitlabRequest(gitlabToken,
      '/projects/' + encodeURIComponent(PROJECT_ID) + '/repository/files/' + encodeURIComponent(file_path),
      { method: 'DELETE', body: JSON.stringify(body) });
    return resultText({ status: 'deleted', file_path, branch, commit_message });
  });

  server.registerTool('create_commit', {
    title: 'Create GitLab multi-file commit',
    description: 'Create one commit with multiple create, update, move, or delete file actions on a branch. Every path is checked against Taurus repository edit protections.',
    inputSchema: {
      branch: z.string().min(1).max(200),
      commit_message: z.string().min(3).max(120),
      actions: z.array(z.object({
        action: z.enum(['create', 'update', 'move', 'delete']),
        file_path: z.string().min(1).max(240),
        content: z.string().max(200000).optional(),
        previous_path: z.string().max(240).optional(),
        last_commit_id: z.string().optional()
      })).min(1).max(20)
    },
    annotations: { readOnlyHint: false, destructiveHint: true, idempotentHint: false, openWorldHint: true }
  }, async ({ branch, commit_message, actions }) => {
    for (const action of actions) {
      if (!editableMainPath(action.file_path) ||
          (action.previous_path && !editableMainPath(action.previous_path))) {
        throw new Error('Protected or unsupported path in commit: ' + action.file_path);
      }
      if (['create', 'update', 'move'].includes(action.action) && typeof action.content !== 'string') {
        throw new Error('Content is required for ' + action.action + ': ' + action.file_path);
      }
    }
    const commit = await gitlabRequest(gitlabToken,
      '/projects/' + encodeURIComponent(PROJECT_ID) + '/repository/commits', {
        method: 'POST',
        body: JSON.stringify({ branch, commit_message, actions })
      });
    return resultText({
      status: 'committed', id: commit.id, short_id: commit.short_id,
      title: commit.title, web_url: commit.web_url, branch,
      actions: actions.map(({ action, file_path }) => ({ action, file_path }))
    });
  });

  server.registerTool('compare_refs', {
    title: 'Compare GitLab refs',
    description: 'Compare two branches, tags, or commit SHAs and return changed files, commits, and diff metadata.',
    inputSchema: {
      from: z.string().min(1).max(200),
      to: z.string().min(1).max(200),
      straight: z.boolean().optional()
    },
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: true }
  }, async ({ from, to, straight = false }) => {
    const comparison = await gitlabRequest(gitlabToken,
      '/projects/' + encodeURIComponent(PROJECT_ID) + '/repository/compare?from=' +
      encodeURIComponent(from) + '&to=' + encodeURIComponent(to) + '&straight=' + String(straight));
    return resultText({
      commits: (comparison.commits || []).map((commit) => ({
        id: commit.id, short_id: commit.short_id, title: commit.title, created_at: commit.created_at
      })),
      diffs: (comparison.diffs || []).map((diff) => ({
        old_path: diff.old_path, new_path: diff.new_path, new_file: diff.new_file,
        renamed_file: diff.renamed_file, deleted_file: diff.deleted_file, diff: diff.diff
      })),
      compare_timeout: comparison.compare_timeout, compare_same_ref: comparison.compare_same_ref
    });
  });

  server.registerTool('list_pipelines', {
    title: 'List GitLab pipelines',
    description: 'List recent pipelines for a branch or ref, including status, SHA, timestamps, and web URLs.',
    inputSchema: {
      ref: z.string().min(1).max(200).optional(),
      per_page: z.number().int().min(1).max(100).optional()
    },
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: true }
  }, async ({ ref = 'main', per_page = 20 }) => {
    const pipelines = await gitlabRequest(gitlabToken,
      '/projects/' + encodeURIComponent(PROJECT_ID) + '/pipelines?ref=' +
      encodeURIComponent(ref) + '&per_page=' + per_page + '&order_by=id&sort=desc');
    return resultText(pipelines.map((pipeline) => ({
      id: pipeline.id, status: pipeline.status, ref: pipeline.ref, sha: pipeline.sha,
      created_at: pipeline.created_at, updated_at: pipeline.updated_at, web_url: pipeline.web_url
    })));
  });

  server.registerTool('get_pipeline', {
    title: 'Get GitLab pipeline',
    description: 'Retrieve one pipeline and its status, ref, commit SHA, timestamps, and web URL.',
    inputSchema: { pipeline_id: z.number().int().positive() },
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: true }
  }, async ({ pipeline_id }) => {
    const pipeline = await gitlabRequest(gitlabToken,
      '/projects/' + encodeURIComponent(PROJECT_ID) + '/pipelines/' + pipeline_id);
    return resultText(pipeline);
  });

  server.registerTool('get_pipeline_jobs', {
    title: 'Get GitLab pipeline jobs',
    description: 'List jobs for a pipeline, including stage, status, runner, failure reason, duration, and job URL.',
    inputSchema: {
      pipeline_id: z.number().int().positive(),
      per_page: z.number().int().min(1).max(100).optional()
    },
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: true }
  }, async ({ pipeline_id, per_page = 100 }) => {
    const jobs = await gitlabRequest(gitlabToken,
      '/projects/' + encodeURIComponent(PROJECT_ID) + '/pipelines/' + pipeline_id +
      '/jobs?per_page=' + per_page);
    return resultText(jobs.map((job) => ({
      id: job.id, name: job.name, stage: job.stage, status: job.status,
      failure_reason: job.failure_reason, duration: job.duration,
      started_at: job.started_at, finished_at: job.finished_at, web_url: job.web_url
    })));
  });

  server.registerTool('get_job_trace', {
    title: 'Get GitLab job trace',
    description: 'Retrieve a CI job log in bounded byte chunks. Repeat with next_offset to read the complete trace. Errors include the HTTP status and response detail.',
    inputSchema: {
      job_id: z.number().int().positive(),
      byte_offset: z.number().int().min(0).optional(),
      byte_limit: z.number().int().min(1).max(24000).optional()
    },
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: true }
  }, async ({ job_id, byte_offset = 0, byte_limit = 20000 }) => {
    try {
      const response = await fetch(GITLAB_API + '/projects/' + encodeURIComponent(PROJECT_ID) +
        '/jobs/' + job_id + '/trace', {
        headers: { Accept: 'text/plain', Authorization: 'Bearer ' + gitlabToken },
        signal: AbortSignal.timeout(20000),
        redirect: 'error'
      });
      const buffer = Buffer.from(await response.arrayBuffer());
      if (!response.ok) {
        const error = new Error('GitLab returned HTTP ' + response.status + ': ' + buffer.toString('utf8').slice(0, 800));
        error.status = response.status;
        throw error;
      }
      const chunk = buffer.subarray(byte_offset, byte_offset + byte_limit);
      const nextOffset = byte_offset + chunk.length;
      return resultText({
        ok: true, job_id, byte_offset, returned_bytes: chunk.length, total_bytes: buffer.length,
        next_offset: nextOffset < buffer.length ? nextOffset : null,
        complete: nextOffset >= buffer.length, content: chunk.toString('utf8')
      });
    } catch (error) {
      return resultText({ ok: false, operation: 'job_trace_read', job_id,
        status: error.status || null, error: String(error.message || error).slice(0, 1200),
        hint: 'Jobs that never started may have no trace. Verify the job ID and GitLab permissions.' });
    }
  });
  server.registerTool('get_latest_github_actions_build', {
    title: 'Get latest GitHub Actions build failure',
    description: 'Retrieve the latest failed Taurus 2 GitHub Actions build report ingested by the Render service, including the exact commit SHA, workflow run URL, failed job, and compiler/linker error lines. Always call this before diagnosing a GitHub Actions build failure.',
    inputSchema: {},
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: true }
  }, async () => {
    const report = await getRecord('github_actions_build_reports', 'latest');
    return resultText(report || {
      status: 'no_github_actions_build_report',
      explanation: 'No GitHub Actions failure has been received yet. Confirm TAURUS_MCP_BUILD_TOKEN is configured in Render and GitHub Actions secrets, then inspect a failed build run.'
    });
  });

  server.registerTool('get_github_actions_build_report', {
    title: 'Get a specific GitHub Actions build report',
    description: 'Retrieve a stored Taurus 2 GitHub Actions failure by run ID. If run_attempt is omitted, returns the newest stored attempt for that run.',
    inputSchema: {
      run_id: z.string().regex(/^\d{1,24}$/),
      run_attempt: z.number().int().min(1).max(100).optional()
    },
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: true }
  }, async ({ run_id, run_attempt }) => {
    let report = null;
    if (run_attempt) {
      report = await getRecord('github_actions_build_reports', run_id + '-' + run_attempt);
    } else {
      const matches = await listRecordsByField('github_actions_build_reports', 'run_id', run_id);
      report = matches.map(item => item.data)
        .sort((a, b) => Number(b.run_attempt || 0) - Number(a.run_attempt || 0))[0] || null;
    }
    return resultText(report || { status: 'report_not_found', run_id, run_attempt: run_attempt || null });
  });

  server.registerTool('get_merge_request', {
    title: 'Get GitLab merge request',
    description: 'Retrieve one merge request by its project-local IID, including source/target branches, state, approvals metadata, and URLs.',
    inputSchema: { merge_request_iid: z.number().int().positive() },
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: true }
  }, async ({ merge_request_iid }) => {
    const mr = await gitlabRequest(gitlabToken,
      '/projects/' + encodeURIComponent(PROJECT_ID) + '/merge_requests/' + merge_request_iid);
    return resultText(mr);
  });

  server.registerTool('list_merge_requests', {
    title: 'List GitLab merge requests',
    description: 'List project merge requests with optional state and bounded page size.',
    inputSchema: {
      state: z.enum(['opened', 'closed', 'locked', 'merged', 'all']).optional(),
      per_page: z.number().int().min(1).max(100).optional()
    },
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: true }
  }, async ({ state = 'opened', per_page = 20 }) => {
    const requests = await gitlabRequest(gitlabToken,
      '/projects/' + encodeURIComponent(PROJECT_ID) + '/merge_requests?state=' +
      encodeURIComponent(state) + '&per_page=' + per_page + '&order_by=updated_at&sort=desc');
    return resultText(requests.map((mr) => ({
      iid: mr.iid, title: mr.title, state: mr.state, source_branch: mr.source_branch,
      target_branch: mr.target_branch, author: mr.author?.username, web_url: mr.web_url,
      merge_status: mr.merge_status, draft: mr.draft
    })));
  });

  server.registerTool('create_merge_request', {
    title: 'Create GitLab merge request',
    description: 'Create a merge request from a source branch into a target branch.',
    inputSchema: {
      source_branch: z.string().min(1).max(200),
      target_branch: z.string().min(1).max(200),
      title: z.string().min(1).max(255),
      description: z.string().max(20000).optional()
    },
    annotations: { readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: true }
  }, async ({ source_branch, target_branch, title, description }) => {
    const mr = await gitlabRequest(gitlabToken,
      '/projects/' + encodeURIComponent(PROJECT_ID) + '/merge_requests', {
        method: 'POST',
        body: JSON.stringify({ source_branch, target_branch, title, description })
      });
    return resultText({
      iid: mr.iid, title: mr.title, state: mr.state, source_branch: mr.source_branch,
      target_branch: mr.target_branch, web_url: mr.web_url
    });
  });

  server.registerTool('merge_merge_request', {
    title: 'Merge GitLab merge request',
    description: 'Merge a merge request after GitLab permits it. Optionally require an exact source HEAD SHA to avoid merging an unexpected revision.',
    inputSchema: {
      merge_request_iid: z.number().int().positive(),
      sha: z.string().optional(),
      squash: z.boolean().optional(),
      should_remove_source_branch: z.boolean().optional()
    },
    annotations: { readOnlyHint: false, destructiveHint: true, idempotentHint: false, openWorldHint: true }
  }, async ({ merge_request_iid, sha, squash = false, should_remove_source_branch = false }) => {
    const body = { squash, should_remove_source_branch };
    if (sha) body.sha = sha;
    const mr = await gitlabRequest(gitlabToken,
      '/projects/' + encodeURIComponent(PROJECT_ID) + '/merge_requests/' + merge_request_iid + '/merge', {
        method: 'PUT', body: JSON.stringify(body)
      });
    return resultText({
      status: mr.state || 'merged', iid: mr.iid || merge_request_iid,
      merge_commit_sha: mr.merge_commit_sha || null, web_url: mr.web_url || null
    });
  });

  registerAdvancedEngineeringTools(server, { z, PROJECT_ID, gitlabToken, gitlabRequest, gitlabText, resultText, setRecord });

  return server;
}

app.get('/approve/:proposalId', async (req, res) => {
  setSecureHeaders(res);
  try {
    const record = await getRecord('pending_commits', sha(req.params.proposalId));
    if (!record || record.status !== 'pending') {
      return res.status(404).send(page('Proposal unavailable', '<h1>Proposal unavailable</h1><p>This review link is invalid, expired, or already used.</p>'));
    }
    const proposal = unseal(record.sealed);
    if (proposal.expiresAt < Date.now()) {
      await deleteRecord('pending_commits', sha(req.params.proposalId));
      return res.status(410).send(page('Proposal expired', '<h1>Proposal expired</h1><p>Ask Gemini to prepare the edit again.</p>'));
    }
    const isBatch = Array.isArray(proposal.changes);
    const items = isBatch ? proposal.changes : [{
      path: proposal.path, action: proposal.action, before: proposal.before || '',
      content: proposal.content, expectedLastCommitId: proposal.expectedLastCommitId
    }];
    const filePanels = items.map((item, index) => {
      const proposed = item.action === 'delete' ? '[This file will be deleted]' :
        (item.action === 'create' && !item.before ? item.content : item.content);
      return '<section class="panel"><h2>' + (index + 1) + '. ' + htmlEscape(item.path) +
        '</h2><p><strong>Action:</strong> ' + htmlEscape(item.action) + '</p><h3>Current file</h3><pre>' +
        htmlEscape(item.before || (item.action === 'create' ? '[New file]' : '[Empty file]')) +
        '</pre><h3>Proposed file</h3><pre>' + htmlEscape(proposed ?? '') + '</pre></section>';
    }).join('');
    const heading = isBatch ? 'Review coordinated Taurus 2 changes' : 'Review Taurus 2 change';
    const body = '<h1>' + heading + '</h1><p>Nothing has been committed yet. Review every file and action below.</p>' +
      '<section class="panel"><strong>Files</strong><p>' + items.length + '</p><strong>Commit message</strong><p>' +
      htmlEscape(proposal.commitMessage) + '</p><p class="warning">Approval creates one atomic commit on main for all listed changes.</p></section>' +
      filePanels +
      '<form method="post" action="/approve/' + encodeURIComponent(req.params.proposalId) + '">' +
      '<button type="submit" name="confirm" value="approve">Approve all changes and commit to main</button></form>' +
      '<p>Do not approve if you did not request these changes.</p>';
    return res.status(200).send(page(heading, body));
  } catch (error) {
    console.error('Approval preview failed:', error.message);
    return res.status(500).send(page('Review error', '<h1>Could not load review</h1><p>Please ask Gemini to prepare the change again.</p>'));
  }
});

app.post('/approve/:proposalId', async (req, res) => {
  setSecureHeaders(res);
  if (req.body?.confirm !== 'approve') return res.status(400).send(page('Approval required', '<h1>Approval required</h1><p>Use the approval button to continue.</p>'));
  const proposalIdHash = sha(req.params.proposalId);
  let claimed = false;
  try {
    const claimedRecord = await claimPendingRecord(proposalIdHash);
    if (!claimedRecord) throw new Error('This proposal is invalid, expired, or already used.');
    claimed = true;
    const proposal = unseal(claimedRecord.sealed);
    if (proposal.expiresAt < Date.now()) {
      await deleteRecord('pending_commits', proposalIdHash);
      throw new Error('This proposal expired. Ask Gemini to prepare it again.');
    }

    // Preserve compatibility with existing single-file approval links.
    const isBatch = Array.isArray(proposal.changes);
    const items = isBatch ? proposal.changes : [{
      path: proposal.path, action: proposal.action, content: proposal.content,
      expectedLastCommitId: proposal.expectedLastCommitId
    }];
    const actions = [];
    const stale = [];
    for (const item of items) {
      const current = await getRepositoryFile(proposal.gitlabAccessToken, item.path).catch((error) => {
        if (error.status === 404) return null;
        throw error;
      });
      if (item.action === 'create' && current) stale.push(item.path + ' now exists');
      else if (item.action === 'update' && (!current || current.last_commit_id !== (item.expectedLastCommitId || null))) {
        stale.push(item.path + ' changed since review');
      } else if (item.action === 'delete' && (!current || current.last_commit_id !== (item.expectedLastCommitId || null))) {
        stale.push(item.path + ' changed or disappeared since review');
      }
      const action = { action: item.action, file_path: item.path };
      if (item.action !== 'delete') {
        action.content = item.content;
        action.encoding = 'text';
      }
      if (item.expectedLastCommitId) action.last_commit_id = item.expectedLastCommitId;
      actions.push(action);
    }
    if (stale.length) {
      await updateRecord('pending_commits', proposalIdHash, { status: 'stale' });
      return res.status(409).send(page('Files changed', '<h1>Files changed since review</h1><p>No commit was made. Prepare a fresh proposal using the latest versions.</p><pre>' + htmlEscape(stale.join('\n')) + '</pre>'));
    }

    const commit = await gitlabRequest(proposal.gitlabAccessToken,
      '/projects/' + encodeURIComponent(PROJECT_ID) + '/repository/commits', {
        method: 'POST',
        body: JSON.stringify({ branch: 'main', commit_message: proposal.commitMessage, actions })
      });
    await updateRecord('pending_commits', proposalIdHash, { status: 'committed', commitId: commit.id, committedAt: Date.now() });
    const changedPaths = items.map((item) => '<li>' + htmlEscape(item.action + ': ' + item.path) + '</li>').join('');
    const body = '<h1>Commit created</h1><p>Your approval was recorded. All approved changes were committed together to main.</p>' +
      '<section class="panel"><strong>' + htmlEscape(commit.title || proposal.commitMessage) + '</strong><ul>' +
      changedPaths + '</ul><p><a href="' + htmlEscape(commit.web_url) + '">Open GitLab commit</a></p></section>';
    return res.status(200).send(page('Taurus 2 commit created', body));
  } catch (error) {
    console.error('Approved commit failed:', error.message);
    if (claimed) await updateRecord('pending_commits', proposalIdHash, { status: 'failed' }).catch(() => {});
    return res.status(error.status === 401 ? 401 : 400).send(page('Commit not created', '<h1>Commit not created</h1><p>' +
      htmlEscape(error.message) + '</p><p>No successful commit was reported. Ask Gemini to reconnect or prepare the change again.</p>'));
  }
});

app.options('/mcp', (_req, res) => res.status(204).set({
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'POST, GET, OPTIONS',
  'Access-Control-Allow-Headers': 'Authorization, Content-Type, MCP-Protocol-Version, MCP-Session-Id'
}).end());

app.post('/mcp', async (req, res) => {
  res.set({
    'Access-Control-Allow-Origin': '*',
    'Access-Control-Expose-Headers': 'MCP-Session-Id, WWW-Authenticate'
  });
  try {
    const gitlabToken = await getGitLabAccessToken(req, res);
    if (!gitlabToken) return;
    const server = createMcpServer(gitlabToken);
    const transport = new StreamableHTTPServerTransport({ sessionIdGenerator: undefined });
    res.on('close', () => {
      void transport.close().catch(() => {});
      void server.close().catch(() => {});
    });
    await server.connect(transport);
    await transport.handleRequest(req, res, req.body);
  } catch (error) {
    console.error('MCP request failed:', error.message);
    if (!res.headersSent) res.status(500).json({ error: 'MCP request failed.' });
  }
});

app.all('/mcp', (_req, res) => res.status(405).json({ error: 'Use Streamable HTTP POST for MCP requests.' }));

app.use((error, _req, res, _next) => {
  console.error('Unhandled request error:', error.message);
  if (!res.headersSent) res.status(500).json({ error: 'Internal server error.' });
});

await initializeDatabase();
app.listen(PORT, '0.0.0.0', () => console.log('Taurus 2 MCP listening on port ' + PORT));