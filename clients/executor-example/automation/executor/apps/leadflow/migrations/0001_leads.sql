-- Applied in order, in one transaction, BEFORE the new version activates.
-- Recorded by content hash: editing this file after it shipped fails the deploy,
-- so a change is a new numbered file, never an edit to an applied one.
CREATE TABLE IF NOT EXISTS leads (
  id           INTEGER PRIMARY KEY AUTOINCREMENT,
  provider_id  TEXT NOT NULL UNIQUE,   -- webhook idempotency: see index.ts
  email        TEXT NOT NULL,
  amount_cents INTEGER,
  verdict      TEXT NOT NULL DEFAULT 'new',
  received_at  TEXT NOT NULL DEFAULT (datetime('now'))
);
