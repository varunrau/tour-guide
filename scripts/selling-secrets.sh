#!/bin/bash
# Gives the server what it needs to sell tours: the App Store Connect API key (to create each tour's
# in-app purchase) and a Stripe secret key (to pay places their share). Run it yourself, once:
#   bash scripts/selling-secrets.sh
# The keys go straight from this Mac to Cloudflare; nothing is printed.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
asc() { python3 "$root/scripts/asc.py" "$@"; }
cd "$root/server"
put() { npx wrangler secret put "$1" >/dev/null; echo "Set $1"; }
asc config key_id | put ASC_KEY_ID
asc config issuer_id | put ASC_ISSUER_ID
asc app | put ASC_APP_ID
cat "$(eval echo "$(asc config key_path)")" | put ASC_PRIVATE_KEY
echo "Paste your Stripe secret key (sk_live_… or, to try it first, sk_test_…):"
npx wrangler secret put STRIPE_SECRET_KEY >/dev/null && echo "Set STRIPE_SECRET_KEY"
