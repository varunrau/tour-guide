import { APPLE_CUT, PARTNER_SHARE, sellingOn } from './appstore'
import type { AppleTransaction } from './apple'
import { payoutsReady, stripe } from './stripe'
import { type Env, randomId } from './util'

/** How long a sale waits before it's paid out: Apple pays about a month after the month ends, and refunds come in meanwhile. */
export const HOLD_DAYS = 45
/** Smaller amounts wait for the next month, so fees don't eat them. */
export const MIN_PAYOUT_CENTS = 2500

/**
 * Records a purchase the App Store signed, once. The partner's share is fixed now: the price, less Apple's cut,
 * times their share. Only sales in US dollars earn a share; the tours are sold only in the United States.
 */
export async function recordSale(env: Env, t: AppleTransaction) {
  const tour = await env.DB.prepare('SELECT id,partner_id FROM tours WHERE product_id=?').bind(t.productId).first<{ id: string; partner_id: string | null }>()
  if (!tour) return null
  const share = t.currency === 'USD' && t.price && tour.partner_id ? Math.floor(t.price / 10 * (1 - APPLE_CUT) * PARTNER_SHARE) : 0
  await env.DB.prepare(`INSERT OR IGNORE INTO sales (transaction_id,tour_id,partner_id,product_id,price_millis,currency,environment,purchased_at,partner_cents)
    VALUES (?,?,?,?,?,?,?,?,?)`).bind(t.transactionId, tour.id, tour.partner_id, t.productId, t.price ?? 0, t.currency ?? '', t.environment, t.purchaseDate, share).run()
  if (t.revocationDate) await recordRefund(env, t)
  return tour.id
}

export async function recordRefund(env: Env, t: AppleTransaction) {
  await env.DB.prepare('UPDATE sales SET refunded_at=? WHERE transaction_id=? AND refunded_at IS NULL').bind(t.revocationDate ?? Date.now(), t.transactionId).run()
}

/**
 * What each partner is owed now: sales old enough to be paid, less refunds of sales already paid.
 * Test purchases from TestFlight and Xcode never count.
 */
async function owed(env: Env, before: number) {
  const { results } = await env.DB.prepare(`SELECT s.partner_id AS user_id, u.stripe_account_id AS account,
      SUM(CASE WHEN s.payout_id IS NULL AND s.refunded_at IS NULL AND s.purchased_at < ?1 THEN s.partner_cents ELSE 0 END)
      - SUM(CASE WHEN s.payout_id IS NOT NULL AND s.refunded_at IS NOT NULL AND s.clawback_payout_id IS NULL THEN s.partner_cents ELSE 0 END) AS cents
    FROM sales s JOIN users u ON u.id=s.partner_id WHERE s.environment='Production' GROUP BY s.partner_id`).bind(before).all<{ user_id: string; account: string | null; cents: number }>()
  return results
}

/** Sends every partner what they're owed, through Stripe. Runs once a month. */
export async function payOut(env: Env, now = Date.now()) {
  const before = now - HOLD_DAYS * 86_400_000
  const paid = []
  for (const p of await owed(env, before)) {
    if (p.cents < MIN_PAYOUT_CENTS || !await payoutsReady(env, p.account)) continue
    const id = randomId()
    // Claim the sales first, so a second run can't pay them again; the transfer's idempotency key covers a retry of this one.
    await env.DB.batch([
      env.DB.prepare(`UPDATE sales SET payout_id=?1 WHERE partner_id=?2 AND environment='Production' AND payout_id IS NULL AND refunded_at IS NULL AND purchased_at < ?3`).bind(id, p.user_id, before),
      env.DB.prepare(`UPDATE sales SET clawback_payout_id=?1 WHERE partner_id=?2 AND environment='Production' AND payout_id IS NOT NULL AND payout_id<>?1 AND refunded_at IS NOT NULL AND clawback_payout_id IS NULL`).bind(id, p.user_id),
      env.DB.prepare('INSERT INTO payouts (id,user_id,amount_cents,created_at) VALUES (?,?,?,?)').bind(id, p.user_id, p.cents, now),
    ])
    const transfer = await stripe(env, 'POST', '/v1/transfers', { amount: p.cents, currency: 'usd', destination: p.account!, 'metadata[payout_id]': id }, `payout-${id}`)
    await env.DB.prepare('UPDATE payouts SET stripe_transfer_id=? WHERE id=?').bind(transfer.id, id).run()
    paid.push({ user_id: p.user_id, cents: p.cents })
  }
  return paid
}

/** Counts an opening of a tour by someone other than the people who make it. */
export const countOpen = (env: Env, tourId: string) => env.DB.prepare(`INSERT INTO tour_opens (tour_id,day,opens) VALUES (?,?,1)
  ON CONFLICT (tour_id,day) DO UPDATE SET opens=opens+1`).bind(tourId, new Date().toISOString().slice(0, 10)).run()

/** Everything a partner sees about their tours and their money. */
export async function partnerSummary(env: Env, userId: string) {
  const since = new Date(Date.now() - 29 * 86_400_000).toISOString().slice(0, 10)
  const [tours, opens, sales, user, payouts] = await env.DB.batch<any>([
    env.DB.prepare(`SELECT id,title,place,price_cents,product_id FROM tours WHERE partner_id=?1 OR (owner_id=?1 AND price_cents IS NOT NULL) ORDER BY title`).bind(userId),
    env.DB.prepare(`SELECT o.tour_id,o.day,o.opens FROM tour_opens o JOIN tours t ON t.id=o.tour_id WHERE (t.partner_id=?1 OR t.owner_id=?1) AND o.day>=?2 ORDER BY o.day`).bind(userId, since),
    env.DB.prepare(`SELECT s.tour_id, s.environment='Production' AS real, s.refunded_at IS NOT NULL AS refunded, s.payout_id IS NOT NULL AS paid, s.partner_cents, s.purchased_at
      FROM sales s JOIN tours t ON t.id=s.tour_id WHERE t.partner_id=?1 OR t.owner_id=?1 ORDER BY s.purchased_at`).bind(userId),
    env.DB.prepare('SELECT stripe_account_id FROM users WHERE id=?').bind(userId),
    env.DB.prepare('SELECT amount_cents,created_at FROM payouts WHERE user_id=? ORDER BY created_at DESC LIMIT 24').bind(userId),
  ])
  const account = user.results[0]?.stripe_account_id ?? null
  const mine = sales.results.filter((s: any) => s.real)
  return {
    selling: sellingOn(env),
    payouts_ready: await payoutsReady(env, account).catch(() => false),
    payouts_started: !!account,
    earned_cents: mine.filter((s: any) => !s.refunded).reduce((n: number, s: any) => n + s.partner_cents, 0),
    paid_cents: payouts.results.reduce((n: number, p: any) => n + p.amount_cents, 0),
    payouts: payouts.results,
    tours: tours.results.map((t: any) => ({
      id: t.id, title: t.title, place: t.place, price_cents: t.price_cents, for_sale: !!(t.price_cents && t.product_id),
      opens: opens.results.filter((o: any) => o.tour_id === t.id).map((o: any) => ({ day: o.day, count: o.opens })),
      sales: mine.filter((s: any) => s.tour_id === t.id && !s.refunded).length,
      test_sales: sales.results.filter((s: any) => s.tour_id === t.id && !s.real).length,
      earned_cents: mine.filter((s: any) => s.tour_id === t.id && !s.refunded).reduce((n: number, s: any) => n + s.partner_cents, 0),
      sales_by_day: Object.entries(mine.filter((s: any) => s.tour_id === t.id && !s.refunded && s.purchased_at >= Date.parse(since))
        .reduce((m: Record<string, number>, s: any) => { const d = new Date(s.purchased_at).toISOString().slice(0, 10); m[d] = (m[d] ?? 0) + 1; return m }, {}))
        .map(([day, count]) => ({ day, count })),
    })),
  }
}
