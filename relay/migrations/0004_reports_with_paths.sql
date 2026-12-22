-- Reports in the 2026.12.22 format keep their feedback.md and files by path:
--   manifest: {"markdown": "...", "files": [{"path", "size", "sha256"}]}
--   progress: [{"path", "keys": [R2 objects in order, or empty until the file arrives]}]
--   requests: [{"id", "time", "from": "team" or "reporter", "text"}]
-- Only they have a number. Rows without one are older. They stay as they are and
-- out of sight until someone converts them.
ALTER TABLE reports ADD COLUMN number INTEGER;
ALTER TABLE reports ADD COLUMN removed INTEGER NOT NULL DEFAULT 0;
CREATE UNIQUE INDEX numbers ON reports(number);

-- Files that come with a report are staged before it.
CREATE TRIGGER keep_objects AFTER INSERT ON reports
BEGIN
  UPDATE objects SET purge_after = NULL WHERE report=NEW.storage_id AND instr(NEW.progress, key) > 0;
END;
