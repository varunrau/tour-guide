import { z } from 'zod'
import { decodeBase64, fetchRemote, storeMedia } from './media'
import { verifyTransaction } from './apple'
import { PRICES, putProduct, sellingOn, sellingSetUp } from './appstore'
import { type Ctx, type Env, HttpError, randomId, sha256, touch, wordCount } from './util'

// Every operation is defined once here and exposed as both a REST route and an MCP tool.

const MAX_STOPS = 200

const id = (what: string) => z.string().min(1).max(40).describe(`${what} id`)
const lat = z.number().min(-90).max(90).describe('Latitude in decimal degrees (WGS 84)')
const lng = z.number().min(-180).max(180).describe('Longitude in decimal degrees (WGS 84)')
const caption = z.string().max(500).optional().describe('What the image shows, or the title of a voice note. No credits, licences or links, and never "AI-generated".')
const credit = z.string().max(500).optional().describe('Leave out, unless the photo\'s licence requires a name. Then just the name and licence, e.g. "Jane Doe, CC BY-SA 4.0". Never for generated images.')
const kind = z.enum(['image', 'audio']).describe('"audio" is a voice note')

const annotation = z.strictObject({
  x: z.number().min(0).max(1), y: z.number().min(0).max(1), radius: z.number().min(0.01).max(0.5).optional(),
  label: z.string().min(1).max(80), text: z.string().max(500).optional(),
})
const afterParagraph = z.int().min(1).max(200).nullable().optional().describe("For a stop's photo: show it in the middle of the stop's text, after this paragraph (counting from 1), where the text talks about what it shows. Leave out, or send null, to show it after the first paragraph.")
const annotations = z.array(annotation).max(12).optional().describe('Numbered points on an image. x and y run from 0 to 1, from the top left corner of the whole image. radius (a fraction of the image width) draws a ring around something larger. label is a few words; text is an optional sentence shown when the point is tapped. Look at the image to place them; never guess.')
const photoLayout = z.enum(['carousel', 'feature', 'grid', 'stack', 'compare']).optional().describe('How the stop shows photos placed at the same spot in its text, in order. carousel: swipe sideways (default). feature: the first one large, the rest small below. grid: a collage. stack: full width and uncropped, one under another. compare: a slider between the first two, such as then and now, taken from the same viewpoint.')

const wordTimes = z.array(z.number().min(0).max(36000)).max(10000).optional().describe("For a voice note that reads the stop's text aloud word for word: the second at which each word starts, so the app can highlight the words as they are spoken. One number for each word of the text, in order, where words are separated by spaces or line breaks and a Markdown link counts as its visible words only. Get them from an aligner or a transcriber with word timestamps. Leave out if you can't: the app then estimates them from the recording.")

const accentColor = z.string().regex(/^(#[0-9a-fA-F]{6})?$/, 'must look like #B5472F').optional().describe('Colour for buttons, numbers and highlights, as #RRGGBB. Pick the ticket color, from those listed in the instructions, that best suits the place. It is darkened or lightened where needed to stay readable. Send an empty string for the default green.')

/** Visitors' phones open these, so they must be public web pages. */
const isPublicPage = (s: string) => {
  const u = URL.parse(s)
  return u?.protocol === 'https:' && !u.username && !u.port && /\.[a-z][a-z0-9-]*$/i.test(u.hostname) && !/\.(local|internal|localhost|home\.arpa)$/i.test(u.hostname)
}
const sources = z.array(z.strictObject({
  title: z.string().min(1).max(200), url: z.string().max(2000).refine(isPublicPage, 'must be a public https address'), notes: z.string().max(4000).optional(),
})).max(20).optional().describe("Web pages the facts come from. title names the page and its publisher. notes holds facts from the page in your own words that a curious visitor might ask about and the text leaves out: names, dates, sizes, costs, materials, how something was made. Write short, complete sentences. Only list pages you have read, and prefer ones that open without a login. Replaces the whole list; send [] to remove it.")

const tips = z.array(z.strictObject({
  title: z.string().min(1).max(80), text: z.string().min(1).max(1500),
})).max(12).optional().describe('Advice for the visitor before they set off, shown as "Before you go": what to wear or bring, the best time to go, tickets and opening hours, getting there, toilets, safety, local customs. title is a few words, such as "What to wear"; text is one to three sentences. Replaces the whole list; send [] to remove it.')
const mapX = z.number().min(0).max(1).optional().describe("Where the stop is on the tour's map image, from 0 at the left edge to 1 at the right. Send with map_y. Open the image to place it; never guess.")
const mapY = z.number().min(0).max(1).optional().describe("Where the stop is on the tour's map image, from 0 at the top to 1 at the bottom. Send with map_x.")
const mapMediaId = z.string().max(40).optional().describe("An image of the tour's own map, such as a floor plan or site plan, used instead of the street map. Add it to the tour without a stop_id first, then give each stop map_x and map_y. It isn't shown among the photos. Send an empty string to go back to the street map.")

/** A stop's place on the map image needs both numbers. */
function checkMapPoint(s: { map_x?: number; map_y?: number }) {
  if ((s.map_x === undefined) !== (s.map_y === undefined)) throw new HttpError(400, 'Send map_x and map_y together')
}

const languageCode = z.string().regex(/^[a-z]{2,3}(-[A-Za-z0-9]{2,8})*$/, 'must be a language code such as "es" or "pt-BR"')
const tourLanguage = languageCode.or(z.literal('')).optional().describe('The language the tour is written in, as a code such as "en" or "es".')
const voiceLanguage = languageCode.optional().describe("For a voice note in one of the tour's translations: that translation's language code. Leave out for the tour's own language.")

const stopFields = {
  title: z.string().min(1).max(200),
  text: z.string().max(20000).optional().describe('What to tell the visitor here. Markdown bold, italics and links work; separate paragraphs with blank lines. The app narrates this in English if the stop has no voice note, so write it to be spoken.'),
  directions: z.string().max(2000).optional().describe('How to get here from the previous stop'),
  photo_layout: photoLayout,
  detail_tour_id: z.string().max(40).optional().describe('Id of another tour that goes into this stop in detail, which the visitor can take or skip: the rooms of a building, or the parts of one painting. Send an empty string to remove it.'),
  sources,
  lat, lng,
  map_x: mapX, map_y: mapY,
}
const stopInput = z.object(stopFields)

interface Op {
  name: string
  method: 'GET' | 'POST' | 'PATCH' | 'PUT' | 'DELETE'
  path: string
  description: string
  input: z.ZodObject<any>
  run: (ctx: Ctx, input: any) => Promise<unknown>
}
const op = <S extends z.ZodRawShape>(
  name: string, method: Op['method'], path: string, description: string, shape: S,
  run: (ctx: Ctx, input: z.infer<z.ZodObject<S>>) => Promise<unknown>,
): Op => ({ name, method, path, description, input: z.strictObject(shape), run })

// ---- helpers ----

/** Anyone with a key can change a tour unless its owner turned that off. Some changes are always the owner's. */
async function requireEditor({ env, userId }: Ctx, tourId: string, ownerOnly = false) {
  const t = await env.DB.prepare('SELECT owner_id,anyone_can_edit,EXISTS(SELECT 1 FROM editors WHERE tour_id=?1 AND user_id=?2) AS editor FROM tours WHERE id=?1')
    .bind(tourId, userId).first<{ owner_id: string; anyone_can_edit: number; editor: number }>()
  if (!t) throw new HttpError(404, 'Tour not found')
  if (t.owner_id !== userId && (ownerOnly || !(t.anyone_can_edit || t.editor))) throw new HttpError(403, 'Only the owner can do this')
}

async function requireStop(env: Env, tourId: string, stopId: string) {
  if (!await env.DB.prepare('SELECT 1 FROM stops WHERE id=? AND tour_id=?').bind(stopId, tourId).first()) {
    throw new HttpError(404, 'Stop not found in this tour')
  }
}

/** Checks that the tours inside a tour's stops exist and don't lead back to it. */
async function checkDetailTours(env: Env, tourId: string | null, sent: (string | undefined)[]) {
  const ids = JSON.stringify([...new Set(sent.filter(Boolean))])
  if (ids === '[]') return
  const [missing, loop] = await env.DB.batch<{ id: string }>([
    env.DB.prepare('SELECT value AS id FROM json_each(?) WHERE value NOT IN (SELECT id FROM tours)').bind(ids),
    env.DB.prepare(`WITH RECURSIVE inside(id) AS (SELECT value FROM json_each(?1) UNION SELECT s.detail_tour_id FROM stops s JOIN inside ON s.tour_id=inside.id WHERE s.detail_tour_id IS NOT NULL)
      SELECT id FROM inside WHERE id=?2`).bind(ids, tourId),
  ])
  if (missing.results.length) throw new HttpError(404, `detail_tour_id: there is no tour ${missing.results[0].id}`)
  if (loop.results.length) throw new HttpError(400, 'detail_tour_id: a tour can\'t contain itself, directly or through another tour')
}

async function checkWordTimes(env: Env, kind: string, stopId: string | null | undefined, times?: number[], language = '') {
  if (!times?.length) return
  if (kind !== 'audio' || !stopId) throw new HttpError(400, "word_times only belong on a stop's voice note")
  const words = wordCount(language ? await translatedText(env, stopId, language) : (await env.DB.prepare('SELECT text FROM stops WHERE id=?').bind(stopId).first<{ text: string }>())!.text)
  if (times.length !== words) throw new HttpError(400, `word_times has ${times.length} numbers but the stop's text has ${words} words`)
  if (times.some((t, i) => i > 0 && t < times[i - 1])) throw new HttpError(400, 'word_times must never go down')
}

/** A stop's text in one of its tour's translations. */
async function translatedText(env: Env, stopId: string, language: string) {
  const row = await env.DB.prepare(`SELECT s.value->>'text' AS text FROM translations t, json_each(t.content, '$.stops') s
    WHERE t.language=? AND t.tour_id=(SELECT tour_id FROM stops WHERE id=?) AND s.value->>'stop_id'=?`).bind(language, stopId, stopId).first<{ text: string | null }>()
  if (!row?.text) throw new HttpError(400, `Translate this stop's text into ${language} with set_translation before sending word_times for it`)
  return row.text
}

async function checkVoiceLanguage(env: Env, tourId: string, kind: string, language?: string) {
  if (!language) return
  if (kind !== 'audio') throw new HttpError(400, 'Only voice notes have a language')
  if (!await env.DB.prepare('SELECT 1 FROM translations WHERE tour_id=? AND language=?').bind(tourId, language).first()) {
    throw new HttpError(404, `This tour has no ${language} translation. Add one with set_translation first.`)
  }
}

/** One statement however many stops there are, since D1 limits queries per request. */
const insertStops = (env: Env, tourId: string, stops: z.infer<typeof stopInput>[], after: number) =>
  env.DB.prepare(`INSERT INTO stops (id,tour_id,position,title,text,directions,photo_layout,detail_tour_id,sources,lat,lng,map_x,map_y)
    SELECT value->>'id', ?1, ?2 + key + 1, value->>'title', value->>'text', value->>'directions', value->>'photo_layout', NULLIF(value->>'detail_tour_id',''), value->'sources', value->>'lat', value->>'lng', value->>'map_x', value->>'map_y' FROM json_each(?3)`)
    .bind(tourId, after, JSON.stringify(stops.map(s => ({ text: '', directions: '', photo_layout: 'carousel', sources: [], ...s, id: randomId() }))))

const deleteFiles = (env: Env, ids: { id: string }[]) => Promise.all(ids.map(m => env.MEDIA.delete(`media/${m.id}`)))

function requireSameIds(field: string, what: string, have: { id: string }[], sent: string[]) {
  if (have.length !== sent.length || new Set(sent).size !== have.length || have.some(x => !sent.includes(x.id))) {
    throw new HttpError(400, `${field} must list every ${what} exactly once`)
  }
}

function checkAnnotations(kind: string, list?: unknown[]) {
  if (kind !== 'image' && list?.length) throw new HttpError(400, 'Only images can have annotations')
}

async function source(url?: string, base64?: string) {
  if (!url === !base64) throw new HttpError(400, 'Send exactly one of url or data_base64')
  return url ? fetchRemote(url) : decodeBase64(base64!)
}

/** Builds "a=?, b=?" for the fields that were actually sent. */
function checkInline(kind: string, stopId: string | null | undefined, after?: number | null) {
  if (after != null && (kind !== 'image' || !stopId)) throw new HttpError(400, "after_paragraph only belongs on a stop's photo")
}

function updates(fields: Record<string, unknown>) {
  const set = Object.entries(fields).filter(([, v]) => v !== undefined)
  return { sql: set.map(([k]) => `${k}=?`).join(', '), values: set.map(([, v]) => v), any: set.length > 0 }
}

export interface Source { title: string; url: string; notes?: string }
type Tip = { title: string; text: string }
export interface Translation {
  language: string; title?: string; summary?: string; place?: string; tips?: Tip[]
  stops: { stop_id: string; title?: string; text?: string; directions?: string }[]
  captions?: { media_id: string; caption: string }[]
}

/**
 * A tour, as the person asking may see it. A tour for sale, or inside one, is locked after its first stop
 * unless they made it, edit it, or send a purchase of it that the App Store signed.
 */
export async function loadTour(env: Env, tourId: string, userId?: string, purchases: string[] = []) {
  const tour = await loadWholeTour(env, tourId, userId)
  const [{ results: sold }, editor] = await Promise.all([
    env.DB.prepare(`WITH RECURSIVE up(id) AS (SELECT ?1 UNION SELECT s.tour_id FROM stops s JOIN up ON s.detail_tour_id=up.id)
      SELECT product_id FROM tours WHERE id IN (SELECT id FROM up) AND price_cents IS NOT NULL AND product_id IS NOT NULL AND preview=0`).bind(tourId).all<{ product_id: string }>(),
    userId ? env.DB.prepare('SELECT 1 FROM editors WHERE tour_id=? AND user_id=?').bind(tourId, userId).first() : null,
  ])
  const own = await env.DB.prepare('SELECT price_cents,product_id FROM tours WHERE id=?').bind(tourId).first<{ price_cents: number | null; product_id: string | null }>()
  const forSale = own?.price_cents && own.product_id ? { price_cents: own.price_cents, product_id: own.product_id } : { price_cents: null, product_id: null }
  const makers = tour.is_owner || !!editor
  const needed = new Set(sold.map(x => x.product_id))
  let bought = false
  for (const jws of needed.size && !makers ? purchases.slice(0, 20) : []) {
    const t = await verifyTransaction(env, jws).catch(() => null)
    if (t && needed.has(t.productId) && !t.revocationDate) { bought = true; break }
  }
  const locked = needed.size > 0 && !makers && !bought
  if (!locked) return { ...tour, ...forSale, locked: false, is_editor: makers }
  // The first stop is free to try; the rest keep their names and places, so the visitor sees what they'd get.
  const shut = new Set(tour.stops.slice(1).map(x => x.id))
  return {
    ...tour, ...forSale, locked: true, is_editor: false,
    // Which product unlocks it: its own, or the tour it is inside.
    unlocked_by: own?.product_id && needed.has(own.product_id) ? own.product_id : [...needed][0],
    stops: tour.stops.map(x => shut.has(x.id) ? { ...x, text: '', sources: [], media: [], locked: true } : { ...x, locked: false }),
    translations: tour.translations.map(x => ({ ...x, stops: x.stops.map(y => shut.has(y.stop_id) ? { ...y, text: '' } : y) })),
  }
}

async function loadWholeTour(env: Env, tourId: string, userId?: string) {
  const [tours, stops, media, translated] = await env.DB.batch<any>([
    env.DB.prepare('SELECT t.*, u.name AS author FROM tours t JOIN users u ON u.id=t.owner_id WHERE t.id=?').bind(tourId),
    env.DB.prepare(`SELECT s.id,s.title,s.text,s.directions,s.photo_layout,s.sources,s.lat,s.lng,s.map_x,s.map_y,d.id AS detail_id,d.title AS detail_title,
      (SELECT COUNT(*) FROM stops WHERE tour_id=d.id) AS detail_stops,
      COALESCE((SELECT id FROM media WHERE id=d.cover_media_id), (SELECT id FROM media WHERE tour_id=d.id AND kind='image' ORDER BY position LIMIT 1)) AS detail_cover
      FROM stops s LEFT JOIN tours d ON d.id=s.detail_tour_id WHERE s.tour_id=? ORDER BY s.position`).bind(tourId),
    env.DB.prepare('SELECT id,stop_id,kind,mime,size,caption,credit,annotations,word_times,language,after_paragraph FROM media WHERE tour_id=? ORDER BY position').bind(tourId),
    env.DB.prepare('SELECT language,content FROM translations WHERE tour_id=? ORDER BY language').bind(tourId),
  ])
  const t = tours.results[0]
  if (!t) throw new HttpError(404, 'Tour not found')
  const translations: Translation[] = translated.results.map((x: any) => ({ language: x.language, ...JSON.parse(x.content) }))
  const words = new Map(stops.results.map((s: any) => [`${s.id} `, wordCount(s.text)]))
  for (const x of translations) for (const s of x.stops) if (s.text) words.set(`${s.stop_id} ${x.language}`, wordCount(s.text))
  const files = media.results.map((m: any) => {
    const times = JSON.parse(m.word_times)
    // Times made for an earlier version of the text no longer fit it.
    return { ...m, language: m.language || null, annotations: JSON.parse(m.annotations), url: `${env.ORIGIN}/media/${m.id}`,
      word_times: times.length && times.length === words.get(`${m.stop_id} ${m.language}`) ? times : null }
  })
  const map = files.some((m: any) => m.id === t.map_media_id && m.kind === 'image' && !m.stop_id) ? t.map_media_id as string : null
  const firstImage = files.find((m: any) => m.kind === 'image' && m.id !== map)?.id ?? null
  return {
    id: t.id as string, title: t.title as string, summary: t.summary as string, place: t.place as string,
    author: t.author as string | null, revision: t.revision as number, updated_at: t.updated_at as number,
    is_owner: t.owner_id === userId, anyone_can_edit: !!t.anyone_can_edit, preview: !!t.preview, share_url: `${env.ORIGIN}/t/${t.id}`,
    cover_media_id: (files.some((m: any) => m.id === t.cover_media_id) ? t.cover_media_id : firstImage) as string | null,
    accent_color: (t.accent_color || null) as string | null,
    map_media_id: map,
    language: (t.language || null) as string | null,
    translations,
    sources: JSON.parse(t.sources) as Source[],
    tips: JSON.parse(t.tips) as { title: string; text: string }[],
    media: files.filter((m: any) => !m.stop_id),
    stops: stops.results.map(({ detail_id, detail_title, detail_stops, detail_cover, ...s }: any) => ({
      ...s, sources: JSON.parse(s.sources) as Source[], media: files.filter((m: any) => m.stop_id === s.id),
      detail_tour: detail_id ? { id: detail_id, title: detail_title, stop_count: detail_stops, cover_media_id: detail_cover, share_url: `${env.ORIGIN}/t/${detail_id}` } : null,
    })),
  }
}

// ---- operations ----

export const ops: Op[] = [
  op('list_tours', 'GET', '/v1/tours', 'List the tours you own, plus tours shared with you that you saved. part_of lists the ids of your tours that contain this one.', {}, async ({ env, userId }) => {
    const { results } = await env.DB.prepare(
      `SELECT t.id,t.title,t.summary,t.place,t.revision,t.updated_at,t.owner_id=?1 AS owned,u.name AS author,
        (SELECT COUNT(*) FROM stops WHERE tour_id=t.id) AS stop_count,
        COALESCE((SELECT id FROM media WHERE id=t.cover_media_id),
                 (SELECT id FROM media WHERE tour_id=t.id AND kind='image' ORDER BY position LIMIT 1)) AS cover_media_id,
        (SELECT json_group_array(DISTINCT s.tour_id) FROM stops s JOIN tours p ON p.id=s.tour_id
          WHERE s.detail_tour_id=t.id AND (p.owner_id=?1 OR p.id IN (SELECT tour_id FROM saves WHERE user_id=?1))) AS part_of
       FROM tours t JOIN users u ON u.id=t.owner_id
       WHERE t.owner_id=?1 OR t.id IN (SELECT tour_id FROM saves WHERE user_id=?1) ORDER BY t.updated_at DESC`).bind(userId).all<any>()
    return { tours: results.map(({ owned, part_of, ...t }) => ({ ...t, part_of: JSON.parse(part_of), is_owner: !!owned, share_url: `${env.ORIGIN}/t/${t.id}` })) }
  }),

  op('get_tour', 'GET', '/v1/tours/{tour_id}', 'Get a tour with all its stops, images and voice notes. Use it to check your work.',
    { tour_id: id('Tour') }, ({ env, userId }, i) => loadTour(env, i.tour_id, userId)),

  op('create_tour', 'POST', '/v1/tours',
    'Create a tour. Pass all the stops in walking order if you have them, then attach images and voice notes to each stop. Returns the tour with its stop ids and share_url.',
    {
      title: z.string().min(1).max(200),
      summary: z.string().max(5000).optional().describe('Introduction shown on the tour page'),
      place: z.string().max(200).optional().describe('Where it is, e.g. "London, England"'),
      stops: z.array(stopInput).max(MAX_STOPS).optional(),
      accent_color: accentColor,
      sources, tips, language: tourLanguage,
      anyone_can_edit: z.boolean().optional().describe('Whether other people can edit this tour. On by default. Only the owner can change it.'),
    }, async ({ env, userId }, i) => {
      const tourId = randomId(), now = Date.now()
      for (const stop of i.stops ?? []) checkMapPoint(stop)
      await checkDetailTours(env, null, (i.stops ?? []).map(s => s.detail_tour_id))
      await env.DB.batch([
        env.DB.prepare('INSERT INTO tours (id,owner_id,title,summary,place,accent_color,sources,tips,language,anyone_can_edit,created_at,updated_at) VALUES (?,?,?,?,?,?,?,?,?,?,?,?)')
          .bind(tourId, userId, i.title, i.summary ?? '', i.place ?? '', i.accent_color ?? '', JSON.stringify(i.sources ?? []), JSON.stringify(i.tips ?? []), i.language ?? '', i.anyone_can_edit === false ? 0 : 1, now, now),
        insertStops(env, tourId, i.stops ?? [], 0),
      ])
      return loadTour(env, tourId, userId)
    }),

  op('update_tour', 'PATCH', '/v1/tours/{tour_id}', 'Change a tour. Only the fields you send are changed.', {
    tour_id: id('Tour'), title: z.string().min(1).max(200).optional(), summary: z.string().max(5000).optional(),
    place: z.string().max(200).optional(), cover_media_id: id('Image').optional().describe('Image to use as the cover. Defaults to the first image.'),
    map_media_id: mapMediaId,
    accent_color: accentColor,
    sources, tips, language: tourLanguage,
    anyone_can_edit: z.boolean().optional().describe('Whether other people can edit this tour. On by default. Only the owner can change it.'),
  }, async (ctx, { tour_id, anyone_can_edit, ...rest }) => {
    const fields = { ...rest, sources: rest.sources && JSON.stringify(rest.sources),
      tips: rest.tips && JSON.stringify(rest.tips), anyone_can_edit: anyone_can_edit === undefined ? undefined : Number(anyone_can_edit) }
    await requireEditor(ctx, tour_id, anyone_can_edit !== undefined)
    if (fields.cover_media_id && !await ctx.env.DB.prepare("SELECT 1 FROM media WHERE id=? AND tour_id=? AND kind='image'").bind(fields.cover_media_id, tour_id).first()) {
      throw new HttpError(404, 'That image is not in this tour')
    }
    if (fields.map_media_id && !await ctx.env.DB.prepare("SELECT 1 FROM media WHERE id=? AND tour_id=? AND kind='image' AND stop_id IS NULL").bind(fields.map_media_id, tour_id).first()) {
      throw new HttpError(404, "map_media_id: that image isn't in this tour, or belongs to a stop. Add it without a stop_id.")
    }
    if (fields.map_media_id === '') (fields as any).map_media_id = null
    const u = updates(fields)
    if (u.any) await ctx.env.DB.batch([ctx.env.DB.prepare(`UPDATE tours SET ${u.sql} WHERE id=?`).bind(...u.values, tour_id), touch(ctx.env, tour_id)])
    return loadTour(ctx.env, tour_id, ctx.userId)
  }),

  op('set_translation', 'PUT', '/v1/tours/{tour_id}/translations/{language}',
    "Add or replace a translation of the tour into another language. Visitors choose the language in the app, which starts in their phone's language when the tour has it. Translate every stop; whatever you leave out shows in the original. Photos, the map and coordinates are shared. The app only narrates English, so for any other language attach a voice note to each stop with add_media or create_upload and this language. Replaces the whole translation.", {
      tour_id: id('Tour'), language: languageCode.describe('The translation\'s language, as a code such as "es" or "pt-BR"'),
      title: z.string().min(1).max(200), summary: z.string().max(5000).optional(), place: z.string().max(200).optional(), tips,
      stops: z.array(z.strictObject({
        stop_id: id('Stop'), title: z.string().min(1).max(200), text: stopFields.text, directions: stopFields.directions,
      })).max(MAX_STOPS).describe('Every stop, translated'),
      captions: z.array(z.strictObject({ media_id: id('Image'), caption: z.string().max(500) })).max(1000).optional().describe('Image captions, translated'),
    }, async (ctx, { tour_id, language, ...content }) => {
      await requireEditor(ctx, tour_id)
      const t = await ctx.env.DB.prepare('SELECT language FROM tours WHERE id=?').bind(tour_id).first<{ language: string }>()
      if (t!.language === language) throw new HttpError(400, `The tour itself is in ${language}. Change the tour instead.`)
      const [stops, media] = await ctx.env.DB.batch<{ id: string }>([
        ctx.env.DB.prepare('SELECT id FROM stops WHERE tour_id=?').bind(tour_id),
        ctx.env.DB.prepare("SELECT id FROM media WHERE tour_id=? AND kind='image'").bind(tour_id),
      ])
      const missing = (list: string[], have: { id: string }[]) => list.find(x => !have.some(h => h.id === x))
      const stop = missing(content.stops.map(x => x.stop_id), stops.results)
      if (stop) throw new HttpError(404, `stops: there is no stop ${stop} in this tour`)
      const image = missing((content.captions ?? []).map(x => x.media_id), media.results)
      if (image) throw new HttpError(404, `captions: there is no image ${image} in this tour`)
      await ctx.env.DB.batch([
        ctx.env.DB.prepare('INSERT INTO translations (tour_id,language,content) VALUES (?,?,?) ON CONFLICT DO UPDATE SET content=excluded.content').bind(tour_id, language, JSON.stringify(content)),
        touch(ctx.env, tour_id),
      ])
      return loadTour(ctx.env, tour_id, ctx.userId)
    }),

  op('delete_translation', 'DELETE', '/v1/tours/{tour_id}/translations/{language}', 'Remove a translation and its voice notes.', {
    tour_id: id('Tour'), language: languageCode,
  }, async (ctx, { tour_id, language }) => {
    await requireEditor(ctx, tour_id)
    const [, files] = await ctx.env.DB.batch<{ id: string }>([
      ctx.env.DB.prepare('DELETE FROM translations WHERE tour_id=? AND language=?').bind(tour_id, language),
      ctx.env.DB.prepare('DELETE FROM media WHERE tour_id=? AND language=? RETURNING id').bind(tour_id, language),
      touch(ctx.env, tour_id),
    ])
    await deleteFiles(ctx.env, files.results)
    return loadTour(ctx.env, tour_id, ctx.userId)
  }),

  op('delete_tour', 'DELETE', '/v1/tours/{tour_id}', 'Permanently delete a tour and all its files. Tours inside its stops are kept. Owner only.', { tour_id: id('Tour') }, async (ctx, i) => {
    await requireEditor(ctx, i.tour_id, true)
    const { results } = await ctx.env.DB.prepare('SELECT id FROM media WHERE tour_id=?').bind(i.tour_id).all<{ id: string }>()
    // Tours that contain this one change too, so touch them first.
    await ctx.env.DB.batch([touch(ctx.env, i.tour_id), ctx.env.DB.prepare('DELETE FROM tours WHERE id=?').bind(i.tour_id)])
    await deleteFiles(ctx.env, results)
    return { deleted: true }
  }),

  op('invite_place', 'POST', '/v1/tours/{tour_id}/invites',
    'Keep a tour made for a place private until someone there accepts it, and get a one-time claim_url to send them. Whoever opens claim_url and accepts can edit the tour and the tours inside it from then on. Until then only people with its links can open it, and its page says it is a private preview made for them. Calling again makes a new link; older unused ones stop working. Owner only.',
    { tour_id: id('Tour') }, async (ctx, i) => {
      await requireEditor(ctx, i.tour_id, true)
      const secret = randomId(32)
      const inside = `WITH RECURSIVE inside(id) AS (SELECT ?1 UNION SELECT s.detail_tour_id FROM stops s JOIN inside ON s.tour_id=inside.id WHERE s.detail_tour_id IS NOT NULL)`
      await ctx.env.DB.batch([
        ctx.env.DB.prepare(`${inside} UPDATE tours SET preview=1, anyone_can_edit=0 WHERE id IN (SELECT id FROM inside) AND owner_id=?2`).bind(i.tour_id, ctx.userId),
        ctx.env.DB.prepare('DELETE FROM invites WHERE tour_id=? AND claimed_by IS NULL').bind(i.tour_id),
        ctx.env.DB.prepare('INSERT INTO invites (hash,tour_id,created_at) VALUES (?,?,?)').bind(await sha256(secret), i.tour_id, Date.now()),
        touch(ctx.env, i.tour_id),
      ])
      return { claim_url: `${ctx.env.ORIGIN}/claim/${secret}`, preview_url: `${ctx.env.ORIGIN}/t/${i.tour_id}` }
    }),

  op('set_price', 'PUT', '/v1/tours/{tour_id}/price',
    `Sell a tour in the app, or make it free again. price_usd is one of ${PRICES.map(c => (c / 100).toFixed(2)).join(', ')}, or null for free. Visitors can try the first stop, then buy the rest; nobody else can edit it. Only the tour's owner or the place that accepted it can set the price, and not while it is still a private preview. Selling is in the United States for now.`,
    { tour_id: id('Tour'), price_usd: z.number().nullable() }, async (ctx, i) => {
      const t = await ctx.env.DB.prepare(`SELECT id,title,place,owner_id,preview,asc_product_id,product_id,
        EXISTS(SELECT 1 FROM editors WHERE tour_id=?1 AND user_id=?2) AS editor FROM tours WHERE id=?1`).bind(i.tour_id, ctx.userId).first<any>()
      if (!t) throw new HttpError(404, 'Tour not found')
      if (t.owner_id !== ctx.userId && !t.editor) throw new HttpError(403, 'Only the tour’s owner or the place that accepted it can set its price')
      if (i.price_usd === null) {
        await ctx.env.DB.batch([ctx.env.DB.prepare('UPDATE tours SET price_cents=NULL WHERE id=?').bind(i.tour_id), touch(ctx.env, i.tour_id)])
        return loadTour(ctx.env, i.tour_id, ctx.userId)
      }
      if (!sellingOn(ctx.env)) throw new HttpError(403, 'Tours are free for now')
      const cents = Math.round(i.price_usd * 100)
      if (!PRICES.includes(cents)) throw new HttpError(400, `price_usd must be one of ${PRICES.map(c => (c / 100).toFixed(2)).join(', ')}`)
      if (t.preview) throw new HttpError(409, 'This tour is still a private preview. It can be sold once the place accepts it.')
      if (!sellingSetUp(ctx.env)) throw new HttpError(503, 'Selling tours isn’t set up yet')
      const productId = t.product_id ?? `${ctx.env.APPLE_BUNDLE_ID}.guide.${t.id}`
      const ascId = await putProduct(ctx.env, t, productId, cents)
      await ctx.env.DB.batch([
        ctx.env.DB.prepare('UPDATE tours SET price_cents=?, product_id=?, asc_product_id=?, anyone_can_edit=0 WHERE id=?').bind(cents, productId, ascId, i.tour_id),
        touch(ctx.env, i.tour_id),
      ])
      return loadTour(ctx.env, i.tour_id, ctx.userId)
    }),

  op('add_stops', 'POST', '/v1/tours/{tour_id}/stops', 'Add one or more stops to the end of a tour, in walking order.', {
    tour_id: id('Tour'), stops: z.array(stopInput).min(1).max(MAX_STOPS),
  }, async (ctx, i) => {
    await requireEditor(ctx, i.tour_id)
    const at = await ctx.env.DB.prepare('SELECT COUNT(*) AS n, COALESCE(MAX(position),0) AS last FROM stops WHERE tour_id=?').bind(i.tour_id).first<{ n: number; last: number }>()
    if (at!.n + i.stops.length > MAX_STOPS) throw new HttpError(400, `A tour can have at most ${MAX_STOPS} stops`)
    for (const stop of i.stops) checkMapPoint(stop)
    await checkDetailTours(ctx.env, i.tour_id, i.stops.map(s => s.detail_tour_id))
    await ctx.env.DB.batch([insertStops(ctx.env, i.tour_id, i.stops, at!.last), touch(ctx.env, i.tour_id)])
    return loadTour(ctx.env, i.tour_id, ctx.userId)
  }),

  op('update_stop', 'PATCH', '/v1/tours/{tour_id}/stops/{stop_id}', 'Change a stop. Only the fields you send are changed.', {
    tour_id: id('Tour'), stop_id: id('Stop'), title: stopFields.title.optional(), text: stopFields.text,
    directions: stopFields.directions, photo_layout: photoLayout, detail_tour_id: stopFields.detail_tour_id, sources, lat: lat.optional(), lng: lng.optional(),
    map_x: mapX, map_y: mapY,
  }, async (ctx, { tour_id, stop_id, ...fields }) => {
    checkMapPoint(fields)
    await requireEditor(ctx, tour_id)
    await requireStop(ctx.env, tour_id, stop_id)
    await checkDetailTours(ctx.env, tour_id, [fields.detail_tour_id])
    const u = updates({ ...fields, sources: fields.sources && JSON.stringify(fields.sources), detail_tour_id: fields.detail_tour_id === '' ? null : fields.detail_tour_id })
    if (u.any) {
      await ctx.env.DB.batch([ctx.env.DB.prepare(`UPDATE stops SET ${u.sql} WHERE id=?`).bind(...u.values, stop_id),
        touch(ctx.env, tour_id)])
    }
    return loadTour(ctx.env, tour_id, ctx.userId)
  }),

  op('delete_stop', 'DELETE', '/v1/tours/{tour_id}/stops/{stop_id}', 'Delete a stop and its images and voice notes.', { tour_id: id('Tour'), stop_id: id('Stop') }, async (ctx, i) => {
    await requireEditor(ctx, i.tour_id)
    await requireStop(ctx.env, i.tour_id, i.stop_id)
    const { results } = await ctx.env.DB.prepare('SELECT id FROM media WHERE stop_id=?').bind(i.stop_id).all<{ id: string }>()
    await ctx.env.DB.batch([ctx.env.DB.prepare('DELETE FROM stops WHERE id=?').bind(i.stop_id), touch(ctx.env, i.tour_id)])
    await deleteFiles(ctx.env, results)
    return loadTour(ctx.env, i.tour_id, ctx.userId)
  }),

  op('reorder_stops', 'PUT', '/v1/tours/{tour_id}/stops/order', 'Set the walking order. List every stop id in the tour exactly once.', {
    tour_id: id('Tour'), stop_ids: z.array(z.string()).min(1).max(MAX_STOPS),
  }, async (ctx, i) => {
    await requireEditor(ctx, i.tour_id)
    const { results } = await ctx.env.DB.prepare('SELECT id FROM stops WHERE tour_id=?').bind(i.tour_id).all<{ id: string }>()
    requireSameIds('stop_ids', 'stop in the tour', results, i.stop_ids)
    await ctx.env.DB.batch([
      ctx.env.DB.prepare('UPDATE stops SET position=(SELECT key + 1 FROM json_each(?1) WHERE value=stops.id) WHERE tour_id=?2').bind(JSON.stringify(i.stop_ids), i.tour_id),
      touch(ctx.env, i.tour_id)])
    return loadTour(ctx.env, i.tour_id, ctx.userId)
  }),

  op('add_media', 'POST', '/v1/tours/{tour_id}/media',
    'Attach an image or voice note. Give either a public https url, which the server copies, or data_base64 for small files. For a file on your disk use create_upload instead. Max 25 MB; keep images near 2000 px wide and voice notes as mono MP3 or M4A so tours download quickly.', {
      tour_id: id('Tour'), stop_id: id('Stop').optional().describe('Stop to attach to. Leave out for the tour introduction.'), kind,
      url: z.url().max(2000).optional(), data_base64: z.string().optional(), caption, credit, annotations, word_times: wordTimes, language: voiceLanguage, after_paragraph: afterParagraph,
    }, async (ctx, { url, data_base64, ...m }) => {
      await requireEditor(ctx, m.tour_id)
      if (m.stop_id) await requireStop(ctx.env, m.tour_id, m.stop_id)
      checkAnnotations(m.kind, m.annotations)
      checkInline(m.kind, m.stop_id, m.after_paragraph)
      await checkVoiceLanguage(ctx.env, m.tour_id, m.kind, m.language)
      await checkWordTimes(ctx.env, m.kind, m.stop_id, m.word_times, m.language)
      return storeMedia(ctx.env, m, await source(url, data_base64))
    }),

  op('add_photos', 'POST', '/v1/tours/{tour_id}/stops/{stop_id}/photos',
    'Add several photos to a stop at once and choose how they are laid out. They appear in the order given, after any the stop already has. Each needs a public https url, which the server copies, or data_base64. Lists any that failed, so you can replace just those.', {
      tour_id: id('Tour'), stop_id: id('Stop'), layout: photoLayout,
      photos: z.array(z.strictObject({ url: z.url().max(2000).optional(), data_base64: z.string().optional(), caption, credit, annotations, after_paragraph: afterParagraph })).min(1).max(10)
        .describe('annotations and after_paragraph take the same form as in add_media'),
    }, async (ctx, i) => {
      await requireEditor(ctx, i.tour_id)
      await requireStop(ctx.env, i.tour_id, i.stop_id)
      const added: string[] = [], failed: { index: number; error: string }[] = []
      // One at a time: ten large files at once would not fit in a Worker's memory.
      for (const [index, { url, data_base64, ...photo }] of i.photos.entries()) {
        try {
          added.push((await storeMedia(ctx.env, { ...photo, tour_id: i.tour_id, stop_id: i.stop_id, kind: 'image' }, await source(url, data_base64))).id)
        } catch (e) {
          if (!(e instanceof HttpError)) throw e
          failed.push({ index, error: e.message })
        }
      }
      if (!added.length) throw new HttpError(422, `No photo could be added. ${failed.map(f => `photos.${f.index}: ${f.error}`).join('; ')}`)
      if (i.layout) await ctx.env.DB.batch([ctx.env.DB.prepare('UPDATE stops SET photo_layout=? WHERE id=?').bind(i.layout, i.stop_id), touch(ctx.env, i.tour_id)])
      const tour = await loadTour(ctx.env, i.tour_id, ctx.userId)
      return { added, failed, stop: tour.stops.find((s: any) => s.id === i.stop_id) }
    }),

  op('update_media', 'PATCH', '/v1/tours/{tour_id}/media/{media_id}', 'Change the caption, credit, annotations, place in the text or word times of an image or voice note. Only the fields you send are changed. Sending annotations or word_times replaces them all; send [] to remove them.', {
    tour_id: id('Tour'), media_id: id('Media'), caption, credit, annotations, word_times: wordTimes, after_paragraph: afterParagraph,
  }, async (ctx, { tour_id, media_id, annotations, word_times, ...rest }) => {
    await requireEditor(ctx, tour_id)
    const m = await ctx.env.DB.prepare('SELECT kind,stop_id,language FROM media WHERE id=? AND tour_id=?').bind(media_id, tour_id).first<{ kind: string; stop_id: string | null; language: string }>()
    if (!m) throw new HttpError(404, 'Media not found in this tour')
    checkAnnotations(m.kind, annotations)
    checkInline(m.kind, m.stop_id, rest.after_paragraph)
    await checkWordTimes(ctx.env, m.kind, m.stop_id, word_times, m.language)
    const u = updates({ ...rest, annotations: annotations && JSON.stringify(annotations), word_times: word_times && JSON.stringify(word_times) })
    if (u.any) await ctx.env.DB.batch([ctx.env.DB.prepare(`UPDATE media SET ${u.sql} WHERE id=?`).bind(...u.values, media_id), touch(ctx.env, tour_id)])
    return loadTour(ctx.env, tour_id, ctx.userId)
  }),

  op('reorder_photos', 'PUT', '/v1/tours/{tour_id}/stops/{stop_id}/photos/order', "Set the order of a stop's photos. List every image id in the stop exactly once.", {
    tour_id: id('Tour'), stop_id: id('Stop'), media_ids: z.array(z.string()).min(1),
  }, async (ctx, i) => {
    await requireEditor(ctx, i.tour_id)
    await requireStop(ctx.env, i.tour_id, i.stop_id)
    const { results } = await ctx.env.DB.prepare("SELECT id,position FROM media WHERE stop_id=? AND kind='image' ORDER BY position").bind(i.stop_id).all<{ id: string; position: number }>()
    requireSameIds('media_ids', 'image in the stop', results, i.media_ids)
    // Share out the positions they already hold: the tour's first image is its default cover.
    const places = Object.fromEntries(i.media_ids.map((m, n) => [m, results[n].position]))
    await ctx.env.DB.batch([
      ctx.env.DB.prepare("UPDATE media SET position=json_extract(?1, '$.' || id) WHERE stop_id=?2 AND kind='image'").bind(JSON.stringify(places), i.stop_id),
      touch(ctx.env, i.tour_id)])
    return loadTour(ctx.env, i.tour_id, ctx.userId)
  }),

  op('create_upload', 'POST', '/v1/tours/{tour_id}/uploads',
    'Get a one-time link for uploading an image or voice note from disk. Then send the raw file: curl -T FILE "UPLOAD_URL". The link needs no key and lasts one hour.', {
      tour_id: id('Tour'), stop_id: id('Stop').optional().describe('Stop to attach to. Leave out for the tour introduction.'), kind, caption, credit, annotations, word_times: wordTimes, language: voiceLanguage, after_paragraph: afterParagraph,
    }, async (ctx, i) => {
      await requireEditor(ctx, i.tour_id)
      if (i.stop_id) await requireStop(ctx.env, i.tour_id, i.stop_id)
      checkAnnotations(i.kind, i.annotations)
      checkInline(i.kind, i.stop_id, i.after_paragraph)
      await checkVoiceLanguage(ctx.env, i.tour_id, i.kind, i.language)
      await checkWordTimes(ctx.env, i.kind, i.stop_id, i.word_times, i.language)
      const token = randomId(40), now = Date.now()
      await ctx.env.DB.batch([
        ctx.env.DB.prepare('DELETE FROM uploads WHERE expires_at<?').bind(now),
        ctx.env.DB.prepare('INSERT INTO uploads (hash,tour_id,stop_id,kind,caption,credit,annotations,word_times,language,after_paragraph,expires_at) VALUES (?,?,?,?,?,?,?,?,?,?,?)')
          .bind(await sha256(token), i.tour_id, i.stop_id ?? null, i.kind, i.caption ?? '', i.credit ?? '', JSON.stringify(i.annotations ?? []), JSON.stringify(i.word_times ?? []), i.language ?? '', i.after_paragraph ?? null, now + 3600_000),
      ])
      return { method: 'PUT', upload_url: `${ctx.env.ORIGIN}/v1/uploads/${token}`, expires_at: now + 3600_000 }
    }),

  op('delete_media', 'DELETE', '/v1/tours/{tour_id}/media/{media_id}', 'Delete an image or voice note.', { tour_id: id('Tour'), media_id: id('Media') }, async (ctx, i) => {
    await requireEditor(ctx, i.tour_id)
    const { results } = await ctx.env.DB.prepare('DELETE FROM media WHERE id=? AND tour_id=? RETURNING id').bind(i.media_id, i.tour_id).all<{ id: string }>()
    if (!results.length) throw new HttpError(404, 'Media not found in this tour')
    await touch(ctx.env, i.tour_id).run()
    await deleteFiles(ctx.env, results)
    return { deleted: true }
  }),
]

export async function runOp(o: Op, ctx: Ctx, input: unknown) {
  const parsed = o.input.safeParse(input)
  if (!parsed.success) {
    throw new HttpError(400, parsed.error.issues.map(x => `${x.path.join('.') || 'input'}: ${x.message}`).join('; '))
  }
  return o.run(ctx, parsed.data)
}

/** The tour an invite is for, and whether someone has accepted it. */
export async function findInvite(env: Env, secret: string) {
  return env.DB.prepare('SELECT i.tour_id,i.claimed_by,t.title,t.place FROM invites i JOIN tours t ON t.id=i.tour_id WHERE i.hash=?')
    .bind(await sha256(secret)).first<{ tour_id: string; claimed_by: string | null; title: string; place: string }>()
}

/** Accepting an invite: the person can edit the tour and the tours inside it, and keeps it in their library. */
export async function claimInvite(env: Env, userId: string, secret: string) {
  const invite = await findInvite(env, secret)
  if (!invite) throw new HttpError(404, 'This invitation isn’t valid. Ask for a new link.')
  if (invite.claimed_by && invite.claimed_by !== userId) throw new HttpError(410, 'Someone else has already accepted this tour.')
  const now = Date.now()
  const inside = `WITH RECURSIVE inside(id) AS (SELECT ?1 UNION SELECT s.detail_tour_id FROM stops s JOIN inside ON s.tour_id=inside.id WHERE s.detail_tour_id IS NOT NULL)`
  await env.DB.batch([
    env.DB.prepare('UPDATE invites SET claimed_by=?, claimed_at=? WHERE hash=?').bind(userId, now, await sha256(secret)),
    env.DB.prepare(`${inside} INSERT OR IGNORE INTO editors (tour_id,user_id,created_at) SELECT id,?2,?3 FROM inside`).bind(invite.tour_id, userId, now),
    env.DB.prepare(`${inside} UPDATE tours SET preview=0, partner_id=COALESCE(partner_id, ?2) WHERE id IN (SELECT id FROM inside)`).bind(invite.tour_id, userId),
    env.DB.prepare('INSERT OR IGNORE INTO saves (user_id,tour_id,created_at) VALUES (?,?,?)').bind(userId, invite.tour_id, now),
    touch(env, invite.tour_id),
  ])
  return { tour_id: invite.tour_id }
}
