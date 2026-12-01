# Cloudflare Workers & D1 Setup Guide for Mirarr

This guide walks you through setting up a **Cloudflare Worker** and **Cloudflare D1** database to sync your Mirarr watch history across all your devices.

Cloudflare Workers and D1 databases remain active without auto-pausing on the free tier.

## Prerequisites

1. A [Cloudflare account](https://dash.cloudflare.com) (the free tier is more than sufficient)
2. Either:
   - **Option A (Recommended):** [Node.js](https://nodejs.org/) (v18+) installed locally to deploy with the `wrangler` CLI, **or**
   - **Option B:** Just your browser using the Cloudflare Dashboard

---

## Option A: Deploy via Wrangler CLI (Recommended)

### Step 1: Authenticate with Cloudflare

From the `cloudflare-worker` directory in this repository:

```bash
cd cloudflare-worker
npm install
npx wrangler login
```

### Step 2: Create the Cloudflare D1 Database

```bash
npx wrangler d1 create mirarr-watch-history
```

Wrangler will output a `database_id` (a UUID). Open `cloudflare-worker/wrangler.toml` and replace `REPLACE_WITH_YOUR_D1_DATABASE_ID` with your actual `database_id`:

```toml
[[d1_databases]]
binding = "DB"
database_name = "mirarr-watch-history"
database_id = "your-actual-d1-database-id"
```

### Step 3: Initialize the Database Schema

Run the schema against your remote D1 database:

```bash
npx wrangler d1 execute mirarr-watch-history --remote --file=./schema.sql
```

*(Note: The Worker also automatically ensures the table exists on first request if needed, so you will never hit missing-table errors.)*

### Step 4: Set Your Worker Password

The Worker requires a password secret (`SYNC_PASSWORD`) to accept any sync requests. Choose a strong password and store it as a Cloudflare Worker secret:

```bash
npx wrangler secret put SYNC_PASSWORD
```

Enter your password when prompted. You will enter this exact same password inside Mirarr on each of your devices.

### Step 5: Deploy the Worker

```bash
npx wrangler deploy
```

Wrangler will print your deployed Worker URL, for example:
`https://mirarr-sync.your-subdomain.workers.dev`

---

## Option B: Deploy via Cloudflare Dashboard (No CLI Required)

### Step 1: Create a D1 Database

1. Log in to the [Cloudflare Dashboard](https://dash.cloudflare.com).
2. In the left sidebar, go to **Storage & Databases** > **D1 SQL Database**.
3. Click **Create**, name it `mirarr-watch-history`, and create the database.
4. Open the **Console** tab of your new D1 database, paste the SQL below, and click **Execute**:

```sql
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
```

### Step 2: Create the Worker

1. In the left sidebar, go to **Compute (Workers)** > **Workers & Pages**.
2. Click **Create** > **Create Worker**.
3. Name it `mirarr-sync` and click **Deploy**.
4. Click **Edit code**, replace the contents of `worker.js` / `index.js` with the contents of [`cloudflare-worker/src/index.js`](cloudflare-worker/src/index.js) from this repository, and click **Deploy**.

### Step 3: Bind the D1 Database to the Worker

1. Open your `mirarr-sync` Worker and go to **Settings** > **Bindings**.
2. Click **Add** > **D1 database**.
3. Set **Variable name** to `DB` (must be exactly `DB`).
4. Select your `mirarr-watch-history` D1 database and save.

### Step 4: Set the Worker Password Secret

1. Still in your Worker's **Settings**, go to **Variables and Secrets**.
2. Click **Add**:
   - **Type:** Secret
   - **Variable name:** `SYNC_PASSWORD` (must be exactly `SYNC_PASSWORD`)
   - **Value:** Your chosen strong password
3. Save and deploy if prompted.

### Step 5: Copy Your Worker URL

In your Worker's **Overview** / **Domains & Routes**, copy your `*.workers.dev` URL (or custom domain), for example:
`https://mirarr-sync.your-subdomain.workers.dev`

---

## Configure Mirarr (On Each Device)

1. Open **Mirarr** and go to **Settings**.
2. Under **Cloudflare Sync**:
   - **Cloudflare Worker URL:** Enter your Worker URL (`https://mirarr-sync.your-subdomain.workers.dev`).
   - **Worker Password:** Enter the `SYNC_PASSWORD` you configured on the Worker.
3. Tap **Save Configuration**. Mirarr will verify both connectivity and your password immediately.
4. *(Optional)* Keep **Auto-sync between devices** enabled so changes sync automatically on app launch and whenever you mark movies/episodes watched or remove them.

Repeat these steps on every device (Android, iOS, Windows, Linux, or Web) using the **same Worker URL and Worker Password**.

---

## How Syncing Between Devices Works

- **Two-Way Sync (`Sync Now` & `Auto-sync`):**
  - Additions, rating/note updates, and deletions made on one device are synced to the Cloudflare D1 database and automatically applied to your other devices.
  - Conflicts are resolved using last-write-wins timestamps, and deletions use tombstones so deleted items do not reappear from other devices.
  - Changes made while offline are queued locally and automatically synced the next time the device is online.
- **Force Upload:** Updates the remote D1 database to match the current device (items deleted locally are marked deleted for other devices). Useful right after restoring a `.db` backup file.
- **Force Download:** Pulls all active items from the Cloudflare D1 database and merges them into the current device without deleting local-only entries.

---

## Security Notes

- Every endpoint on the Worker (including `/status`) requires your `SYNC_PASSWORD` via `Authorization: Bearer <password>`.
- If `SYNC_PASSWORD` is not set on the Worker, the Worker refuses all requests (`500` error) instead of exposing your database.
- Use a strong, unique password for `SYNC_PASSWORD` and keep your Worker URL and password private.
- Always use `https://` for deployed Workers so your password and watch history are encrypted in transit.

---

## Troubleshooting

### "Invalid worker password" / `401 Unauthorized`
- Confirm the password entered in Mirarr matches `SYNC_PASSWORD` on your Cloudflare Worker (check for extra spaces).
- Make sure you added `SYNC_PASSWORD` as a **Secret** (or Environment Variable) on the deployed Worker and redeployed if needed.

### "Worker password (SYNC_PASSWORD) is not configured on the server" (`500`)
- You have not set the `SYNC_PASSWORD` secret on the Worker yet. Run `npx wrangler secret put SYNC_PASSWORD` or add it in the Cloudflare Dashboard under **Settings** > **Variables and Secrets**.

### D1 database error (`D1 database binding "DB" is missing`)
- Check your Worker bindings (or `wrangler.toml`) and verify the D1 binding variable name is exactly `DB`.

### Connection / Reachability errors
- Verify your Worker URL starts with `https://` and has no typos.
- Open your Worker URL in a browser: if deployed properly, an unauthenticated request should return `{"ok":false,"error":"Unauthorized: missing worker password."}` with status `401` (meaning the Worker is online and protecting your data).
