import { type Env, sha256 } from './util'

/** A tour's two colours, as in the app (Ticket.swift): paper and line, the words on them, and a second shade of the paper. */
export interface Pair { paper: string; line: string; ink: string; shade: string }

const PAIRS: Pair[] = [
  ['#ff4f2e', '#3b0f5c', '#3a0a00', '#c22c10'], ['#1c3f94', '#ffb8d2', '#ffffff', '#3b66c9'], ['#ffd23d', '#0f6b4f', '#2d2100', '#f0a800'], ['#ffc2d9', '#0f6b4f', '#4a0320', '#f58bb2'],
  ['#0f5e55', '#ffcf4a', '#ffffff', '#2f8a7d'], ['#f08a24', '#12256b', '#3a1100', '#ffb765'], ['#8fdcf0', '#c4300c', '#04263f', '#4bb4d8'], ['#5b2fb8', '#ffd23d', '#ffffff', '#8558e0'],
  ['#efe3cf', '#c2410c', '#33241a', '#d3bd99'], ['#db2c18', '#ffe3a3', '#ffffff', '#ff8066'], ['#cfe0a5', '#8a1f63', '#1d3010', '#9dbb63'], ['#f6b9a3', '#0b5c63', '#48120a', '#e98a6d'],
].map(([paper, line, ink, shade]) => ({ paper, line, ink, shade }))

const parts = (hex: string) => [1, 3, 5].map(i => parseInt(hex.slice(i, i + 2), 16) / 255)
const linear = (hex: string) => parts(hex).map(v => v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4)
const luminance = (hex: string) => linear(hex).reduce((sum, v, i) => sum + v * [0.2126, 0.7152, 0.0722][i], 0)
export const mix = (a: string, b: string, amount: number) => `#${parts(a).map((v, i) => Math.round((v + (parts(b)[i] - v) * amount) * 255).toString(16).padStart(2, '0')).join('')}`
/** Pale enough that streets are nearly white on it. */
export const isPale = (p: Pair) => luminance(p.paper) > 0.45

function lab(hex: string) {
  const c = linear(hex)
  const [l, m, s] = [[0.4122, 0.5363, 0.0515], [0.2119, 0.6807, 0.1074], [0.0883, 0.2817, 0.63]].map(k => Math.cbrt(k[0] * c[0] + k[1] * c[1] + k[2] * c[2]))
  return [0.2105 * l + 0.7936 * m - 0.0041 * s, 1.978 * l - 2.4286 * m + 0.4506 * s, 0.0259 * l + 0.7828 * m - 0.8087 * s]
}

/** How different two colours look, going mostly by hue so that a muted one still finds its bright match. */
function apart(x: string, y: string) {
  const a = lab(x), b = lab(y), vivid = Math.min(1, Math.min(Math.hypot(a[1], a[2]), Math.hypot(b[1], b[2])) / 0.05)
  let turn = Math.abs(Math.atan2(a[2], a[1]) - Math.atan2(b[2], b[1]))
  if (turn > Math.PI) turn = 2 * Math.PI - turn
  return turn * vivid + (1 - vivid) * 0.6 + 0.8 * Math.abs(a[0] - b[0])
}

/** The pair nearest the maker's colour, or one that goes by the tour's id. The app does the same for a tour that isn't in its library. */
export function pairFor(id: string, accent: string | null): Pair {
  if (accent && /^#[0-9a-f]{6}$/i.test(accent)) return PAIRS.reduce((best, p) => apart(accent, p.paper) < apart(accent, best.paper) ? p : best)
  return PAIRS[[...id].reduce((n, c) => (Math.imul(n, 31) + c.codePointAt(0)!) & 0xFFFFFF, 0) % PAIRS.length]
}

// ---- the streets under a walk, drawn from OpenStreetMap tiles as the app draws them (Poster.swift) ----

type Point = [number, number]
interface Stop { lat: number; lng: number }
interface Box { x: number; y: number; w: number; h: number }

/** The ground drawn, in the points of a ticket's art, and where in it the stops are fitted. */
const GROUND: Box = { x: -90, y: -30, w: 502, h: 490 }, INNER: Box = { x: 46, y: 62, w: 230, h: 318 }

const world = (s: Stop): Point => {
  const r = Math.min(Math.max(s.lat, -85), 85) * Math.PI / 180
  return [(s.lng + 180) / 360, (1 - Math.asinh(Math.tan(r)) / Math.PI) / 2]
}
const around = (points: Point[]): Box => {
  const xs = points.map(p => p[0]), ys = points.map(p => p[1]), x = Math.min(...xs), y = Math.min(...ys)
  return { x, y, w: Math.max(...xs) - x, h: Math.max(...ys) - y }
}

function frame(stops: Stop[]) {
  const box = around(stops.map(world)), across = 40_075_017 * Math.cos(stops[0].lat * Math.PI / 180)
  // Never closer than half a kilometre across a ticket.
  const per = Math.max(box.w / INNER.w, box.h / INNER.h, 500 / 322 / across)
  const x = box.x + box.w / 2 - (INNER.x + INNER.w / 2) * per, y = box.y + box.h / 2 - (INNER.y + INNER.h / 2) * per
  const tiles: { z: number; x: number; y: number }[] = []
  for (let z = 14; z >= 0 && !tiles.length; z--) {
    const n = 2 ** z, at = (v: number) => Math.floor(Math.min(Math.max(v * n, 0), n - 1))
    const x0 = at(x + GROUND.x * per), x1 = at(x + (GROUND.x + GROUND.w) * per), y0 = at(y + GROUND.y * per), y1 = at(y + (GROUND.y + GROUND.h) * per)
    if ((x1 - x0 + 1) * (y1 - y0 + 1) > 9) continue
    for (let i = x0; i <= x1; i++) for (let j = y0; j <= y1; j++) tiles.push({ z, x: i, y: j })
  }
  return { point: ([px, py]: Point): Point => [(px - x) / per, (py - y) / per], tiles, metersPerPoint: per * across }
}

/** Protocol Buffers, stopping quietly at the end of whatever it's given. */
class Reader {
  wire = 0
  constructor(readonly bytes: Uint8Array, public at = 0, readonly end = bytes.length) {}
  number() {
    let value = 0, scale = 1
    while (this.at < this.end) {
      const b = this.bytes[this.at++]
      value += (b & 0x7f) * scale
      if (b < 0x80) break
      scale *= 128
    }
    return value
  }
  next() { if (this.at >= this.end) return 0; const tag = this.number(); this.wire = tag & 7; return Math.floor(tag / 8) }
  block() { const length = this.number(), start = this.at; this.at = Math.min(this.end, start + length); return new Reader(this.bytes, start, this.at) }
  text() { const b = this.block(); return new TextDecoder().decode(this.bytes.subarray(b.at, b.end)) }
  skip() {
    if (this.wire === 0) this.number()
    else if (this.wire === 2) this.block()
    else this.at = this.wire === 1 ? this.at + 8 : this.wire === 5 ? this.at + 4 : this.end
  }
}

/** Calls back for each line or outline in the named layers of a Mapbox vector tile, with points from 0 to 1 across it. */
function readTile(bytes: Uint8Array, wanted: Set<string>, found: (layer: string, tags: Record<string, string>, isArea: boolean, lines: Point[][]) => void) {
  const tile = new Reader(bytes)
  for (let field; (field = tile.next());) {
    if (field !== 3) { tile.skip(); continue }
    const layer = tile.block(), start = layer.at
    // The name comes first in practice; look for it before reading everything else.
    let name = ''
    for (let f; !name && (f = layer.next());) f === 1 ? name = layer.text() : layer.skip()
    if (!wanted.has(name)) continue
    layer.at = start
    const features: Reader[] = [], keys: string[] = [], values: string[] = []
    let extent = 4096
    for (let f; (f = layer.next());) {
      if (f === 2) features.push(layer.block())
      else if (f === 3) keys.push(layer.text())
      else if (f === 4) { const v = layer.block(); let text = ''; for (let g; (g = v.next());) g === 1 ? text = v.text() : v.skip(); values.push(text) }
      else if (f === 5) extent = layer.number()
      else layer.skip()
    }
    for (const f of features) {
      const tags: Record<string, string> = {}
      let type = 0, shape: Reader | null = null
      for (let g; (g = f.next());) {
        if (g === 2) { const t = f.block(); while (t.at < t.end) { const k = keys[t.number()], v = values[t.number()]; if (k) tags[k] = v } }
        else if (g === 3) type = f.number()
        else if (g === 4) shape = f.block()
        else f.skip()
      }
      if (!shape || (type !== 2 && type !== 3)) continue
      const lines: Point[][] = []
      let line: Point[] = [], x = 0, y = 0
      const signed = (n: number) => n % 2 ? -(n + 1) / 2 : n / 2
      while (shape.at < shape.end) {
        const command = shape.number(), kind = command & 7
        if (kind === 7) { if (line.length) line.push(line[0]); continue }
        for (let i = command >> 3; i > 0 && shape.at < shape.end; i--) {
          x += signed(shape.number()); y += signed(shape.number())
          if (kind === 1) { if (line.length > 1) lines.push(line); line = [] }
          line.push([x / extent, y / extent])
        }
      }
      if (line.length > 1) lines.push(line)
      found(name, tags, type === 3, lines)
    }
  }
}

/** Streets joined where they meet, to follow on foot from one stop to the next. */
class Streets {
  private points: Point[] = []
  private edges: [number, number][][] = []
  private ids = new Map<string, number>()
  constructor(private grain: number) {}
  private id(p: Point) {
    const key = `${Math.round(p[0] / this.grain)},${Math.round(p[1] / this.grain)}`
    let id = this.ids.get(key)
    if (id === undefined) { this.ids.set(key, id = this.points.length); this.points.push(p); this.edges.push([]) }
    return id
  }
  private lines: Point[][] = []
  add(line: Point[]) { this.lines.push(line) }
  /** Joins everything up. A street can meet another partway along, and tiles cut streets at their edges, so each is split at the corners that touch it. */
  private join(reach: number) {
    const side = 6, cell = (v: number) => Math.floor(v / side), grid = new Map<string, Point[]>()
    for (const p of this.lines.flat()) {
      const key = `${cell(p[0])},${cell(p[1])}`, list = grid.get(key)
      list ? list.push(p) : grid.set(key, [p])
    }
    for (const line of this.lines) for (let i = 1; i < line.length; i++) {
      const a = line[i - 1], b = line[i], dx = b[0] - a[0], dy = b[1] - a[1], long = dx * dx + dy * dy
      if (!long) continue
      const on: [number, number][] = [[0, this.id(a)]]
      for (let x = cell(Math.min(a[0], b[0]) - reach); x <= cell(Math.max(a[0], b[0]) + reach); x++) for (let y = cell(Math.min(a[1], b[1]) - reach); y <= cell(Math.max(a[1], b[1]) + reach); y++) {
        for (const p of grid.get(`${x},${y}`) ?? []) {
          const t = ((p[0] - a[0]) * dx + (p[1] - a[1]) * dy) / long
          if (t > 0 && t < 1 && Math.hypot(a[0] + dx * t - p[0], a[1] + dy * t - p[1]) <= reach) on.push([t, this.id(p)])
        }
      }
      // Corners along a long street, so a stop halfway down it has somewhere to join.
      for (let k = 1, n = Math.floor(Math.sqrt(long) / 8); k <= n; k++) { const t = k / (n + 1); on.push([t, this.id([a[0] + dx * t, a[1] + dy * t])]) }
      on.sort((p, q) => p[0] - q[0]); on.push([1, this.id(b)])
      for (let k = 1; k < on.length; k++) {
        const [from, to] = [on[k - 1][1], on[k][1]]
        if (from === to) continue
        const d = Math.hypot(this.points[from][0] - this.points[to][0], this.points[from][1] - this.points[to][1])
        this.edges[from].push([to, d]); this.edges[to].push([from, d])
      }
    }
  }
  /** Corners that hang together with most of the others, rather than some courtyard's. */
  private main() {
    const group = new Int32Array(this.points.length).fill(-1)
    let best = -1, most = 0
    for (let s = 0; s < group.length; s++) {
      if (group[s] >= 0) continue
      const queue = [s]
      let size = 0
      group[s] = s
      while (queue.length) { size++; for (const [to] of this.edges[queue.pop()!]) if (group[to] < 0) { group[to] = s; queue.push(to) } }
      if (size > most) [best, most] = [s, size]
    }
    return (i: number) => group[i] === best
  }
  /** The walk between each pair of stops, or straight there when the streets don't lead there sensibly. */
  legs(stops: Point[], reach: number): Point[][] {
    this.join(this.grain * 2)
    const isMain = this.main()
    const doors = stops.map(p => {
      let best = -1, near = reach
      this.points.forEach((q, i) => { const d = Math.hypot(q[0] - p[0], q[1] - p[1]); if (d < near && isMain(i)) [best, near] = [i, d] })
      return best
    })
    return stops.slice(1).map((to, i) => {
      const from = stops[i], a = doors[i], b = doors[i + 1], straight = Math.hypot(from[0] - to[0], from[1] - to[1])
      if (a < 0 || b < 0 || a === b) return [from, to]
      const [pa, pb] = [this.points[a], this.points[b]]
      if (Math.hypot(pa[0] - from[0], pa[1] - from[1]) + Math.hypot(pb[0] - to[0], pb[1] - to[1]) > 2 * straight) return [from, to]
      const way = this.way(a, b, 3 * straight + reach)
      return way ? [from, ...way, to] : [from, to]
    })
  }
  private way(start: number, goal: number, limit: number) {
    const cost = new Map([[start, 0]]), before = new Map<number, number>(), end = this.points[goal], open: [number, number][] = [[0, start]], done = new Set<number>()
    while (open.length) {
      // A short list, so sorting it is quicker than keeping a heap.
      let k = 0
      for (let i = 1; i < open.length; i++) if (open[i][0] < open[k][0]) k = i
      const node = open[k][1]
      open[k] = open[open.length - 1]; open.pop()
      if (node === goal) { const way = [goal]; while (before.has(way[0])) way.unshift(before.get(way[0])!); return way.map(i => this.points[i]) }
      if (done.has(node)) continue
      done.add(node)
      for (const [to, d] of this.edges[node]) {
        const there = cost.get(node)! + d, total = there + Math.hypot(this.points[to][0] - end[0], this.points[to][1] - end[1])
        if (total > limit || there >= (cost.get(to) ?? Infinity)) continue
        cost.set(to, there); before.set(to, node); open.push([total, to])
      }
    }
    return null
  }
}

/** The walk over its streets as an SVG. `tiles` holds what could be fetched; without any, it's the stops on plain paper. */
export function drawTicket(stops: Stop[], pair: Pair, tiles: Map<string, Uint8Array>) {
  const f = frame(stops), pale = isPale(pair), keep = 8
  const water: string[] = [], park: string[] = [], major: string[] = [], street: string[] = [], path: string[] = []
  const spots = stops.map(s => f.point(world(s))), streets = new Streets(Math.max(0.05, 1 / f.metersPerPoint))
  const inside = (l: Point[]) => { const b = around(l); return b.x < GROUND.x + GROUND.w + keep && b.x + b.w > GROUND.x - keep && b.y < GROUND.y + GROUND.h + keep && b.y + b.h > GROUND.y - keep }
  const d = (l: Point[], close = false) => {
    let out = '', lx = NaN, ly = NaN
    l.forEach((p, i) => {
      if (i && i < l.length - 1 && Math.abs(p[0] - lx) + Math.abs(p[1] - ly) < 0.8) return
      out += `${i ? 'L' : 'M'}${Math.round(p[0] * 10) / 10} ${Math.round(p[1] * 10) / 10}`; [lx, ly] = p
    })
    return close ? `${out}Z` : out
  }
  for (const t of f.tiles) {
    const bytes = tiles.get(`${t.z}/${t.x}/${t.y}`), n = 2 ** t.z
    if (bytes) readTile(bytes, new Set(['water', 'landcover', 'landuse', 'transportation']), (layer, tags, isArea, raw) => {
      const kind = tags.class ?? ''
      const lines = raw.map(l => l.map(p => f.point([(t.x + p[0]) / n, (t.y + p[1]) / n]))).filter(inside)
      if (!lines.length) return
      if (layer === 'water' && isArea && kind !== 'swimming_pool') water.push(lines.map(l => d(l, true)).join(''))
      else if ((layer === 'landcover' && ['grass', 'wood'].includes(kind) || layer === 'landuse' && ['pitch', 'playground', 'cemetery', 'park', 'garden'].includes(kind)) && isArea) park.push(lines.map(l => d(l, true)).join(''))
      else if (layer === 'transportation' && !isArea && tags.brunnel !== 'tunnel' && !['corridor', 'platform'].includes(tags.subclass)) {
        const to = ['motorway', 'trunk', 'primary', 'secondary'].includes(kind) ? major : ['tertiary', 'minor', 'busway'].includes(kind) || (kind === 'path' && tags.subclass === 'pedestrian') ? street : ['service', 'path', 'track'].includes(kind) ? path : null
        if (!to) return
        for (const l of lines) { to.push(d(l)); if (kind !== 'motorway') streets.add(l) }
      }
    })
  }
  const legs = streets.legs(spots, 150 / f.metersPerPoint)
  // The part to show: the walk with room around it, never closer than a ticket's own view.
  const walk = around([...spots, ...legs.flat()]), size = Math.min(Math.max(walk.w + 90, (walk.h + 90) * 1.15, 320), GROUND.w), tall = Math.min(size / 1.15, GROUND.h)
  const clamp = (v: number, a: number, b: number) => Math.min(Math.max(v, a), b)
  const x = clamp(walk.x + walk.w / 2 - size / 2, GROUND.x, GROUND.x + GROUND.w - size), y = clamp(walk.y + walk.h / 2 - tall / 2, GROUND.y, GROUND.y + GROUND.h - tall)
  const zoom = size / 350, weight = f.metersPerPoint > 25 ? 0.5 : f.metersPerPoint > 12 ? 0.7 : 1
  const road = mix(pair.paper, '#ffffff', pale ? 0.72 : 0.3), r = (stops.length <= 9 ? 14 : stops.length <= 16 ? 11.5 : 5) * zoom
  const discs = push(spots, r * 2 + 3 * zoom).map((p, i) => `<circle cx="${p[0].toFixed(1)}" cy="${p[1].toFixed(1)}" r="${(r + 3 * zoom).toFixed(1)}" fill="${pair.paper}"/><circle cx="${p[0].toFixed(1)}" cy="${p[1].toFixed(1)}" r="${r.toFixed(1)}" fill="${pair.paper}" stroke="${pair.line}" stroke-width="${(3 * zoom).toFixed(1)}"/>${r / zoom > 10 ? `<text x="${p[0].toFixed(1)}" y="${(p[1] + r * 0.36).toFixed(1)}">${i + 1}</text>` : ''}`).join('')
  const way = legs.map(l => d(l)).join('')
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="${[x, y, size, tall].map(v => v.toFixed(1)).join(' ')}" preserveAspectRatio="xMidYMid slice" fill="none" stroke-linecap="round" stroke-linejoin="round"><rect x="${GROUND.x}" y="${GROUND.y}" width="${GROUND.w}" height="${GROUND.h}" fill="${pair.paper}"/><path fill="${mix(pair.paper, pair.shade, pale ? 0.55 : 0.42)}" d="${park.join('')}"/><path fill="${pale ? mix(pair.shade, pair.ink, 0.12) : mix(pair.paper, '#000000', 0.3)}" d="${water.join('')}"/><g stroke="${road}"><path stroke-width="1.1" stroke-opacity=".45" d="${path.join('')}"/><path stroke-width="${3 * weight}" d="${street.join('')}"/><path stroke-width="${6 * weight}" d="${major.join('')}"/></g><path stroke="${pair.paper}" stroke-width="${(13 * zoom).toFixed(1)}" d="${way}"/><path stroke="${pair.line}" stroke-width="${(7 * zoom).toFixed(1)}" d="${way}"/><g text-anchor="middle" font-family="system-ui,-apple-system,Helvetica,Arial,sans-serif" font-weight="800" font-size="${r.toFixed(1)}">${discs.replaceAll('<text ', `<text fill="${pair.line}" `)}</g></svg>`
}

/** Moves discs that would cover each other just far enough apart. */
function push(points: Point[], need: number) {
  const spots = points.map(p => [...p] as Point)
  for (let pass = 0, moved = true; pass < 60 && moved; pass++) {
    moved = false
    for (let a = 0; a < spots.length; a++) for (let b = a + 1; b < spots.length; b++) {
      let dx = spots[b][0] - spots[a][0], dy = spots[b][1] - spots[a][1], gap = Math.hypot(dx, dy)
      if (gap >= need) continue
      if (gap < 0.1) [dx, dy, gap] = [Math.cos(b), Math.sin(b), 1]
      const by = (need - Math.min(gap, need - 0.5)) / 2 / gap
      spots[a][0] -= dx * by; spots[a][1] -= dy * by; spots[b][0] += dx * by; spots[b][1] += dy * by
      moved = true
    }
  }
  return spots
}

/** A tour's map picture, drawn the first time it's asked for and then kept. */
export async function ticketImage(env: Env, id: string, accent: string | null, stops: Stop[]) {
  const pair = pairFor(id, accent), headers = { 'content-type': 'image/svg+xml; charset=utf-8', 'cache-control': 'public, max-age=86400', 'content-security-policy': "default-src 'none'" }
  const key = `poster/3-${(await sha256(`${pair.paper} ${stops.map(s => `${s.lat},${s.lng}`).join(';')}`)).slice(0, 24)}`
  const kept = await env.MEDIA.get(key)
  if (kept) return new Response(kept, { headers })
  const wanted = frame(stops).tiles, tiles = new Map<string, Uint8Array>()
  try {
    const { tiles: [template] } = await (await fetch('https://tiles.openfreemap.org/planet')).json<{ tiles: string[] }>()
    for (let i = 0; i < wanted.length; i += 4) { // at most four at once, as OpenFreeMap asks
      await Promise.all(wanted.slice(i, i + 4).map(async t => {
        const res = await fetch(template.replace('{z}', `${t.z}`).replace('{x}', `${t.x}`).replace('{y}', `${t.y}`))
        if (res.ok) tiles.set(`${t.z}/${t.x}/${t.y}`, new Uint8Array(await res.arrayBuffer()))
      }))
    }
  } catch (e) { console.error('No streets for a ticket', e) }
  const svg = drawTicket(stops, pair, tiles)
  if (tiles.size < wanted.length) return new Response(svg, { headers: { ...headers, 'cache-control': 'public, max-age=300' } })
  await env.MEDIA.put(key, svg, { expirationTtl: 180 * 86400 })
  return new Response(svg, { headers })
}
