import { type Env, HttpError } from './util'

/** Stripe's form encoding, with nested keys like capabilities[transfers][requested]. */
const form = (params: Record<string, string | number | boolean>) =>
  new URLSearchParams(Object.entries(params).map(([k, v]) => [k, String(v)])).toString()

/** One Stripe API call, as the platform. */
export async function stripe(env: Env, method: string, path: string, params?: Record<string, string | number | boolean>, idempotencyKey?: string): Promise<any> {
  if (!env.STRIPE_SECRET_KEY) throw new HttpError(503, 'Payouts aren’t set up yet')
  const res = await fetch(`https://api.stripe.com${path}`, {
    method,
    headers: { authorization: `Bearer ${env.STRIPE_SECRET_KEY}`, 'content-type': 'application/x-www-form-urlencoded',
      ...(idempotencyKey ? { 'idempotency-key': idempotencyKey } : {}) },
    body: params ? form(params) : undefined,
  })
  const data: any = await res.json()
  if (!res.ok) {
    console.error('Stripe', method, path, res.status, JSON.stringify(data).slice(0, 2000))
    throw new HttpError(502, data?.error?.message ?? `Stripe didn’t accept that (${res.status})`)
  }
  return data
}

/** A link to Stripe's own pages, where a partner gives the details needed to be paid: identity, bank and tax. */
export async function onboardingLink(env: Env, userId: string) {
  let account = (await env.DB.prepare('SELECT stripe_account_id AS id FROM users WHERE id=?').bind(userId).first<{ id: string | null }>())?.id
  if (!account) {
    account = (await stripe(env, 'POST', '/v1/accounts', {
      type: 'express', country: 'US', 'capabilities[transfers][requested]': true, 'metadata[user_id]': userId,
    }, `account-${userId}`)).id as string
    await env.DB.prepare('UPDATE users SET stripe_account_id=? WHERE id=?').bind(account, userId).run()
  }
  const link = await stripe(env, 'POST', '/v1/account_links', {
    account, type: 'account_onboarding', refresh_url: `${env.ORIGIN}/payouts/again`, return_url: `${env.ORIGIN}/payouts/done`,
  })
  return link.url as string
}

/** Whether Stripe can send this partner money yet. */
export async function payoutsReady(env: Env, account: string | null) {
  if (!account || !env.STRIPE_SECRET_KEY) return false
  return !!(await stripe(env, 'GET', `/v1/accounts/${account}`)).payouts_enabled
}
