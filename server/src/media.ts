import { type Env, HttpError, randomId, sha256, touch } from './util'

/** Workers KV's hard limit for one value. */
export const MAX_BYTES = 25 * 1024 * 1024

export interface NewMedia { tour_id: string; stop_id?: string | null; kind: 'image' | 'audio'; caption?: string; credit?: string; annotations?: unknown[]; word_times?: number[]; language?: string; after_paragraph?: number | null }

/** Identifies a file from its contents; declared types are often wrong. Only formats iOS can open. */
export function sniff(b: Uint8Array): { kind: 'image' | 'audio'; mime: string } | null {
  const ascii = (from: number, to: number) => String.fromCharCode(...b.subarray(from, to))
  if (b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff) return { kind: 'image', mime: 'image/jpeg' }
  if (b[0] === 0x89 && ascii(1, 4) === 'PNG') return { kind: 'image', mime: 'image/png' }
  if (ascii(0, 4) === 'GIF8') return { kind: 'image', mime: 'image/gif' }
  if (ascii(0, 4) === 'RIFF' && ascii(8, 12) === 'WEBP') return { kind: 'image', mime: 'image/webp' }
  if (ascii(0, 4) === 'RIFF' && ascii(8, 12) === 'WAVE') return { kind: 'audio', mime: 'audio/wav' }
  if (ascii(4, 8) === 'ftyp') {
    return /^(heic|heix|mif1|msf1|avif)/.test(ascii(8, 12))
      ? { kind: 'image', mime: ascii(8, 12) === 'avif' ? 'image/avif' : 'image/heic' }
      : { kind: 'audio', mime: 'audio/mp4' }
  }
  if (ascii(0, 3) === 'ID3') return { kind: 'audio', mime: 'audio/mpeg' }
  if (b[0] === 0xff && (b[1] & 0xf6) === 0xf0) return { kind: 'audio', mime: 'audio/aac' }
  if (b[0] === 0xff && (b[1] & 0xe0) === 0xe0) return { kind: 'audio', mime: 'audio/mpeg' }
  return null
}

export async function readLimited(body: ReadableStream<Uint8Array> | null): Promise<Uint8Array> {
  if (!body) throw new HttpError(400, 'The file is empty')
  const chunks: Uint8Array[] = []
  let size = 0
  for await (const chunk of body as unknown as AsyncIterable<Uint8Array>) {
    size += chunk.byteLength
    if (size > MAX_BYTES) throw new HttpError(413, 'Files can be at most 25 MB')
    chunks.push(chunk)
  }
  const out = new Uint8Array(size)
  let at = 0
  for (const c of chunks) { out.set(c, at); at += c.byteLength }
  return out
}

export async function fetchRemote(url: string): Promise<Uint8Array> {
  let next = url
  for (let hop = 0; hop < 5; hop++) {
    const u = new URL(next)
    // Public https hostnames only: no IP literals, ports or internal names, checked on every redirect.
    if (u.protocol !== 'https:' || u.port || !/\.[a-z][a-z0-9-]*$/i.test(u.hostname) || /\.(local|internal|localhost)$/i.test(u.hostname)) {
      throw new HttpError(400, 'url must be a public https address')
    }
    const res = await fetch(u.href, { redirect: 'manual', headers: { 'user-agent': 'TourGuide/1.0 (media import)' }, signal: AbortSignal.timeout(30_000) })
      .catch(() => { throw new HttpError(422, 'Could not reach that url') })
    const location = res.headers.get('location')
    if (res.status >= 300 && res.status < 400 && location) { next = new URL(location, u).href; continue }
    if (!res.ok) throw new HttpError(422, `That url returned HTTP ${res.status}`)
    return readLimited(res.body)
  }
  throw new HttpError(422, 'That url redirects too many times')
}

export function decodeBase64(data: string): Uint8Array {
  try {
    return Uint8Array.from(atob(data.replace(/^data:[^,]*,/, '').replace(/\s/g, '')), c => c.charCodeAt(0))
  } catch { throw new HttpError(400, 'data_base64 is not valid base64') }
}

export async function storeMedia(env: Env, m: NewMedia, bytes: Uint8Array) {
  if (bytes.byteLength > MAX_BYTES) throw new HttpError(413, 'Files can be at most 25 MB')
  const type = sniff(bytes)
  if (!type) throw new HttpError(415, 'Unsupported file. Images: JPEG, PNG, WebP, HEIC, AVIF, GIF. Audio: MP3, M4A, AAC, WAV.')
  if (type.kind !== m.kind) throw new HttpError(415, `Expected ${m.kind} but the file is ${type.mime}`)
  const id = randomId()
  await env.MEDIA.put(`media/${id}`, bytes, { metadata: { mime: type.mime } })
  try {
    await env.DB.batch([
      env.DB.prepare(`INSERT INTO media (id,tour_id,stop_id,kind,mime,size,caption,credit,annotations,word_times,language,after_paragraph,position)
        VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12,(SELECT COALESCE(MAX(position),0)+1 FROM media WHERE tour_id=?2))`)
        .bind(id, m.tour_id, m.stop_id ?? null, m.kind, type.mime, bytes.byteLength, m.caption ?? '', m.credit ?? '', JSON.stringify(m.annotations ?? []), JSON.stringify(m.word_times ?? []), m.language ?? '', m.after_paragraph ?? null),
      touch(env, m.tour_id),
    ])
  } catch (e) {
    await env.MEDIA.delete(`media/${id}`)
    throw e
  }
  return { id, kind: m.kind, mime: type.mime, size: bytes.byteLength, stop_id: m.stop_id ?? null, url: `${env.ORIGIN}/media/${id}` }
}

export async function receiveUpload(env: Env, token: string, req: Request) {
  const hash = await sha256(token)
  const find = env.DB.prepare('SELECT * FROM uploads WHERE hash=? AND expires_at>?').bind(hash, Date.now())
  if (!await find.first()) throw new HttpError(404, 'This upload link has expired or was already used')
  const bytes = await readLimited(req.body)
  // Claim the link only once the file has arrived and is usable, so a failed upload can be retried.
  if (!sniff(bytes)) throw new HttpError(415, 'Unsupported file. Send the raw file bytes as the request body.')
  const up = await env.DB.prepare('DELETE FROM uploads WHERE hash=? RETURNING *').bind(hash).first<Omit<NewMedia, 'annotations' | 'word_times'> & { annotations: string; word_times: string }>()
  if (!up) throw new HttpError(404, 'This upload link was already used')
  return storeMedia(env, { ...up, annotations: JSON.parse(up.annotations), word_times: JSON.parse(up.word_times) }, bytes)
}

export async function serveMedia(env: Env, id: string, req: Request): Promise<Response> {
  const { value, metadata } = await env.MEDIA.getWithMetadata<{ mime: string }>(`media/${id}`, { type: 'arrayBuffer', cacheTtl: 86400 })
  if (!value) throw new HttpError(404, 'Not found')
  const headers = new Headers({
    'content-type': metadata?.mime ?? 'application/octet-stream', 'accept-ranges': 'bytes',
    'cache-control': 'public, max-age=31536000, immutable', 'x-content-type-options': 'nosniff',
  })
  // Audio players ask for byte ranges and refuse to stream without them.
  const range = req.headers.get('range')?.match(/^bytes=(\d*)-(\d*)$/)
  if (range && (range[1] || range[2])) {
    const size = value.byteLength
    const start = range[1] ? Number(range[1]) : Math.max(0, size - Number(range[2]))
    const end = range[1] && range[2] ? Math.min(Number(range[2]), size - 1) : size - 1
    if (start > end) return new Response(null, { status: 416, headers: { 'content-range': `bytes */${size}` } })
    headers.set('content-range', `bytes ${start}-${end}/${size}`)
    return new Response(value.slice(start, end + 1), { status: 206, headers })
  }
  return new Response(value, { headers })
}
