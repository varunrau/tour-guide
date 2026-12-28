export interface Env {
  DB: D1Database
  MEDIA: KVNamespace
  ORIGIN: string
  APPLE_BUNDLE_ID: string
  APPLE_TEAM_ID: string
  /** "on" to let tours be sold. Off for now: every tour is free. */
  SELLING?: string
  /** The Tour Guide GPT's link, once it's made, so the app can open it. */
  CHATGPT_GPT?: string
  /** Only tests set this, to sign purchases with a root of their own. */
  APPLE_ROOT_CA?: string
  ASC_KEY_ID?: string
  ASC_ISSUER_ID?: string
  ASC_PRIVATE_KEY?: string
  ASC_APP_ID?: string
  STRIPE_SECRET_KEY?: string
}

export interface Ctx {
  env: Env
  userId: string
}

export class HttpError extends Error {
  constructor(public status: number, message: string) { super(message) }
}

const ALPHABET = 'abcdefghijkmnopqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789'

export function randomId(length = 14): string {
  let out = ''
  while (out.length < length) {
    for (const b of crypto.getRandomValues(new Uint8Array(length * 2))) {
      // Reject the uneven tail so every character is equally likely.
      if (b < 256 - (256 % ALPHABET.length) && out.length < length) out += ALPHABET[b % ALPHABET.length]
    }
  }
  return out
}

export async function sha256(text: string): Promise<string> {
  const d = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(text))
  return [...new Uint8Array(d)].map(b => b.toString(16).padStart(2, '0')).join('')
}

export const json = (data: unknown, status = 200, headers: Record<string, string> = {}) =>
  new Response(JSON.stringify(data), {
    status, headers: { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store', ...headers },
  })

export const escapeHtml = (s: string) =>
  s.replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]!)

/** Marks a tour as changed, along with every tour it sits inside, so downloads of any of them offer an update. */
export const touch = (env: Env, tourId: string) => env.DB.prepare(`
  WITH RECURSIVE around(id) AS (SELECT ?2 UNION SELECT s.tour_id FROM stops s JOIN around ON s.detail_tour_id=around.id)
  UPDATE tours SET revision=revision+1, updated_at=?1 WHERE id IN (SELECT id FROM around)`).bind(Date.now(), tourId)

/** Words as the app counts them: split at white space, after links are reduced to their visible text. */
export const wordCount = (text: string) => text.replace(/\[([^\]]+)\]\([^)]+\)/g, '$1').split(/\s+/).filter(Boolean).length
