CREATE TABLE IF NOT EXISTS watch_history (
  item_key TEXT PRIMARY KEY,
  tmdb_id INTEGER NOT NULL,
  title TEXT NOT NULL,
  type TEXT NOT NULL CHECK (type IN ('movie', 'tv')),
  poster_path TEXT,
  watched_at INTEGER NOT NULL,
  season_number INTEGER,
  episode_number INTEGER,
  episode_title TEXT,
  user_rating REAL,
  notes TEXT,
  updated_at INTEGER NOT NULL,
  deleted INTEGER NOT NULL DEFAULT 0 CHECK (deleted IN (0, 1)),
  server_updated_at INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_watch_history_server_updated_at
  ON watch_history (server_updated_at);

CREATE INDEX IF NOT EXISTS idx_watch_history_deleted_watched_at
  ON watch_history (deleted, watched_at DESC);
