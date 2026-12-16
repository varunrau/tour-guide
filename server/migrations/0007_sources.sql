-- Web pages a tour or stop was researched from: a JSON array of {title, url, notes}. The app's assistant answers from them.
ALTER TABLE tours ADD COLUMN sources TEXT NOT NULL DEFAULT '[]';
ALTER TABLE stops ADD COLUMN sources TEXT NOT NULL DEFAULT '[]';
