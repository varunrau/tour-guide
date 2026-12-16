-- A stop can open another tour that goes into it in detail.
ALTER TABLE stops ADD COLUMN detail_tour_id TEXT REFERENCES tours(id) ON DELETE SET NULL;
CREATE INDEX stops_detail ON stops(detail_tour_id);
-- When each word of the stop's text is spoken in a voice note: a JSON array of seconds, or empty.
ALTER TABLE media ADD COLUMN word_times TEXT NOT NULL DEFAULT '[]';
ALTER TABLE uploads ADD COLUMN word_times TEXT NOT NULL DEFAULT '[]';
