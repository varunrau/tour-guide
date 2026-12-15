import { z } from 'zod'
import { decodeBase64, fetchRemote, storeMedia } from './media'
import { type Ctx, type Env, HttpError, randomId, sha256 } from './util'

// Every operation is defined once here and exposed as both a REST route and an MCP tool.

const MAX_STOPS = 200

const id = (what: string) => z.string().min(1).max(40).describe(`${what} id`)
const lat = z.number().min(-90).max(90).describe('Latitude in decimal degrees (WGS 84)')
const lng = z.number().min(-180).max(180).describe('Longitude in decimal degrees (WGS 84)')
const caption = z.string().max(500).optional().describe('Image caption, or the title of a voice note')
const credit = z.string().max(500).optional().describe('Attribution, only if the licence asks for it, e.g. "Jane Doe, CC BY-SA 4.0"')
const kind = z.enum(['image', 'audio']).describe('"audio" is a voice note')

const annotation = z.strictObject({
  x: z.number().min(0).max(1), y: z.number().min(0).max(1), radius: z.number().min(0.01).max(0.5).optional(),
  label: z.string().min(1).max(80), text: z.string().max(500).optional(),
})
const annotations = z.array(annotation).max(12).optional().describe('Numbered points on an image. x and y run from 0 to 1, from the top left corner of the whole image. radius (a fraction of the image width) draws a ring around something larger. label is a few words; text is an optional sentence shown when the point is tapped. Look at the image to place them; never guess.')
const photoLayout = z.enum(['carousel', 'feature', 'grid', 'stack', 'compare']).optional().describe('How the stop shows its photos, in order. carousel: swipe sideways (default). feature: the first one large, the rest small below. grid: a collage. stack: full width and uncropped, one under another. compare: a slider between the first two, such as then and now, taken from the same viewpoint.')

const accentColor = z.string().regex(/^(#[0-9a-fA-F]{6})?$/, 'must look like #B5472F').optional().describe('Colour for buttons, numbers and highlights, as #RRGGBB. Choose one that belongs to the place, such as its stone, tiles or sea. It is darkened or lightened where needed to stay readable. Send an empty string for the default green.')

const stopFields = {
  title: z.string().min(1).max(200),
  text: z.string().max(20000).optional().describe('What to tell the visitor here. Markdown bold, italics and links work; separate paragraphs with blank lines. The app narrates this in English if the stop has no voice note, so write it to be spoken.'),
  directions: z.string().max(2000).optional().describe('How to get here from the previous stop'),
  photo_layout: photoLayout,
  lat, lng,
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
  const t = await env.DB.prepare('SELECT owner_id,anyone_can_edit FROM tours WHERE id=?').bind(tourId).first<{ owner_id: string; anyone_can_edit: number }>()
  if (!t) throw new HttpError(404, 'Tour not found')
  if (t.owner_id !== userId && (ownerOnly || !t.anyone_can_edit)) throw new HttpError(403, 'Only the owner can do this')
}

async function requireStop(env: Env, tourId: string, stopId: string) {
  if (!await env.DB.prepare('SELECT 1 FROM stops WHERE id=? AND tour_id=?').bind(stopId, tourId).first()) {
    throw new HttpError(404, 'Stop not found in this tour')
  }
}

const touch = (env: Env, tourId: string) =>
  env.DB.prepare('UPDATE tours SET revision=revision+1, updated_at=? WHERE id=?').bind(Date.now(), tourId)

/** One statement however many stops there are, since D1 limits queries per request. */
const insertStops = (env: Env, tourId: string, stops: z.infer<typeof stopInput>[], after: number) =>
  env.DB.prepare(`INSERT INTO stops (id,tour_id,position,title,text,directions,photo_layout,lat,lng)
    SELECT value->>'id', ?1, ?2 + key + 1, value->>'title', value->>'text', value->>'directions', value->>'photo_layout', value->>'lat', value->>'lng' FROM json_each(?3)`)
    .bind(tourId, after, JSON.stringify(stops.map(s => ({ text: '', directions: '', photo_layout: 'carousel', ...s, id: randomId() }))))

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
function updates(fields: Record<string, unknown>) {
  const set = Object.entries(fields).filter(([, v]) => v !== undefined)
  return { sql: set.map(([k]) => `${k}=?`).join(', '), values: set.map(([, v]) => v), any: set.length > 0 }
}

export async function loadTour(env: Env, tourId: string, userId?: string) {
  const [tours, stops, media] = await env.DB.batch<any>([
    env.DB.prepare('SELECT t.*, u.name AS author FROM tours t JOIN users u ON u.id=t.owner_id WHERE t.id=?').bind(tourId),
    env.DB.prepare('SELECT id,title,text,directions,photo_layout,lat,lng FROM stops WHERE tour_id=? ORDER BY position').bind(tourId),
    env.DB.prepare('SELECT id,stop_id,kind,mime,size,caption,credit,annotations FROM media WHERE tour_id=? ORDER BY position').bind(tourId),
  ])
  const t = tours.results[0]
  if (!t) throw new HttpError(404, 'Tour not found')
  const files = media.results.map((m: any) => ({ ...m, annotations: JSON.parse(m.annotations), url: `${env.ORIGIN}/media/${m.id}` }))
  const firstImage = files.find((m: any) => m.kind === 'image')?.id ?? null
  return {
    id: t.id as string, title: t.title as string, summary: t.summary as string, place: t.place as string,
    author: t.author as string | null, revision: t.revision as number, updated_at: t.updated_at as number,
    is_owner: t.owner_id === userId, anyone_can_edit: !!t.anyone_can_edit, share_url: `${env.ORIGIN}/t/${t.id}`,
    cover_media_id: (files.some((m: any) => m.id === t.cover_media_id) ? t.cover_media_id : firstImage) as string | null,
    accent_color: (t.accent_color || null) as string | null,
    media: files.filter((m: any) => !m.stop_id),
    stops: stops.results.map((s: any) => ({ ...s, media: files.filter((m: any) => m.stop_id === s.id) })),
  }
}

// ---- operations ----

export const ops: Op[] = [
  op('list_tours', 'GET', '/v1/tours', 'List the tours you own, plus tours shared with you that you saved.', {}, async ({ env, userId }) => {
    const { results } = await env.DB.prepare(
      `SELECT t.id,t.title,t.summary,t.place,t.revision,t.updated_at,t.owner_id=?1 AS owned,u.name AS author,
        (SELECT COUNT(*) FROM stops WHERE tour_id=t.id) AS stop_count,
        COALESCE((SELECT id FROM media WHERE id=t.cover_media_id),
                 (SELECT id FROM media WHERE tour_id=t.id AND kind='image' ORDER BY position LIMIT 1)) AS cover_media_id
       FROM tours t JOIN users u ON u.id=t.owner_id
       WHERE t.owner_id=?1 OR t.id IN (SELECT tour_id FROM saves WHERE user_id=?1) ORDER BY t.updated_at DESC`).bind(userId).all<any>()
    return { tours: results.map(({ owned, ...t }) => ({ ...t, is_owner: !!owned, share_url: `${env.ORIGIN}/t/${t.id}` })) }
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
      anyone_can_edit: z.boolean().optional().describe('Whether other people can edit this tour. On by default. Only the owner can change it.'),
    }, async ({ env, userId }, i) => {
      const tourId = randomId(), now = Date.now()
      await env.DB.batch([
        env.DB.prepare('INSERT INTO tours (id,owner_id,title,summary,place,accent_color,anyone_can_edit,created_at,updated_at) VALUES (?,?,?,?,?,?,?,?,?)')
          .bind(tourId, userId, i.title, i.summary ?? '', i.place ?? '', i.accent_color ?? '', i.anyone_can_edit === false ? 0 : 1, now, now),
        insertStops(env, tourId, i.stops ?? [], 0),
      ])
      return loadTour(env, tourId, userId)
    }),

  op('update_tour', 'PATCH', '/v1/tours/{tour_id}', 'Change a tour. Only the fields you send are changed.', {
    tour_id: id('Tour'), title: z.string().min(1).max(200).optional(), summary: z.string().max(5000).optional(),
    place: z.string().max(200).optional(), cover_media_id: id('Image').optional().describe('Image to use as the cover. Defaults to the first image.'),
    accent_color: accentColor,
    anyone_can_edit: z.boolean().optional().describe('Whether other people can edit this tour. On by default. Only the owner can change it.'),
  }, async (ctx, { tour_id, anyone_can_edit, ...rest }) => {
    const fields = { ...rest, anyone_can_edit: anyone_can_edit === undefined ? undefined : Number(anyone_can_edit) }
    await requireEditor(ctx, tour_id, anyone_can_edit !== undefined)
    if (fields.cover_media_id && !await ctx.env.DB.prepare("SELECT 1 FROM media WHERE id=? AND tour_id=? AND kind='image'").bind(fields.cover_media_id, tour_id).first()) {
      throw new HttpError(404, 'That image is not in this tour')
    }
    const u = updates(fields)
    if (u.any) await ctx.env.DB.batch([ctx.env.DB.prepare(`UPDATE tours SET ${u.sql} WHERE id=?`).bind(...u.values, tour_id), touch(ctx.env, tour_id)])
    return loadTour(ctx.env, tour_id, ctx.userId)
  }),

  op('delete_tour', 'DELETE', '/v1/tours/{tour_id}', 'Permanently delete a tour and all its files. Owner only.', { tour_id: id('Tour') }, async (ctx, i) => {
    await requireEditor(ctx, i.tour_id, true)
    const { results } = await ctx.env.DB.prepare('SELECT id FROM media WHERE tour_id=?').bind(i.tour_id).all<{ id: string }>()
    await ctx.env.DB.prepare('DELETE FROM tours WHERE id=?').bind(i.tour_id).run()
    await deleteFiles(ctx.env, results)
    return { deleted: true }
  }),

  op('add_stops', 'POST', '/v1/tours/{tour_id}/stops', 'Add one or more stops to the end of a tour, in walking order.', {
    tour_id: id('Tour'), stops: z.array(stopInput).min(1).max(MAX_STOPS),
  }, async (ctx, i) => {
    await requireEditor(ctx, i.tour_id)
    const at = await ctx.env.DB.prepare('SELECT COUNT(*) AS n, COALESCE(MAX(position),0) AS last FROM stops WHERE tour_id=?').bind(i.tour_id).first<{ n: number; last: number }>()
    if (at!.n + i.stops.length > MAX_STOPS) throw new HttpError(400, `A tour can have at most ${MAX_STOPS} stops`)
    await ctx.env.DB.batch([insertStops(ctx.env, i.tour_id, i.stops, at!.last), touch(ctx.env, i.tour_id)])
    return loadTour(ctx.env, i.tour_id, ctx.userId)
  }),

  op('update_stop', 'PATCH', '/v1/tours/{tour_id}/stops/{stop_id}', 'Change a stop. Only the fields you send are changed.', {
    tour_id: id('Tour'), stop_id: id('Stop'), title: stopFields.title.optional(), text: stopFields.text,
    directions: stopFields.directions, photo_layout: photoLayout, lat: lat.optional(), lng: lng.optional(),
  }, async (ctx, { tour_id, stop_id, ...fields }) => {
    await requireEditor(ctx, tour_id)
    await requireStop(ctx.env, tour_id, stop_id)
    const u = updates(fields)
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
      url: z.url().max(2000).optional(), data_base64: z.string().optional(), caption, credit, annotations,
    }, async (ctx, { url, data_base64, ...m }) => {
      await requireEditor(ctx, m.tour_id)
      if (m.stop_id) await requireStop(ctx.env, m.tour_id, m.stop_id)
      checkAnnotations(m.kind, m.annotations)
      return storeMedia(ctx.env, m, await source(url, data_base64))
    }),

  op('add_photos', 'POST', '/v1/tours/{tour_id}/stops/{stop_id}/photos',
    'Add several photos to a stop at once and choose how they are laid out. They appear in the order given, after any the stop already has. Each needs a public https url, which the server copies, or data_base64. Lists any that failed, so you can replace just those.', {
      tour_id: id('Tour'), stop_id: id('Stop'), layout: photoLayout,
      photos: z.array(z.strictObject({ url: z.url().max(2000).optional(), data_base64: z.string().optional(), caption, credit, annotations })).min(1).max(10)
        .describe('annotations take the same form as in add_media'),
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

  op('update_media', 'PATCH', '/v1/tours/{tour_id}/media/{media_id}', 'Change the caption, credit or annotations of an image or voice note. Only the fields you send are changed. Sending annotations replaces them all; send [] to remove them.', {
    tour_id: id('Tour'), media_id: id('Media'), caption, credit, annotations,
  }, async (ctx, { tour_id, media_id, annotations, ...rest }) => {
    await requireEditor(ctx, tour_id)
    const m = await ctx.env.DB.prepare('SELECT kind FROM media WHERE id=? AND tour_id=?').bind(media_id, tour_id).first<{ kind: string }>()
    if (!m) throw new HttpError(404, 'Media not found in this tour')
    checkAnnotations(m.kind, annotations)
    const u = updates({ ...rest, annotations: annotations && JSON.stringify(annotations) })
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
      tour_id: id('Tour'), stop_id: id('Stop').optional().describe('Stop to attach to. Leave out for the tour introduction.'), kind, caption, credit, annotations,
    }, async (ctx, i) => {
      await requireEditor(ctx, i.tour_id)
      if (i.stop_id) await requireStop(ctx.env, i.tour_id, i.stop_id)
      checkAnnotations(i.kind, i.annotations)
      const token = randomId(40), now = Date.now()
      await ctx.env.DB.batch([
        ctx.env.DB.prepare('DELETE FROM uploads WHERE expires_at<?').bind(now),
        ctx.env.DB.prepare('INSERT INTO uploads (hash,tour_id,stop_id,kind,caption,credit,annotations,expires_at) VALUES (?,?,?,?,?,?,?,?)')
          .bind(await sha256(token), i.tour_id, i.stop_id ?? null, i.kind, i.caption ?? '', i.credit ?? '', JSON.stringify(i.annotations ?? []), now + 3600_000),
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
