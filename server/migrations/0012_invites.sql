-- A tour made for a place before anyone there has seen it. Only people with its link can open it, and its page says so.
ALTER TABLE tours ADD COLUMN preview INTEGER NOT NULL DEFAULT 0;
-- One-time links that let someone at a place accept a tour made for it and edit it from then on. Only a SHA-256 of the secret is stored.
CREATE TABLE invites (
  hash TEXT PRIMARY KEY,
  tour_id TEXT NOT NULL REFERENCES tours(id) ON DELETE CASCADE,
  created_at INTEGER NOT NULL,
  claimed_by TEXT REFERENCES users(id) ON DELETE SET NULL,
  claimed_at INTEGER
);
CREATE INDEX invites_tour ON invites(tour_id);
-- People who may edit a tour they don't own, such as the place it was made for.
CREATE TABLE editors (
  tour_id TEXT NOT NULL REFERENCES tours(id) ON DELETE CASCADE,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (tour_id, user_id)
);
CREATE INDEX editors_user ON editors(user_id);
