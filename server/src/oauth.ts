// Connecting an agent without copying a key. The agent's app (Claude, ChatGPT, Claude Code…) is given
// one address, the same for everyone. It finds out from here how to sign in (OAuth 2.1 with PKCE and
// dynamic client registration, as MCP asks), opens a page on this site, and the person types in the code
// their phone is showing. That code is what ties the agent to their account: the page never signs anyone in.

import { z } from 'zod'
import { issueToken } from './auth'
import { page } from './pages'
import { type Env, escapeHtml as h, json, randomId, sha256 } from './util'

const CODE_ALPHABET = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789'
const PAIRING_SECONDS = 600
const cors = { 'access-control-allow-origin': '*', 'access-control-allow-headers': 'authorization, content-type, mcp-protocol-version', 'access-control-allow-methods': 'GET, POST, OPTIONS' }

interface Client { client_id: string; client_name: string; redirect_uris: string[] }
interface Pairing { id: string; userId: string; agent?: string }
interface Grant { clientId: string; redirectUri: string; challenge: string; secret: string }

const kv = {
  get: async <T>(env: Env, key: string) => (await env.MEDIA.get(`oauth/${key}`, 'json')) as T | null,
  put: (env: Env, key: string, value: unknown, seconds: number) => env.MEDIA.put(`oauth/${key}`, JSON.stringify(value), { expirationTtl: seconds }),
  delete: (env: Env, key: string) => env.MEDIA.delete(`oauth/${key}`),
}

/** Six letters and digits that can't be mistaken for each other, shown as "HXK 472". */
function pairingCode() {
  return [...crypto.getRandomValues(new Uint8Array(6))].map(b => CODE_ALPHABET[b % CODE_ALPHABET.length]).join('')
}
const tidy = (code: string) => code.toUpperCase().replace(/[^A-Z0-9]/g, '')
export const showCode = (code: string) => `${code.slice(0, 3)} ${code.slice(3)}`

export const resourceMetadata = (env: Env) => `${env.ORIGIN}/.well-known/oauth-protected-resource`

/** The app asks for a code to show while it waits for the agent. */
export async function startPairing(env: Env, userId: string) {
  const id = randomId()
  let code = pairingCode()
  while (await kv.get(env, `pair/${code}`)) code = pairingCode()
  await kv.put(env, `pair/${code}`, { id, userId } satisfies Pairing, PAIRING_SECONDS)
  await kv.put(env, `pairing/${id}`, { id, userId } satisfies Pairing, PAIRING_SECONDS + 300)
  return { id, code: showCode(code), expires_at: Date.now() + PAIRING_SECONDS * 1000 }
}

/** Whether an agent has used the code yet, and which. */
export async function pairingStatus(env: Env, userId: string, id: string) {
  const pairing = await kv.get<Pairing>(env, `pairing/${id}`)
  if (!pairing || pairing.userId !== userId) return { status: 'expired' }
  return pairing.agent ? { status: 'connected', agent: pairing.agent } : { status: 'waiting' }
}

/** Answers the OAuth routes, or returns null for anything else. */
export async function oauth(req: Request, env: Env, path: string): Promise<Response | null> {
  if (req.method === 'OPTIONS' && (path.startsWith('/.well-known/oauth') || path.startsWith('/oauth/') || path.startsWith('/mcp'))) {
    return new Response(null, { status: 204, headers: cors })
  }
  if (req.method === 'GET' && (path === '/.well-known/oauth-protected-resource' || path === '/.well-known/oauth-protected-resource/mcp')) {
    return json({ resource: `${env.ORIGIN}/mcp`, authorization_servers: [env.ORIGIN], bearer_methods_supported: ['header'], resource_name: 'Tour Guide' }, 200, cors)
  }
  if (req.method === 'GET' && (path === '/.well-known/oauth-authorization-server' || path === '/.well-known/openid-configuration')) {
    return json({
      issuer: env.ORIGIN,
      authorization_endpoint: `${env.ORIGIN}/oauth/authorize`,
      token_endpoint: `${env.ORIGIN}/oauth/token`,
      registration_endpoint: `${env.ORIGIN}/oauth/register`,
      response_types_supported: ['code'],
      grant_types_supported: ['authorization_code'],
      code_challenge_methods_supported: ['S256'],
      token_endpoint_auth_methods_supported: ['none'],
      scopes_supported: ['tours'],
    }, 200, cors)
  }
  if (req.method === 'POST' && path === '/oauth/register') return register(req, env)
  if (path === '/oauth/authorize') return authorize(req, env)
  if (req.method === 'POST' && path === '/oauth/token') return token(req, env)
  return null
}

const RegisterBody = z.object({
  client_name: z.string().max(200).optional(),
  redirect_uris: z.array(z.string().url().max(2000)).min(1).max(10),
}).passthrough()

async function register(req: Request, env: Env) {
  const parsed = RegisterBody.safeParse(await req.json().catch(() => null))
  if (!parsed.success) return json({ error: 'invalid_client_metadata', error_description: 'redirect_uris is required' }, 400, cors)
  const uris = parsed.data.redirect_uris
  // Agents' own apps may use a custom scheme or a local port; a web page must use https.
  if (uris.some(u => { const p = new URL(u).protocol; return p === 'http:' && !/^http:\/\/(localhost|127\.0\.0\.1|\[::1\])(:\d+)?\//.test(u) || p === 'javascript:' || p === 'data:' })) {
    return json({ error: 'invalid_redirect_uri', error_description: 'Use https, or http only for localhost' }, 400, cors)
  }
  const client: Client = { client_id: `tgc_${randomId(24)}`, client_name: (parsed.data.client_name ?? '').trim().slice(0, 80) || 'AI agent', redirect_uris: uris }
  await env.MEDIA.put(`oauth/client/${client.client_id}`, JSON.stringify(client))
  return json({ ...client, token_endpoint_auth_method: 'none', grant_types: ['authorization_code'], response_types: ['code'], client_id_issued_at: Math.floor(Date.now() / 1000) }, 201, cors)
}

/** The agent's name as people know it, from what its app called itself. */
function agentName(client: Client) {
  const n = client.client_name
  for (const known of ['Claude Code', 'Claude', 'ChatGPT', 'Codex', 'Cursor', 'Gemini']) if (n.toLowerCase().includes(known.toLowerCase())) return known
  return n
}

async function authorize(req: Request, env: Env) {
  const params = req.method === 'POST' ? new URLSearchParams(await req.text()) : new URL(req.url).searchParams
  const clientId = params.get('client_id') ?? ''
  const redirectUri = params.get('redirect_uri') ?? ''
  const client = clientId ? await kv.get<Client>(env, `client/${clientId}`) : null
  // Without a known client and one of its own addresses there's nowhere safe to send an answer.
  if (!client) return errorPage('This connection request isn’t valid', 'Ask your agent to connect to Tour Guide again.')
  if (!client.redirect_uris.includes(redirectUri)) return errorPage('This connection request isn’t valid', 'The agent asked to be sent somewhere it didn’t register.')
  const back = (query: Record<string, string>) => {
    const url = new URL(redirectUri)
    for (const [k, v] of Object.entries(query)) url.searchParams.set(k, v)
    if (params.get('state')) url.searchParams.set('state', params.get('state')!)
    return Response.redirect(url.toString(), 302)
  }
  if (params.get('response_type') !== 'code') return back({ error: 'unsupported_response_type' })
  const challenge = params.get('code_challenge') ?? ''
  if (params.get('code_challenge_method') !== 'S256' || !/^[A-Za-z0-9_-]{43,128}$/.test(challenge)) {
    return back({ error: 'invalid_request', error_description: 'PKCE with S256 is required' })
  }
  const name = agentName(client)
  if (req.method === 'POST') {
    if (params.get('action') === 'cancel') return back({ error: 'access_denied' })
    const code = tidy(params.get('code') ?? '')
    const pairing = code.length === 6 ? await kv.get<Pairing>(env, `pair/${code}`) : null
    if (!pairing) return codePage(params, name, 'That code didn’t work. Check the one on your phone. Codes last 10 minutes.')
    await kv.delete(env, `pair/${code}`)
    const { secret } = await issueToken(env, pairing.userId, 'agent', name)
    await kv.put(env, `pairing/${pairing.id}`, { ...pairing, agent: name } satisfies Pairing, 600)
    const grant = randomId(40)
    await kv.put(env, `grant/${grant}`, { clientId, redirectUri, challenge, secret } satisfies Grant, 300)
    return back({ code: grant })
  }
  return codePage(params, name)
}

async function token(req: Request, env: Env) {
  const type = req.headers.get('content-type') ?? ''
  const text = await req.text()
  const params = type.includes('json') ? new URLSearchParams(Object.entries(JSON.parse(text || '{}')).map(([k, v]) => [k, String(v)])) : new URLSearchParams(text)
  const fail = (error: string, description: string) => json({ error, error_description: description }, 400, cors)
  if (params.get('grant_type') !== 'authorization_code') return fail('unsupported_grant_type', 'Only authorization_code is supported')
  const code = params.get('code') ?? ''
  const grant = code ? await kv.get<Grant>(env, `grant/${code}`) : null
  if (!grant) return fail('invalid_grant', 'The code is unknown or has expired')
  await kv.delete(env, `grant/${code}`) // once only, even if what follows fails
  if (params.get('client_id') && params.get('client_id') !== grant.clientId) return fail('invalid_grant', 'The code was issued to another client')
  if (params.get('redirect_uri') && params.get('redirect_uri') !== grant.redirectUri) return fail('invalid_grant', 'redirect_uri does not match')
  const verifier = params.get('code_verifier') ?? ''
  const digest = new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(verifier)))
  const challenge = btoa(String.fromCharCode(...digest)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '')
  if (!verifier || challenge !== grant.challenge) {
    // A stolen code is worthless without the verifier, and the key it would have unlocked goes too.
    await env.DB.prepare('DELETE FROM tokens WHERE hash=?').bind(await sha256(grant.secret)).run()
    return fail('invalid_grant', 'code_verifier does not match')
  }
  return json({ access_token: grant.secret, token_type: 'Bearer', scope: 'tours' }, 200, cors)
}

const FORM_CSS = `<style>
form{display:flex;flex-direction:column;gap:14px;margin-top:20px}
.code{font:700 32px ui-monospace,Menlo,monospace;letter-spacing:.14em;text-transform:uppercase;text-align:center;padding:14px;border-radius:16px;border:2px solid #c7c7cc;background:transparent;color:inherit;width:100%;box-sizing:border-box}
.code:focus{outline:none;border-color:#12a6f7}
button{font:600 17px system-ui,sans-serif;padding:15px;border-radius:999px;border:0;cursor:pointer}
.go{background:#0a74b0;color:#fff}.no{background:transparent;color:inherit;opacity:.7;padding:6px}
.error{color:#c0392b;font-weight:600}.steps{padding-left:20px;line-height:1.6}
</style>`

function codePage(params: URLSearchParams, agent: string, error = '') {
  const keep = ['response_type', 'client_id', 'redirect_uri', 'code_challenge', 'code_challenge_method', 'state', 'scope', 'resource']
    .filter(k => params.get(k) !== null).map(k => `<input type="hidden" name="${k}" value="${h(params.get(k)!)}">`).join('')
  const res = page(`Connect ${agent} · Tour Guide`, `<h1>Let ${h(agent)} make tours for you</h1>
<p>${h(agent)} will be able to create, edit and delete your tours. It can’t see your location or anything else on your phone.</p>
<ol class="steps"><li>Open Tour Guide on your iPhone.</li><li>Tap your account, then <strong>Connect an Agent</strong>.</li><li>Type the code it shows here.</li></ol>
<form method="post" action="/oauth/authorize">${keep}
${error ? `<p class="error" role="alert">${h(error)}</p>` : ''}
<label for="code" class="soft">Code from your phone</label>
<input id="code" class="code" name="code" required autocomplete="one-time-code" autocapitalize="characters" spellcheck="false" maxlength="9" placeholder="ABC 123" autofocus>
<button class="go" name="action" value="connect">Connect</button>
<button class="no" name="action" value="cancel" formnovalidate>Cancel</button>
</form>`, FORM_CSS)
  const headers = new Headers(res.headers)
  // Nobody else's page may frame this one and trick a click.
  headers.set('content-security-policy', `${headers.get('content-security-policy')}; frame-ancestors 'none'`)
  headers.set('x-frame-options', 'DENY')
  return new Response(res.body, { status: error ? 400 : 200, headers })
}

const errorPage = (title: string, text: string) => {
  const res = page(`${title} · Tour Guide`, `<h1>${h(title)}</h1><p>${h(text)}</p>`)
  return new Response(res.body, { status: 400, headers: res.headers })
}

