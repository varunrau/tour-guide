-- A tour's own map, such as a floor plan, and where each stop is on it: 0 to 1 from the top left.
ALTER TABLE tours ADD COLUMN map_media_id TEXT;
ALTER TABLE stops ADD COLUMN map_x REAL;
ALTER TABLE stops ADD COLUMN map_y REAL;
