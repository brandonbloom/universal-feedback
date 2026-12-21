-- Keep the bounded conversation and report revision in one atomic update.
ALTER TABLE reports ADD COLUMN requests TEXT NOT NULL DEFAULT '[]';
ALTER TABLE reports ADD COLUMN outstanding INTEGER NOT NULL DEFAULT 0 CHECK(outstanding BETWEEN 0 AND 16);
