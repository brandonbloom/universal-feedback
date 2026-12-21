import { createHash } from "node:crypto";

const version = "2026.12.20";
const chunkBytes = 1 << 20;
const maxBytes = 32 * chunkBytes;
const uuid = /^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i;
const now = () => Math.floor(Date.now() / 1000);
const headers = { "Cache-Control": "no-store", "X-Content-Type-Options": "nosniff" };
const json = data => Response.json(data, { headers });
const status = code => new Response(null, { status: code, headers });

function requireValue(condition, code = 422) {
  if (!condition) throw status(code);
}

function identifier(value) {
  requireValue(typeof value === "string" && uuid.test(value) && /[^0-]/.test(value));
  return value.toLowerCase();
}

async function readBody(request, limit, type) {
  requireValue(request.headers.get("Content-Type")?.split(";")[0].trim().toLowerCase() === type, 415);
  const length = request.headers.get("Content-Length");
  requireValue(length === null || Number(length) <= limit, 413);
  const bytes = new Uint8Array(limit);
  let used = 0;
  if (request.body) {
    for await (const piece of request.body) {
      requireValue(piece.length <= limit - used, 413);
      bytes.set(piece, used);
      used += piece.length;
    }
  }
  return bytes.subarray(0, used);
}

function parse(bytes) {
  let raw, m;
  try {
    raw = new TextDecoder("utf-8", { fatal: true }).decode(bytes);
    m = JSON.parse(raw);
  } catch {
    throw status(422);
  }

  // Count actual key tokens, including escaped duplicates that JSON.parse
  // would silently collapse. Values in this schema are never nested objects
  // except for the individual artifact records.
  let keys = 0;
  for (const token of raw.matchAll(/"(?:[^"\\]|\\.)*"\s*(:)?/g)) if (token[1]) keys++;
  function record(obj, fields) {
    requireValue(obj && typeof obj === "object" && !Array.isArray(obj));
    keys -= Object.keys(obj).length;
    requireValue(Object.keys(obj).every(key => fields.includes(key)));
    return Object.fromEntries(fields.filter(k => Object.hasOwn(obj, k)).map(k => [k, obj[k]]));
  }
  function text(value, limit) {
    requireValue(typeof value === "string" && value.trim() && !/[\ud800-\udfff]/u.test(value) &&
      [...value].length <= limit);
  }
  m = record(m, ["ufb", "id", "message", "title", "titleSource", "reportingApp", "reportingAppVersion",
    "app", "component", "traceId", "artifacts"]);
  requireValue(m.ufb === version);
  m.id = identifier(m.id);
  if (m.artifacts === undefined) m.artifacts = [];
  requireValue(Array.isArray(m.artifacts) && m.artifacts.length <= 16);
  if (!m.artifacts.length || m.message !== undefined) text(m.message, 16384);
  for (const field of ["title", "reportingApp", "reportingAppVersion"]) {
    if (m[field] !== undefined) {
      text(m[field], 120);
      requireValue(!/[\r\n]/.test(m[field]));
    }
  }
  requireValue(!!m.reportingApp === !!m.reportingAppVersion);
  if (m.titleSource !== undefined) requireValue(m.title && m.titleSource === "generated");
  if (m.traceId !== undefined) requireValue(typeof m.traceId === "string" && /^[a-f0-9]{32}$/.test(m.traceId));
  for (const field of ["app", "component"]) if (m[field] !== undefined) text(m[field], 128);

  let remaining = maxBytes;
  const seen = new Set();
  m.artifacts = m.artifacts.map(item => {
    const a = record(item, ["id", "name", "mediaType", "size", "sha256", "profile", "source"]);
    a.id = identifier(a.id);
    requireValue(!seen.has(a.id));
    seen.add(a.id);
    if (a.profile === undefined) a.profile = "file";
    text(a.name, 128);
    text(a.profile, 128);
    if (a.source !== undefined) text(a.source, 128);
    text(a.mediaType, 128);
    requireValue(/^[a-z0-9.+-]+\/[a-z0-9.+-]+$/.test(a.mediaType));
    requireValue(Number.isSafeInteger(a.size) && a.size > 0 && a.size <= remaining);
    remaining -= a.size;
    requireValue(typeof a.sha256 === "string" && /^[a-f0-9]{64}$/.test(a.sha256));
    return a;
  });
  requireValue(keys === 0);
  return m;
}

async function submit(request, db, subject) {
  const m = parse(await readBody(request, 128 << 10, "application/json"));
  const manifest = JSON.stringify(m);
  const progress = m.artifacts.map(({ id }) => ({ id, offset: 0, complete: false, keys: [] }));
  const received = new Date().toISOString();
  const result = await db.prepare(`INSERT INTO reports
    (storage_id,id,subject,received,manifest,progress,revision,ready,updated) VALUES(?,?,?,?,?,?,?,?,?)
    ON CONFLICT(id,subject) DO NOTHING`)
    .bind(crypto.randomUUID(), m.id, subject, received, manifest, JSON.stringify(progress), crypto.randomUUID(),
      progress.length ? 0 : 1, now()).run();
  if (result.meta.changes) return json({ id: m.id, received });
  const existing = await db.prepare("SELECT received,manifest FROM reports WHERE id=? AND subject=?")
    .bind(m.id, subject).first();
  requireValue(existing?.manifest === manifest, 409);
  return json({ id: m.id, received: existing.received });
}

async function piece(files, key) {
  const object = await files.get(key);
  requireValue(object, 503);
  return new Uint8Array(await object.arrayBuffer());
}

function transfer({ id, offset, complete }) {
  return { id, offset, complete };
}

async function upload(request, env, row, progress, state, artifact) {
  const offset = new URL(request.url).searchParams.get("offset");
  requireValue(offset !== null && /^\d+$/.test(offset));
  requireValue(Number(offset) === state.offset && !state.complete, 409);
  const data = await readBody(request, chunkBytes, "application/octet-stream");
  const end = state.offset + data.length;
  requireValue(data.length && end <= artifact.size, 409);

  // Coalesce short PUTs into 1 MiB blocks. This bounds R2 reads on verification
  // and download even if the sender chooses a very small upload chunk size.
  const blocks = [];
  const tail = state.offset % chunkBytes;
  if (tail) {
    const previous = await piece(env.FILES, state.keys.pop());
    const joined = new Uint8Array(tail + data.length);
    joined.set(previous);
    joined.set(data, tail);
    blocks.push(joined.subarray(0, chunkBytes));
    if (joined.length > chunkBytes) blocks.push(joined.subarray(chunkBytes));
  } else blocks.push(data);

  state.offset = end;
  state.complete = end === artifact.size;
  if (state.complete) {
    const hash = createHash("sha256");
    for (const key of state.keys) hash.update(await piece(env.FILES, key));
    for (const block of blocks) hash.update(block);
    if (hash.digest("hex") !== artifact.sha256) {
      Object.assign(state, { keys: [], offset: 0, complete: false });
      await save(env.DB, row, progress);
      return status(422);
    }
  }

  for (const block of blocks) {
    const key = crypto.randomUUID();
    await env.DB.prepare("INSERT INTO objects (key,report,purge_after) VALUES(?,?,?)")
      .bind(key, row.storage_id, now() + 3600).run();
    await env.FILES.put(key, block);
    state.keys.push(key);
  }
  await save(env.DB, row, progress);
  return json(transfer(state));
}

async function save(db, row, progress) {
  const result = await db.prepare(`UPDATE reports SET revision=?, progress=?, ready=?, updated=?
    WHERE storage_id=? AND revision=?`).bind(crypto.randomUUID(), JSON.stringify(progress),
      progress.every(x => x.complete) ? 1 : 0, now(), row.storage_id, row.revision).run();
  requireValue(result.meta.changes > 0, 409);
}

function download(files, state) {
  requireValue(state.complete, 409);
  let index = 0;
  const stream = new ReadableStream({
    async pull(controller) {
      controller.enqueue(await piece(files, state.keys[index++]));
      if (index === state.keys.length) controller.close();
    },
  });
  return new Response(stream, { headers: { ...headers, "Content-Type": "application/octet-stream" } });
}

async function pending(db, wait) {
  const deadline = Date.now() + 1000 * Math.min(20, Math.max(0, Number(wait) || 0));
  const query = db.prepare(`SELECT id,subject,revision FROM reports
    WHERE ready=1 AND acknowledged IS NULL ORDER BY received, id LIMIT 50`);
  for (let i = 0; ; i++) {
    const { results } = await query.all();
    const left = deadline - Date.now();
    if (results.length || left <= 0 || i === 10) return json({ items: results });
    await new Promise(resolve => setTimeout(resolve, Math.min(2000, left)));
  }
}

async function route(request, env, identity) {
  const { pathname, searchParams } = new URL(request.url);
  const { method } = request;
  const sync = identity?.kind === "sync";
  if (sync) {
    if (pathname === "/sync/pending" && method === "GET") {
      return pending(env.DB, searchParams.get("wait"));
    }
  } else {
    requireValue(identity?.kind === "user" && typeof identity.subject === "string" && identity.subject, 403);
    if (pathname === "/ufb" && method === "GET") {
      return json({ ufb: version, maxBytes, chunkBytes, features: ["offset-upload"] });
    }
    if (pathname === "/ufb/submissions" && method === "POST") {
      return submit(request, env.DB, identity.subject);
    }
  }

  const match = /^\/(ufb|sync)\/submissions\/([^/]+)(?:\/(ack|artifacts\/([^/]+)))?$/.exec(pathname);
  requireValue(match && match[1] === (sync ? "sync" : "ufb"), 404);
  const id = identifier(match[2]);
  // A client-chosen ID is unique only within its reporter. Bind sync reads
  // and acknowledgements to the exact revision advertised in the pending list.
  const revision = /^"([a-f0-9-]{36})"$/.exec(request.headers.get("If-Match"))?.[1];
  if (sync) requireValue(revision, 412);
  const row = sync
    ? await env.DB.prepare("SELECT * FROM reports WHERE id=? AND revision=? AND ready=1")
      .bind(id, revision).first()
    : await env.DB.prepare("SELECT * FROM reports WHERE id=? AND subject=?").bind(id, identity.subject).first();
  requireValue(row, sync ? 412 : 404);
  if (match[3] === "ack" && sync && method === "POST") {
    await env.DB.prepare("UPDATE reports SET acknowledged=? WHERE storage_id=? AND acknowledged IS NULL AND revision=?")
      .bind(now(), row.storage_id, row.revision).run();
    return status(204);
  }

  const manifest = JSON.parse(row.manifest);
  const progress = JSON.parse(row.progress);
  if (!match[3] && method === "GET") {
    return json({ id, received: row.received, manifest, transfers: progress.map(transfer), notes: [] });
  }
  if (match[4]) {
    const part = identifier(match[4]);
    const index = progress.findIndex(x => x.id === part);
    requireValue(index >= 0, 404);
    if (method === "GET") return download(env.FILES, progress[index]);
    if (!sync && method === "PUT") {
      return upload(request, env, row, progress, progress[index], manifest.artifacts[index]);
    }
  }
  return status(404);
}

/** Use only identities verified at the Worker boundary. */
export async function handle(request, env, identity) {
  try {
    return await route(request, env, identity);
  } catch (error) {
    if (error instanceof Response) return error;
    throw error;
  }
}

/** Expire acknowledged reports and stalled uploads, preserving undelivered reports. */
export async function cleanup({ DB, FILES }) {
  const timestamp = now();
  await DB.prepare(`DELETE FROM reports WHERE storage_id IN (
    SELECT storage_id FROM reports WHERE acknowledged <= ? OR (ready=0 AND updated <= ?) LIMIT 50
  )`).bind(timestamp - 86400, timestamp - 7 * 86400).run();
  const { results } = await DB.prepare("SELECT key FROM objects WHERE purge_after <= ? LIMIT 80")
    .bind(timestamp).all();
  if (!results.length) return;
  const keys = results.map(row => row.key);
  await FILES.delete(keys);
  await DB.prepare(`DELETE FROM objects WHERE key IN (${keys.map(() => "?").join(",")})`)
    .bind(...keys).run();
}
