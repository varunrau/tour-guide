-- "#RRGGBB", or empty for the app's own green.
ALTER TABLE tours ADD COLUMN accent_color TEXT NOT NULL DEFAULT '';
