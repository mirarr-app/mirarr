import test from 'node:test';
import assert from 'node:assert/strict';
import { DatabaseSync } from 'node:sqlite';
import worker from '../src/index.js';

function createD1Mock() {
  const sqlite = new DatabaseSync(':memory:');

  class PreparedStatement {
    constructor(sql, params = []) {
      this.sql = sql;
      this.params = params;
    }

    bind(...params) {
      return new PreparedStatement(this.sql, params);
    }

    async first() {
      const stmt = sqlite.prepare(this.sql);
      const row = stmt.get(...this.params);
      return row ?? null;
    }

    async all() {
      const stmt = sqlite.prepare(this.sql);
      const results = stmt.all(...this.params);
      return { results, success: true };
    }

    async run() {
      const stmt = sqlite.prepare(this.sql);
      stmt.run(...this.params);
      return { success: true };
    }
  }

  return {
    sqlite,
    prepare(sql) {
      return new PreparedStatement(sql);
    },
    async batch(statements) {
      sqlite.exec('BEGIN TRANSACTION');
      try {
        const out = [];
        for (const s of statements) {
          const stmt = sqlite.prepare(s.sql);
          const trimmed = s.sql.trim().toUpperCase();
          if (trimmed.startsWith('SELECT')) {
            out.push({ results: stmt.all(...s.params), success: true });
          } else {
            stmt.run(...s.params);
            out.push({ success: true });
          }
        }
        sqlite.exec('COMMIT');
        return out;
      } catch (err) {
        sqlite.exec('ROLLBACK');
        throw err;
      }
    },
  };
}

function makeRequest(path, { method = 'GET', password, useCustomHeader = false, body } = {}) {
  const headers = new Headers();
  if (password !== undefined) {
    if (useCustomHeader) {
      headers.set('X-Worker-Password', password);
    } else {
      headers.set('Authorization', `Bearer ${password}`);
    }
  }
  if (body !== undefined) {
    headers.set('Content-Type', 'application/json');
  }
  return new Request(`https://mirarr-sync.example.workers.dev${path}`, {
    method,
    headers,
    body: body !== undefined ? JSON.stringify(body) : undefined,
  });
}

test('CORS preflight returns 204 without auth', async () => {
  const env = { DB: createD1Mock(), SYNC_PASSWORD: 'secret-password' };
  const res = await worker.fetch(makeRequest('/sync', { method: 'OPTIONS' }), env);
  assert.equal(res.status, 204);
  assert.equal(res.headers.get('Access-Control-Allow-Origin'), '*');
});

test('fails closed with 500 when SYNC_PASSWORD is not configured', async () => {
  const env = { DB: createD1Mock() };
  const res = await worker.fetch(makeRequest('/status', { password: 'anything' }), env);
  assert.equal(res.status, 500);
  const data = await res.json();
  assert.equal(data.ok, false);
});

test('rejects missing or wrong password with 401', async () => {
  const env = { DB: createD1Mock(), SYNC_PASSWORD: 'correct-horse-battery' };

  const missingRes = await worker.fetch(makeRequest('/status'), env);
  assert.equal(missingRes.status, 401);

  const wrongRes = await worker.fetch(makeRequest('/status', { password: 'wrong' }), env);
  assert.equal(wrongRes.status, 401);

  const okBearer = await worker.fetch(
    makeRequest('/status', { password: 'correct-horse-battery' }),
    env,
  );
  assert.equal(okBearer.status, 200);

  const okCustom = await worker.fetch(
    makeRequest('/status', { password: 'correct-horse-battery', useCustomHeader: true }),
    env,
  );
  assert.equal(okCustom.status, 200);

  // Non-ASCII UTF-8 password via X-Worker-Password-B64
  const utf8Env = { DB: createD1Mock(), SYNC_PASSWORD: 'pässwörd-🔐' };
  const b64Pw = Buffer.from('pässwörd-🔐', 'utf8').toString('base64');
  const okB64 = await worker.fetch(
    new Request('https://mirarr-sync.example.workers.dev/status', {
      headers: { 'X-Worker-Password-B64': b64Pw },
    }),
    utf8Env,
  );
  assert.equal(okB64.status, 200);

  const badB64 = await worker.fetch(
    new Request('https://mirarr-sync.example.workers.dev/status', {
      headers: {
        'X-Worker-Password-B64': Buffer.from('wrong-🔐', 'utf8').toString('base64'),
      },
    }),
    utf8Env,
  );
  assert.equal(badB64.status, 401);
});

test('syncs inserts, LWW updates, deletion tombstones, and resurrection', async () => {
  const env = { DB: createD1Mock(), SYNC_PASSWORD: 'pw123' };

  // 1. Initial status
  let res = await worker.fetch(makeRequest('/status', { password: 'pw123' }), env);
  assert.equal(res.status, 200);
  let body = await res.json();
  assert.equal(body.active_count, 0);
  assert.equal(body.tombstone_count, 0);

  // 2. Push movie and episode
  res = await worker.fetch(
    makeRequest('/sync', {
      method: 'POST',
      password: 'pw123',
      body: {
        changes: [
          {
            tmdb_id: 603,
            title: 'The Matrix',
            type: 'movie',
            poster_path: '/matrix.jpg',
            watched_at: 1000,
            season_number: null,
            episode_number: null,
            episode_title: null,
            user_rating: 9.5,
            notes: 'Classic',
            updated_at: 1000,
            deleted: false,
          },
          {
            tmdb_id: 1396,
            title: 'Breaking Bad',
            type: 'tv',
            poster_path: '/bb.jpg',
            watched_at: 2000,
            season_number: 1,
            episode_number: 1,
            episode_title: 'Pilot',
            user_rating: null,
            notes: null,
            updated_at: 2000,
            deleted: false,
          },
        ],
      },
    }),
    env,
  );
  assert.equal(res.status, 200);
  const push1 = await res.json();
  assert.equal(push1.applied_count, 2);

  // 3. Stale update (updated_at = 900 < 1000) must NOT overwrite
  res = await worker.fetch(
    makeRequest('/sync', {
      method: 'POST',
      password: 'pw123',
      body: {
        changes: [
          {
            tmdb_id: 603,
            title: 'Stale Title',
            type: 'movie',
            watched_at: 900,
            updated_at: 900,
            deleted: false,
          },
        ],
      },
    }),
    env,
  );
  assert.equal(res.status, 200);

  res = await worker.fetch(makeRequest('/items', { password: 'pw123' }), env);
  let itemsBody = await res.json();
  assert.equal(itemsBody.items.length, 2);
  const matrix = itemsBody.items.find((i) => i.tmdb_id === 603);
  assert.equal(matrix.title, 'The Matrix');

  // 4. Delete movie with newer timestamp (updated_at = 3000)
  res = await worker.fetch(
    makeRequest('/sync', {
      method: 'POST',
      password: 'pw123',
      body: {
        changes: [
          {
            tmdb_id: 603,
            type: 'movie',
            season_number: null,
            episode_number: null,
            updated_at: 3000,
            deleted: true,
          },
        ],
      },
    }),
    env,
  );
  assert.equal(res.status, 200);

  // Stale active item (updated_at = 2500 < 3000) must NOT resurrect deleted movie
  res = await worker.fetch(
    makeRequest('/sync', {
      method: 'POST',
      password: 'pw123',
      body: {
        changes: [
          {
            tmdb_id: 603,
            title: 'Should Stay Deleted',
            type: 'movie',
            watched_at: 2500,
            updated_at: 2500,
            deleted: false,
          },
        ],
      },
    }),
    env,
  );
  assert.equal(res.status, 200);

  res = await worker.fetch(makeRequest('/status', { password: 'pw123' }), env);
  body = await res.json();
  assert.equal(body.active_count, 1);
  assert.equal(body.tombstone_count, 1);

  // Newer active item (updated_at = 4000 > 3000) DOES resurrect movie
  res = await worker.fetch(
    makeRequest('/sync', {
      method: 'POST',
      password: 'pw123',
      body: {
        changes: [
          {
            tmdb_id: 603,
            title: 'The Matrix Reloaded History',
            type: 'movie',
            watched_at: 4000,
            updated_at: 4000,
            deleted: false,
          },
        ],
      },
    }),
    env,
  );
  assert.equal(res.status, 200);

  res = await worker.fetch(makeRequest('/status', { password: 'pw123' }), env);
  body = await res.json();
  assert.equal(body.active_count, 2);
  assert.equal(body.tombstone_count, 0);
});

test('supports pagination and since filtering on GET /items', async () => {
  const env = { DB: createD1Mock(), SYNC_PASSWORD: 'pw123' };

  const changes = [1, 2, 3, 4, 5].map((id) => ({
    tmdb_id: id,
    title: `Movie ${id}`,
    type: 'movie',
    watched_at: 1000 + id,
    updated_at: 1000 + id,
    deleted: false,
  }));

  await worker.fetch(
    makeRequest('/sync', { method: 'POST', password: 'pw123', body: { changes } }),
    env,
  );

  const page1Res = await worker.fetch(
    makeRequest('/items?limit=2&offset=0', { password: 'pw123' }),
    env,
  );
  const page1 = await page1Res.json();
  assert.equal(page1.items.length, 2);
  assert.equal(page1.has_more, true);

  const page2Res = await worker.fetch(
    makeRequest('/items?limit=2&offset=2', { password: 'pw123' }),
    env,
  );
  const page2 = await page2Res.json();
  assert.equal(page2.items.length, 2);
  assert.equal(page2.has_more, true);

  const page3Res = await worker.fetch(
    makeRequest('/items?limit=2&offset=4', { password: 'pw123' }),
    env,
  );
  const page3 = await page3Res.json();
  assert.equal(page3.items.length, 1);
  assert.equal(page3.has_more, false);

  const futureRes = await worker.fetch(
    makeRequest(`/items?since=${page1.server_time + 10000}`, { password: 'pw123' }),
    env,
  );
  const future = await futureRes.json();
  assert.equal(future.items.length, 0);
});

test('validates malformed sync payloads with 400', async () => {
  const env = { DB: createD1Mock(), SYNC_PASSWORD: 'pw123' };

  const badType = await worker.fetch(
    makeRequest('/sync', {
      method: 'POST',
      password: 'pw123',
      body: {
        changes: [
          {
            tmdb_id: 1,
            title: 'Invalid',
            type: 'game',
            watched_at: 1000,
            updated_at: 1000,
            deleted: false,
          },
        ],
      },
    }),
    env,
  );
  assert.equal(badType.status, 400);

  const halfCursor = await worker.fetch(
    makeRequest('/items?after_server_updated_at=1000', { password: 'pw123' }),
    env,
  );
  assert.equal(halfCursor.status, 400);
});

test('keyset cursor pagination does not skip items when page 1 items are updated mid-pull', async () => {
  const env = { DB: createD1Mock(), SYNC_PASSWORD: 'pw123' };

  const changes = [1, 2, 3, 4, 5].map((id) => ({
    tmdb_id: id,
    title: `Movie ${id}`,
    type: 'movie',
    watched_at: 1000 + id,
    updated_at: 1000 + id,
    deleted: false,
  }));

  await worker.fetch(
    makeRequest('/sync', { method: 'POST', password: 'pw123', body: { changes } }),
    env,
  );

  // Pull page 1 with limit=2 -> gets Movie 1, Movie 2 and next_cursor
  const p1Res = await worker.fetch(
    makeRequest('/items?limit=2', { password: 'pw123' }),
    env,
  );
  const p1 = await p1Res.json();
  assert.equal(p1.items.length, 2);
  assert.equal(p1.has_more, true);
  assert.ok(p1.next_cursor);

  // Another device updates Movie 1 mid-pull (moving its server_updated_at to the end)
  await new Promise((r) => setTimeout(r, 5));
  await worker.fetch(
    makeRequest('/sync', {
      method: 'POST',
      password: 'pw123',
      body: {
        changes: [
          {
            tmdb_id: 1,
            title: 'Movie 1 Updated',
            type: 'movie',
            watched_at: 2000,
            updated_at: 2000,
            deleted: false,
          },
        ],
      },
    }),
    env,
  );

  // Pull remaining pages using keyset cursor -> Movie 3, 4, 5 must NOT be skipped
  const pulledIds = p1.items.map((i) => i.tmdb_id);
  let cursor = p1.next_cursor;
  while (cursor) {
    const q = `/items?limit=2&after_server_updated_at=${cursor.server_updated_at}&after_item_key=${encodeURIComponent(cursor.item_key)}`;
    const nextRes = await worker.fetch(makeRequest(q, { password: 'pw123' }), env);
    const nextBody = await nextRes.json();
    pulledIds.push(...nextBody.items.map((i) => i.tmdb_id));
    cursor = nextBody.has_more ? nextBody.next_cursor : null;
  }

  for (const id of [1, 2, 3, 4, 5]) {
    assert.ok(pulledIds.includes(id), `Expected tmdb_id ${id} in pulledIds`);
  }
});
