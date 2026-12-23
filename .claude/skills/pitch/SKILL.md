---
name: pitch
description: Make a private audio guide for a place that has none, and write the email offering it to them. Use when the user names a place to pitch, like "/pitch Mission Dolores" or "make a guide and email for the Hoover Tower".
---

# Pitch a place

The user names a place, such as a museum, monument, church, garden or historic site. You make a delightful audio guide for it in Tour Guide, keep the guide private, and write the email that offers it to them. **You never send the email.** The user sends it.

## Settings

Change these here when the business changes.

- Sender: Florian, florian@varunrau.com
- Postal address for the footer: ask the user the first time, then write it here.
- Offer: the guide is free, for the place and for its visitors. Accepting it makes it theirs to change. Nothing to pay and nothing to set up. (Selling is off for now. Don't mention prices, sales or revenue.)

## 1. Check that the guide is needed

Search for whether the place already has an audio guide: its own website, its own app, Bloomberg Connects, Smartify, or a guide for sale at the door. If it has one, tell the user what you found, and stop unless they say to go on.

Find out who runs the place, such as a museum, a parish, a trust or a city. Find the best person to write to, and their email address, on the place's own website: someone in visitor experience, education, marketing, or the director of a small site. Note the page where you found them. Write only to work addresses that the place publishes.

## 2. Make the guide

You need the Tour Guide MCP server. Its tools are named like `create_tour` and `invite_place`. If they aren't available, stop. Tell the user to make an agent key in the app (Account, then Connect an Agent), and then to run this in their own terminal:

`claude mcp add --transport http tour-guide https://tours.varunrau.com/mcp/<their key>`

Never ask the user to paste the key here.

Follow the server's instructions for writing a tour, and also:

- **Put the place in `place`**, using its proper name. `place` is the name the invitation uses.
- **Use your own words.** Use the place's website and leaflets for facts, but never copy their text.
- **Use only images you are allowed to use.** Take them from Wikimedia Commons or the public domain, with credit where the licence asks for it, or generate them. Never take photos or logos from the place's own website.
- **Check facts against at least two sources.** Leave out anything you can't confirm. The people who run the place know it better than anyone and will check every fact.
- **Make it the best tour you can.** Write the stories that make people love the place. Add tips, a map of the inside for any building or site the visitor walks through (with every pin checked against the plan), and tours inside stops where they earn the time. This guide is the whole pitch.

When the tour is done, call `get_tour` and read it through once, as the place's own staff would.

## 3. Keep it private and get the links

Call `invite_place` with the tour's id. It returns two links:

- `preview_url`, where anyone with the link can see the guide. The page says it's a private preview made for the place.
- `claim_url`, a one-time link that lets the place accept the guide. Whoever accepts it can edit it from then on, in the app or with their own AI agent.

Treat `claim_url` like a key. Put it only in the email file.

## 4. Write the email

Save the email to `pitches/<place-slug>.md`. The `pitches/` folder is never committed. Use this layout:

```
To: Name <address>  (found at: <page>)
From: Florian <florian@varunrau.com>
Subject: …

<body>
```

The email:

- **Sounds like one person writing to another.** Keep it short and warm. Under 180 words, before the footer.
- **Shows the gift first.** Name the place and one specific thing in the guide that shows you know the place, such as a story or a detail people walk past. Then the preview link.
- **Gives the offer plainly.** The guide is free, for them and for their visitors. There's nothing to pay and nothing to set up. All they do is let visitors know, for example with a sign at the entrance. Never promise anything beyond this, and never mention prices or revenue.
- **Says how to accept:** open the claim link on an iPhone with the Tour Guide app. Once accepted, the guide is theirs to change.
- **Says how it was made.** Write it as: "researched and written with AI, and we'd love your corrections".
- **Ends with a footer:** the sender's name, the postal address from Settings, and the line "If you'd rather not hear from us again, just reply and say so."

## 5. Report

Tell the user:

- the place
- the preview link
- who the email is to, and where you found them
- the path of the email file

Offer to put the email in their Gmail drafts. Do that only if they say yes, and never send it.
