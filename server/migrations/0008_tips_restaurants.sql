-- Advice for the visitor, as a JSON array of {title, text}, and places to eat: {name, note, lat?, lng?, url?}.
ALTER TABLE tours ADD COLUMN tips TEXT NOT NULL DEFAULT '[]';
ALTER TABLE tours ADD COLUMN restaurants TEXT NOT NULL DEFAULT '[]';
