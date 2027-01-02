// What the board app calls. Every call carries the owner key, which the app made and keeps in
// iCloud Keychain. The first key that turns the copy on owns this server; no other is accepted.

const json = (body, status = 200) => Response.json(body, { status, headers: { "Cache-Control": "no-store" } });
const fail = (status, error) => json({ error }, status);

export async function sha256(text) {
  const bytes = new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text)));
  return Array.from(bytes, (b) => b.toString(16).padStart(2, "0")).join("");
}

export async function readMeta(db) {
  const { results } = await db.prepare("SELECT key, value FROM meta").all();
  return Object.fromEntries(results.map((row) => [row.key, row.value]));
}

export const setMeta = (db, key, value) =>
  db.prepare("INSERT INTO meta (key, value) VALUES (?, ?) ON CONFLICT (key) DO UPDATE SET value = excluded.value").bind(key, String(value));

/** Claude's sign-ins. There is one person, so one user id. */
export const USER = "owner";

async function grants(oauth) {
  const all = [];
  let cursor;
  do {
    const page = await oauth.listUserGrants(USER, { cursor });
    all.push(...page.items);
    cursor = page.cursor;
  } while (cursor);
  return all;
}

async function revokeAll(oauth) {
  for (const grant of await grants(oauth)) await oauth.revokeGrant(grant.id, USER);
}

async function state(env, meta) {
  return {
    on: meta.on === "1",
    epoch: meta.epoch ?? null,
    rev: Number(meta.rev ?? 0),
    excluded: JSON.parse(meta.excluded ?? "[]"),
    connections: (await grants(env.OAUTH_PROVIDER)).length,
    last_read: meta.last_read ? Number(meta.last_read) : null,
    as_of: meta.as_of ? Number(meta.as_of) : null,
    mcp_url: `${env.PUBLIC_URL}/mcp`,
  };
}

const TYPES = ["board", "card", "arrow", "info"];
const isText = (value) => typeof value === "string";

function checkPush(body) {
  const { put = [], del = [], device } = body;
  if (!isText(device) || !device || !Array.isArray(put) || !Array.isArray(del) || put.length + del.length > 1000) return false;
  return put.every((r) => isText(r?.id) && TYPES.includes(r.type) && Number.isSafeInteger(r.updated) && r.data && typeof r.data === "object")
    && del.every((r) => isText(r?.id) && Number.isSafeInteger(r.updated));
}

// A device that was off for long may hold old boards. What it sends counts only if it isn't older
// than what is here, or if this same device sent that (an undo brings back an older time).
const PUT = `INSERT INTO records (id, type, parent, updated, device, deleted, data, extra, body, search)
  SELECT value->>'id', value->>'type', value->>'parent', value->>'updated', ?2, 0, value->'data', value->'extra',
         coalesce(value->>'body', ''), coalesce(value->>'search', '')
  FROM json_each(?1) WHERE true
  ON CONFLICT (id) DO UPDATE SET type = excluded.type, parent = excluded.parent, updated = excluded.updated, device = excluded.device,
    deleted = 0, data = excluded.data, extra = excluded.extra, body = excluded.body, search = excluded.search
  WHERE excluded.device = records.device OR excluded.updated > records.updated
    OR (excluded.updated = records.updated AND records.deleted = 0)`;
const DELETE = `UPDATE records SET deleted = 1, device = ?2, data = '{}', extra = NULL, body = '', search = '', parent = NULL
  WHERE deleted = 0 AND id IN (SELECT value->>'id' FROM json_each(?1))
    AND (device = ?2 OR updated <= (SELECT value->>'updated' FROM json_each(?1) WHERE value->>'id' = records.id))`;

const MAX_BODY = 4_000_000;

export async function handleApp(request, env, action) {
  if (request.method !== "POST") return fail(405, "POST only.");
  const key = /^Bearer ([0-9a-f]{64})$/.exec(request.headers.get("Authorization") ?? "")?.[1];
  if (!key) return fail(401, "The key is missing.");
  const db = env.DB;
  const owner = await sha256(key);
  let meta = await readMeta(db);
  if (meta.owner === undefined) {
    if (action === "state") return json({ on: false });
    if (action !== "on") return fail(401, "The copy is not on.");
    await db.prepare("INSERT OR IGNORE INTO meta (key, value) VALUES ('owner', ?)").bind(owner).run();
    meta = await readMeta(db);
  }
  // Hashes are compared, so how long it takes says nothing about the key.
  if (meta.owner !== owner) return fail(403, "This server belongs to another key.");

  const text = await request.text();
  if (text.length > MAX_BODY) return fail(413, "Too large.");
  let body;
  try { body = text ? JSON.parse(text) : {}; } catch { return fail(400, "Not JSON."); }

  switch (action) {
    case "state":
      return json(await state(env, meta));
    case "on":
      if (meta.on !== "1") {
        await db.batch([
          db.prepare("DELETE FROM records"),
          db.prepare("DELETE FROM meta WHERE key IN ('as_of', 'last_read')"),
          setMeta(db, "epoch", crypto.randomUUID()),
          setMeta(db, "on", 1),
        ]);
      }
      return json(await state(env, await readMeta(db)));
    case "off":
      // First the text, then the sign-ins: if the second fails, nothing is left to read.
      await db.batch([
        setMeta(db, "on", 0),
        db.prepare("DELETE FROM records"),
        db.prepare("DELETE FROM pairing"),
        db.prepare("DELETE FROM meta WHERE key IN ('as_of', 'last_read')"),
      ]);
      await revokeAll(env.OAUTH_PROVIDER);
      return json(await state(env, await readMeta(db)));
  }
  if (meta.on !== "1") return fail(410, "The copy is off.");

  switch (action) {
    case "scope": {
      if (!Array.isArray(body.excluded) || !body.excluded.every(isText)) return fail(400, "`excluded` is a list of ids.");
      // What was left out until now may come back from any device.
      await db.batch([
        setMeta(db, "excluded", JSON.stringify(body.excluded)),
        setMeta(db, "rev", Number(meta.rev ?? 0) + 1),
        db.prepare("DELETE FROM records WHERE deleted = 1"),
      ]);
      return json(await state(env, await readMeta(db)));
    }
    case "push": {
      if (body.epoch !== meta.epoch || body.rev !== Number(meta.rev ?? 0)) return fail(409, "The settings changed. Read the state again.");
      if (!checkPush(body)) return fail(400, "Bad records.");
      const work = [];
      if (body.put?.length) work.push(db.prepare(PUT).bind(JSON.stringify(body.put), body.device));
      if (body.del?.length) work.push(db.prepare(DELETE).bind(JSON.stringify(body.del), body.device));
      if (body.complete) work.push(setMeta(db, "as_of", Date.now()));
      if (work.length) await db.batch(work);
      return json({ ok: true });
    }
    case "pair": {
      const code = String(crypto.getRandomValues(new Uint32Array(2)).reduce((n, v) => (n * 4294967296n + BigInt(v)), 0n) % 100_000_000n).padStart(8, "0");
      const expires = Date.now() + 10 * 60_000;
      await db.prepare("INSERT OR REPLACE INTO pairing (id, hash, expires, tries) VALUES (1, ?, ?, 0)").bind(await sha256(code), expires).run();
      return json({ code, expires });
    }
    case "disconnect":
      await revokeAll(env.OAUTH_PROVIDER);
      return json(await state(env, meta));
    default:
      return fail(404, "No such call.");
  }
}

/** Uses up the code the app shows. Five wrong tries end it. */
export async function redeem(db, typed) {
  const code = typed.replace(/\D/g, "");
  const row = await db.prepare("UPDATE pairing SET tries = tries + 1 WHERE expires > ? AND tries < 5 RETURNING hash").bind(Date.now()).first();
  if (!row) return "none";
  if (row.hash !== await sha256(code)) return "wrong";
  const used = await db.prepare("DELETE FROM pairing WHERE hash = ? RETURNING id").bind(row.hash).first();
  return used ? "ok" : "none";
}
