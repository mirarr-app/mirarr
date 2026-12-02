const CORS_HEADERS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
  'Access-Control-Allow-Headers': 'Content-Type, Authorization, X-Worker-Password, X-Worker-Password-B64',
  'Access-Control-Max-Age': '86400',
};

const SCHEMA_STATEMENTS = [
  `CREATE TABLE IF NOT EXISTS watch_history (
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
  )`,
  `CREATE INDEX IF NOT EXISTS idx_watch_history_server_updated_at
    ON watch_history (server_updated_at)`,
  `CREATE INDEX IF NOT EXISTS idx_watch_history_deleted_watched_at
    ON watch_history (deleted, watched_at DESC)`,
];

const initializedDbs = new WeakSet();
const textEncoder = new TextEncoder();

function jsonResponse(body, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      'Content-Type': 'application/json; charset=utf-8',
      ...CORS_HEADERS,
    },
  });
}

async function ensureSchema(db) {
  if (!db) {
    throw new Error('D1 database binding "DB" is missing.');
  }
  if (initializedDbs.has(db)) {
    return;
  }
  await db.batch(SCHEMA_STATEMENTS.map((sql) => db.prepare(sql)));
  initializedDbs.add(db);
}

function decodeBase64Utf8(b64) {
  try {
    const binary = atob(b64);
    const bytes = new Uint8Array(binary.length);
    for (let i = 0; i < binary.length; i++) {
      bytes[i] = binary.charCodeAt(i);
    }
    return new TextDecoder().decode(bytes);
  } catch {
    return null;
  }
}

function extractPassword(request) {
  const authHeader = request.headers.get('Authorization');
  if (authHeader) {
    const match = authHeader.match(/^Bearer\s+(.+)$/i);
    if (match && match[1]) {
      return match[1];
    }
  }
  const customHeader = request.headers.get('X-Worker-Password');
  if (customHeader) {
    return customHeader;
  }
  const b64Header = request.headers.get('X-Worker-Password-B64');
  if (b64Header) {
    return decodeBase64Utf8(b64Header);
  }
  return null;
}

async function constantTimeEqual(a, b) {
  const [digestA, digestB] = await Promise.all([
    crypto.subtle.digest('SHA-256', textEncoder.encode(a)),
    crypto.subtle.digest('SHA-256', textEncoder.encode(b)),
  ]);
  const bytesA = new Uint8Array(digestA);
  const bytesB = new Uint8Array(digestB);
  let diff = 0;
  for (let i = 0; i < bytesA.length; i++) {
    diff |= bytesA[i] ^ bytesB[i];
  }
  return diff === 0;
}

async function verifyAuth(request, env) {
  const expected = env?.SYNC_PASSWORD;
  if (typeof expected !== 'string' || expected.length === 0) {
    return jsonResponse(
      { ok: false, error: 'Worker password (SYNC_PASSWORD) is not configured on the server.' },
      500,
    );
  }
  const provided = extractPassword(request);
  if (!provided) {
    return jsonResponse(
      { ok: false, error: 'Unauthorized: missing worker password.' },
      401,
    );
  }
  const matches = await constantTimeEqual(provided, expected);
  if (!matches) {
    return jsonResponse(
      { ok: false, error: 'Unauthorized: invalid worker password.' },
      401,
    );
  }
  return null;
}

function parseTimestampMs(value) {
  if (typeof value === 'number' && Number.isFinite(value)) {
    return Math.trunc(value);
  }
  if (typeof value === 'string' && value.trim().length > 0) {
    const trimmed = value.trim();
    if (/^-?\d+$/.test(trimmed)) {
      return Number.parseInt(trimmed, 10);
    }
    const parsed = Date.parse(trimmed);
    if (Number.isFinite(parsed)) {
      return Math.trunc(parsed);
    }
  }
  return null;
}

function parseOptionalInt(value) {
  if (value === null || value === undefined) return null;
  if (typeof value === 'number' && Number.isInteger(value)) return value;
  return undefined;
}

function parseOptionalString(value) {
  if (value === null || value === undefined) return null;
  if (typeof value === 'string') return value;
  return undefined;
}

function parseOptionalNumber(value) {
  if (value === null || value === undefined) return null;
  if (typeof value === 'number' && Number.isFinite(value)) return value;
  return undefined;
}

function buildItemKey(tmdbId, type, seasonNumber, episodeNumber) {
  return `${tmdbId}_${type}_${seasonNumber ?? 'null'}_${episodeNumber ?? 'null'}`;
}

function normalizeChange(raw, index) {
  if (!raw || typeof raw !== 'object') {
    return { error: `Change at index ${index} must be an object.` };
  }

  const tmdbId = raw.tmdb_id;
  if (!Number.isInteger(tmdbId)) {
    return { error: `Change at index ${index} has invalid tmdb_id.` };
  }

  const type = raw.type;
  if (type !== 'movie' && type !== 'tv') {
    return { error: `Change at index ${index} has invalid type.` };
  }

  const seasonNumber = parseOptionalInt(raw.season_number);
  if (seasonNumber === undefined) {
    return { error: `Change at index ${index} has invalid season_number.` };
  }

  const episodeNumber = parseOptionalInt(raw.episode_number);
  if (episodeNumber === undefined) {
    return { error: `Change at index ${index} has invalid episode_number.` };
  }

  const deleted = raw.deleted === true || raw.deleted === 1;
  const updatedAt = parseTimestampMs(raw.updated_at);
  if (updatedAt === null) {
    return { error: `Change at index ${index} is missing a valid updated_at.` };
  }

  const itemKey = buildItemKey(tmdbId, type, seasonNumber, episodeNumber);

  if (deleted) {
    return {
      value: {
        itemKey,
        tmdbId,
        type,
        seasonNumber,
        episodeNumber,
        updatedAt,
        deleted: true,
      },
    };
  }

  if (typeof raw.title !== 'string' || raw.title.length === 0) {
    return { error: `Change at index ${index} is missing a valid title.` };
  }

  const watchedAt = parseTimestampMs(raw.watched_at);
  if (watchedAt === null) {
    return { error: `Change at index ${index} is missing a valid watched_at.` };
  }

  const posterPath = parseOptionalString(raw.poster_path);
  const episodeTitle = parseOptionalString(raw.episode_title);
  const userRating = parseOptionalNumber(raw.user_rating);
  const notes = parseOptionalString(raw.notes);

  if (
    posterPath === undefined ||
    episodeTitle === undefined ||
    userRating === undefined ||
    notes === undefined
  ) {
    return { error: `Change at index ${index} has invalid optional fields.` };
  }

  return {
    value: {
      itemKey,
      tmdbId,
      title: raw.title,
      type,
      posterPath,
      watchedAt,
      seasonNumber,
      episodeNumber,
      episodeTitle,
      userRating,
      notes,
      updatedAt,
      deleted: false,
    },
  };
}

async function handleStatus(env) {
  await ensureSchema(env.DB);
  const row = await env.DB.prepare(
    `SELECT
      COALESCE(SUM(CASE WHEN deleted = 0 THEN 1 ELSE 0 END), 0) AS active_count,
      COALESCE(SUM(CASE WHEN deleted = 1 THEN 1 ELSE 0 END), 0) AS tombstone_count,
      COALESCE(MAX(server_updated_at), 0) AS latest_updated_at
     FROM watch_history`,
  ).first();

  return jsonResponse({
    ok: true,
    active_count: Number(row?.active_count ?? 0),
    tombstone_count: Number(row?.tombstone_count ?? 0),
    latest_updated_at: Number(row?.latest_updated_at ?? 0),
    server_time: Date.now(),
  });
}

async function handleGetItems(request, env) {
  await ensureSchema(env.DB);
  const url = new URL(request.url);
  const sinceParam = url.searchParams.get('since');
  const limitParam = url.searchParams.get('limit');
  const offsetParam = url.searchParams.get('offset');
  const afterServerUpdatedAtParam = url.searchParams.get('after_server_updated_at');
  const afterItemKeyParam = url.searchParams.get('after_item_key');

  let since = null;
  if (sinceParam !== null && sinceParam !== '') {
    if (!/^\d+$/.test(sinceParam)) {
      return jsonResponse({ ok: false, error: 'Invalid "since" parameter.' }, 400);
    }
    since = Number.parseInt(sinceParam, 10);
  }

  let limit = 1000;
  if (limitParam !== null && limitParam !== '') {
    if (!/^\d+$/.test(limitParam)) {
      return jsonResponse({ ok: false, error: 'Invalid "limit" parameter.' }, 400);
    }
    limit = Math.min(1000, Math.max(1, Number.parseInt(limitParam, 10)));
  }

  let offset = 0;
  if (offsetParam !== null && offsetParam !== '') {
    if (!/^\d+$/.test(offsetParam)) {
      return jsonResponse({ ok: false, error: 'Invalid "offset" parameter.' }, 400);
    }
    offset = Number.parseInt(offsetParam, 10);
  }

  let afterServerUpdatedAt = null;
  let afterItemKey = null;
  const hasAfterTs =
    afterServerUpdatedAtParam !== null && afterServerUpdatedAtParam !== '';
  const hasAfterKey = afterItemKeyParam !== null && afterItemKeyParam !== '';
  if (hasAfterTs !== hasAfterKey) {
    return jsonResponse(
      {
        ok: false,
        error:
          'Both "after_server_updated_at" and "after_item_key" must be provided together.',
      },
      400,
    );
  }
  if (hasAfterTs) {
    if (!/^\d+$/.test(afterServerUpdatedAtParam)) {
      return jsonResponse(
        { ok: false, error: 'Invalid "after_server_updated_at" parameter.' },
        400,
      );
    }
    afterServerUpdatedAt = Number.parseInt(afterServerUpdatedAtParam, 10);
    afterItemKey = afterItemKeyParam;
  }

  const serverTime = Date.now();
  const whereClauses = [];
  const bindings = [];
  if (since !== null) {
    whereClauses.push('server_updated_at >= ?');
    bindings.push(since);
  }
  if (afterServerUpdatedAt !== null) {
    whereClauses.push(
      '(server_updated_at > ? OR (server_updated_at = ? AND item_key > ?))',
    );
    bindings.push(afterServerUpdatedAt, afterServerUpdatedAt, afterItemKey);
  }

  const whereSql =
    whereClauses.length > 0 ? `WHERE ${whereClauses.join(' AND ')}` : '';
  const useOffset = afterServerUpdatedAt === null;
  const sql = `SELECT
      item_key, tmdb_id, title, type, poster_path, watched_at,
      season_number, episode_number, episode_title, user_rating, notes,
      updated_at, deleted, server_updated_at
    FROM watch_history
    ${whereSql}
    ORDER BY server_updated_at ASC, item_key ASC
    LIMIT ?${useOffset ? ' OFFSET ?' : ''}`;

  bindings.push(limit + 1);
  if (useOffset) {
    bindings.push(offset);
  }

  const stmt = env.DB.prepare(sql).bind(...bindings);

  const result = await stmt.all();
  const rows = result?.results ?? [];
  const hasMore = rows.length > limit;
  const sliced = hasMore ? rows.slice(0, limit) : rows;

  const items = sliced.map((row) => ({
    item_key: row.item_key,
    tmdb_id: row.tmdb_id,
    title: row.title,
    type: row.type,
    poster_path: row.poster_path,
    watched_at: row.watched_at,
    season_number: row.season_number,
    episode_number: row.episode_number,
    episode_title: row.episode_title,
    user_rating: row.user_rating,
    notes: row.notes,
    updated_at: row.updated_at,
    deleted: row.deleted === 1 || row.deleted === true,
    server_updated_at: row.server_updated_at,
  }));

  const lastItem = items.length > 0 ? items[items.length - 1] : null;
  const nextCursor =
    hasMore && lastItem
      ? {
          server_updated_at: lastItem.server_updated_at,
          item_key: lastItem.item_key,
        }
      : null;

  return jsonResponse({
    ok: true,
    server_time: serverTime,
    has_more: hasMore,
    next_cursor: nextCursor,
    items,
  });
}

async function handlePostSync(request, env) {
  await ensureSchema(env.DB);

  let body;
  try {
    body = await request.json();
  } catch {
    return jsonResponse({ ok: false, error: 'Invalid JSON request body.' }, 400);
  }

  if (!body || !Array.isArray(body.changes)) {
    return jsonResponse({ ok: false, error: 'Request body must contain a "changes" array.' }, 400);
  }

  if (body.changes.length > 500) {
    return jsonResponse(
      { ok: false, error: 'Too many changes in one request (max 500).' },
      400,
    );
  }

  const normalized = [];
  for (let i = 0; i < body.changes.length; i++) {
    const parsed = normalizeChange(body.changes[i], i);
    if (parsed.error) {
      return jsonResponse({ ok: false, error: parsed.error }, 400);
    }
    normalized.push(parsed.value);
  }

  const serverNow = Date.now();
  if (normalized.length > 0) {
    const upsertSql = `INSERT INTO watch_history (
        item_key, tmdb_id, title, type, poster_path, watched_at,
        season_number, episode_number, episode_title, user_rating, notes,
        updated_at, deleted, server_updated_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, ?)
      ON CONFLICT(item_key) DO UPDATE SET
        title = excluded.title,
        poster_path = excluded.poster_path,
        watched_at = excluded.watched_at,
        episode_title = excluded.episode_title,
        user_rating = excluded.user_rating,
        notes = excluded.notes,
        updated_at = excluded.updated_at,
        deleted = 0,
        server_updated_at = excluded.server_updated_at
      WHERE excluded.updated_at >= watch_history.updated_at`;

    const deleteSql = `INSERT INTO watch_history (
        item_key, tmdb_id, title, type, poster_path, watched_at,
        season_number, episode_number, episode_title, user_rating, notes,
        updated_at, deleted, server_updated_at
      ) VALUES (?, ?, '', ?, NULL, 0, ?, ?, NULL, NULL, NULL, ?, 1, ?)
      ON CONFLICT(item_key) DO UPDATE SET
        updated_at = excluded.updated_at,
        deleted = 1,
        server_updated_at = excluded.server_updated_at
      WHERE excluded.updated_at >= watch_history.updated_at`;

    const statements = normalized.map((item) => {
      if (item.deleted) {
        return env.DB.prepare(deleteSql).bind(
          item.itemKey,
          item.tmdbId,
          item.type,
          item.seasonNumber,
          item.episodeNumber,
          item.updatedAt,
          serverNow,
        );
      }
      return env.DB.prepare(upsertSql).bind(
        item.itemKey,
        item.tmdbId,
        item.title,
        item.type,
        item.posterPath,
        item.watchedAt,
        item.seasonNumber,
        item.episodeNumber,
        item.episodeTitle,
        item.userRating,
        item.notes,
        item.updatedAt,
        serverNow,
      );
    });

    const chunkSize = 50;
    for (let i = 0; i < statements.length; i += chunkSize) {
      await env.DB.batch(statements.slice(i, i + chunkSize));
    }
  }

  return jsonResponse({
    ok: true,
    server_time: serverNow,
    applied_count: normalized.length,
  });
}

export default {
  async fetch(request, env) {
    if (request.method === 'OPTIONS') {
      return new Response(null, { status: 204, headers: CORS_HEADERS });
    }

    const authError = await verifyAuth(request, env);
    if (authError) {
      return authError;
    }

    try {
      const url = new URL(request.url);
      const path = url.pathname.replace(/\/+$/, '') || '/';

      if (request.method === 'GET' && (path === '/' || path === '/status' || path === '/health')) {
        return await handleStatus(env);
      }
      if (request.method === 'GET' && path === '/items') {
        return await handleGetItems(request, env);
      }
      if (request.method === 'POST' && path === '/sync') {
        return await handlePostSync(request, env);
      }

      return jsonResponse({ ok: false, error: 'Not found.' }, 404);
    } catch (err) {
      console.error('Mirarr sync worker error:', err);
      return jsonResponse({ ok: false, error: 'Internal server error.' }, 500);
    }
  },
};
