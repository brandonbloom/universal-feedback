-- Phones that proved they run a genuine app. Each sends as itself (`subject`),
-- until someone who signed in links it to their own account (`person`).
CREATE TABLE devices (
  subject TEXT PRIMARY KEY,
  public_key TEXT NOT NULL,
  counter INTEGER NOT NULL,
  created INTEGER NOT NULL,
  person TEXT
);
-- Signs challenges, sessions and links, so that none of them need storing.
CREATE TABLE device_secret (
  only INTEGER PRIMARY KEY CHECK(only=1),
  value TEXT NOT NULL
);
INSERT INTO device_secret VALUES(1, hex(randomblob(32)));
