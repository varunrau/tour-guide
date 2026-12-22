import { SignJWT, importPKCS8 } from 'jose'
import { type Env, HttpError } from './util'

/** The prices a tour can be sold at, in US cents. The lowest keeps a sale worth making after Apple's cut. */
export const PRICES = [499, 599, 699, 799, 999, 1299, 1499, 1999, 2499, 2999]
/** Apple's cut under the Small Business Program, and the partner's share of what's left. */
export const APPLE_CUT = 0.15
export const PARTNER_SHARE = 0.75

/** Whether tours may be sold at all. While it's off, every tour is free. */
export const sellingOn = (env: Env) => env.SELLING === 'on'

export const sellingSetUp = (env: Env) => !!(env.ASC_KEY_ID && env.ASC_ISSUER_ID && env.ASC_PRIVATE_KEY && env.ASC_APP_ID)

async function token(env: Env) {
  const key = await importPKCS8(env.ASC_PRIVATE_KEY!.replace(/\\n/g, '\n'), 'ES256')
  return new SignJWT({}).setProtectedHeader({ alg: 'ES256', kid: env.ASC_KEY_ID!, typ: 'JWT' })
    .setIssuer(env.ASC_ISSUER_ID!).setAudience('appstoreconnect-v1').setIssuedAt().setExpirationTime('15m').sign(key)
}

/** One App Store Connect API call. */
async function asc(env: Env, method: string, path: string, body?: unknown): Promise<any> {
  const res = await fetch(`https://api.appstoreconnect.apple.com${path}`, {
    method, headers: { authorization: `Bearer ${await token(env)}`, 'content-type': 'application/json' },
    body: body === undefined ? undefined : JSON.stringify(body),
  })
  const text = await res.text()
  if (!res.ok) {
    console.error('App Store Connect', method, path, res.status, text.slice(0, 2000))
    throw new HttpError(502, `The App Store didn’t accept that (${res.status}). Try again later.`)
  }
  return text ? JSON.parse(text) : {}
}

const clip = (s: string, n: number) => s.length <= n ? s : s.slice(0, n - 1).trimEnd() + '…'

/**
 * Makes or updates the App Store product that sells a tour: a one-time purchase, sold in the United States
 * at the price given. Returns the product's App Store Connect id.
 */
export async function putProduct(env: Env, tour: { id: string; title: string; place: string; asc_product_id: string | null }, productId: string, cents: number) {
  let id = tour.asc_product_id
  if (!id) {
    const made = await asc(env, 'POST', '/v2/inAppPurchases', { data: {
      type: 'inAppPurchases',
      attributes: { name: clip(`${tour.title} (${tour.id})`, 64), productId, inAppPurchaseType: 'NON_CONSUMABLE', familySharable: false,
        reviewNote: `Unlocks every stop of the audio tour "${tour.title}". The first stop is free to try. ${env.ORIGIN}/t/${tour.id}` },
      relationships: { app: { data: { type: 'apps', id: env.ASC_APP_ID } } },
    } })
    id = made.data.id as string
    await asc(env, 'POST', '/v1/inAppPurchaseLocalizations', { data: {
      type: 'inAppPurchaseLocalizations',
      attributes: { locale: 'en-US', name: clip(tour.title, 30), description: clip(tour.place ? `Audio tour of ${tour.place}` : 'The full audio tour', 45) },
      relationships: { inAppPurchaseV2: { data: { type: 'inAppPurchases', id } } },
    } })
    await addReviewScreenshot(env, id)
    await asc(env, 'POST', '/v1/inAppPurchaseAvailabilities', { data: {
      type: 'inAppPurchaseAvailabilities', attributes: { availableInNewTerritories: false },
      relationships: { inAppPurchase: { data: { type: 'inAppPurchases', id } }, availableTerritories: { data: [{ type: 'territories', id: 'USA' }] } },
    } })
  }
  const want = (cents / 100).toFixed(2)
  let point: string | undefined
  for (let next: string | undefined = `/v2/inAppPurchases/${id}/pricePoints?filter[territory]=USA&limit=200`; next && !point;) {
    const page = await asc(env, 'GET', next)
    point = page.data.find((p: any) => p.attributes.customerPrice === want)?.id
    next = page.links?.next?.replace('https://api.appstoreconnect.apple.com', '')
  }
  if (!point) throw new HttpError(502, `The App Store has no price of $${want}`)
  await asc(env, 'POST', '/v1/inAppPurchasePriceSchedules', {
    data: { type: 'inAppPurchasePriceSchedules', relationships: {
      inAppPurchase: { data: { type: 'inAppPurchases', id } },
      baseTerritory: { data: { type: 'territories', id: 'USA' } },
      manualPrices: { data: [{ type: 'inAppPurchasePrices', id: '${price}' }] },
    } },
    included: [{ type: 'inAppPurchasePrices', id: '${price}', attributes: { startDate: null },
      relationships: { inAppPurchasePricePoint: { data: { type: 'inAppPurchasePricePoints', id: point } } } }],
  })
  return id
}

/** App Review wants a picture of where the purchase is made. The same one serves every tour. */
export async function addReviewScreenshot(env: Env, id: string) {
  const png = new Uint8Array(await (await fetch(`${env.ORIGIN}/iap-review.png`)).arrayBuffer())
  const made = await asc(env, 'POST', '/v1/inAppPurchaseAppStoreReviewScreenshots', { data: {
    type: 'inAppPurchaseAppStoreReviewScreenshots', attributes: { fileName: 'buy-a-tour.png', fileSize: png.length },
    relationships: { inAppPurchaseV2: { data: { type: 'inAppPurchases', id } } },
  } })
  for (const part of made.data.attributes.uploadOperations) {
    const res = await fetch(part.url, { method: part.method, body: png.slice(part.offset, part.offset + part.length),
      headers: Object.fromEntries(part.requestHeaders.map((h: any) => [h.name, h.value])) })
    if (!res.ok) throw new HttpError(502, `The App Store didn’t take the review picture (${res.status})`)
  }
  const md5 = [...new Uint8Array(await crypto.subtle.digest('MD5', png))].map(b => b.toString(16).padStart(2, '0')).join('')
  await asc(env, 'PATCH', `/v1/inAppPurchaseAppStoreReviewScreenshots/${made.data.id}`, { data: {
    type: 'inAppPurchaseAppStoreReviewScreenshots', id: made.data.id, attributes: { uploaded: true, sourceFileChecksum: md5 },
  } })
}
