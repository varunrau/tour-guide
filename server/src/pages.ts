import { z } from 'zod'
import { INSTRUCTIONS } from './mcp'
import { loadTour, ops } from './ops'
import { type Env, escapeHtml as h } from './util'

const CSS = `
:root{--ink:#16302b;--soft:#5d716c;--line:#d5dfdb;--bg:#f4f7f5;--card:#fff;--accent:#0b6e5b;color-scheme:light dark}
@media(prefers-color-scheme:dark){:root{--ink:#e7efec;--soft:#9db0aa;--line:#2b3d38;--bg:#0f1a17;--card:#172622;--accent:#5cc9b0}}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--ink);font:17px/1.55 ui-rounded,-apple-system,system-ui,sans-serif}
main{max-width:680px;margin:0 auto;padding:24px 20px 80px}img{max-width:100%;display:block;border-radius:14px}a{color:var(--accent)}
h1{font-size:2.1rem;line-height:1.12;margin:22px 0 6px;text-wrap:balance}h2{font-size:1.3rem;line-height:1.25;margin:0 0 8px}
.soft{color:var(--soft);font-size:.92rem}.cover{width:100%;aspect-ratio:3/2;object-fit:cover}audio{width:100%;margin:12px 0}
.btn{display:inline-block;background:var(--accent);color:var(--bg);padding:12px 22px;border-radius:99px;text-decoration:none;font-weight:600;margin:14px 0}
.stop{border-top:1px solid var(--line);padding:28px 0}figure{margin:12px 0}figcaption{margin-top:6px}
pre{background:var(--card);border:1px solid var(--line);border-radius:12px;padding:14px;overflow-x:auto;font-size:.85rem;white-space:pre-wrap;overflow-wrap:anywhere}`

const page = (title: string, body: string, head = '') => new Response(
  `<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${h(title)}</title>${head}<style>${CSS}</style><main>${body}</main></html>`,
  { headers: { 'content-type': 'text/html; charset=utf-8', 'content-security-policy': "default-src 'none'; style-src 'unsafe-inline'; img-src 'self'; media-src 'self'; base-uri 'none'", 'referrer-policy': 'no-referrer' } })

/** The small part of Markdown that stops support. Input is escaped first. */
const prose = (s: string) => h(s).split(/\n\s*\n/).filter(x => x.trim()).map(p => `<p>${p
  .replace(/\[([^\]]+)\]\((https?:\/\/[^\s)]+)\)/g, '<a href="$2" rel="noopener nofollow">$1</a>')
  .replace(/\*\*(.+?)\*\*/g, '<strong>$1</strong>').replace(/\*(.+?)\*/g, '<em>$1</em>').replace(/\n/g, '<br>')}</p>`).join('')

const mediaHtml = (items: any[]) => items.map(m => m.kind === 'audio'
  ? `${m.caption ? `<div class="soft">${h(m.caption)}</div>` : ''}<audio controls preload="none" src="/media/${m.id}"></audio>`
  : `<figure><img loading="lazy" src="/media/${m.id}" alt="${h(m.caption)}"><figcaption class="soft">${h([m.caption, m.credit].filter(Boolean).join(' · '))}</figcaption></figure>`).join('')

export async function tourPage(env: Env, id: string) {
  const t = await loadTour(env, id)
  const cover = t.cover_media_id ? `/media/${t.cover_media_id}` : null
  const head = `<meta property="og:title" content="${h(t.title)}"><meta property="og:description" content="${h(t.summary.slice(0, 200))}">
    ${cover ? `<meta property="og:image" content="${env.ORIGIN}${cover}">` : ''}<meta name="robots" content="noindex">`
  return page(t.title, `${cover ? `<img class="cover" src="${cover}" alt="">` : ''}
    <h1>${h(t.title)}</h1><div class="soft">${h([t.place, `${t.stops.length} ${t.stops.length === 1 ? 'stop' : 'stops'}`, t.author ? `by ${t.author}` : ''].filter(Boolean).join(' · '))}</div>
    <a class="btn" href="tourguide://t/${t.id}">Open in Tour Guide</a>${prose(t.summary)}${mediaHtml(t.media.filter((m: any) => m.id !== t.cover_media_id))}
    ${t.stops.map((s: any, i: number) => `<section class="stop"><h2>${i + 1}. ${h(s.title)}</h2>
      ${s.directions ? `<p class="soft">${h(s.directions)}</p>` : ''}${mediaHtml(s.media)}${prose(s.text)}
      <a class="soft" href="https://maps.apple.com/?ll=${s.lat},${s.lng}&q=${encodeURIComponent(s.title)}">Show on map</a></section>`).join('')}`, head)
}

export const homePage = () => page('Tour Guide', `<h1>Tour Guide</h1><p>Audio tours written by your AI agent, kept on your phone for when there’s no signal.</p>
  <p>Building one? Point your agent at <a href="/docs">the API and MCP docs</a>.</p>`)

/** Plain Markdown: it is read by agents more often than by people. */
export function docs(env: Env) {
  const routes = ops.map(o => {
    const { properties = {}, required = [] } = z.toJSONSchema(o.input) as any
    const fields = Object.entries<any>(properties).map(([k, v]) => {
      const type = v.enum ? v.enum.map((x: string) => `"${x}"`).join(' or ') : v.type === 'array' ? `array of ${v.items.type === 'object' ? `{${Object.keys(v.items.properties).map(p => v.items.required?.includes(p) ? p : `${p}?`).join(', ')}}` : v.items.type}` : v.type
      return `- \`${k}\` (${type}${required.includes(k) ? '' : ', optional'})${v.description ? `: ${v.description}` : ''}`
    })
    return `### ${o.name}\n\n\`${o.method} ${o.path}\`\n\n${o.description}\n${fields.length ? `\n${fields.join('\n')}\n` : ''}`
  }).join('\n')
  return new Response(`# Tour Guide for agents

${INSTRUCTIONS}

## Connect

You need an agent key. The user creates one in the app under Account > Connect an agent.

- MCP (Streamable HTTP): \`${env.ORIGIN}/mcp\` with header \`Authorization: Bearer KEY\`
- MCP clients that can't send headers: \`${env.ORIGIN}/mcp/KEY\`. Treat that whole address as a secret.
- REST: \`${env.ORIGIN}/v1/...\` with the same header. OpenAPI: \`${env.ORIGIN}/openapi.json\`

The MCP tools and REST routes below are the same operations with the same fields. In REST, fields named in the path go there and the rest go in a JSON body. Errors are \`{"error": "message"}\`.

## Example

\`\`\`sh
curl ${env.ORIGIN}/v1/tours -H "Authorization: Bearer $KEY" -H "Content-Type: application/json" -d '{
  "title": "Buckingham Palace", "place": "London, England", "summary": "The palace from the outside.",
  "stops": [{"title": "Victoria Memorial", "lat": 51.50187, "lng": -0.14063, "text": "Stand with your back to the palace..."}]
}'
\`\`\`

To upload a file from disk, call create_upload, then \`curl -T narration.m4a "UPLOAD_URL"\`.

## Operations

${routes}`, { headers: { 'content-type': 'text/markdown; charset=utf-8' } })
}

export function openapi(env: Env) {
  const paths: any = {}
  for (const o of ops) {
    const { $schema, ...schema } = z.toJSONSchema(o.input) as any
    const inPath = [...o.path.matchAll(/\{(\w+)\}/g)].map(m => m[1])
    const body = { ...schema, properties: { ...schema.properties }, required: (schema.required ?? []).filter((r: string) => !inPath.includes(r)) }
    for (const p of inPath) delete body.properties[p]
    ;(paths[o.path] ??= {})[o.method.toLowerCase()] = {
      operationId: o.name, summary: o.description,
      parameters: inPath.map(name => ({ name, in: 'path', required: true, schema: { type: 'string' } })),
      ...(Object.keys(body.properties).length ? { requestBody: { required: true, content: { 'application/json': { schema: body } } } } : {}),
      responses: { 200: { description: 'OK', content: { 'application/json': {} } }, default: { description: 'Error', content: { 'application/json': { schema: { type: 'object', properties: { error: { type: 'string' } } } } } } },
    }
  }
  paths['/v1/uploads/{token}'] = { put: {
    operationId: 'upload_file', summary: 'Send the raw file to a link from create_upload. Needs no key.', security: [],
    parameters: [{ name: 'token', in: 'path', required: true, schema: { type: 'string' } }],
    requestBody: { required: true, content: { 'application/octet-stream': { schema: { type: 'string', format: 'binary' } } } }, responses: { 200: { description: 'OK' } },
  } }
  return { openapi: '3.1.0', info: { title: 'Tour Guide', version: '1.0.0', description: INSTRUCTIONS }, servers: [{ url: env.ORIGIN }],
    security: [{ key: [] }], components: { securitySchemes: { key: { type: 'http', scheme: 'bearer' } } }, paths }
}
