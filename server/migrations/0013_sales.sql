-- Selling a tour in the app. price_cents is in US dollars; the tour is for sale once its App Store product exists.
ALTER TABLE tours ADD COLUMN price_cents INTEGER;
ALTER TABLE tours ADD COLUMN product_id TEXT;
ALTER TABLE tours ADD COLUMN asc_product_id TEXT;
-- Who earns a share of the tour's sales: whoever accepted it for their place.
ALTER TABLE tours ADD COLUMN partner_id TEXT REFERENCES users(id) ON DELETE SET NULL;
CREATE UNIQUE INDEX tours_product ON tours(product_id);
UPDATE tours SET partner_id=(SELECT claimed_by FROM invites WHERE invites.tour_id=tours.id AND claimed_by IS NOT NULL);
-- Where a partner's share is paid: their Stripe connected account.
ALTER TABLE users ADD COLUMN stripe_account_id TEXT;
-- Every App Store purchase of a tour, kept after the tour is deleted. partner_cents is the partner's share, fixed at the time of sale.
CREATE TABLE sales (
  transaction_id TEXT PRIMARY KEY,
  tour_id TEXT NOT NULL,
  partner_id TEXT,
  product_id TEXT NOT NULL,
  price_millis INTEGER NOT NULL,
  currency TEXT NOT NULL,
  environment TEXT NOT NULL,
  purchased_at INTEGER NOT NULL,
  refunded_at INTEGER,
  partner_cents INTEGER NOT NULL,
  payout_id TEXT,
  clawback_payout_id TEXT
);
CREATE INDEX sales_tour ON sales(tour_id, purchased_at);
CREATE INDEX sales_partner ON sales(partner_id, payout_id);
-- Money sent to partners through Stripe.
CREATE TABLE payouts (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL,
  amount_cents INTEGER NOT NULL,
  stripe_transfer_id TEXT,
  created_at INTEGER NOT NULL
);
-- How many times a tour was opened each day, by people other than its owner and editors. day is YYYY-MM-DD in UTC.
CREATE TABLE tour_opens (
  tour_id TEXT NOT NULL REFERENCES tours(id) ON DELETE CASCADE,
  day TEXT NOT NULL,
  opens INTEGER NOT NULL,
  PRIMARY KEY (tour_id, day)
);
