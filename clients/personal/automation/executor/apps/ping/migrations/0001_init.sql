-- Applied in order at deploy, before the new version activates.
CREATE TABLE IF NOT EXISTS ping_log (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  ran_at TEXT NOT NULL DEFAULT (datetime('now'))
);
