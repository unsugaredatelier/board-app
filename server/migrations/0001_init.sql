-- One person's copy. iCloud stays the original; everything here can be sent again by the app.
CREATE TABLE records (
  id TEXT PRIMARY KEY,
  type TEXT NOT NULL,            -- board (also tasks and events), card, arrow, info
  parent TEXT,                   -- the board it is in
  updated INTEGER NOT NULL,      -- when the person last changed it, ms
  device TEXT NOT NULL,          -- which device sent it
  deleted INTEGER NOT NULL DEFAULT 0, -- 1 = only remembers that it is gone; holds no text
  data TEXT NOT NULL DEFAULT '{}',
  extra TEXT,                    -- boards: what only some tools need
  body TEXT NOT NULL DEFAULT '', -- cards: the text
  search TEXT NOT NULL DEFAULT '' -- lower case
);
CREATE INDEX records_parent ON records (parent, type);
CREATE INDEX records_type ON records (type);
CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
CREATE TABLE pairing (id INTEGER PRIMARY KEY CHECK (id = 1), hash TEXT NOT NULL, expires INTEGER NOT NULL, tries INTEGER NOT NULL);
