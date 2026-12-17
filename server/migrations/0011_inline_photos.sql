-- A stop photo shown in the middle of the text, after this paragraph (counting from 1). Null for the stop's gallery.
ALTER TABLE media ADD COLUMN after_paragraph INTEGER;
ALTER TABLE uploads ADD COLUMN after_paragraph INTEGER;
