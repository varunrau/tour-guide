# Tour Guide

Self-guided audio tours made by your AI agent. Give an agent the MCP server or API, ask for a tour of anywhere, and follow it on your phone with a map, photos and voice notes, including offline.

- **Agent docs:** https://tours.varunrau.com/docs (also [OpenAPI](https://tours.varunrau.com/openapi.json))
- **MCP server:** `https://tours.varunrau.com/mcp`

## How it works

1. Sign in with Apple in the app, then go to **Account > Connect an agent** and paste the instructions to your agent.
2. The agent creates the tour: stops with coordinates, text, images and voice notes.
3. Open the tour in the app, which saves it for offline use by itself. Share its link with anyone. They don't need an account to open it. By default anyone with an account can have their agent edit it too; the owner can turn that off in the tour's settings. Only the owner can delete it.

Each stop's photos can be a carousel, a feature with thumbnails, a collage, a full-width stack or a then-and-now slider, and any photo can have numbered points that explain its details. A tour can also have its own accent colour, which the app and the web page adjust to stay readable.

A stop can open another tour that covers it in detail, such as a tour of one painting inside a tour of the museum. Visitors choose whether to go in, and return to where they left off. The inner tour is an ordinary tour with its own link, and it's downloaded along with the outer one. Every tour in the library is saved on the phone and updates itself, though never while one is being followed, and not in Low Data Mode. A setting in Account keeps downloads to Wi-Fi. Until a tour is saved, the app reads it from the network.

As a voice note plays, each word fills in as it's spoken and the page scrolls to keep up. Tap a sentence to play from there. Agents can send the time of each word with the voice note (`word_times`); without them the app works the times out from the pauses in the recording.

Inside a building or site that street maps barely cover, such as a museum or a palace, the agent can give the tour its own map image, such as a floor plan, and place each stop on it. The app shows it in place of the street map, with a switch back to the streets when the stops are spread out.

A tour can have tips for before you set off, such as what to wear and when to go. Places to eat near a stop go in a tour inside that stop, so they show on the map like any other stop.

A stop's photos sit in its text, each right after the paragraph that talks about it, so the listener sees the carving or detail as they hear about it. A photo the agent didn't place goes after the first paragraph.

An agent can translate a tour into other languages, with voice notes recorded in each. A tour keeps one link: the app starts in the phone's language when the tour has it, and a menu switches between them. On the web, `/t/ID?lang=es` shows a translation. Photos, the map and stop positions are shared, and anything a translation leaves out stays in the original.

Voice notes and narration can play at 0.75× to 2× speed, from the player or the lock screen.

On wide screens such as an iPad or an iPhone Duo's inner screen, each page scrolls as one, with the text in a readable column.

If a stop has no voice note, the app narrates its text on the phone with [Pocket TTS](https://huggingface.co/kyutai/pocket-tts) (English only), which also works offline.

Each tour has two colors, a paper and a line, in `Ticket.swift`. White has two jobs: words and buttons on dark paper, and the stop you're at. There are 12 pairs. A tour whose `accent_color` is one of them always gets it. Any other color gets the closest pair that isn't taken, and none repeats until all 12 are used. The map's streets come from [OpenFreeMap](https://openfreemap.org), since Apple's map can't be recolored or saved. Each download saves the streets around the tour for offline use.

All tours are sorted by city, each with a ticket. Twelve cities have a drawing, listed in `Cities.swift`; anywhere else gets its own streets. To add a city, draw it in `scripts/art`, run `draw.py`, and add it to that list with the paper color it's drawn in.

## Layout

| Path | What it is |
| --- | --- |
| `server/` | Cloudflare Worker with D1 (data) and Workers KV (files). REST, MCP, share pages and docs. |
| `server/src/ops.ts` | Every operation, defined once. REST routes, MCP tools, docs and OpenAPI are all generated from it. |
| `ios/` | SwiftUI app for iOS 26 and later. `project.yml` generates the Xcode project with [XcodeGen](https://github.com/yonaskolb/XcodeGen). |
| `scripts/` | TestFlight upload, sample tour, and `art/`, which draws the app icon, launch screen and city drawings. |

## Develop

```sh
cd server
npm install
npm test
npm run deploy        # applies database migrations, then deploys

bash scripts/fetch_voice_model.sh   # narration model, 223 MB, not in git
xcodegen --spec ios/project.yml && open ios/TourGuide.xcodeproj
```

The narrator also needs a voice file, which isn't in the repo; `scripts/fetch_voice_model.sh` explains how to make one.

The app's tests download the live sample tour, so they need a connection.

To run your own copy, change the domain, database and KV ids in `server/wrangler.jsonc`, and the bundle ID, team and domain in `ios/project.yml`, `ios/ExportOptions.plist`, `scripts/asc.py` and `ios/TourGuide/API.swift`.

## Release to TestFlight

`bash scripts/testflight.sh` archives, uploads, waits for processing, adds the build to the Friends tester group and submits it for Beta App Review with the last build's notes for testers. Friends can install it once it passes. Apple reviews one build of a version at a time, so if another is still in review the script waits for it. The script needs an app record there, a tester group called Friends, and `.local/asc.json`:

```json
{ "key_id": "...", "issuer_id": "...", "key_path": "~/.appstoreconnect/private_keys/AuthKey_XXXX.p8" }
```

## Selling tours to places

1. `/pitch <place>` in Claude Code makes a private guide for a place and writes the email offering it (into `pitches/`, never committed).
2. The place opens the claim link in the app and accepts. From then on they can edit it, and they earn a share of its sales.
3. **Selling is off for now (`SELLING` in `server/wrangler.jsonc`); every tour is free.** When it's on, they pick a price in Account › Sales and payouts (or an agent calls `set_price`). The server creates the tour's in-app purchase in App Store Connect, sold in the United States, from $4.99. Visitors try the first stop free and buy the rest.
4. Each sale is recorded when the app reports it and when Apple's server notification arrives, at `/apple/notifications`. The place gets 75% of the price after Apple's 15%.
5. On the 10th of each month, the server pays each place what it's owed for sales over 45 days old, once that's at least $25, by Stripe transfer to their connected account. The Stripe balance has to hold enough to cover it.

One-time setup: `bash scripts/selling-secrets.sh` gives the server its App Store Connect and Stripe keys.

## Limits

Files can be up to 25 MB, the most Workers KV allows for one value. Tours can have up to 200 stops.

Narration: Pocket TTS by Kyutai, [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), converted to Core ML by [FluidInference](https://github.com/FluidInference/FluidAudio).

Offline map: OpenFreeMap © OpenMapTiles, data from OpenStreetMap, available under the [ODbL](https://www.openstreetmap.org/copyright).
