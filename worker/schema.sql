-- PlanAnalysis Ladder D1 Schema (v2)
--
-- For an existing deployed D1 database created with v1, run once before deploying v2:
--   ALTER TABLE submissions ADD COLUMN cache_create_tokens INTEGER NOT NULL DEFAULT 0;
--   ALTER TABLE submissions ADD COLUMN price_table_version TEXT NOT NULL DEFAULT '';
--   ALTER TABLE submissions ADD COLUMN app_version TEXT NOT NULL DEFAULT '';
--   ALTER TABLE submissions ADD COLUMN owner_token_hash TEXT NOT NULL DEFAULT '';
--   DROP INDEX IF EXISTS idx_latest_name_plan;
--   DROP INDEX IF EXISTS idx_ladder;
--   ALTER TABLE samples ADD COLUMN cache_create_tokens INTEGER NOT NULL DEFAULT 0;
--   ALTER TABLE samples ADD COLUMN price_table_version TEXT NOT NULL DEFAULT '';
--   ALTER TABLE samples ADD COLUMN app_version TEXT NOT NULL DEFAULT '';
--   ALTER TABLE samples ADD COLUMN owner_token_hash TEXT NOT NULL DEFAULT '';

CREATE TABLE IF NOT EXISTS submissions (
  id TEXT PRIMARY KEY,
  plan_id TEXT NOT NULL,
  provider TEXT NOT NULL CHECK (provider IN ('claude', 'codex', 'cursor')),
  display_name TEXT NOT NULL,
  window TEXT NOT NULL CHECK (window IN ('5h', '30d')),
  input_tokens INTEGER NOT NULL DEFAULT 0 CHECK (input_tokens >= 0 AND input_tokens <= 1000000000000000),
  output_tokens INTEGER NOT NULL DEFAULT 0 CHECK (output_tokens >= 0 AND output_tokens <= 1000000000000000),
  cache_read_tokens INTEGER NOT NULL DEFAULT 0 CHECK (cache_read_tokens >= 0 AND cache_read_tokens <= 1000000000000000),
  cache_create_tokens INTEGER NOT NULL DEFAULT 0 CHECK (cache_create_tokens >= 0 AND cache_create_tokens <= 1000000000000000),
  equiv_usd REAL NOT NULL DEFAULT 0 CHECK (equiv_usd >= 0 AND equiv_usd <= 1000000),
  price_table_version TEXT NOT NULL DEFAULT '',
  app_version TEXT NOT NULL DEFAULT '',
  owner_token_hash TEXT NOT NULL DEFAULT '',
  captured_at TEXT NOT NULL,
  created_at TEXT NOT NULL
);

-- Uniqueness on (plan_id, display_name, window) is already enforced by id = plan_id:display_name:window PRIMARY KEY.
-- idx_ladder matches GET /v1/ladder ORDER BY equiv_usd DESC, output_tokens DESC.
CREATE INDEX IF NOT EXISTS idx_ladder
  ON submissions (plan_id, window, equiv_usd DESC, output_tokens DESC);

CREATE INDEX IF NOT EXISTS idx_ladder_pct
  ON submissions (plan_id, window, equiv_usd ASC);

CREATE TABLE IF NOT EXISTS samples (
  id TEXT PRIMARY KEY,
  plan_id TEXT NOT NULL,
  provider TEXT NOT NULL CHECK (provider IN ('claude', 'codex', 'cursor')),
  display_name TEXT NOT NULL,
  window TEXT NOT NULL CHECK (window IN ('5h', '30d')),
  input_tokens INTEGER NOT NULL DEFAULT 0 CHECK (input_tokens >= 0 AND input_tokens <= 1000000000000000),
  output_tokens INTEGER NOT NULL DEFAULT 0 CHECK (output_tokens >= 0 AND output_tokens <= 1000000000000000),
  cache_read_tokens INTEGER NOT NULL DEFAULT 0 CHECK (cache_read_tokens >= 0 AND cache_read_tokens <= 1000000000000000),
  cache_create_tokens INTEGER NOT NULL DEFAULT 0 CHECK (cache_create_tokens >= 0 AND cache_create_tokens <= 1000000000000000),
  equiv_usd REAL NOT NULL DEFAULT 0 CHECK (equiv_usd >= 0 AND equiv_usd <= 1000000),
  price_table_version TEXT NOT NULL DEFAULT '',
  app_version TEXT NOT NULL DEFAULT '',
  owner_token_hash TEXT NOT NULL DEFAULT '',
  captured_at TEXT NOT NULL,
  created_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_samples_plan
  ON samples (plan_id, window, created_at DESC);
