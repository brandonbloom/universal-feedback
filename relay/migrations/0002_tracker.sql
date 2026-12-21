-- Preserve every report, including any acknowledged by a bootstrap importer.
ALTER TABLE reports ADD COLUMN status TEXT NOT NULL DEFAULT 'received'
  CHECK(status IN ('received', 'in_progress', 'needs_info', 'resolved', 'closed'));
DROP INDEX pending;
DROP INDEX acknowledged;
ALTER TABLE reports RENAME COLUMN acknowledged TO bootstrap_acknowledged;
CREATE UNIQUE INDEX revisions ON reports(revision);
CREATE INDEX tracker ON reports(subject, received, storage_id) WHERE ready=1;
CREATE INDEX queue ON reports(received, storage_id) WHERE ready=1;
CREATE INDEX pending ON reports(received, storage_id) WHERE ready=1 AND status='received';
