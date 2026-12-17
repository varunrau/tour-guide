import { z } from 'zod'
import { ops, runOp } from './ops'
import { type Ctx, HttpError, json } from './util'

// Stateless MCP over Streamable HTTP: each POST gets one JSON reply, with no sessions to keep.

const VERSIONS = ['2025-11-25', '2025-06-18', '2025-03-26']

export const INSTRUCTIONS = `Build self-guided audio tours that people follow on their phone, including offline.

1. Research the place. Pick stops in a sensible walking order, each with accurate coordinates: the exact spot to stand, not the centre of the whole site.
2. Call create_tour with every stop, and an accent_color that belongs to the place. Write text as a guide would speak: what to look at, why it matters, one good story. 100-250 words per stop.
3. Give each stop two to five images that earn their place: the view, a detail people miss, how it once looked. Use add_photos for public https urls, or create_upload for each local file. Only use images you may share. Captions say what the picture shows and nothing else: no photographer, licence, link or source, and never say that an image was generated. Leave credit empty for images you generated, public domain images and the user's own. The one exception is a photo whose licence requires a name, as most Creative Commons licences do: put just the name and licence in credit. Prefer images that need none.
4. Where the text describes something the visitor may not find on their own, such as a carving, a detail or a lost view, set after_paragraph on that photo so it appears beside the words as they are heard. Keep the rest at the top. Choose a photo_layout for each stop to suit its images, and vary it through the tour. Use compare only for two images from the same viewpoint.
5. If you can generate images, do so for what no photo can show: a ruin as it once stood, a lost building, a cutaway, a scene from a story. Base it on your research and keep the style consistent. Use real photos for what the visitor sees today.
6. Annotate an image when the text tells people to find something in it. Open the image and look at it before you choose positions, put each point on the thing itself, and use two to five points with short labels. If you can't see images, don't annotate.
7. Put a tour inside a tour where a stop deserves more time than most visitors will give it: the rooms of a building, the parts of a market, one great painting in a museum. Make it an ordinary tour with create_tour, then set detail_tour_id on the stop. The visitor can take it or skip it, so the stop must make sense without it. It has its own link and can be shared by itself. For a tour of a single object, give every stop the object's coordinates, start from a photo of the whole, and in each stop show the detail up close or ring it with an annotation.
8. Inside a building or site that street maps show too little of, such as a museum, palace, cathedral, castle or ruin, give the tour its own map image: an official floor plan or site plan you may share, or one you draw. Add it to the tour without a stop_id, set map_media_id with update_tour, and give every stop map_x and map_y for where it is on the image. Open the image to place them. Stops still need real coordinates.
9. Voice notes are optional. If a stop has none, the app narrates its text in a natural guide's voice, but only in English. For other languages, attach a voice note (kind "audio", MP3 or M4A) to every stop. Only attach audio from a natural neural voice or a person, never a basic system voice such as macOS say or espeak. If the note reads the stop's text word for word, send word_times too, so the words light up as they are spoken.
10. Send sources for the tour and for every stop: the pages you learned it from, with notes of the facts that didn't fit in the text. Visitors can ask the app questions, and it can only answer from the tour and these.
11. Add tips for every tour: the advice a friend who knows the place would give before you set off, such as what to wear, when to go, tickets, and where to find toilets or shade. Only what's useful for this tour, usually three to six.
12. For a tour in a town or city, add restaurants: three to eight places to eat or drink on or near the route, from a quick coffee to a proper meal, each with what to order and roughly what it costs. Check they're still open, and give coordinates.
13. Set language on the tour to the language it's written in. If the user wants it in other languages too, add each with set_translation, translating every stop, and give each stop a voice note in that language.
14. Call get_tour to check the result, then give the user share_url.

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
