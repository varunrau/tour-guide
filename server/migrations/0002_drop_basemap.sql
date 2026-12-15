-- The app now downloads its own offline map.
ALTER TABLE tours DROP COLUMN basemap_key;
ALTER TABLE tours DROP COLUMN basemap_tried_at;
