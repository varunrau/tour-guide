-- How a stop's photos are arranged, and numbered points on a photo (a JSON array).
ALTER TABLE stops ADD COLUMN photo_layout TEXT NOT NULL DEFAULT 'carousel';
ALTER TABLE media ADD COLUMN annotations TEXT NOT NULL DEFAULT '[]';
ALTER TABLE uploads ADD COLUMN annotations TEXT NOT NULL DEFAULT '[]';
