import { applyD1Migrations } from 'cloudflare:test'
import { env } from 'cloudflare:workers'
import { CompactSign, SignJWT, createLocalJWKSet, exportJWK, exportPKCS8, generateKeyPair, importPKCS8 } from 'jose'
import { afterAll, beforeAll, describe, expect, it } from 'vitest'
import { issueToken, signInWithApple } from '../src/auth'
import worker from '../src/index'
import { readable } from '../src/pages'
import { drawTicket, pairFor } from '../src/ticket'
import { payOut } from '../src/sales'
import { leaf, leafKey, mid, root } from './appleChain.js'
import { sha256 } from '../src/util'

let alice, bob, aliceSession
const PNG = Uint8Array.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 1, 2, 3, 4])
const MP3 = Uint8Array.from([0x49, 0x44, 0x33, 4, 0, 0, 0, 0, 0, 0])
const stop = (title, lat = 51.5, lng = -0.14) => ({ title, lat, lng, text: `About ${title}` })

const raw = (method, path, { key, body, headers = {} } = {}) => worker.fetch(new Request(`https://tours.test${path}`, {
  method, body, headers: { ...(key ? { authorization: `Bearer ${key}` } : {}), ...headers },
}), env)
const call = async (method, path, key, body) => {
  const res = await raw(method, path, { key, body: body && JSON.stringify(body) })
  return { status: res.status, data: await res.json() }
}
const rpc = async (method, params, path = '/mcp', key = alice) =>
  (await raw('POST', path, { key, body: JSON.stringify({ jsonrpc: '2.0', id: 1, method, params }) })).json()
const tool = async (name, args) => {
  const { result } = await rpc('tools/call', { name, arguments: args })
  return result.isError ? result : JSON.parse(result.content[0].text)
}

beforeAll(async () => {
  await applyD1Migrations(env.DB, env.MIGRATIONS)
  for (const u of ['alice', 'bob']) await env.DB.prepare('INSERT INTO users (id,apple_sub,name,created_at) VALUES (?,?,?,0)').bind(u, `sub-${u}`, u).run()
  alice = (await issueToken(env, 'alice', 'agent', 'test')).secret
  aliceSession = (await issueToken(env, 'alice', 'session')).secret
  bob = (await issueToken(env, 'bob', 'agent', 'test')).secret
})

describe('sign in with Apple', () => {
  const setup = async () => {
    const { publicKey, privateKey } = await generateKeyPair('RS256')
    const keys = createLocalJWKSet({ keys: [{ ...await exportJWK(publicKey), kid: 'k', alg: 'RS256' }] })
    const sign = async (o = {}) => new SignJWT({ nonce: await sha256('a-long-raw-nonce') }).setProtectedHeader({ alg: 'RS256', kid: 'k' })
      .setIssuer('https://appleid.apple.com').setSubject('apple-1').setAudience(o.aud ?? env.APPLE_BUNDLE_ID).setExpirationTime(o.exp ?? '5m').sign(privateKey)
    return { keys, sign }
  }
  it('creates one account per Apple ID and keeps the name', async () => {
    const { keys, sign } = await setup()
    const a = await signInWithApple(env, { identity_token: await sign(), nonce: 'a-long-raw-nonce', name: 'Ana' }, keys)
    const b = await signInWithApple(env, { identity_token: await sign(), nonce: 'a-long-raw-nonce' }, keys)
    expect(b.user).toEqual({ id: a.user.id, name: 'Ana' })
    expect((await call('GET', '/v1/me', b.token)).data.name).toBe('Ana')
  })
  it('rejects another app, an expired token, and a wrong nonce', async () => {
    const { keys, sign } = await setup()
    const nonce = 'a-long-raw-nonce'
    await expect(signInWithApple(env, { identity_token: await sign({ aud: 'other.app' }), nonce }, keys)).rejects.toThrow()
    await expect(signInWithApple(env, { identity_token: await sign({ exp: '-5m' }), nonce }, keys)).rejects.toThrow()
    await expect(signInWithApple(env, { identity_token: await sign(), nonce: 'some-other-nonce!' }, keys)).rejects.toThrow()
  })
})

describe('tours', () => {
  it('builds a whole tour over MCP', async () => {
    const t = await tool('create_tour', { title: 'Palace', place: 'London', stops: [stop('One'), stop('Two')] })
    expect(t.stops.map(s => s.title)).toEqual(['One', 'Two'])
    const after = await tool('add_stops', { tour_id: t.id, stops: [stop('Three')] })
    const ids = after.stops.map(s => s.id)
    const sorted = await tool('reorder_stops', { tour_id: t.id, stop_ids: [ids[2], ids[0], ids[1]] })
    expect(sorted.stops.map(s => s.title)).toEqual(['Three', 'One', 'Two'])
    const edited = await tool('update_stop', { tour_id: t.id, stop_id: ids[0], title: 'Uno' })
    expect(edited.stops[1]).toMatchObject({ title: 'Uno', text: 'About One', lat: 51.5 })
    const img = await tool('add_media', { tour_id: t.id, stop_id: ids[0], kind: 'image', data_base64: btoa(String.fromCharCode(...PNG)), credit: 'Me' })
    const up = await tool('create_upload', { tour_id: t.id, stop_id: ids[0], kind: 'audio', caption: 'Hello' })
    const path = new URL(up.upload_url).pathname
    expect((await raw('PUT', path, { body: 'not audio' })).status).toBe(415)
    expect((await raw('PUT', path, { body: MP3 })).status).toBe(200) // still usable after a bad attempt
    expect((await raw('PUT', path, { body: MP3 })).status).toBe(404) // but only once
    const full = await tool('get_tour', { tour_id: t.id })
    expect(full.cover_media_id).toBe(img.id)
    expect(full.stops[1].media.map(m => [m.kind, m.mime])).toEqual([['image', 'image/png'], ['audio', 'audio/mpeg']])
    expect(full.revision).toBeGreaterThan(t.revision)
  })

  it('lays out and annotates photos', async () => {
    const t = await tool('create_tour', { title: 'T', stops: [stop('A'), { ...stop('B'), photo_layout: 'stack' }] })
    expect(t.stops.map(s => s.photo_layout)).toEqual(['carousel', 'stack'])
    const [a, b] = t.stops.map(s => s.id)
    const data_base64 = btoa(String.fromCharCode(...PNG)), point = { x: 0.25, y: 0.5, radius: 0.1, label: '<b>Door</b>' }
    const first = await tool('add_media', { tour_id: t.id, stop_id: a, kind: 'image', data_base64 })
    const r = await tool('add_photos', { tour_id: t.id, stop_id: b, layout: 'grid', photos: [
      { data_base64, caption: 'one', annotations: [point] }, { data_base64: btoa('not an image') }, { data_base64, caption: 'two' }] })
    expect(r.added).toHaveLength(2)
    expect(r.failed).toMatchObject([{ index: 1 }])
    expect(r.stop).toMatchObject({ photo_layout: 'grid', media: [{ caption: 'one', annotations: [point] }, { caption: 'two', annotations: [] }] })

    const sorted = await tool('reorder_photos', { tour_id: t.id, stop_id: b, media_ids: [r.added[1], r.added[0]] })
    expect(sorted.stops[1].media.map(m => m.caption)).toEqual(['two', 'one'])
    expect(sorted.cover_media_id).toBe(first.id)
    expect(await tool('reorder_photos', { tour_id: t.id, stop_id: b, media_ids: [first.id, r.added[0]] })).toMatchObject({ isError: true })

    const html = await (await raw('GET', `/t/${t.id}`)).text()
    expect(html).toContain('class="photos grid"')
    expect(html).toContain('left:25%;top:50%')
    expect(html).not.toContain('<b>Door')

    const edited = await tool('update_media', { tour_id: t.id, media_id: r.added[0], caption: 'uno' })
    expect(edited.stops[1].media[1]).toMatchObject({ caption: 'uno', annotations: [point] })
    const cleared = await tool('update_media', { tour_id: t.id, media_id: r.added[0], annotations: [] })
    expect(cleared.stops[1].media[1]).toMatchObject({ caption: 'uno', annotations: [] })
    expect((await call('PATCH', `/v1/tours/${t.id}/media/${first.id}`, alice, { annotations: [{ ...point, x: 2 }] })).status).toBe(400)

    const up = await tool('create_upload', { tour_id: t.id, stop_id: a, kind: 'image', annotations: [point] })
    await raw('PUT', new URL(up.upload_url).pathname, { body: PNG })
    const voice = await tool('add_media', { tour_id: t.id, stop_id: a, kind: 'audio', data_base64: btoa(String.fromCharCode(...MP3)) })
    expect((await tool('get_tour', { tour_id: t.id })).stops[0].media[1].annotations).toEqual([point])
    expect(await tool('update_media', { tour_id: t.id, media_id: voice.id, annotations: [point] })).toMatchObject({ isError: true })

    await tool('update_tour', { tour_id: t.id, anyone_can_edit: false })
    expect((await call('PATCH', `/v1/tours/${t.id}/media/${first.id}`, bob, { caption: 'x' })).status).toBe(403)
    expect((await call('POST', `/v1/tours/${t.id}/stops/${a}/photos`, bob, { photos: [{ data_base64 }] })).status).toBe(403)
  })

  it('puts tours inside tours', async () => {
    const inner = await tool('create_tour', { title: 'The <i>Roof</i>', stops: [stop('Ramp'), stop('View')] })
    const outer = await tool('create_tour', { title: 'City', stops: [{ ...stop('Setas'), detail_tour_id: inner.id }, stop('Bridge')] })
    expect(outer.stops[0].detail_tour).toEqual({ id: inner.id, title: 'The <i>Roof</i>', stop_count: 2, cover_media_id: null, share_url: `https://tours.varunrau.com/t/${inner.id}` })
    expect(outer.stops[1].detail_tour).toBeNull()
    const listed = (await tool('list_tours', {})).tours
    expect(listed.find(t => t.id === inner.id).part_of).toEqual([outer.id])
    expect(listed.find(t => t.id === outer.id).part_of).toEqual([])
    const html = await (await raw('GET', `/t/${outer.id}`)).text()
    // They open in place, and lead on to the next stop, rather than to a second tour page.
    expect(html).toContain('Look closer · 2 extras')
    expect(html).toContain('id="stop-1-extra-2"')
    expect(html).toContain('href="#stop-2">Continue to Stop 2</a>')
    expect(html).not.toContain(`href="/t/${inner.id}"`)
    expect(html).not.toContain('<i>Roof')
    expect(await (await raw('GET', `/t/${outer.id}/${outer.stops[0].id}`)).text()).toContain(`href="/t/${outer.id}#stop-2">Continue to Stop 2</a>`)
    expect(await (await raw('GET', `/t/${inner.id}`)).text()).not.toContain('Look closer')

    // No loops, however long, and no missing tours.
    const set = (tour_id, stop_id, detail_tour_id) => tool('update_stop', { tour_id, stop_id, detail_tour_id })
    expect(await set(inner.id, inner.stops[0].id, inner.id)).toMatchObject({ isError: true })
    expect(await set(inner.id, inner.stops[0].id, outer.id)).toMatchObject({ isError: true })
    expect(await set(inner.id, inner.stops[0].id, 'nope')).toMatchObject({ isError: true })
    expect(await tool('add_stops', { tour_id: inner.id, stops: [{ ...stop('X'), detail_tour_id: outer.id }] })).toMatchObject({ isError: true })
    const third = await tool('create_tour', { title: 'Third', stops: [stop('A')] })
    expect((await set(inner.id, inner.stops[0].id, third.id)).stops[0].detail_tour.id).toBe(third.id)
    expect(await set(third.id, third.stops[0].id, outer.id)).toMatchObject({ isError: true })

    // A change deep inside updates every tour around it.
    const before = (await tool('get_tour', { tour_id: outer.id })).revision
    await tool('update_tour', { tour_id: third.id, title: 'Third!' })
    expect((await tool('get_tour', { tour_id: outer.id })).revision).toBe(before + 1)

    // Other stop edits leave it alone, an empty string removes it, and deleting it keeps the stop.
    expect((await tool('update_stop', { tour_id: outer.id, stop_id: outer.stops[0].id, title: 'Las Setas' })).stops[0].detail_tour.id).toBe(inner.id)
    expect((await set(inner.id, inner.stops[0].id, '')).stops[0].detail_tour).toBeNull()
    await tool('delete_tour', { tour_id: inner.id })
    const after = await tool('get_tour', { tour_id: outer.id })
    expect(after.stops[0]).toMatchObject({ title: 'Las Setas', detail_tour: null })
    expect(after.revision).toBeGreaterThan(before + 1)
  })

  it('keeps word times that fit the text', async () => {
    const t = await tool('create_tour', { title: 'T', stops: [{ ...stop('A'), text: 'See **the  gate**.\n\nMore [on it](https://x.test/a b)' }] })
    const at = { tour_id: t.id, stop_id: t.stops[0].id }, data_base64 = btoa(String.fromCharCode(...MP3)), word_times = [0, 0.3, 0.5, 1.4, 1.6, 1.8]
    expect(await tool('add_media', { ...at, kind: 'audio', data_base64, word_times: [0, 1] })).toMatchObject({ isError: true })
    expect(await tool('add_media', { ...at, kind: 'audio', data_base64, word_times: [0, 3, 2, 4, 5, 6] })).toMatchObject({ isError: true })
    expect(await tool('add_media', { tour_id: t.id, kind: 'audio', data_base64, word_times })).toMatchObject({ isError: true })
    const up = await tool('create_upload', { ...at, kind: 'audio', word_times })
    await raw('PUT', new URL(up.upload_url).pathname, { body: MP3 })
    const [voice] = (await tool('get_tour', { tour_id: t.id })).stops[0].media
    expect(voice.word_times).toEqual(word_times)
    expect((await tool('update_media', { tour_id: t.id, media_id: voice.id, word_times: [] })).stops[0].media[0].word_times).toBeNull()
    await tool('update_media', { tour_id: t.id, media_id: voice.id, word_times })
    expect((await tool('update_stop', { ...at, text: 'A new text' })).stops[0].media[0].word_times).toBeNull()
  })

  it('colours a tour with a readable accent', async () => {
    const t = await tool('create_tour', { title: 'T', accent_color: '#B5472F' })
    expect(t.accent_color).toBe('#B5472F')
    expect(await (await raw('GET', `/t/${t.id}`)).text()).toContain(`--fill:${pairFor(t.id, '#B5472F').paper}`)
    expect(await tool('update_tour', { tour_id: t.id, accent_color: 'red;}' })).toMatchObject({ isError: true })
    expect((await tool('update_tour', { tour_id: t.id, accent_color: '' })).accent_color).toBeNull()
    expect(readable('#0B6E5B', false)).toBe('#0b6e5b') // already fine, so left alone
    expect(readable('#FFFF00', false)).not.toBe('#ffff00')
    expect(readable('#000000', true)).not.toBe('#000000')
  })

  it('lets anyone read by link, and edit unless the owner turns that off', async () => {
    const { data: t } = await call('POST', '/v1/tours', alice, { title: '<script>x</script>', stops: [stop('A')] })
    expect((await call('GET', `/v1/tours/${t.id}`)).data).toMatchObject({ id: t.id, is_owner: false, anyone_can_edit: true })
    expect((await call('GET', `/v1/tours/${t.id}`, alice)).data.is_owner).toBe(true)
    expect(await (await raw('GET', `/t/${t.id}`)).text()).not.toContain('<script>')
    expect((await call('PATCH', `/v1/tours/${t.id}`, bob, { title: 'Better' })).data).toMatchObject({ title: 'Better', is_owner: false })
    expect((await call('POST', `/v1/tours/${t.id}/stops`, bob, { stops: [stop('B')] })).data.stops).toHaveLength(2)
    // Still the owner's alone: deleting the tour and this setting.
    expect((await call('DELETE', `/v1/tours/${t.id}`, bob)).status).toBe(403)
    expect((await call('PATCH', `/v1/tours/${t.id}`, bob, { anyone_can_edit: false })).status).toBe(403)
    expect((await call('PATCH', `/v1/tours/${t.id}`, null, { title: 'x' })).status).toBe(401)
    expect((await call('PATCH', `/v1/tours/${t.id}`, alice, { anyone_can_edit: false })).data.anyone_can_edit).toBe(false)
    expect((await call('PATCH', `/v1/tours/${t.id}`, bob, { title: 'mine' })).status).toBe(403)
    expect((await call('POST', `/v1/tours/${t.id}/uploads`, bob, { kind: 'audio' })).status).toBe(403)
    // The path decides which tour is edited, not the body.
    const { data: other } = await call('POST', '/v1/tours', bob, { title: 'Bob' })
    expect((await call('PATCH', `/v1/tours/${t.id}`, bob, { tour_id: other.id, title: 'mine' })).status).toBe(403)
  })

  it('explains invalid input', async () => {
    expect((await tool('create_tour', { title: 'T', stops: [{ title: 'S', lat: 120, lng: 0 }] }))).toMatchObject({ isError: true })
    const r = await call('POST', '/v1/tours', alice, { titel: 'T' })
    expect(r.status).toBe(400)
    expect(r.data.error).toContain('title')
  })

  it('serves byte ranges and deletes files with their tour', async () => {
    const { data: t } = await call('POST', '/v1/tours', alice, { title: 'T' })
    const { data: m } = await call('POST', `/v1/tours/${t.id}/media`, alice, { kind: 'image', data_base64: btoa(String.fromCharCode(...PNG)) })
    const part = await raw('GET', `/media/${m.id}`, { headers: { range: 'bytes=1-3' } })
    expect([part.status, part.headers.get('content-range'), await part.text()]).toEqual([206, 'bytes 1-3/12', 'PNG'])
    expect((await raw('GET', `/media/${m.id}`, { headers: { range: 'bytes=99-' } })).status).toBe(416)
    await call('DELETE', `/v1/tours/${t.id}`, alice)
    expect(await env.MEDIA.get(`media/${m.id}`)).toBeNull()
  })

  it('refuses to import from private addresses', async () => {
    const { data: t } = await call('POST', '/v1/tours', alice, { title: 'T' })
    for (const url of ['http://example.com/a.png', 'https://127.0.0.1/a', 'https://localhost/a', 'https://[::1]/a', 'https://x.internal/a']) {
      expect((await call('POST', `/v1/tours/${t.id}/media`, alice, { kind: 'image', url })).status).toBe(400)
    }
  })
})

it('keeps the sources of a tour and its stops', async () => {
  const page = { title: 'Wiki', url: 'https://en.wikipedia.org/wiki/Seville', notes: 'It has a <river>.' }
  const { data: t } = await call('POST', '/v1/tours', alice, { title: 'Sourced', sources: [page], stops: [{ ...stop('A'), sources: [page, { title: 'B', url: 'https://b.example/x' }] }, stop('B')] })
  expect(t.sources).toEqual([page])
  expect(t.stops.map(s => s.sources.length)).toEqual([2, 0])
  const path = `/v1/tours/${t.id}/stops/${t.stops[1].id}`
  const { data: changed } = await call('PATCH', path, alice, { sources: [page] })
  expect(changed.stops[1].sources).toEqual([page])
  expect(changed.revision).toBe(t.revision + 1)
  expect((await call('PATCH', path, alice, { title: 'C' })).data.stops[1].sources).toEqual([page])
  expect((await call('PATCH', `/v1/tours/${t.id}`, alice, { sources: [] })).data.sources).toEqual([])
  for (const url of ['http://a.example', 'javascript:alert(1)', 'https://127.0.0.1/', 'https://[::1]/', 'https://printer.local/', 'https://localhost/', 'https://u:p@a.example/', 'nope']) {
    expect((await call('PATCH', path, alice, { sources: [{ title: 'X', url }] })).status, url).toBe(400)
  }
  expect(await (await raw('GET', `/t/${t.id}`)).text()).toContain('<a href="https://en.wikipedia.org/wiki/Seville" rel="noopener nofollow">Wiki</a>')
})

describe('accounts', () => {
  it('saves shared tours', async () => {
    const { data: t } = await call('POST', '/v1/tours', bob, { title: 'Shared' })
    await call('PUT', `/v1/saved/${t.id}`, aliceSession)
    expect((await call('GET', '/v1/tours', aliceSession)).data.tours.find(x => x.id === t.id)).toMatchObject({ is_owner: false, author: 'bob' })
    await call('DELETE', `/v1/saved/${t.id}`, aliceSession)
    expect((await call('GET', '/v1/tours', aliceSession)).data.tours.some(x => x.id === t.id)).toBe(false)
  })
  it('creates and revokes agent keys, which cannot manage the account', async () => {
    const { data: k } = await call('POST', '/v1/agent-keys', aliceSession, { label: 'Claude' })
    expect((await rpc('tools/list', {}, `/mcp/${k.key}`, null)).result.tools).toHaveLength(19)
    expect((await call('GET', '/v1/agent-keys', k.key)).status).toBe(404)
    expect((await call('DELETE', '/v1/me', k.key)).status).toBe(404)
    await call('DELETE', `/v1/agent-keys/${k.id}`, aliceSession)
    expect((await call('GET', '/v1/tours', k.key)).status).toBe(401)
  })
  it('deletes an account with everything in it', async () => {
    await env.DB.prepare("INSERT INTO users (id,apple_sub,name,created_at) VALUES ('carl','sub-carl','carl',0)").run()
    const key = (await issueToken(env, 'carl', 'session')).secret
    const { data: t } = await call('POST', '/v1/tours', key, { title: 'T', stops: [stop('A')] })
    await call('DELETE', '/v1/me', key)
    expect((await call('GET', `/v1/tours/${t.id}`)).status).toBe(404)
    expect((await call('GET', '/v1/me', key)).status).toBe(401)
  })
})

it('speaks MCP', async () => {
  expect((await rpc('initialize', { protocolVersion: '2025-06-18' })).result).toMatchObject({ protocolVersion: '2025-06-18', serverInfo: { name: 'tour-guide' } })
  expect((await rpc('nope')).error.code).toBe(-32601)
  expect((await raw('POST', '/mcp', { key: alice, body: JSON.stringify({ jsonrpc: '2.0', method: 'notifications/initialized' }) })).status).toBe(202)
  expect((await raw('GET', '/mcp', { key: alice })).status).toBe(405)
  expect((await raw('POST', '/mcp', { body: '{}' })).status).toBe(401)
})

it('documents every operation', async () => {
  const text = await (await raw('GET', '/docs')).text()
  const { data: spec } = await call('GET', '/openapi.json')
  const ids = Object.values(spec.paths).flatMap(p => Object.values(p).map(o => o.operationId))
  expect(ids).toHaveLength(20)
  for (const i of ids.filter(x => x !== 'upload_file')) expect(text).toContain(`### ${i}`)
})

it('keeps photo credits out of the captions', async () => {
  const { data: t } = await call('POST', '/v1/tours', alice, { title: 'Credits', stops: [stop('One'), stop('Two')] })
  const png = btoa(String.fromCharCode(...PNG))
  for (const m of [{ caption: 'The gate', credit: 'Jane Doe, CC BY 4.0' }, { caption: 'The wall' }]) {
    expect((await call('POST', `/v1/tours/${t.id}/media`, alice, { stop_id: t.stops[1].id, kind: 'image', data_base64: png, ...m })).status).toBe(200)
  }
  const html = await (await raw('GET', `/t/${t.id}`)).text()
  expect(html).toContain('<figcaption class="soft">The gate</figcaption>')
  expect(html.match(/Jane Doe/g)).toHaveLength(1)
  expect(html).toContain('<li>Stop 2, The gate: Jane Doe, CC BY 4.0</li>')
  expect(html).toContain('href="#stop-2"')
})

it('shows the privacy policy to anyone', async () => {
  const page = await raw('GET', '/privacy')
  expect(page.status).toBe(200)
  expect(await page.text()).toContain('<h1>Privacy</h1>')
})

it('keeps tips, and shows them on the tour page', async () => {
  const tips = [{ title: 'What to wear', text: 'Comfortable shoes: the streets are **cobbled**.' }]
  const { data: t } = await call('POST', '/v1/tours', alice, { title: 'Hungry', tips })
  expect(t).toMatchObject({ tips })
  expect(t.restaurants).toBeUndefined()
  const html = await (await raw('GET', `/t/${t.id}`)).text()
  expect(html).toContain('<strong>Before you go</strong><span>What to wear</span></summary><h3>What to wear</h3><p>Comfortable shoes: the streets are <strong>cobbled</strong>.</p>')
  const { data: cleared } = await call('PATCH', `/v1/tours/${t.id}`, alice, { tips: [] })
  expect(cleared).toMatchObject({ tips: [] })
  expect(await (await raw('GET', `/t/${t.id}`)).text()).not.toContain('Before you go')
})

it('keeps a tour private for a place until someone there accepts it', async () => {
  const { data: inner } = await call('POST', '/v1/tours', alice, { title: 'Crypt', stops: [stop('Tomb')] })
  const { data: t } = await call('POST', '/v1/tours', alice, { title: 'Old Church', place: 'St Mary’s', stops: [{ ...stop('Nave'), detail_tour_id: inner.id }] })
  expect((await call('POST', `/v1/tours/${t.id}/invites`, bob)).status).toBe(403)
  const first = (await call('POST', `/v1/tours/${t.id}/invites`, alice)).data
  const { data: invite } = await call('POST', `/v1/tours/${t.id}/invites`, alice)
  expect(invite.preview_url).toBe(`https://tours.varunrau.com/t/${t.id}`)
  // Only the newest link works, and nobody else can edit in the meantime.
  expect((await call('POST', `/v1/invites/${first.claim_url.split('/').pop()}`, aliceSession)).status).toBe(404)
  expect((await call('PATCH', `/v1/tours/${t.id}`, bob, { title: 'x' })).status).toBe(403)
  expect((await call('GET', `/v1/tours/${t.id}`)).data.preview).toBe(true)
  expect(await (await raw('GET', `/t/${t.id}`)).text()).toContain('Private preview made for St Mary’s')
  const code = invite.claim_url.split('/').pop()
  const page = await (await raw('GET', `/claim/${code}`)).text()
  expect(page).toContain('An audio guide for St Mary’s')
  expect(page).toContain(`href="tourguide://claim/${code}"`)

  expect((await call('GET', `/v1/invites/${code}`)).data).toEqual({ tour_id: t.id, title: 'Old Church', place: 'St Mary’s', accepted: false })
  // Accepting is done in the app, signed in: an agent can't do it.
  expect((await call('POST', `/v1/invites/${code}`, bob)).status).toBe(404)
  const bobSession = (await issueToken(env, 'bob', 'session')).secret
  expect((await call('POST', `/v1/invites/${code}`, bobSession)).data).toEqual({ tour_id: t.id })
  expect((await call('PATCH', `/v1/tours/${t.id}`, bob, { title: 'Our Church' })).data.title).toBe('Our Church')
  expect((await call('PATCH', `/v1/tours/${inner.id}`, bob, { title: 'Our Crypt' })).data.title).toBe('Our Crypt')
  expect((await call('DELETE', `/v1/tours/${t.id}`, bob)).status).toBe(403)
  expect((await call('GET', `/v1/tours/${t.id}`)).data.preview).toBe(false)
  expect((await call('GET', '/v1/tours', bob)).data.tours.map(x => x.id)).toContain(t.id)
  // One place, one acceptance.
  await env.DB.prepare("INSERT INTO users (id,apple_sub,name,created_at) VALUES ('carol','sub-carol','carol',0)").run()
  const carol = (await issueToken(env, 'carol', 'session')).secret
  expect((await call('POST', `/v1/invites/${code}`, carol)).status).toBe(410)
  expect(await (await raw('GET', `/claim/${code}`)).text()).toContain('has been accepted')
})

it('shows extras in the tour’s language, and names their photographers', async () => {
  const { data: inner } = await call('POST', '/v1/tours', alice, { title: 'Up Close', language: 'en', stops: [stop('Door')] })
  const { data: t } = await call('POST', '/v1/tours', alice, { title: 'Walk', language: 'en', stops: [{ ...stop('Gate'), detail_tour_id: inner.id }] })
  await call('POST', `/v1/tours/${inner.id}/stops/${inner.stops[0].id}/photos`, alice, { photos: [{ data_base64: btoa(String.fromCharCode(...PNG)), credit: 'Ana Ruiz' }] })
  for (const [tour, title, name] of [[inner, 'De cerca', 'Puerta'], [t, 'Paseo', 'Verja']]) {
    await call('PUT', `/v1/tours/${tour.id}/translations/es`, alice, { title, stops: [{ stop_id: tour.stops[0].id, title: name, text: 'Hola.' }] })
  }
  const spanish = await (await raw('GET', `/t/${t.id}?lang=es`)).text()
  expect(spanish).toContain('<h3>De cerca</h3>')
  expect(spanish).toContain('Puerta')
  const english = await (await raw('GET', `/t/${t.id}`)).text()
  expect(english).toContain('<h3>Up Close</h3>')
  expect(english).toContain('Look closer · 1 extra<')
  expect(english).toContain('Stop 1, extra 1: Ana Ruiz')
  expect(english).not.toContain('Continue to Stop')
})

it('shows one stop on its own page', async () => {
  const { data: t } = await call('POST', '/v1/tours', alice, { title: 'Walk', stops: [stop('Gate'), { ...stop('Tower'), text: 'The **tall** one.' }] })
  const html = await (await raw('GET', `/t/${t.id}/${t.stops[1].id}`)).text()
  expect(html).toContain('<meta property="og:title" content="Tower">')
  expect(html).toContain('<meta property="og:description" content="The tall one.">')
  expect(html).toContain(`Stop 2 of 2 in <a href="/t/${t.id}">Walk</a>`)
  expect(html).toContain(`href="tourguide://t/${t.id}/${t.stops[1].id}"`)
  expect(html).not.toContain('Gate')
  expect((await raw('GET', `/t/${t.id}/nope`)).status).toBe(404)
  const site = await (await raw('GET', '/.well-known/apple-app-site-association')).json()
  expect(site.applinks.details[0].components).toContainEqual({ '/': '/t/*/*' })
  expect(site.applinks.details[0].components).toContainEqual({ '/': '/claim/*' })
})

it("uses a tour's own map image", async () => {
  const { data: t } = await call('POST', '/v1/tours', alice, { title: 'Museum', stops: [{ ...stop('Hall'), map_x: 0.2, map_y: 0.75 }, stop('Garden')] })
  const png = btoa(String.fromCharCode(...PNG))
  const { data: withPlan } = await call('POST', `/v1/tours/${t.id}/media`, alice, { kind: 'image', data_base64: png, caption: 'Ground floor' })
  const plan = withPlan.id
  const { data: onStop } = await call('POST', `/v1/tours/${t.id}/media`, alice, { stop_id: t.stops[1].id, kind: 'image', data_base64: png })
  expect((await call('PATCH', `/v1/tours/${t.id}`, alice, { map_media_id: onStop.id })).status).toBe(404)
  const { data: mapped } = await call('PATCH', `/v1/tours/${t.id}`, alice, { map_media_id: plan })
  expect(mapped.map_media_id).toBe(plan)
  expect(mapped.cover_media_id).not.toBe(plan)
  expect(mapped.stops.map(s => [s.map_x, s.map_y])).toEqual([[0.2, 0.75], [null, null]])
  expect((await call('PATCH', `/v1/tours/${t.id}/stops/${t.stops[1].id}`, alice, { map_x: 0.5 })).status).toBe(400)
  expect((await call('PATCH', `/v1/tours/${t.id}/stops/${t.stops[1].id}`, alice, { map_x: 0.5, map_y: 1.5 })).status).toBe(400)
  const { data: placed } = await call('PATCH', `/v1/tours/${t.id}/stops/${t.stops[1].id}`, alice, { map_x: 0.5, map_y: 0.1 })
  expect(placed.stops[1]).toMatchObject({ map_x: 0.5, map_y: 0.1 })
  const html = await (await raw('GET', `/t/${t.id}`)).text()
  expect(html).toContain('<a class="mark" href="#stop-1" style="left:20%;top:75%" title="Hall">1</a>')
  expect(html.match(new RegExp(`/media/${plan}`, 'g'))).toHaveLength(1)
  expect((await call('PATCH', `/v1/tours/${t.id}`, alice, { map_media_id: '' })).data.map_media_id).toBeNull()
})

it('translates a tour, with voice notes in the new language', async () => {
  const { data: t } = await call('POST', '/v1/tours', alice, { title: 'Bridge', language: 'en', summary: 'A walk.', stops: [{ ...stop('The bridge'), text: 'Look at the bridge.' }, stop('The river')] })
  const [one, two] = t.stops
  const png = btoa(String.fromCharCode(...PNG))
  const { data: photo } = await call('POST', `/v1/tours/${t.id}/media`, alice, { stop_id: one.id, kind: 'image', data_base64: png, caption: 'The arches' })
  const path = `/v1/tours/${t.id}/translations/es`
  expect((await call('POST', `/v1/tours/${t.id}/media`, alice, { stop_id: one.id, kind: 'audio', data_base64: btoa(String.fromCharCode(...MP3)), language: 'es' })).status).toBe(404)
  expect((await call('PUT', `/v1/tours/${t.id}/translations/en`, alice, { title: 'X', stops: [] })).status).toBe(400)
  expect((await call('PUT', path, alice, { title: 'Puente', stops: [{ stop_id: 'nope', title: 'X' }] })).status).toBe(404)
  const es = { title: 'El puente', summary: 'Un paseo.', stops: [{ stop_id: one.id, title: 'El puente', text: 'Mira el puente ahora.' }], captions: [{ media_id: photo.id, caption: 'Los arcos' }] }
  const { data: translated } = await call('PUT', path, alice, es)
  expect(translated.translations).toEqual([{ language: 'es', ...es }])
  const { data: note } = await call('POST', `/v1/tours/${t.id}/media`, alice, { stop_id: one.id, kind: 'audio', data_base64: btoa(String.fromCharCode(...MP3)), language: 'es', word_times: [0, 0.4, 0.8, 1.2] })
  expect((await call('POST', `/v1/tours/${t.id}/media`, alice, { stop_id: one.id, kind: 'audio', data_base64: btoa(String.fromCharCode(...MP3)), language: 'es', word_times: [0, 1] })).status).toBe(400)
  const { data: full } = await call('GET', `/v1/tours/${t.id}`, alice)
  expect(full.stops[0].media.find(m => m.id === note.id)).toMatchObject({ language: 'es', word_times: [0, 0.4, 0.8, 1.2] })
  const page = await (await raw('GET', `/t/${t.id}?lang=es`)).text()
  expect(page).toContain('<html lang="es">')
  expect(page).toContain('Mira el puente ahora.')
  expect(page).toContain('Los arcos')
  expect(page).toContain('The river') // not translated, so in the original
  expect(page).toContain(`<a href="/t/${t.id}" hreflang="en">English</a> · <strong>Español</strong>`)
  expect(page).toContain(`/media/${note.id}`)
  const english = await (await raw('GET', `/t/${t.id}`)).text()
  expect(english).not.toContain(`/media/${note.id}`)
  expect(english).toContain(`<a href="/t/${t.id}?lang=es" hreflang="es">Español</a>`)
  const { data: removed } = await call('DELETE', path, alice)
  expect(removed.translations).toEqual([])
  expect(removed.stops[0].media.map(m => m.id)).toEqual([photo.id])
  expect(two.id).toBeTruthy()
})

it('places photos in the middle of a stop\'s text', async () => {
  const { data: t } = await call('POST', '/v1/tours', alice, { title: 'Arch', stops: [{ ...stop('The arch'), text: 'First part.\n\nSecond part.\n\nThird part.' }] })
  const s = t.stops[0], png = btoa(String.fromCharCode(...PNG))
  const { data: first } = await call('POST', `/v1/tours/${t.id}/media`, alice, { stop_id: s.id, kind: 'image', data_base64: png, caption: 'Unplaced' })
  const { data: mid } = await call('POST', `/v1/tours/${t.id}/media`, alice, { stop_id: s.id, kind: 'image', data_base64: png, caption: 'The carving', after_paragraph: 2 })
  expect((await call('POST', `/v1/tours/${t.id}/media`, alice, { kind: 'image', data_base64: png, after_paragraph: 1 })).status).toBe(400)
  const { data: full } = await call('GET', `/v1/tours/${t.id}`, alice)
  expect(full.stops[0].media.map(m => m.after_paragraph)).toEqual([null, 2])
  const page = await (await raw('GET', `/t/${t.id}`)).text()
  const at = x => page.indexOf(x.startsWith("/media/") ? `loading="lazy" src="${x}"` : x)
  expect(at('First part.')).toBeLessThan(at(`/media/${first.id}`))
  expect(at(`/media/${first.id}`)).toBeLessThan(at('Second part.'))
  expect(at('Second part.')).toBeLessThan(at(`/media/${mid.id}`))
  expect(at(`/media/${mid.id}`)).toBeLessThan(at('Third part.'))
  const { data: moved } = await call('PATCH', `/v1/tours/${t.id}/media/${mid.id}`, alice, { after_paragraph: null })
  expect(moved.stops[0].media.map(m => m.after_paragraph)).toEqual([null, null])
})

describe('selling tours', () => {
  const sign = async (payload, chain = [leaf, mid, root]) => new CompactSign(new TextEncoder().encode(JSON.stringify(payload)))
    .setProtectedHeader({ alg: 'ES256', x5c: chain }).sign(await importPKCS8(leafKey, 'ES256'))
  const purchase = (productId, extra = {}) => ({ transactionId: `tx-${Math.random()}`, originalTransactionId: 'o', bundleId: env.APPLE_BUNDLE_ID,
    productId, purchaseDate: Date.now(), price: 9990, currency: 'USD', environment: 'Production', type: 'Non-Consumable', ...extra })
  // App Store Connect and Stripe, as far as these tests need them.
  const calls = []
  const realFetch = globalThis.fetch
  const fake = async (url, init = {}) => {
    const u = new URL(url), method = init.method ?? 'GET'
    calls.push(`${method} ${u.hostname}${u.pathname}`)
    const ok = data => new Response(JSON.stringify(data), { status: 200, headers: { 'content-type': 'application/json' } })
    if (u.pathname === '/iap-review.png') return new Response(new Uint8Array(10))
    if (u.hostname === 'upload.test') return new Response('')
    if (u.pathname === '/v2/inAppPurchases') return ok({ data: { id: 'asc-1' } })
    if (u.pathname.includes('/pricePoints')) return ok({ data: [{ id: 'pp-499', attributes: { customerPrice: '4.99' } }, { id: 'pp-999', attributes: { customerPrice: '9.99' } }], links: {} })
    if (u.pathname === '/v1/inAppPurchaseAppStoreReviewScreenshots') return ok({ data: { id: 'shot', attributes: { uploadOperations: [{ method: 'PUT', url: 'https://upload.test/x', offset: 0, length: 10, requestHeaders: [] }] } } })
    if (u.hostname === 'api.stripe.com' && u.pathname.startsWith('/v1/accounts/')) return ok({ id: 'acct_1', payouts_enabled: true })
    if (u.hostname === 'api.stripe.com' && u.pathname === '/v1/accounts') return ok({ id: 'acct_1' })
    if (u.hostname === 'api.stripe.com' && u.pathname === '/v1/account_links') return ok({ url: 'https://connect.stripe.test/setup' })
    if (u.hostname === 'api.stripe.com' && u.pathname === '/v1/transfers') return ok({ id: 'tr_1', amount: Number(new URLSearchParams(init.body).get('amount')) })
    return ok({ data: {} })
  }
  let selling, place, tour
  const as = (e, method, path, key, body, headers = {}) => worker.fetch(new Request(`https://tours.test${path}`, {
    method, body: body && JSON.stringify(body), headers: { ...(key ? { authorization: `Bearer ${key}` } : {}), ...headers },
  }), e, { waitUntil() {}, passThroughOnException() {} })

  beforeAll(async () => {
    globalThis.fetch = fake
    const { privateKey } = await generateKeyPair('ES256', { extractable: true })
    selling = { ...env, SELLING: 'on', ASC_KEY_ID: 'k', ASC_ISSUER_ID: 'i', ASC_PRIVATE_KEY: await exportPKCS8(privateKey), ASC_APP_ID: 'app', STRIPE_SECRET_KEY: 'sk_test' }
    await env.DB.prepare("INSERT INTO users (id,apple_sub,name,created_at) VALUES ('dora','sub-dora','dora',0)").run()
    place = (await issueToken(env, 'dora', 'session')).secret
    const { data: t } = await call('POST', '/v1/tours', alice, { title: 'Harbour', place: 'Harbour Museum', stops: [stop('Quay'), { ...stop('Crane'), text: 'Secret crane story' }] })
    const { data: invite } = await call('POST', `/v1/tours/${t.id}/invites`, alice)
    await call('POST', `/v1/invites/${invite.claim_url.split('/').pop()}`, place)
    tour = t
  })
  afterAll(() => { globalThis.fetch = realFetch })

  it('lets the place set a price, from the minimum up, once selling is set up', async () => {
    // Off until it's turned on: every tour is free.
    expect((await call('PUT', `/v1/tours/${tour.id}/price`, place, { price_usd: 4.99 })).data.error).toBe('Tours are free for now')
    expect((await as({ ...selling, ASC_KEY_ID: undefined }, 'PUT', `/v1/tours/${tour.id}/price`, place, { price_usd: 4.99 })).status).toBe(503)
    expect((await (await as(selling, 'PUT', `/v1/tours/${tour.id}/price`, bob, { price_usd: 4.99 })).json()).error).toMatch(/owner or the place/)
    expect((await as(selling, 'PUT', `/v1/tours/${tour.id}/price`, place, { price_usd: 1.99 })).status).toBe(400)
    const priced = await (await as(selling, 'PUT', `/v1/tours/${tour.id}/price`, place, { price_usd: 4.99 })).json()
    expect(priced).toMatchObject({ price_cents: 499, product_id: `${env.APPLE_BUNDLE_ID}.guide.${tour.id}`, locked: false, anyone_can_edit: false })
    expect(calls).toContain('POST api.appstoreconnect.apple.com/v1/inAppPurchasePriceSchedules')
    expect(calls).toContain('PATCH api.appstoreconnect.apple.com/v1/inAppPurchaseAppStoreReviewScreenshots/shot')
    // Changing the price keeps the same product.
    calls.length = 0
    expect((await (await as(selling, 'PUT', `/v1/tours/${tour.id}/price`, place, { price_usd: 9.99 })).json()).price_cents).toBe(999)
    expect(calls).not.toContain('POST api.appstoreconnect.apple.com/v2/inAppPurchases')
  })

  it('locks all but the first stop until the tour is bought', async () => {
    const product = `${env.APPLE_BUNDLE_ID}.guide.${tour.id}`
    const open = async headers => (await as(env, 'GET', `/v1/tours/${tour.id}`, null, undefined, headers)).json()
    const locked = await open()
    expect(locked).toMatchObject({ locked: true, price_cents: 999, unlocked_by: product })
    expect(locked.stops.map(s => [s.title, s.locked, !!s.text])).toEqual([['Quay', false, true], ['Crane', true, false]])
    expect(await (await raw('GET', `/t/${tour.id}`)).text()).not.toContain('Secret crane story')
    expect((await open({ 'x-purchases': await sign(purchase(product)) })).stops[1].text).toBe('Secret crane story')
    // Not a refund, not another app, not another product, and not a chain Apple didn't sign.
    expect((await open({ 'x-purchases': await sign(purchase(product, { revocationDate: Date.now() })) })).locked).toBe(true)
    expect((await open({ 'x-purchases': await sign(purchase(product, { bundleId: 'com.other' })) })).locked).toBe(true)
    expect((await open({ 'x-purchases': await sign(purchase('com.other.thing')) })).locked).toBe(true)
    expect((await open({ 'x-purchases': await sign(purchase(product), [leaf, mid, mid]) })).locked).toBe(true)
    // Its makers always see all of it.
    expect((await (await as(env, 'GET', `/v1/tours/${tour.id}`, place)).json()).locked).toBe(false)
  })

  it('counts sales, refunds and opens for the place, and pays its share monthly', async () => {
    const product = `${env.APPLE_BUNDLE_ID}.guide.${tour.id}`
    const old = Date.now() - 60 * 86_400_000
    const sales = await Promise.all([purchase(product, { purchaseDate: old }), purchase(product, { purchaseDate: old }), purchase(product), purchase(product, { environment: 'Sandbox' })].map(p => sign(p)))
    for (const s of sales) expect(await (await as(env, 'POST', '/v1/purchases', null, { transaction: s })).json()).toEqual({ tour_id: tour.id })
    await as(env, 'POST', '/v1/purchases', null, { transaction: sales[0] }) // the same sale twice counts once
    const summary = await (await as(selling, 'GET', '/v1/partner', place)).json()
    // $9.99, less Apple's 15%, times 75%: $6.36 each.
    expect(summary.tours[0]).toMatchObject({ id: tour.id, sales: 3, test_sales: 1, earned_cents: 636 * 3, for_sale: true })
    expect(summary.tours[0].opens.reduce((n, o) => n + o.count, 0)).toBeGreaterThan(0)
    expect(summary.payouts_started).toBe(false)
    expect(await (await as(selling, 'POST', '/v1/partner/payouts', place)).json()).toEqual({ url: 'https://connect.stripe.test/setup' })

    // A refund that Apple reports, signed.
    const refund = await sign({ notificationType: 'REFUND', data: { bundleId: env.APPLE_BUNDLE_ID, signedTransactionInfo: sales[2] } })
    expect((await as(env, 'POST', '/apple/notifications', null, { signedPayload: refund })).status).toBe(200)
    expect((await (await as(selling, 'GET', '/v1/partner', place)).json()).tours[0].sales).toBe(2)

    // Only the two old sales are due; below $25 they wait, so lower the bar by selling more.
    expect(await payOut(selling)).toEqual([])
    for (let i = 0; i < 3; i++) await as(env, 'POST', '/v1/purchases', null, { transaction: await sign(purchase(product, { purchaseDate: old })) })
    expect(await payOut(selling)).toEqual([{ user_id: 'dora', cents: 636 * 5 }])
    expect(await payOut(selling)).toEqual([])
    expect((await (await as(selling, 'GET', '/v1/partner', place)).json()).paid_cents).toBe(636 * 5)
  })
})

describe('connecting an agent with a code from the phone', () => {
  const b64url = bytes => btoa(String.fromCharCode(...bytes)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '')
  const verifier = 'a-verifier-that-is-long-enough-to-satisfy-pkce-rules-0123456789'
  const challenge = async () => b64url(new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(verifier))))
  const form = fields => ({ body: new URLSearchParams(fields).toString(), headers: { 'content-type': 'application/x-www-form-urlencoded' } })
  const register = async (name = 'Claude') => (await raw('POST', '/oauth/register', {
    body: JSON.stringify({ client_name: name, redirect_uris: ['https://claude.ai/api/mcp/auth_callback'] }), headers: { 'content-type': 'application/json' },
  })).json()
  const authParams = async client => ({
    response_type: 'code', client_id: client.client_id, redirect_uri: client.redirect_uris[0],
    code_challenge: await challenge(), code_challenge_method: 'S256', state: 'xyz',
  })

  it('tells an unconnected agent where to sign in', async () => {
    const res = await raw('POST', '/mcp', { body: '{}' })
    expect(res.status).toBe(401)
    expect(res.headers.get('www-authenticate')).toContain('resource_metadata="https://tours.varunrau.com/.well-known/oauth-protected-resource"')
    const resource = await (await raw('GET', '/.well-known/oauth-protected-resource')).json()
    expect(resource.authorization_servers).toEqual(['https://tours.varunrau.com'])
    const server = await (await raw('GET', '/.well-known/oauth-authorization-server')).json()
    expect(server.code_challenge_methods_supported).toEqual(['S256'])
    expect(server.registration_endpoint).toBe('https://tours.varunrau.com/oauth/register')
  })

  it('connects with the code the phone shows, and names the key after the agent', async () => {
    const client = await register('Claude')
    expect(client.client_id).toMatch(/^tgc_/)
    const params = await authParams(client)
    const page = await raw('GET', `/oauth/authorize?${new URLSearchParams(params)}`)
    expect(page.status).toBe(200)
    expect(await page.text()).toContain('Let Claude make tours for you')

    const pairing = await call('POST', '/v1/connect', aliceSession)
    expect(pairing.data.code).toMatch(/^[A-Z0-9]{3} [A-Z0-9]{3}$/)
    expect((await call('GET', `/v1/connect/${pairing.data.id}`, aliceSession)).data).toEqual({ status: 'waiting' })

    const wrong = await raw('POST', '/oauth/authorize', form({ ...params, code: 'ZZZ 999' }))
    expect(wrong.status).toBe(400)
    expect(await wrong.text()).toContain('didn’t work')

    const ok = await raw('POST', '/oauth/authorize', form({ ...params, code: pairing.data.code.toLowerCase() }))
    expect(ok.status).toBe(302)
    const back = new URL(ok.headers.get('location'))
    expect(back.origin + back.pathname).toBe('https://claude.ai/api/mcp/auth_callback')
    expect(back.searchParams.get('state')).toBe('xyz')
    expect((await call('GET', `/v1/connect/${pairing.data.id}`, aliceSession)).data).toEqual({ status: 'connected', agent: 'Claude' })

    const tokenRes = await raw('POST', '/oauth/token', form({
      grant_type: 'authorization_code', code: back.searchParams.get('code'), code_verifier: verifier,
      client_id: client.client_id, redirect_uri: client.redirect_uris[0],
    }))
    const token = await tokenRes.json()
    expect(tokenRes.status).toBe(200)
    expect(token.access_token).toMatch(/^tg_agent_/)
    const { result } = await rpc('tools/call', { name: 'list_tours', arguments: {} }, '/mcp', token.access_token)
    expect(result.isError).toBeFalsy()
    const keys = await call('GET', '/v1/agent-keys', aliceSession)
    expect(keys.data.keys.some(k => k.label === 'Claude')).toBe(true)

    // A code works once, and so does the grant.
    expect((await raw('POST', '/oauth/authorize', form({ ...params, code: pairing.data.code }))).status).toBe(400)
    const again = await raw('POST', '/oauth/token', form({ grant_type: 'authorization_code', code: back.searchParams.get('code'), code_verifier: verifier }))
    expect(again.status).toBe(400)
  })

  it('refuses a grant without the right verifier, and throws its key away', async () => {
    const client = await register('Some Agent')
    const params = await authParams(client)
    const pairing = await call('POST', '/v1/connect', aliceSession)
    const ok = await raw('POST', '/oauth/authorize', form({ ...params, code: pairing.data.code }))
    const code = new URL(ok.headers.get('location')).searchParams.get('code')
    const before = (await call('GET', '/v1/agent-keys', aliceSession)).data.keys.length
    const res = await raw('POST', '/oauth/token', form({ grant_type: 'authorization_code', code, code_verifier: 'wrong-verifier-wrong-verifier-wrong-verifier-123' }))
    expect(res.status).toBe(400)
    expect((await call('GET', '/v1/agent-keys', aliceSession)).data.keys.length).toBe(before - 1)
  })

  it('won’t send an answer anywhere the agent didn’t register', async () => {
    const client = await register()
    const params = { ...await authParams(client), redirect_uri: 'https://evil.example/callback' }
    const res = await raw('GET', `/oauth/authorize?${new URLSearchParams(params)}`)
    expect(res.status).toBe(400)
    expect(res.headers.get('location')).toBeNull()
    const bad = await raw('POST', '/oauth/register', { body: JSON.stringify({ redirect_uris: ['http://evil.example/cb'] }), headers: { 'content-type': 'application/json' } })
    expect(bad.status).toBe(400)
  })

  it('asks for PKCE', async () => {
    const client = await register()
    const params = { ...await authParams(client) }
    delete params.code_challenge
    const res = await raw('GET', `/oauth/authorize?${new URLSearchParams(params)}`)
    expect(res.status).toBe(302)
    expect(new URL(res.headers.get('location')).searchParams.get('error')).toBe('invalid_request')
  })

  it('keeps pairing codes to the app, and to their own account', async () => {
    expect((await call('POST', '/v1/connect', alice)).status).toBe(404)
    const pairing = await call('POST', '/v1/connect', aliceSession)
    const bobSession = (await issueToken(env, 'bob', 'session')).secret
    expect((await call('GET', `/v1/connect/${pairing.data.id}`, bobSession)).data).toEqual({ status: 'expired' })
  })
})

it('gives a tour the pair of colours nearest its own, as the app does', () => {
  expect(pairFor('x', '#5b2fb8').paper).toBe('#5b2fb8')
  expect(pairFor('x', '#0B6FA4').paper).toBe('#1c3f94')
  expect(pairFor('towerbridge001', null)).toEqual(pairFor('towerbridge001', null))
  expect(pairFor('x', 'red;}').paper).toMatch(/^#[0-9a-f]{6}$/)
})

it('draws the stops on a ticket even when no streets could be fetched', async () => {
  const svg = drawTicket([{ lat: 51.5, lng: -0.14 }, { lat: 51.503, lng: -0.13 }], pairFor('x', null), new Map())
  expect(svg.match(/<text /g)).toHaveLength(2)
  expect(svg).not.toContain('NaN')
  expect(drawTicket([{ lat: 51.5, lng: -0.14 }], pairFor('x', null), new Map())).not.toMatch(/NaN|Infinity/)
  expect((await raw('GET', '/t/nosuchtour/ticket.svg')).status).toBe(404)
})
