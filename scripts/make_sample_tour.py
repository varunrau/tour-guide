#!/usr/bin/env python3
"""Builds the sample Buckingham Palace tour through the live MCP server, the way an agent would.

Needs an agent key on the first line of .local/sample-tokens. Prints the new tour's id; put it in
API.sampleTourID in the app. Voice notes are added separately; without them the app narrates the text.
"""
import json, pathlib, urllib.parse, urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
KEY = (ROOT / ".local/sample-tokens").read_text().split()[0]


def tool(name, **args):
    req = urllib.request.Request("https://tours.varunrau.com/mcp", method="POST",
        data=json.dumps({"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": {"name": name, "arguments": args}}).encode(),
        headers={"Authorization": f"Bearer {KEY}", "Content-Type": "application/json", "Accept": "application/json, text/event-stream", "User-Agent": "TourGuide/1.0"})
    result = json.load(urllib.request.urlopen(req, timeout=120))["result"]
    if result.get("isError"):
        raise SystemExit(f"{name}: {result['content'][0]['text']}")
    return json.loads(result["content"][0]["text"])


STOPS = [
    dict(title="The Blue Bridge", lat=51.50245, lng=-0.13525,
         directions="Start on the footbridge in the middle of St James’s Park.",
         text="Stand in the middle of the bridge and look west. The palace sits at the end of the lake beyond the trees.\n\nThis was once boggy ground. Henry VIII enclosed it for hunting deer, and Charles II had it redesigned after he came back from exile in France, with a long, straight canal. John Nash softened that canal into this curving lake in the 1820s.\n\nLook out for the **pelicans**. The first ones were a gift from the Russian ambassador in 1664, and pelicans have lived in the park ever since.",
         image="St James's Park London May 2016 002.jpg", caption="The palace from the bridge", credit="King of Hearts, CC BY-SA 4.0"),
    dict(title="Victoria Memorial", lat=51.50187, lng=-0.14035,
         directions="Walk west along the lake, then out of the park to the big white monument. Take care crossing the road.",
         text="Queen Victoria sits facing away from the palace, looking up The Mall towards the city. Above her, covered in gold, stands Winged Victory.\n\nThe monument was designed by the sculptor Thomas Brock and uses about 2,300 tonnes of white marble. Her grandson George V unveiled it in May 1911, and another grandson, Kaiser Wilhelm II of Germany, came to watch. Three years later their countries were at war.\n\nThe steps here are one of the best places to see the front of the palace over the crowds.",
         image="Victoria Memorial London 2020 Morning 01.jpg", caption="Victoria Memorial in the morning", credit="Julian Herzog, CC BY 4.0"),
    dict(title="The East Front and the Balcony", lat=51.50155, lng=-0.14105,
         directions="Cross to the palace railings and stand by the main gates.",
         text="This famous face is younger than it looks. The palace began as Buckingham House, which George III bought in 1761. Victoria was the first monarch to make it her official home, in 1837. The wing in front of you was added for her growing family, and its pale Portland stone dates only from 1913.\n\nFind the **balcony** in the centre. Victoria stepped out there in 1851, and royal families have been waving from it ever since.\n\nNow look up at the flagpole. The Royal Standard means the King is here. The Union Flag means he’s away. Behind the windows are 775 rooms, including 78 bathrooms.",
         image="06 2023 East Front of Buckingham Palace IMG 7525.jpg", caption="The east front", credit="Alexander-93, CC BY-SA 4.0"),
    dict(title="Changing the Guard", lat=51.50118, lng=-0.14075,
         directions="Follow the railings to your left, with the palace on your right.",
         text="On guard-change days, the Old Guard hands responsibility for the palace to the New Guard in the forecourt behind these railings, with a band playing. It lasts about 45 minutes. Check the official schedule before you come, since it doesn’t happen every day.\n\nYou can tell the five regiments of Foot Guards apart by the **buttons** on their tunics. Grenadiers have them evenly spaced. Coldstream Guards have pairs, Scots Guards threes, Irish Guards fours and Welsh Guards fives.\n\nThese are working soldiers, not actors. Many have served on operations overseas between turns standing here.",
         image="Band of the Welsh Guards, Buckingham Palace, London - Diliff.jpg", caption="Band of the Welsh Guards", credit="Diliff, CC BY-SA 3.0"),
    dict(title="The King’s Gallery", lat=51.49979, lng=-0.14214,
         directions="Keep the palace on your right and walk down Buckingham Gate to the columned entrance.",
         text="In September 1940 a German bomb destroyed the private chapel that stood here. George VI and Queen Elizabeth were in the palace during one of that month’s raids. The Queen said afterwards that she was glad to have been bombed, because now she could look the East End in the face.\n\nThe ruined chapel became a public art gallery in 1962, and it was greatly enlarged in 2002. It shows changing exhibitions from the Royal Collection, one of the largest private art collections in the world.",
         image="The King's Gallery 2024-06-27.jpg", caption="The gallery entrance", credit="Matt Brown, CC BY 2.0"),
    dict(title="The Royal Mews", lat=51.49892, lng=-0.14381,
         directions="Carry on along Buckingham Palace Road to the tall archway on your right.",
         text="These are the royal stables, laid out by John Nash in the 1820s. Horses still live and work here, next to the state cars.\n\nThe star is the **Gold State Coach**, built for George III and finished in 1762. It weighs about four tonnes, needs eight horses, and can only go at walking pace. It has carried the monarch at every coronation since George IV’s in 1821.\n\nIt isn’t comfortable. Elizabeth II called her coronation ride horrible. Your tour ends here.",
         image="2023-05-06 Coronation JPP-2049 (52877228368).jpg", caption="Coronation procession, 6 May 2023", credit="John Pannell, CC BY 2.0"),
]


TIPS = [
    {"title": "When to go", "text": "Changing the Guard starts at 11:00, usually on Mondays, Wednesdays and Fridays, and is cancelled in heavy rain. Check the Household Division’s calendar, and get to the railings by 10:15 for a good view."},
    {"title": "What to wear", "text": "Comfortable shoes: the park paths are gravel and you’ll stand a while at the gates. Bring a layer and an umbrella, as there’s little shelter."},
    {"title": "Tickets", "text": "This walk is free and stays outside. The State Rooms open to visitors only in summer, and the King’s Gallery and Royal Mews need tickets, which are cheaper booked online."},
    {"title": "Crowds", "text": "The crowd at the gates is thick at the Changing the Guard, and pickpockets work it. Keep your bag in front of you."},
]

# Places to eat near the end of the walk, as a tour inside the last stop.
PLACES_TO_EAT = [
    {"title": "St James’s Cafe", "text": "The glass-fronted café by the lake, once called Inn the Park. Coffee, cakes and simple lunches with a view of the water. Mid-priced.", "lat": 51.5033, "lng": -0.1305},
    {"title": "Buckingham Arms", "text": "A Young’s pub on Petty France, a few minutes from the Victoria Memorial. Traditional pub food and their ales; the Sunday roast is popular. Pub prices.", "lat": 51.4992, "lng": -0.1350},
    {"title": "The Goring", "text": "A grand family-run hotel behind the Royal Mews, known for its afternoon tea. Expensive, smart dress, and book ahead.", "lat": 51.4979, "lng": -0.1457},
]


def main():
    eat = tool("create_tour", title="Where to eat near Buckingham Palace", place="London, England", anyone_can_edit=False, stops=PLACES_TO_EAT)
    stops = [{k: s[k] for k in ("title", "text", "directions", "lat", "lng")} for s in STOPS]
    stops[-1]["detail_tour_id"] = eat["id"]
    tour = tool("create_tour", title="Buckingham Palace", place="London, England",
        summary="A gentle walk of about two thirds of a mile, from the lake in St James’s Park to the royal stables. It stays outside the gates, so you don’t need a ticket. Allow about an hour.",
        anyone_can_edit=False, tips=TIPS, stops=stops)
    for made, s in zip(tour["stops"], STOPS):
        tool("add_media", tour_id=tour["id"], stop_id=made["id"], kind="image", caption=s["caption"], credit=s["credit"],
             url="https://commons.wikimedia.org/wiki/Special:FilePath/" + urllib.parse.quote(s["image"]) + "?width=1600")
    print(tour["id"], tour["share_url"])


if __name__ == "__main__":
    main()
