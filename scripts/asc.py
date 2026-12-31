#!/usr/bin/env python3
"""Tiny App Store Connect API helper for Tour Guide.

  asc.py next-build        # one more than the newest uploaded build
  asc.py wait BUILD        # wait until BUILD has finished processing
  asc.py share BUILD GROUP # add BUILD to a tester group, by name, and submit it for Beta App Review
                           # (What to Test comes from $WHATS_NEW, or the last build's)
  asc.py notes BUILD TEXT  # set BUILD's What to Test
  asc.py app               # the app's App Store Connect id
  asc.py config NAME       # a value from .local/asc.json
  asc.py get PATH          # raw GET, e.g. /v1/apps

Reads .local/asc.json: key_id, issuer_id and key_path (the .p8 file).
"""
import base64, json, os, subprocess, sys, time, urllib.error, urllib.request

CONFIG = json.load(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "../.local/asc.json")))
KEY_ID = CONFIG["key_id"]
ISSUER = CONFIG["issuer_id"]
BUNDLE = "com.varunrau.tourguide"
KEY = os.path.expanduser(CONFIG["key_path"])


def b64(b: bytes) -> str:
    return base64.urlsafe_b64encode(b).rstrip(b"=").decode()


def der_to_raw(der: bytes) -> bytes:
    """ECDSA signature: DER SEQUENCE(INTEGER r, INTEGER s) -> 64-byte r||s, as JWT wants."""
    i = 2 if der[1] < 0x80 else 3
    out = b""
    for _ in range(2):
        assert der[i] == 2
        n = der[i + 1]
        out += der[i + 2:i + 2 + n].lstrip(b"\0").rjust(32, b"\0")
        i += 2 + n
    return out


def token() -> str:
    now = int(time.time())
    header = {"alg": "ES256", "kid": KEY_ID, "typ": "JWT"}
    claims = {"iss": ISSUER, "aud": "appstoreconnect-v1", "iat": now, "exp": now + 1000}
    signing = f"{b64(json.dumps(header).encode())}.{b64(json.dumps(claims).encode())}"
    der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", KEY], input=signing.encode(),
                         capture_output=True, check=True).stdout
    return f"{signing}.{b64(der_to_raw(der))}"


def call(path: str, method: str = "GET", body=None):
    req = urllib.request.Request(
        "https://api.appstoreconnect.apple.com" + path, method=method,
        data=json.dumps(body).encode() if body else None,
        headers={"Authorization": f"Bearer {token()}", "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req) as r:
            return r.status, json.loads(r.read() or b"{}")
    except urllib.error.HTTPError as e:
        return e.code, json.loads(e.read() or b"{}")


def app_id():
    status, data = call(f"/v1/apps?filter[bundleId]={BUNDLE}&fields[apps]=name,bundleId")
    if status != 200:
        sys.exit(f"App Store Connect error {status}: {data}")
    # The filter matches prefixes, so insist on the exact bundle id.
    hit = [a["id"] for a in data["data"] if a["attributes"]["bundleId"] == BUNDLE]
    if not hit:
        sys.exit(f"No App Store Connect app for {BUNDLE}. Create it at https://appstoreconnect.apple.com/apps")
    return hit[0]


def builds(limit=200):
    status, data = call(f"/v1/builds?filter[app]={app_id()}&limit={limit}&fields[builds]=version,processingState")
    if status != 200:
        sys.exit(f"App Store Connect error {status}: {data}")
    return [b["attributes"] for b in data["data"]]


def share(version, group):
    """Submit a build for Beta App Review, which it has to pass first, and add it to a group of outside testers."""
    app = app_id()
    _, found = call(f"/v1/builds?filter[app]={app}&filter[version]={version}")
    _, groups = call(f"/v1/apps/{app}/betaGroups?limit=200")
    build = next((b["id"] for b in found.get("data", []) if b["attributes"]["version"] == version), None)
    gid = next((g["id"] for g in groups.get("data", []) if g["attributes"]["name"] == group), None)
    if not build or not gid:
        sys.exit(f"Can't find {'the group ' + group if build else 'build ' + version}")
    notes(app, build, os.environ.get("WHATS_NEW"))
    submit(build, version)
    # Apple answers 404 when adding a build to a group until it has been submitted for review, and sometimes for a while after.
    for attempt in range(20):
        if attempt:
            time.sleep(60)
        status, data = call(f"/v1/builds/{build}/relationships/betaGroups", "POST",
                            {"data": [{"type": "betaGroups", "id": gid}]})
        if status in (200, 204):
            return
    sys.exit(f"Build {version} was submitted for review but couldn't be added to {group}: {status} {data}")


def submit(build, version):
    """Submits a build for Beta App Review. Apple reviews one build of a version at a time, so it may wait for the one before."""
    waiting = False
    while True:
        _, detail = call(f"/v1/builds/{build}/buildBetaDetail")
        if detail["data"]["attributes"]["externalBuildState"] != "READY_FOR_BETA_SUBMISSION":
            return  # already submitted
        status, data = call("/v1/betaAppReviewSubmissions", "POST", {"data": {
            "type": "betaAppReviewSubmissions", "relationships": {"build": {"data": {"type": "builds", "id": build}}}}})
        if status == 201:
            return
        problem = " ".join(e.get("detail", "") for e in data.get("errors", []))
        if "already in beta review" not in problem:
            sys.exit(f"Build {version} wasn't submitted for review: {problem}")
        if not waiting:
            print(f"Build {version} will be submitted for review when the build before it has been reviewed.", flush=True)
            waiting = True
        time.sleep(600)

def build_id(app, version):
    _, found = call(f"/v1/builds?filter[app]={app}&filter[version]={version}")
    hit = next((b["id"] for b in found.get("data", []) if b["attributes"]["version"] == version), None)
    if not hit:
        sys.exit(f"Can't find build {version}")
    return hit


def notes(app, build, text=None):
    """Sets What to Test, which Apple requires: the text given, or else the last build's, unless this build has its own."""
    _, mine = call(f"/v1/builds/{build}/betaBuildLocalizations")
    text = (text or "").strip()[:4000] or None
    if text:
        return write_notes(build, mine, text)
    if any(x["attributes"].get("whatsNew") for x in mine.get("data", [])):
        return
    _, recent = call(f"/v1/builds?filter[app]={app}&sort=-uploadedDate&limit=10&include=betaBuildLocalizations"
                     "&fields[betaBuildLocalizations]=locale,whatsNew")
    text = next((x["attributes"]["whatsNew"] for x in recent.get("included", []) if x["attributes"].get("whatsNew")), None)
    if text:
        write_notes(build, mine, text)


def write_notes(build, mine, text):
    for x in mine.get("data", []):
        call(f"/v1/betaBuildLocalizations/{x['id']}", "PATCH", {"data": {
            "type": "betaBuildLocalizations", "id": x["id"], "attributes": {"whatsNew": text}}})
    if not mine.get("data"):
        call("/v1/betaBuildLocalizations", "POST", {"data": {"type": "betaBuildLocalizations",
             "attributes": {"locale": "en-US", "whatsNew": text},
             "relationships": {"build": {"data": {"type": "builds", "id": build}}}}})

def main():
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    if cmd == "next-build":
        # Apple lists a build only once it has been processed, so count the ones archived here too.
        archived = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../.tools/testflight")
        here = [int(d) for d in os.listdir(archived) if d.isdigit()] if os.path.isdir(archived) else []
        print(max([int(b["version"]) for b in builds() if b["version"].isdigit()] + here, default=0) + 1)
    elif cmd == "wait":
        want = sys.argv[2]
        deadline = time.time() + 30 * 60
        while time.time() < deadline:
            state = next((b["processingState"] for b in builds() if b["version"] == want), "NOT_LISTED_YET")
            if state == "VALID":
                return
            if state in ("FAILED", "INVALID"):
                sys.exit(f"Build {want} failed processing: {state}")
            time.sleep(20)
        sys.exit(f"Timed out waiting for build {want}")
    elif cmd == "share":
        share(sys.argv[2], sys.argv[3])
    elif cmd == "notes":
        app = app_id()
        notes(app, build_id(app, sys.argv[2]), sys.argv[3])
    elif cmd == "app":
        print(app_id())
    elif cmd == "config":
        print(os.path.expanduser(CONFIG[sys.argv[2]]))
    elif cmd == "get":
        print(json.dumps(call(sys.argv[2])[1], indent=1))
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
