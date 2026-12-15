import { createRemoteJWKSet, jwtVerify, type JWTVerifyGetKey } from 'jose'
import { type Env, HttpError, randomId, sha256 } from './util'

const appleKeys = createRemoteJWKSet(new URL('https://appleid.apple.com/auth/keys'))

export async function issueToken(env: Env, userId: string, kind: 'session' | 'agent', label = '') {
  const secret = `${kind === 'agent' ? 'tg_agent_' : 'tg_session_'}${randomId(40)}`
  const id = randomId()
  await env.DB.prepare('INSERT INTO tokens (hash,id,user_id,kind,label,created_at) VALUES (?,?,?,?,?,?)')
    .bind(await sha256(secret), id, userId, kind, label, Date.now()).run()
  return { id, secret }
}

/** Verifies the identity token from Sign in with Apple, then finds or creates the account. */
export async function signInWithApple(
  env: Env, input: { identity_token: string; nonce: string; name?: string }, keys: JWTVerifyGetKey = appleKeys,
) {
  let sub: string
  try {
    const { payload } = await jwtVerify(input.identity_token, keys, {
      issuer: 'https://appleid.apple.com', audience: env.APPLE_BUNDLE_ID,
    })
    // The app sends the raw nonce; Apple signed its hash. This ties the token to this one attempt.
    if (!payload.sub || payload.nonce !== await sha256(input.nonce)) throw new Error('nonce mismatch')
    sub = payload.sub
  } catch {
    throw new HttpError(401, 'Apple sign-in could not be verified')
  }
  // Apple only sends the name the first time, so never overwrite a stored name with nothing.
  const user = await env.DB.prepare(
    `INSERT INTO users (id,apple_sub,name,created_at) VALUES (?,?,?,?)
     ON CONFLICT(apple_sub) DO UPDATE SET name = COALESCE(excluded.name, users.name) RETURNING id, name`)
    .bind(randomId(), sub, input.name?.trim() || null, Date.now()).first<{ id: string; name: string | null }>()
  const { secret } = await issueToken(env, user!.id, 'session')
  return { token: secret, user: user! }
}

export async function authenticate(env: Env, secret: string | null) {
  if (!secret) return null
  const row = await env.DB.prepare('SELECT hash,id,user_id,kind,last_used_at FROM tokens WHERE hash = ?')
    .bind(await sha256(secret)).first<{ hash: string; id: string; user_id: string; kind: string; last_used_at: number | null }>()
  if (!row) return null
  if (Date.now() - (row.last_used_at ?? 0) > 60_000) {
    await env.DB.prepare('UPDATE tokens SET last_used_at = ? WHERE hash = ?').bind(Date.now(), row.hash).run()
  }
  return { userId: row.user_id, kind: row.kind, hash: row.hash }
}

export const bearer = (req: Request) =>
  req.headers.get('authorization')?.match(/^Bearer\s+(\S+)$/i)?.[1] ?? null
