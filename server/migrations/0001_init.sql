CREATE TABLE users (
  id TEXT PRIMARY KEY,
  apple_sub TEXT UNIQUE NOT NULL,
  name TEXT,
  created_at INTEGER NOT NULL
);
-- Both app sessions and agent keys. Only a SHA-256 of the secret is stored.
CREATE TABLE tokens (
  hash TEXT PRIMARY KEY,
  id TEXT UNIQUE NOT NULL,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  kind TEXT NOT NULL CHECK (kind IN ('session','agent')),
  label TEXT,
  created_at INTEGER NOT NULL,
  last_used_at INTEGER
);
CREATE INDEX tokens_user ON tokens(user_id);
CREATE TABLE tours (
  id TEXT PRIMARY KEY,
  owner_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  title TEXT NOT NULL,
  summary TEXT NOT NULL DEFAULT '',
  place TEXT NOT NULL DEFAULT '',
  cover_media_id TEXT,
  revision INTEGER NOT NULL DEFAULT 1,
  basemap_key TEXT,
  basemap_tried_at INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
CREATE INDEX tours_owner ON tours(owner_id);
CREATE TABLE stops (
  id TEXT PRIMARY KEY,
  tour_id TEXT NOT NULL REFERENCES tours(id) ON DELETE CASCADE,
  position INTEGER NOT NULL,
  title TEXT NOT NULL,
  text TEXT NOT NULL DEFAULT '',
  directions TEXT NOT NULL DEFAULT '',
  lat REAL NOT NULL,
  lng REAL NOT NULL
);
CREATE INDEX stops_tour ON stops(tour_id, position);
CREATE TABLE media (
  id TEXT PRIMARY KEY,
  tour_id TEXT NOT NULL REFERENCES tours(id) ON DELETE CASCADE,
  stop_id TEXT REFERENCES stops(id) ON DELETE CASCADE,
  kind TEXT NOT NULL CHECK (kind IN ('image','audio')),
  mime TEXT NOT NULL,
  size INTEGER NOT NULL,
  caption TEXT NOT NULL DEFAULT '',
  credit TEXT NOT NULL DEFAULT '',
  position INTEGER NOT NULL
);
CREATE INDEX media_tour ON media(tour_id, position);
CREATE INDEX media_stop ON media(stop_id);
-- One-time upload links, so an agent can PUT a file without handling its key.
CREATE TABLE uploads (
  hash TEXT PRIMARY KEY,
  tour_id TEXT NOT NULL REFERENCES tours(id) ON DELETE CASCADE,
  stop_id TEXT REFERENCES stops(id) ON DELETE CASCADE,
  kind TEXT NOT NULL,
  caption TEXT NOT NULL,
  credit TEXT NOT NULL,
  expires_at INTEGER NOT NULL
);
-- Tours by other people that someone opened and kept.
CREATE TABLE saves (
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  tour_id TEXT NOT NULL REFERENCES tours(id) ON DELETE CASCADE,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (user_id, tour_id)
);
