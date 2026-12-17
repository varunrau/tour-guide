# Tour Guide

Self-guided audio tours made by your AI agent. Give an agent the MCP server or API, ask for a tour of anywhere, and follow it on your phone with a map, photos and voice notes, including offline.

- **Agent docs:** https://tours.varunrau.com/docs (also [OpenAPI](https://tours.varunrau.com/openapi.json))
- **MCP server:** `https://tours.varunrau.com/mcp`

## How it works

1. Sign in with Apple in the app, then go to **Account > Connect an Agent** and paste the instructions to your agent.
2. The agent creates the tour: stops with coordinates, text, images and voice notes.
3. Open the tour in the app and download it. Share its link with anyone. They don't need an account to open it. By default anyone with an account can have their agent edit it too; the owner can turn that off in the tour's settings. Only the owner can delete it.

Each stop's photos can be a carousel, a feature with thumbnails, a collage, a full-width stack or a then-and-now slider, and any photo can have numbered points that explain its details. A tour can also have its own accent colour, which the app and the web page adjust to stay readable.

A stop can open another tour that covers it in detail, such as a tour of one painting inside a tour of the museum. Visitors choose whether to go in, and return to where they left off. The inner tour is an ordinary tour with its own link, and it's downloaded along with the outer one. Downloaded tours update themselves on Wi-Fi, but never while one is being followed.

As a voice note plays, each word fills in as it's spoken and the page scrolls to keep up. Tap a sentence to play from there. Agents can send the time of each word with the voice note (`word_times`); without them the app works the times out from the pauses in the recording.

Inside a building or site that street maps barely cover, such as a museum or a palace, the agent can give the tour its own map image, such as a floor plan, and place each stop on it. The app shows it in place of the street map, with a switch back to the streets when the stops are spread out.

A tour can have tips for before you set off, such as what to wear and when to go, and a list of places to eat on or near the route, each of which opens in Maps. The tour page shows the weather where the tour starts, from [Open-Meteo](https://open-meteo.com), and tapping it shows the next day hour by hour and the week ahead. It's sent the tour's location, never the visitor's.

A stop's photo can sit in the middle of its text, right after the paragraph that talks about it, so the listener sees the carving or detail as they hear about it. The rest stay at the top of the stop.

An agent can translate a tour into other languages, with voice notes recorded in each. A tour keeps one link: the app starts in the phone's language when the tour has it, and a menu switches between them. On the web, `/t/ID?lang=es` shows a translation. Photos, the map and stop positions are shared, and anything a translation leaves out stays in the original.

Voice notes and narration can play at 0.75× to 2× speed, from the player or the lock screen.

On an iPhone Duo's inner screen, photos are on the left and the text is on the right, clear of the fold.

If a stop has no voice note, the app narrates its text on the phone with [Pocket TTS](https://huggingface.co/kyutai/pocket-tts) (English only), which also works offline. Apple's maps can't be saved for offline use, so each download also saves the surrounding streets and buildings as vector tiles from [OpenFreeMap](https://openfreemap.org), which the app draws when there's no connection.

Visitors can ask questions at a stop, with a photo if they like. Apple's on-device model answers them from the tour and from the sources its agent attached: links, each with notes that download with the tour. If those don't have the answer and the phone is online, the app opens the linked pages, and never any others. Photos never leave the phone. It needs an iPhone with Apple Intelligence, and iOS 27 for photos. `ios/TourGuide/Assistant.swift` has the details.

## Layout

| Path | What it is |
| --- | --- |
| `server/` | Cloudflare Worker with D1 (data) and Workers KV (files). REST, MCP, share pages and docs. |
| `server/src/ops.ts` | Every operation, defined once. REST routes, MCP tools, docs and OpenAPI are all generated from it. |
| `ios/` | SwiftUI app for iOS 26 and later. `project.yml` generates the Xcode project with [XcodeGen](https://github.com/yonaskolb/XcodeGen). |
| `scripts/` | TestFlight upload, sample tour, app icon. |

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

## Limits

Files can be up to 25 MB, the most Workers KV allows for one value. Tours can have up to 200 stops.

Narration: Pocket TTS by Kyutai, [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), converted to Core ML by [FluidInference](https://github.com/FluidInference/FluidAudio).

Offline map: OpenFreeMap © OpenMapTiles, data from OpenStreetMap, available under the [ODbL](https://www.openstreetmap.org/copyright).
