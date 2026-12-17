-- The language a tour is written in, and other languages it has been translated into.
ALTER TABLE tours ADD COLUMN language TEXT NOT NULL DEFAULT '';
-- A voice note in a translation's language. Empty for the tour's own language.
ALTER TABLE media ADD COLUMN language TEXT NOT NULL DEFAULT '';
ALTER TABLE uploads ADD COLUMN language TEXT NOT NULL DEFAULT '';
-- The translated words, as JSON: {title, summary, place, tips, restaurants, stops: [{stop_id, title, text, directions}], captions: [{media_id, caption}]}.
CREATE TABLE translations (
  tour_id TEXT NOT NULL REFERENCES tours(id) ON DELETE CASCADE,
  language TEXT NOT NULL,
  content TEXT NOT NULL,
  PRIMARY KEY (tour_id, language)
);
