import { z } from 'zod'
import { ops, runOp } from './ops'
import { type Ctx, HttpError, json } from './util'

// Stateless MCP over Streamable HTTP: each POST gets one JSON reply, with no sessions to keep.

const VERSIONS = ['2025-11-25', '2025-06-18', '2025-03-26']

export const INSTRUCTIONS = `Build self-guided audio tours that people follow on their phone, including offline.

1. Deeply research the place. Pick stops in a sensible walking order, each with accurate coordinates: the exact spot to stand or enter, not the centre of the whole site. Your research should uncover the history, culture, local legends, fun facts, trivia, and things to appreciate about the place.
2. Call create_tour with every stop, and an accent_color that belongs to the place, picked from the app's ticket colors: tomato #ff4f2e, cobalt #1c3f94, yellow #ffd23d, pink #ffc2d9, green #0f5e55, orange #f08a24, sky #8fdcf0, purple #5b2fb8, cream #efe3cf, red #db2c18, sage #cfe0a5 or peach #f6b9a3. The app turns any other color into one of these. Give tours of the same city different ones. Write text as a guide would speak: what to look at, why it matters, one good story. 100-250 words per stop.
3. Give each stop two to five images that earn their place: the view, a detail people miss, how it once looked. Use add_photos for public https urls, or create_upload for each local file. Captions say what the picture shows and nothing else: no photographer, licence, link or source, and never say that an image was generated. Leave credit empty for images you generated, public domain images and the user's own.
4. Photos appear in the stop's text, not above it. Set after_paragraph on every photo to the paragraph that talks about what it shows, so it appears as those words are heard; one without it goes after the first paragraph. When several photos share a place, the stop's photo_layout arranges them: choose one to suit them, and vary it through the tour. Use compare only for two images from the same viewpoint.
5. If you can generate images, do so for what no photo can show: a ruin as it once stood, a lost building, a cutaway, a scene from a story. Base it on your research and keep the style consistent. Use real photos for what the visitor sees today.
6. Annotate an image when the text tells people to find something in it. Open the image and look at it before you choose positions, put each point on the thing itself, and use two to five points with short labels. If you can't see images, don't annotate.
7. Put a tour inside a tour where a stop deserves more time than most visitors will give it: the rooms of a building, the parts of a market, one great painting in a museum. Make it an ordinary tour with create_tour, then set detail_tour_id on the stop. The visitor can take it or skip it, so the stop must make sense without it. It has its own link and can be shared by itself. For a tour of a single object, give every stop the object's coordinates, start from a photo of the whole, and in each stop show the detail up close or ring it with an annotation.
8. When the visitor walks through the inside of a building or a site that street maps show too little of, such as a historic house, museum, palace, cathedral, castle, ruin or garden, the tour must have its own map image. Find a floor plan or site plan you may use, such as a public-domain survey drawing, and redraw it as a clean, simple plan: the rooms and spaces the tour visits, labelled, with the entrance marked. Draw it to match the app: flat shapes in tints of the tour's accent_color, with a pale tint behind, white for paths and open floor, and the accent color itself for walls and the main building. Use bold sans-serif labels in a very dark shade of it, and no outlines, shadows or gradients. If none exists, draw one from what you know of the layout. Put each floor side by side in the one image if the tour climbs or descends. Add it to the tour without a stop_id, set map_media_id with update_tour, and give every stop map_x and map_y for where it is on the image. Open the image to place every pin on the right room, then check it: call get_tour, open the map with the pins at their positions, and compare each pin with the stop's text and directions, fixing any that sit in the wrong room or on a wall. Stops still need real coordinates.
9. Voice notes are optional. If a stop has none, the app narrates its text in a natural guide's voice, but only in English. For other languages, attach a voice note (kind "audio", MP3 or M4A) to every stop. Only attach audio from a natural neural voice or a person, never a basic system voice such as macOS say or espeak. Send word_times too, so the words light up as they are spoken.
10. Send sources for the tour and for every stop: the pages you learned it from, with notes of the facts that didn't fit in the text.
11. Add tips for every tour: the advice a friend who knows the place would give before you set off, such as the weather to expect and what to wear, when to go, where to buy tickets, and where to find toilets or shade.
12. Where there are good places to eat or drink near a stop, put them in a tour inside that stop (step 7): one stop per place, with what to order, roughly what it costs, and anything to know such as cash only. Check they're still open, and give their coordinates.
13. Set language on the tour to the language it's written in. If the user wants it in other languages too, add each with set_translation, translating every stop, and give each stop a voice note in that language.
14. Call get_tour to check the result, then give the user share_url.

A tour made for a place, such as a museum, stays private until someone there accepts it: call invite_place for the link to send them. Selling is off for now: every tour is free.

You can also edit tours other people made, unless the owner turned that off. The tour id is the last part of its share link.

Writing style:
- Write with the style of an animated tour guide who is genuinely interested in the subject.
- You absolutely love this subject and have devoted your life to it.
- Your goal is to inspire the listener to develop that same passion.
- You can do that by giving people context and background, stories, interesting facts, and things that the user is interested in.
- Keep it light and not too dry. Fit in a well placed joke if the occasion is right.`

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
