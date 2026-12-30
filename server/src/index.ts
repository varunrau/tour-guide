import { z } from 'zod'
import { authenticate, bearer, issueToken, signInWithApple } from './auth'
import { mcp } from './mcp'
import { oauth, pairingStatus, resourceMetadata, startPairing } from './oauth'
import { receiveUpload, serveMedia } from './media'
import { claimInvite, findInvite, loadTour, ops, runOp } from './ops'
import { verifyApple, verifyTransaction } from './apple'
import { claimPage, docs, homePage, openapi, payoutsPage, privacyPage, stopPage, tourPage } from './pages'
import { countOpen, partnerSummary, payOut, recordRefund, recordSale } from './sales'
import { onboardingLink } from './stripe'
import { ticketImage } from './ticket'
import { type Env, HttpError, json } from './util'

const routes = ops.map(o => ({ o, re: new RegExp(`^${o.path.replace(/\{(\w+)\}/g, '(?<$1>[^/]+)')}$`) }))

async function body<T extends z.ZodType>(req: Request, schema: T): Promise<z.infer<T>> {
  const parsed = schema.safeParse(await req.json().catch(() => null))
  if (!parsed.success) throw new HttpError(400, 'Invalid request body')
  return parsed.data
}

async function route(req: Request, env: Env, exec?: ExecutionContext): Promise<Response> {
  const path = new URL(req.url).pathname.replace(/(.)\/$/, '$1')
  const get = req.method === 'GET' || req.method === 'HEAD'
  let m: RegExpMatchArray | null

  // ---- public ----
  const signIn = await oauth(req, env, path)
  if (signIn) return signIn
  if (get) {
    if (path === '/') return homePage()
    if (path === '/privacy') return privacyPage()
    if (path === '/docs' || path === '/llms.txt') return docs(env)
    if (path === '/openapi.json') return json(openapi(env))
    if (path === '/.well-known/apple-app-site-association') {
      return json({ applinks: { details: [{ appIDs: [`${env.APPLE_TEAM_ID}.${env.APPLE_BUNDLE_ID}`], components: [{ '/': '/t/*' }, { '/': '/t/*/*' }, { '/': '/claim/*' }] }] } })
    }
    if ((m = path.match(/^\/t\/(\w+)$/))) return tourPage(env, m[1], new URL(req.url).searchParams.get('lang'))
    if ((m = path.match(/^\/t\/(\w+)\/ticket\.svg$/))) {
      const t = await loadTour(env, m[1])
      if (!t.stops.length) throw new HttpError(404, 'This tour has no stops yet')
      return ticketImage(env, t.id, t.accent_color, t.stops)
    }
    if ((m = path.match(/^\/claim\/(\w+)$/))) return claimPage(env, m[1])
    if (path === '/payouts/done') return payoutsPage(true)
    if (path === '/payouts/again') return payoutsPage(false)
    if ((m = path.match(/^\/t\/(\w+)\/(\w+)$/))) return stopPage(env, m[1], m[2], new URL(req.url).searchParams.get('lang'))
    if ((m = path.match(/^\/media\/(\w+)$/))) return serveMedia(env, m[1], req)
  }
  // App Store Server Notifications: sales and refunds, signed by Apple.
  if (req.method === 'POST' && path === '/apple/notifications') {
    const { signedPayload } = await body(req, z.object({ signedPayload: z.string().max(50_000) }))
    const note = await verifyApple<{ notificationType: string; data?: { bundleId?: string; signedTransactionInfo?: string } }>(env, signedPayload)
    const info = note.data?.signedTransactionInfo
    if (note.data?.bundleId === env.APPLE_BUNDLE_ID && info) {
      const t = await verifyTransaction(env, info)
      if (note.notificationType === 'ONE_TIME_CHARGE') await recordSale(env, t)
      if (note.notificationType === 'REFUND' || note.notificationType === 'REVOKE') {
        await recordSale(env, t)
        await recordRefund(env, { ...t, revocationDate: t.revocationDate ?? Date.now() })
      }
    }
    return json({ received: true })
  }
  if (req.method === 'PUT' && (m = path.match(/^\/v1\/uploads\/(\w+)$/))) return json(await receiveUpload(env, m[1], req))
  if (req.method === 'POST' && path === '/v1/auth/apple') {
    return json(await signInWithApple(env, await body(req, z.object({ identity_token: z.string(), nonce: z.string().min(16), name: z.string().max(200).optional() }))))
  }

  const keyInPath = path.match(/^\/mcp\/(tg_agent_\w+)$/)?.[1]
  const who = await authenticate(env, keyInPath ?? bearer(req))

  // What an invitation offers, so the app can ask before accepting it.
  if (get && (m = path.match(/^\/v1\/invites\/(\w+)$/))) {
    const invite = await findInvite(env, m[1])
    if (!invite) throw new HttpError(404, 'This invitation isn’t valid. Ask for a new link.')
    return json({ tour_id: invite.tour_id, title: invite.title, place: invite.place, accepted: !!invite.claimed_by })
  }
  // Anyone with the link can open a tour, signed in or not.
  if (get && (m = path.match(/^\/v1\/tours\/(\w+)$/))) {
    const purchases = (req.headers.get('x-purchases') ?? '').split(',').map(x => x.trim()).filter(Boolean)
    const tour = await loadTour(env, m[1], who?.userId, purchases)
    if (!tour.is_editor && req.method === 'GET') exec?.waitUntil(countOpen(env, m[1]).then(() => {}))
    return json(tour)
  }
  // A purchase made in the app, sent straight after it's made so the sale counts at once. Apple's notifications are the backup.
  if (req.method === 'POST' && path === '/v1/purchases') {
    const { transaction } = await body(req, z.object({ transaction: z.string().max(20_000) }))
    const tourId = await recordSale(env, await verifyTransaction(env, transaction))
    if (!tourId) throw new HttpError(404, 'No tour is sold with that product')
    return json({ tour_id: tourId })
  }

  if (!who) throw new HttpError(401, 'Missing or invalid key')
  const ctx = { env, userId: who.userId }

  // ---- agents and the app ----
  if (path === '/mcp' || keyInPath) return mcp(req, ctx)
  for (const { o, re } of routes) {
    const match = o.method === req.method && path.match(re)
    if (!match) continue
    const text = get ? '' : await req.text()
    let input: any = {}
    if (text) try { input = JSON.parse(text) } catch { throw new HttpError(400, 'The body is not valid JSON') }
    if (typeof input !== 'object' || input === null || Array.isArray(input)) throw new HttpError(400, 'The body must be a JSON object')
    return json(await runOp(o, ctx, { ...input, ...match.groups }))
  }

  // ---- the app only: an agent key can't manage the account or make more keys ----
  if (who.kind !== 'session') throw new HttpError(404, 'Not found')
  if (path === '/v1/me') {
    if (get) return json(await env.DB.prepare('SELECT id,name FROM users WHERE id=?').bind(who.userId).first())
    if (req.method === 'DELETE') {
      const { results } = await env.DB.prepare('SELECT m.id FROM media m JOIN tours t ON t.id=m.tour_id WHERE t.owner_id=?').bind(who.userId).all<{ id: string }>()
      await env.DB.prepare('DELETE FROM users WHERE id=?').bind(who.userId).run()
      await Promise.all(results.map(x => env.MEDIA.delete(`media/${x.id}`)))
      return json({ deleted: true })
    }
  }
  if (path === '/v1/session' && req.method === 'DELETE') {
    await env.DB.prepare('DELETE FROM tokens WHERE hash=?').bind(who.hash).run()
    return json({ deleted: true })
  }
  if (path === '/v1/agent-keys') {
    if (get) {
      const { results } = await env.DB.prepare("SELECT id,label,created_at,last_used_at FROM tokens WHERE user_id=? AND kind='agent' ORDER BY created_at DESC").bind(who.userId).all()
      return json({ keys: results })
    }
    if (req.method === 'POST') {
      const { label } = await body(req, z.object({ label: z.string().min(1).max(80) }))
      const { id, secret } = await issueToken(env, who.userId, 'agent', label)
      return json({ id, label, key: secret })
    }
  }
  // Connecting an agent: a code for the phone to show, and whether an agent has used it yet.
  if (req.method === 'POST' && path === '/v1/connect') return json(await startPairing(env, who.userId))
  if (get && (m = path.match(/^\/v1\/connect\/(\w+)$/))) return json(await pairingStatus(env, who.userId, m[1]))
  if (req.method === 'DELETE' && (m = path.match(/^\/v1\/agent-keys\/(\w+)$/))) {
    await env.DB.prepare("DELETE FROM tokens WHERE id=? AND user_id=? AND kind='agent'").bind(m[1], who.userId).run()
    return json({ deleted: true })
  }
  if (path === '/v1/partner' && req.method === 'GET') return json(await partnerSummary(env, who.userId))
  if (path === '/v1/partner/payouts' && req.method === 'POST') return json({ url: await onboardingLink(env, who.userId) })
  if (req.method === 'POST' && (m = path.match(/^\/v1\/invites\/(\w+)$/))) return json(await claimInvite(env, who.userId, m[1]))
  if ((m = path.match(/^\/v1\/saved\/(\w+)$/))) {
    if (req.method === 'PUT') {
      await loadTour(env, m[1])
      await env.DB.prepare('INSERT OR IGNORE INTO saves (user_id,tour_id,created_at) VALUES (?,?,?)').bind(who.userId, m[1], Date.now()).run()
      return json({ saved: true })
    }
    if (req.method === 'DELETE') {
      await env.DB.prepare('DELETE FROM saves WHERE user_id=? AND tour_id=?').bind(who.userId, m[1]).run()
      return json({ saved: false })
    }
  }
  throw new HttpError(404, 'Not found')
}

export default {
  async fetch(req, env, ctx) {
    try {
      return await route(req, env, ctx)
    } catch (e) {
      if (e instanceof HttpError) {
        // An agent that isn't connected yet learns from this where to sign in.
        return json({ error: e.message }, e.status, e.status === 401 ? { 'www-authenticate': `Bearer resource_metadata="${resourceMetadata(env)}"` } : {})
      }
      console.error(e)
      return json({ error: 'Something went wrong' }, 500)
    }
  },
  // Once a month: pay partners their share of sales.
  async scheduled(_event, env, ctx) {
    ctx.waitUntil(payOut(env).then(paid => console.log('Paid out', JSON.stringify(paid))))
  },
} satisfies ExportedHandler<Env>
