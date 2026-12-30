-- People number their own reports 1, 2, 3, so that nobody learns how many there are in all.
-- Reports from before this have only the shared `number`, which stays theirs.
ALTER TABLE reports ADD COLUMN own_number INTEGER;
