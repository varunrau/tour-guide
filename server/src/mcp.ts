import { z } from 'zod'
import { ops, runOp } from './ops'
import { type Ctx, HttpError, json } from './util'

// Stateless MCP over Streamable HTTP: each POST gets one JSON reply, with no sessions to keep.

const VERSIONS = ['2025-11-25', '2025-06-18', '2025-03-26']

export const INSTRUCTIONS = `Build self-guided audio tours that people follow on their phone, including offline.

1. Research the place. Pick stops in a sensible walking order, each with accurate coordinates: the exact spot to stand, not the centre of the whole site.
2. Call create_tour with every stop. Write text as a guide would speak: what to look at, why it matters, one good story. 100-250 words per stop.
3. Add at least one image per stop with add_media (public https url) or create_upload (local file). Only use images you may share, and fill in credit.
4. Voice notes are optional. If a stop has none, the app narrates its text in a natural guide's voice, but only in English. For other languages, attach a voice note (kind "audio", MP3 or M4A) to every stop. Only attach audio from a natural neural voice or a person, never a basic system voice such as macOS say or espeak.
5. Call get_tour to check the result, then give the user share_url.

You can also edit tours other people made, unless the owner turned that off. The tour id is the last part of its share link.`

const tools = ops.map(o => {
  const { $schema, ...inputSchema } = z.toJSONSchema(o.input) as any
  return {
    name: o.name, description: o.description, inputSchema,
    annotations: { readOnlyHint: o.method === 'GET', destructiveHint: o.method === 'DELETE' },
  }
})

async function handle(msg: any, ctx: Ctx) {
  switch (msg.method) {
    case 'initialize':
      return {
        protocolVersion: VERSIONS.includes(msg.params?.protocolVersion) ? msg.params.protocolVersion : VERSIONS[0],
        capabilities: { tools: {} }, serverInfo: { name: 'tour-guide', title: 'Tour Guide', version: '1.0.0' }, instructions: INSTRUCTIONS,
      }
    case 'ping': return {}
    case 'tools/list': return { tools }
    case 'tools/call': {
      const o = ops.find(x => x.name === msg.params?.name)
      if (!o) throw { code: -32602, message: `Unknown tool: ${msg.params?.name}` }
      try {
        return { content: [{ type: 'text', text: JSON.stringify(await runOp(o, ctx, msg.params.arguments ?? {})) }] }
      } catch (e) {
        // Reported as a tool result so the agent can read it and try again.
        if (e instanceof HttpError) return { isError: true, content: [{ type: 'text', text: e.message }] }
        throw e
      }
    }
    default: throw { code: -32601, message: `Method not found: ${msg.method}` }
  }
}

export async function mcp(req: Request, ctx: Ctx): Promise<Response> {
  if (req.method !== 'POST') return new Response(null, { status: 405, headers: { allow: 'POST' } })
  let body: any
  try { body = await req.json() } catch { return json({ jsonrpc: '2.0', id: null, error: { code: -32700, message: 'Invalid JSON' } }, 400) }
  const replies = []
  for (const msg of Array.isArray(body) ? body : [body]) {
    if (msg?.id === undefined || msg.method === undefined) continue // notifications and responses need no reply
    try {
      replies.push({ jsonrpc: '2.0', id: msg.id, result: await handle(msg, ctx) })
    } catch (e: any) {
      if (typeof e?.code !== 'number') console.error(e)
      replies.push({ jsonrpc: '2.0', id: msg.id, error: typeof e?.code === 'number' ? { code: e.code, message: e.message } : { code: -32603, message: 'Internal error' } })
    }
  }
  if (!replies.length) return new Response(null, { status: 202 })
  return json(Array.isArray(body) ? replies : replies[0])
}
