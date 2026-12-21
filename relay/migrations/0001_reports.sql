CREATE TABLE reports (
  storage_id TEXT PRIMARY KEY,
  id TEXT NOT NULL,
  subject TEXT NOT NULL,
  received TEXT NOT NULL,
  manifest TEXT NOT NULL,
  progress TEXT NOT NULL,
  revision TEXT NOT NULL,
  ready INTEGER NOT NULL,
  updated INTEGER NOT NULL,
  acknowledged INTEGER,
  UNIQUE(id, subject)
);
CREATE INDEX pending ON reports(received, id) WHERE ready=1 AND acknowledged IS NULL;
CREATE INDEX acknowledged ON reports(acknowledged);
CREATE INDEX abandoned ON reports(updated) WHERE ready=0;

-- Register immutable R2 objects before writing bytes. Failed writes and
-- concurrent losers expire without needing to list the entire R2 bucket.
CREATE TABLE objects (
  key TEXT PRIMARY KEY,
  report TEXT NOT NULL,
  purge_after INTEGER
);
CREATE INDEX owned_objects ON objects(report);
CREATE INDEX expired_objects ON objects(purge_after);

-- Only this transaction can pin a newly staged object. Readers racing a
-- replacement get a grace period before its bytes disappear.
CREATE TRIGGER track_objects AFTER UPDATE OF progress ON reports
BEGIN
  UPDATE objects SET purge_after = CASE
    WHEN instr(NEW.progress, key) > 0 THEN NULL
    ELSE coalesce(purge_after, NEW.updated + 3600)
  END WHERE report=NEW.storage_id;
END;
CREATE TRIGGER remove_objects AFTER DELETE ON reports
BEGIN
  UPDATE objects SET purge_after = 0 WHERE report=OLD.storage_id;
END;
