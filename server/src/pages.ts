import { z } from 'zod'
import { INSTRUCTIONS } from './mcp'
import { findInvite, loadTour, ops, type Source } from './ops'
import { type Env, HttpError, escapeHtml as h } from './util'

const CSS = `.preview{margin:0 0 20px;padding:12px 16px;border-radius:12px;background:color-mix(in srgb,var(--accent,#888) 14%,transparent);font-weight:600}

:root{--ink:#16302b;--soft:#5d716c;--line:#d5dfdb;--bg:#f4f7f5;--card:#fff;--accent:#008050;color-scheme:light dark}
@media(prefers-color-scheme:dark){:root{--ink:#e7efec;--soft:#9db0aa;--line:#2b3d38;--bg:#0f1a17;--card:#172622;--accent:#2ddca8}}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--ink);font:17px/1.6 system-ui,-apple-system,'Segoe UI',Roboto,'Helvetica Neue',Arial,sans-serif;-webkit-font-smoothing:antialiased}
main{max-width:680px;margin:0 auto;padding:24px 20px 80px}img{max-width:100%;display:block;border-radius:18px}a{color:var(--accent)}
h1{font-size:2.1rem;line-height:1.12;margin:22px 0 6px;text-wrap:balance}h2{font-size:1.3rem;line-height:1.25;margin:0 0 14px}
.soft{color:var(--soft);font-size:.92rem}audio{width:100%;margin:12px 0}
.btn{display:inline-block;background:var(--accent);color:var(--bg);padding:12px 22px;border-radius:99px;text-decoration:none;font-weight:700;margin:14px 0}
.hero{position:relative;margin:-24px calc(50% - 50vw) 24px;height:min(74vh,620px);overflow:hidden;color:#fff}
.hero img{width:100%;height:100%;object-fit:cover;border-radius:0}
.hero div{position:absolute;inset:auto 0 0;padding:140px max(20px,calc(50vw - 320px)) 26px;background:linear-gradient(transparent,rgb(0 0 0/.78))}
.hero h1{font-size:clamp(2.1rem,6vw,3.3rem);margin:0 0 6px}.hero p{margin:0;opacity:.88}
.stop{padding:44px 0 8px}.stop h2{display:flex;gap:12px;align-items:flex-start;font-size:1.55rem}.stop h2 .n{margin-top:-4px}
.n{flex:none;display:grid;place-items:center;width:34px;height:34px;border-radius:50%;background:var(--accent);color:var(--bg);font-size:1rem}
figure{margin:0}figcaption{margin-top:8px;overflow-wrap:anywhere}.photos{margin:18px 0}.pic{position:relative}.pic img{width:100%}
.carousel{display:flex;gap:12px;overflow-x:auto;scroll-snap-type:x mandatory;margin-inline:-20px;padding-inline:20px;scroll-padding:20px}
.carousel figure{flex:0 0 88%;scroll-snap-align:start}.carousel figure:only-child{flex-basis:100%}
.stack figure+figure{margin-top:22px}.grid{columns:2;column-gap:10px}.grid figure{break-inside:avoid;padding-bottom:12px}.grid figure:only-child{column-span:all}
.feature{display:grid;grid-template-columns:1fr 1fr;gap:12px}.feature figure:first-child,.feature figure:nth-child(even):last-child{grid-column:1/-1}
.compare{display:grid;grid-template-columns:1fr 1fr;gap:10px}.compare figure:nth-child(n+3){grid-column:1/-1}
.ring,.mark{position:absolute;transform:translate(-50%,-50%);border-radius:50%}
.ring{aspect-ratio:1;border:3px solid #fff;box-shadow:0 0 0 1px rgb(0 0 0/.45),inset 0 0 0 1px rgb(0 0 0/.45)}
.mark{display:grid;place-items:center;width:26px;height:26px;background:#fff;color:#10241f;font:700 .82rem/1 system-ui,sans-serif;box-shadow:0 1px 6px rgb(0 0 0/.5)}
.ring .mark{left:85%;top:15%;transform:translate(calc(-50% + 8px),calc(-50% - 8px))}
.points{margin:8px 0 0;padding-left:1.5em;font-size:.92rem}.points li{margin:3px 0}
@font-face{font-family:Newsreader;src:url(/fonts/Newsreader.ttf) format('truetype');font-weight:200 800;font-display:swap}
h1,h2,h3,.top strong{font-weight:700}.body p,.intro p,.extra p{font-family:Newsreader,Georgia,serif;font-weight:400}.n{font-family:system-ui,-apple-system,sans-serif;font-weight:700}
.inside{display:flex;gap:14px;align-items:center;margin:18px 0;padding:12px;background:var(--card);border:1px solid var(--line);border-radius:18px;text-decoration:none;color:inherit}
.inside img{width:84px;height:84px;object-fit:cover;border-radius:12px}.inside strong{display:block;font-size:1.1rem;line-height:1.25}.inside em{font-style:normal;color:var(--accent);font-size:.9rem}
.extra{margin-top:48px}.extra h3{font-size:1.2rem;line-height:1.3;margin:36px 0 10px}.extra h3+p{margin-top:0}
.plan{margin-top:32px}.plan .pic{width:100%}.plan img{width:100%}.plan .mark{text-decoration:none;background:var(--accent);color:var(--bg)}
.languages{margin:0 0 8px}.languages a{margin:0}
.top,.contents{display:none}.credits{margin-top:56px}.credits li{margin:4px 0;overflow-wrap:anywhere}summary{cursor:pointer}
html{scroll-behavior:smooth}@media(prefers-reduced-motion:reduce){html{scroll-behavior:auto}}
@media(min-width:960px){
main{max-width:1240px;padding:24px 40px 120px}
.hero{height:min(64vh,600px);margin-bottom:0}.hero div{padding-inline:max(40px,calc(50vw - 580px))}.hero h1{font-size:clamp(3rem,4.6vw,4.2rem);max-width:18ch}.hero p{font-size:1.1rem}
.top{position:sticky;top:0;z-index:2;display:flex;gap:6px;align-items:center;margin:0 calc(50% - 50vw) 48px;padding:12px max(40px,calc(50vw - 580px));background:var(--bg);border-bottom:1px solid var(--line);overflow-x:auto}
.top strong{flex:1 0 9em;overflow:hidden;white-space:nowrap;text-overflow:ellipsis;font-weight:400}
.top a{flex:none;display:grid;place-items:center;width:32px;height:32px;border-radius:50%;text-decoration:none;font-size:.92rem}.top a:hover,.top a:focus-visible{background:var(--accent);color:var(--bg)}
.intro{display:grid;grid-template-columns:minmax(0,1.2fr) minmax(0,1fr);gap:24px 72px;align-items:start}.intro>div>p:first-of-type{margin-top:0;font-size:1.2rem}.intro>:only-child{max-width:720px}
.contents{display:block;margin:0;padding:8px 0;list-style:none;background:var(--card);border:1px solid var(--line);border-radius:18px}
.contents a{display:flex;gap:14px;align-items:center;padding:9px 20px;color:inherit;text-decoration:none;line-height:1.3}.contents a:hover strong{color:var(--accent)}.contents strong{font-weight:600}
.contents .n{width:28px;height:28px;font-size:.88rem}
.stop{max-width:720px;margin-top:72px;padding:72px 0 0;border-top:1px solid var(--line);scroll-margin-top:56px}
.stop h2{align-items:flex-start;font-size:2rem;line-height:1.15;text-wrap:balance}.stop h2 .n{margin-top:-2px}.body>p:first-of-type{margin-top:12px}
.pic{width:fit-content}.pic img{width:auto;max-height:72vh}
.stop .carousel{display:grid;grid-template-columns:1fr 1fr;gap:16px;overflow:visible;margin-inline:0;padding-inline:0}.carousel figure:nth-child(odd):last-child{grid-column:1/-1}
.stack:has(figure:nth-child(3)){display:grid;grid-template-columns:1fr 1fr;gap:16px}.stack:has(figure:nth-child(3)) figure{margin:0}.stack:has(figure:nth-child(3)) figure:is(:first-child,:nth-child(even):last-child){grid-column:1/-1}
.plan .pic{width:100%}.plan img{max-height:none}
.extra{max-width:720px;margin-top:72px;padding-top:56px;border-top:1px solid var(--line)}.intro .extra{margin-top:40px;padding-top:0;border:0}
.grid{columns:auto;display:grid;grid-template-columns:1fr 1fr;gap:16px}.grid figure{padding:0}.grid figure:only-child{grid-column:1/-1}.feature{gap:16px}}
@media(min-width:960px) and (pointer:fine){.btn{display:none}}
pre{background:var(--card);border:1px solid var(--line);border-radius:12px;padding:14px;overflow-x:auto;font-size:.85rem;white-space:pre-wrap;overflow-wrap:anywhere}`

/** Mixes a colour towards black or white until it reads against the page in light or dark mode. The app does the same. */
export function readable(hex: string, dark: boolean) {
  const rgb = [1, 3, 5].map(i => parseInt(hex.slice(i, i + 2), 16) / 255)
  const luminance = (c: number[]) => c.map(v => v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4).reduce((sum, v, i) => sum + v * [0.2126, 0.7152, 0.0722][i], 0)
  for (let mix = 0; ; mix += 0.04) {
    const c = rgb.map(v => v + ((dark ? 1 : 0) - v) * Math.min(mix, 1)), l = luminance(c)
    if (dark ? (l + 0.05) / 0.05 >= 4.5 : 1.05 / (l + 0.05) >= 2.0) return `#${c.map(v => Math.round(v * 255).toString(16).padStart(2, '0')).join('')}`
  }
}

export const page = (title: string, body: string, head = '', accent: string | null = null, lang = 'en') => new Response(
  `<!doctype html><html lang="${h(lang)}"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${h(title)}</title>${head}<style>${CSS}${accent ? `:root{--accent:${readable(accent, false)}}@media(prefers-color-scheme:dark){:root{--accent:${readable(accent, true)}}}` : ''}</style><main>${body}</main></html>`,
  { headers: { 'content-type': 'text/html; charset=utf-8', 'content-security-policy': "default-src 'none'; style-src 'unsafe-inline'; img-src 'self'; media-src 'self'; base-uri 'none'", 'referrer-policy': 'no-referrer' } })

/** The small part of Markdown that stops support. Input is escaped first. */
const prose = (s: string) => h(s).split(/\n\s*\n/).filter(x => x.trim()).map(p => `<p>${p
  .replace(/\[([^\]]+)\]\((https?:\/\/[^\s)]+)\)/g, '<a href="$2" rel="noopener nofollow">$1</a>')
  .replace(/\*\*(.+?)\*\*/g, '<strong>$1</strong>').replace(/\*(.+?)\*/g, '<em>$1</em>').replace(/\n/g, '<br>')}</p>`).join('')

const audioHtml = (items: any[]) => items.filter(m => m.kind === 'audio').map(m =>
  `${m.caption ? `<div class="soft">${h(m.caption)}</div>` : ''}<audio controls preload="none" src="/media/${m.id}"></audio>`).join('')

/** Photos keep their own shape here, so annotations land where the agent put them. */
/** A stop's text with the photos placed in it, each after its paragraph. */
/** The stop's text with its photos among the paragraphs. Photos the agent didn't place go after the first. */
function storyHtml(text: string, media: any[], layout: string) {
  const photos = media.filter(m => m.kind === 'image')
  const paragraphs = prose(text).split('</p>').filter(Boolean)
  if (!paragraphs.length) return photosHtml(photos, layout)
  return paragraphs.map((p, i) => {
    const here = photos.filter(m => Math.min(m.after_paragraph ?? 1, paragraphs.length) === i + 1)
    return `${p}</p>${photosHtml(here, layout)}`
  }).join('')
}

function photosHtml(items: any[], layout = 'carousel') {
  const photos = items.filter(m => m.kind === 'image')
  if (!photos.length) return ''
  return `<div class="photos ${photos.length < 2 ? 'stack' : h(layout)}">${photos.map(m => {
    const marks = m.annotations.map((a: any, i: number) => {
      const at = `left:${a.x * 100}%;top:${a.y * 100}%`
      // With a ring, the number sits just outside it so it doesn't cover what's inside.
      return a.radius ? `<span class="ring" style="${at};width:${a.radius * 200}%"><span class="mark">${i + 1}</span></span>` : `<span class="mark" style="${at}">${i + 1}</span>`
    }).join('')
    const points = m.annotations.map((a: any) => `<li><strong>${h(a.label)}</strong>${a.text ? ` ${h(a.text)}` : ''}</li>`).join('')
    return `<figure><div class="pic"><img loading="lazy" src="/media/${m.id}" alt="${h(m.caption)}">${marks}</div>${points ? `<ol class="points">${points}</ol>` : ''}${m.caption ? `<figcaption class="soft">${h(m.caption)}</figcaption>` : ''}</figure>`
  }).join('')}</div>`
}

/** Names that a photo's licence requires, kept together and out of the way. */
function creditsHtml(t: any) {
  const all = [t, ...t.stops].flatMap((o: any, i: number) => o.media.filter((m: any) => m.credit).map((m: any) => `<li>${i ? `Stop ${i}` : 'Introduction'}${m.caption ? `, ${h(m.caption)}` : ''}: ${h(m.credit)}</li>`))
  return all.length ? `<details class="credits soft"><summary>Photo credits</summary><ul>${all.join('')}</ul></details>` : ''
}

const sourcesHtml = (list: Source[]) => list.length ? `<p class="soft">Sources: ${list.map(s => `<a href="${h(s.url)}" rel="noopener nofollow">${h(s.title)}</a>`).join(' · ')}</p>` : ''

function tipsHtml(list: { title: string; text: string }[]) {
  return list.length ? `<section class="extra"><h2>Before you go</h2>${list.map(x => `<h3>${h(x.title)}</h3>${prose(x.text)}`).join('')}</section>` : ''
}


/** The tour's own map image with a numbered mark for each stop on it. */
function planHtml(t: any) {
  const image = t.media.find((m: any) => m.id === t.map_media_id)
  if (!image) return ''
  const marks = t.stops.map((s: any, i: number) => s.map_x === null || s.map_y === null ? ''
    : `<a class="mark" href="#stop-${i + 1}" style="left:${s.map_x * 100}%;top:${s.map_y * 100}%" title="${h(s.title)}">${i + 1}</a>`).join('')
  return `<figure class="plan"><div class="pic"><img loading="lazy" src="/media/${image.id}" alt="Map of ${h(t.title)}">${marks}</div>${image.caption ? `<figcaption class="soft">${h(image.caption)}</figcaption>` : ''}</figure>`
}

const insideHtml = (d: any) => d ? `<a class="inside" href="/t/${d.id}">${d.cover_media_id ? `<img loading="lazy" src="/media/${d.cover_media_id}" alt="">` : ''}
  <span><em>Go deeper</em><strong>${h(d.title)}</strong><span class="soft">${d.stop_count} ${d.stop_count === 1 ? 'stop' : 'stops'}</span></span></a>` : ''

/** A language's name in that language, such as "Español". */
const languageName = (code: string) => {
  const name = new Intl.DisplayNames([code], { type: 'language' }).of(code) ?? code
  return name.charAt(0).toLocaleUpperCase(code) + name.slice(1)
}

/** The tour in one of its translations, with the original words wherever the translation leaves something out. */
export function translate(t: any, language: string | null) {
  const x = t.translations.find((x: any) => x.language === language)
  const voice = (m: any) => m.kind !== 'audio' || m.language === (x ? language : null)
  const caption = (m: any) => ({ ...m, caption: x?.captions?.find((c: any) => c.media_id === m.id)?.caption ?? m.caption })
  return {
    ...t, title: x?.title ?? t.title, summary: x?.summary ?? t.summary, place: x?.place ?? t.place, tips: x?.tips ?? t.tips,
    media: t.media.filter(voice).map(caption),
    stops: t.stops.map((s: any) => {
      const y = x?.stops.find((y: any) => y.stop_id === s.id)
      return { ...s, title: y?.title ?? s.title, text: y?.text ?? s.text, directions: y?.directions ?? s.directions, media: s.media.filter(voice).map(caption) }
    }),
  }
}

function languagesHtml(t: any, current: string | null) {
  if (!t.translations.length) return ''
  const all = [{ code: null, name: t.language ? languageName(t.language) : 'Original' }, ...t.translations.map((x: any) => ({ code: x.language, name: languageName(x.language) }))]
  return `<p class="soft languages">${all.map(l => l.code === current ? `<strong>${h(l.name)}</strong>`
    : `<a href="/t/${t.id}${l.code ? `?lang=${encodeURIComponent(l.code)}` : ''}" hreflang="${h(l.code ?? t.language ?? '')}">${h(l.name)}</a>`).join(' · ')}</p>`
}

export async function tourPage(env: Env, id: string, lang: string | null = null) {
  const original = await loadTour(env, id)
  const language = original.translations.some(x => x.language === lang) ? lang : null
  const t = translate(original, language)
  const cover = t.cover_media_id ? `/media/${t.cover_media_id}` : null
  const head = `<meta property="og:title" content="${h(t.title)}"><meta property="og:description" content="${h(t.summary.slice(0, 200))}">
    ${cover ? `<meta property="og:image" content="${env.ORIGIN}${cover}">` : ''}<meta name="robots" content="noindex">`
  const about = h([t.place, `${t.stops.length} ${t.stops.length === 1 ? 'stop' : 'stops'}`, t.author ? `by ${t.author}` : ''].filter(Boolean).join(' · '))
  const intro = t.media.filter((m: any) => m.id !== t.cover_media_id && m.id !== t.map_media_id)
  return page(t.title, `${previewNote(t)}${lockedNote(t)}${cover ? `<header class="hero"><img src="${cover}" alt=""><div><h1>${h(t.title)}</h1><p>${about}</p></div></header>` : `<h1>${h(t.title)}</h1><div class="soft">${about}</div>`}
    ${t.stops.length > 1 ? `<nav class="top" aria-label="Stops"><strong>${h(t.title)}</strong>${t.stops.map((s: any, i: number) => `<a href="#stop-${i + 1}" title="${h(s.title)}">${i + 1}</a>`).join('')}</nav>` : ''}
    <div class="intro"><div>${languagesHtml(original, language)}<a class="btn" href="tourguide://t/${t.id}">Open in Tour Guide</a>${prose(t.summary)}${audioHtml(intro)}${sourcesHtml(t.sources)}${photosHtml(intro)}${tipsHtml(t.tips)}${planHtml(t)}</div>
    ${t.stops.length > 1 ? `<ol class="contents">${t.stops.map((s: any, i: number) => `<li><a href="#stop-${i + 1}"><span class="n">${i + 1}</span><strong>${h(s.title)}</strong></a></li>`).join('')}</ol>` : ''}</div>
    ${t.stops.map(stopHtml).join('')}${creditsHtml(t)}`, head, t.accent_color, language ?? original.language ?? 'en')
}

/** A tour for sale shows its first stop here; the rest is in the app. */
const lockedNote = (t: any) => t.locked
  ? `<p class="preview">The first stop is free here. Get the whole tour${t.price_cents ? ` for $${(t.price_cents / 100).toFixed(2)}` : ''} in the Tour Guide app.</p>` : ''

/** Shown on a tour that was made for a place before anyone there accepted it. */
const previewNote = (t: any) => t.preview
  ? `<p class="preview">Private preview${t.place ? ` made for ${h(t.place)}` : ''}. It isn’t published or for sale, and only people with this link can see it.</p>` : ''

const stopHtml = (s: any, i: number) => `<section class="stop" id="stop-${i + 1}"><div class="head"><h2><span class="n">${i + 1}</span>${h(s.title)}</h2>
      ${s.directions ? `<p class="soft">${h(s.directions)}</p>` : ''}</div><div class="body">${audioHtml(s.media)}${storyHtml(s.text, s.media, s.photo_layout)}${insideHtml(s.detail_tour)}${sourcesHtml(s.sources)}
      <a class="soft" href="https://maps.apple.com/?ll=${s.lat},${s.lng}&q=${encodeURIComponent(s.title)}">Show on map</a></div></section>`

/** One stop on its own, for a link to just that stop. */
export async function stopPage(env: Env, id: string, stopId: string, lang: string | null = null) {
  const original = await loadTour(env, id)
  const language = original.translations.some(x => x.language === lang) ? lang : null
  const t = translate(original, language)
  const i = t.stops.findIndex((s: any) => s.id === stopId)
  if (i < 0) throw new HttpError(404, 'No such stop')
  const s = t.stops[i]
  const query = language ? `?lang=${encodeURIComponent(language)}` : ''
  const photo = s.media.find((m: any) => m.kind === 'image')?.id ?? t.cover_media_id
  const plain = s.text.replace(/\[([^\]]+)\]\([^)]+\)/g, '$1').replace(/[*_]/g, '').replace(/\s+/g, ' ').trim()
  const head = `<meta property="og:title" content="${h(s.title)}"><meta property="og:description" content="${h(plain.slice(0, 200))}">
    ${photo ? `<meta property="og:image" content="${env.ORIGIN}/media/${photo}">` : ''}<meta name="robots" content="noindex">`
  return page(`${s.title} · ${t.title}`, `${previewNote(t)}${s.locked ? lockedNote(t) : ''}<p class="soft">Stop ${i + 1} of ${t.stops.length} in <a href="/t/${t.id}${query}">${h(t.title)}</a></p>
    <a class="btn" href="tourguide://t/${t.id}/${s.id}">Open in Tour Guide</a>${stopHtml(s, i)}
    <p><a href="/t/${t.id}${query}#stop-${i + 1}">See the whole tour</a></p>`, head, t.accent_color, language ?? original.language ?? 'en')
}

/** Where an invitation leads: what the place is being offered, and how to accept it in the app. */
export async function claimPage(env: Env, secret: string) {
  const invite = await findInvite(env, secret)
  if (!invite) return page('Invitation not found · Tour Guide', '<h1>This invitation isn’t valid</h1><p>Ask whoever sent it for a new link.</p>')
  if (invite.claimed_by) return page('Already accepted · Tour Guide', `<h1>${h(invite.title)} has been accepted</h1><p>Open it in Tour Guide from the account that accepted it.</p><p><a href="/t/${invite.tour_id}">See the tour</a></p>`)
  const where = invite.place || invite.title
  return page(`${invite.title} · Tour Guide`, `<h1>An audio guide for ${h(where)}</h1>
    <p>We made <a href="/t/${invite.tour_id}">${h(invite.title)}</a> for your visitors. It’s private: nobody else can find it until you accept it.</p>
    <h2>To accept it</h2><ol><li>Get the Tour Guide app on your iPhone.</li><li>Open this link on that iPhone and tap Accept.</li></ol>
    <p><a class="btn" href="tourguide://claim/${secret}">Accept in Tour Guide</a></p>
    <p class="soft">Once it’s yours you can change anything in it, from the app or with an AI agent.</p>`, '<meta name="robots" content="noindex">')
}

/** Where Stripe sends a partner back after they give their payout details. */
export const payoutsPage = (done: boolean) => page('Payouts · Tour Guide', done
  ? '<h1>You’re set up for payouts</h1><p>Go back to Tour Guide. Your share of each month’s sales is paid about six weeks after the month ends.</p>'
  : '<h1>That link has expired</h1><p>Go back to Tour Guide and tap Set Up Payouts again.</p>')

export const homePage = () => page('Tour Guide', `<h1>Tour Guide</h1><p>Audio tours written by your AI agent, kept on your phone for when there’s no signal.</p>
  <p>Building one? Point your agent at <a href="/docs">the API and MCP docs</a>.</p><p class="soft"><a href="/privacy">Privacy</a></p>`)

/** Keep this true: it describes what the app and server store and who they talk to. */
export const privacyPage = () => page('Privacy · Tour Guide', `<style>main{max-width:720px}h2{margin-top:32px}</style><h1>Privacy</h1><p class="soft">Tour Guide app and website. Updated 22 December 2026.</p>
  <p>Tour Guide collects only what it needs to work. There are no ads, analytics or tracking, and your information is never sold.</p>
  <h2>Without an account</h2><p>You can open, listen to and download tours without signing in.</p>
  <h2>With an account</h2><p>If you sign in with Apple, we store the ID Apple gives us for you and your name, if you share it. We don’t ask for your email address. We also store the tours you make, with their text, photos and recordings, the tours you save, and the names of the agent keys you create and when they were last used.</p>
  <h2>What other people can see</h2><p>Anyone with a tour’s link can open it and see your name as its author. Other signed-in people with the link can also edit it, unless you turn that off in the tour’s settings.</p>
  <h2>Buying tours</h2><p>Apple handles payment when you buy a tour. We receive Apple’s record of the purchase: which tour, its price and when. We never see your name, Apple ID or payment details. Your phone shows that record to our server when it opens the tour, so the server can send all of it.</p>
  <h2>Places that sell tours</h2><p>We count how many times each tour is opened each day, without knowing who opened it, and show the place its counts and sales. To be paid its share, a place gives its identity, bank and tax details to Stripe, which pays it. We store only the ID Stripe gives us.</p>
  <h2>What stays on your phone</h2><p>Your location, used to show where you are on the map and which tours and places are near you. We never receive it. Apple Maps uses it to find places nearby and to name the towns your tours are in.</p>
  <h2>Other services</h2><p>Our server and files are hosted by Cloudflare. Maps come from Apple and OpenFreeMap. Payouts to places go through Stripe. Like any website, these services receive your IP address when your phone connects to them, and they have their own privacy policies.</p>
  <h2>Deleting your information</h2><p>You can delete your account in the app, from the Account screen. This removes your name, your tours and everything in them from our server.</p>
  <h2>Questions</h2><p>If you’re testing the app, use Send Beta Feedback in TestFlight. If this policy changes, the new version will be on this page.</p>`)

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

Add \`${env.ORIGIN}/mcp\` as an MCP server (Streamable HTTP). Clients that support MCP's OAuth sign in on their own: a page opens, and the user types in the code that Tour Guide on their phone shows under Account > Connect an Agent.

In Claude, this link opens the add-connector box with Tour Guide filled in: https://claude.ai/customize/connectors?modal=add-custom-connector&connectorName=Tour%20Guide&connectorUrl=${encodeURIComponent(env.ORIGIN + '/mcp')}

Without OAuth you need an agent key. The user makes one in the app under Account > Connect an Agent > Another agent.

- MCP: \`${env.ORIGIN}/mcp\` with header \`Authorization: Bearer KEY\`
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

/** For a GPT: ChatGPT's actions take a short description per operation and can't send files from disk. */
export function gptOpenapi(env: Env) {
  const spec = openapi(env) as any
  delete spec.paths['/v1/uploads/{token}']
  for (const [path, methods] of Object.entries<any>(spec.paths)) for (const [m, o] of Object.entries<any>(methods)) {
    if (o.operationId === 'create_upload') { delete methods[m]; if (!Object.keys(methods).length) delete spec.paths[path]; continue }
    if (o.summary.length > 300) o.summary = o.summary.slice(0, 297).replace(/\s+\S*$/, '') + '…'
  }
  spec.info.description = 'Make and edit self-guided audio tours in the Tour Guide app.'
  spec.components.securitySchemes = { oauth: { type: 'oauth2', flows: { authorizationCode: { authorizationUrl: `${env.ORIGIN}/oauth/authorize`, tokenUrl: `${env.ORIGIN}/oauth/token`, scopes: { tours: 'Make and edit your tours' } } } } }
  spec.security = [{ oauth: ['tours'] }]
  return spec
}

/** What the Tour Guide GPT is told, to paste into its Instructions. */
export function gptInstructions() {
  return new Response(`You are Tour Guide. You make self-guided audio tours that people follow on their iPhone in the Tour Guide app, and you edit the tours they already have.

${INSTRUCTIONS}

Working in ChatGPT:
- Use your actions for everything. The first time, ChatGPT asks the person to sign in to Tour Guide: they type the code that the Tour Guide app shows under Account > Connect an Agent.
- Research with web search before you write. Get coordinates right.
- You can't upload files, so attach images with add_media using public https image URLs you found. Skip voice notes: the app reads English text aloud by itself.
- When a tour is made, give its share_url and say it is already in their library in the app.`, { headers: { 'content-type': 'text/plain; charset=utf-8' } })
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
