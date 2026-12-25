import { createHash } from "node:crypto";
import { InvalidReport, packReport, readReport, ReportTooLarge } from "../web/report.js";
import { detail, labels, security, tracker, trouble } from "./tracker.mjs";

const maxBytes = 32 << 20;
const maxText = 512 << 10;
const uuid = /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/;
const current = "number IS NOT NULL AND removed=0";
const now = () => Math.floor(Date.now() / 1000);
const headers = { "Cache-Control": "no-store", "X-Content-Type-Options": "nosniff" };
const json = data => Response.json(data, { headers });

/** An answer that explains itself. */
class Problem extends Error {
  constructor(status, detail) {
    super(detail);
    this.status = status;
  }
}

function check(condition, status, detail) {
  if (!condition) throw new Problem(status, detail);
}

const missing = "There is nothing at this address.";
const changed = "The report changed. Read it again first.";

function kind(request) {
  return request.headers.get("Content-Type")?.split(";")[0].trim().toLowerCase();
}

async function readBody(request, limit) {
  const parts = [];
  let used = 0;
  for await (const part of request.body ?? []) {
    check((used += part.length) <= limit, 413, "This is larger than the tracker accepts.");
    parts.push(part);
  }
  return new Blob(parts);
}

export async function readJSON(request) {
  check(kind(request) === "application/json", 415, "Send application/json.");
  try {
    return JSON.parse(await (await readBody(request, 32 << 10)).text());
  } catch (error) {
    if (error instanceof Problem) throw error;
    throw new Problem(400, "This isn't readable JSON.");
  }
}

function digest(bytes) {
  return createHash("sha256").update(bytes).digest("hex");
}

/** Store bytes that expire unless a report soon refers to them. */
async function stage(env, storageID, bytes) {
  const key = crypto.randomUUID();
  await env.DB.prepare("INSERT INTO objects (key,report,purge_after) VALUES(?,?,?)")
    .bind(key, storageID, now() + 3600).run();
  await env.FILES.put(key, bytes);
  return key;
}

async function fetchFile(files, { keys }) {
  const parts = [];
  for (const key of keys) {
    const object = await files.get(key);
    check(object, 503, "The file can't be read right now.");
    parts.push(await object.arrayBuffer());
  }
  return new Blob(parts, { type: "application/octet-stream" });
}

/** Change a report only if nobody else did since it was read. */
async function save(db, row, values) {
  const revision = crypto.randomUUID();
  const names = Object.keys(values);
  const result = await db.prepare(`UPDATE reports SET ${names.map(name => name + "=?,").join("")} revision=?,updated=?
    WHERE storage_id=? AND revision=?`).bind(...Object.values(values), revision, now(), row.storage_id, row.revision).run();
  check(result.meta.changes, 412, changed);
  return revision;
}

const find = (db, id, subject) =>
  db.prepare("SELECT * FROM reports WHERE id=? AND subject=?").bind(id, subject).first();

async function owned(db, id, subject) {
  check(uuid.test(id), 404, missing);
  const row = await find(db, id, subject);
  check(row && row.number !== null, 404, missing);
  check(!row.removed, 410, "This report was removed.");
  return row;
}

async function receive(request) {
  const type = kind(request);
  check(["text/markdown", "application/zip"].includes(type), 415, "Send text/markdown or application/zip.");
  const report = await readReport(await readBody(request, maxBytes), maxBytes);
  check(report.markdown.length <= maxText, 413, "The message is longer than the tracker accepts.");
  check(report.later.reduce((sum, file) => sum + file.size, 0) <= maxBytes, 413, "The files are larger than the tracker accepts.");
  return report;
}

async function submit(request, env, subject, base) {
  const report = await receive(request);
  const id = report.fields.id ?? crypto.randomUUID();
  const bodies = new Map();
  for (const [path, file] of report.files) bodies.set(path, new Uint8Array(await file.arrayBuffer()));
  const files = [
    ...Array.from(bodies, ([path, bytes]) => ({ path, size: bytes.length, sha256: digest(bytes) })),
    ...report.later,
  ].sort((a, b) => a.path < b.path ? -1 : 1);
  const { subject: title } = report.fields;
  const manifest = JSON.stringify({ subject: typeof title === "string" ? title : undefined,
    message: report.message, markdown: report.markdown, files });

  // Try twice, because the same report can arrive twice at once.
  for (let attempt = 0; attempt < 2; attempt++) {
    const row = await find(env.DB, id, subject);
    if (row) {
      check(!row.removed, 410, "The report with this id was removed.");
      check(row.manifest === manifest, 409, "This id was already used for a different report.");
      const progress = JSON.parse(row.progress);
      const arrived = progress.filter(file => !file.keys.length && bodies.has(file.path));
      for (const file of arrived) file.keys = [await stage(env, row.storage_id, bodies.get(file.path))];
      if (arrived.length) await save(env.DB, row, { progress: JSON.stringify(progress) });
      return accepted(base, { ...row, progress: JSON.stringify(progress) });
    }
    const storageID = crypto.randomUUID();
    const progress = [];
    for (const { path } of files)
      progress.push({ path, keys: bodies.has(path) ? [await stage(env, storageID, bodies.get(path))] : [] });
    await env.DB.prepare(`INSERT INTO reports
      (storage_id,id,subject,received,manifest,progress,revision,ready,updated,number)
      SELECT ?,?,?,?,?,?,?,1,?,coalesce(max(number),0)+1 FROM reports WHERE true ON CONFLICT(id,subject) DO NOTHING`)
      .bind(storageID, id, subject, new Date().toISOString(), manifest, JSON.stringify(progress),
        crypto.randomUUID(), now()).run();
    const stored = await find(env.DB, id, subject);
    if (stored?.storage_id === storageID) return accepted(base, stored);
  }
  throw new Problem(503, "Try again.");
}

/** The page is for a browser, which signs in. Only `base` differs for a phone. */
function addresses(base, id) {
  return { report: `${base}/reports/${id}`, page: `${new URL(base).origin}/tracker/${id}` };
}

const waiting = row => JSON.parse(row.progress).filter(file => !file.keys.length).map(file => file.path);

function accepted(base, row) {
  const { report, page } = addresses(base, row.id);
  const paths = waiting(row);
  return json({
    ref: "#" + row.number, report, page,
    uploads: paths.length ? Object.fromEntries(paths.map(path => [path, `${report}/files/${encodeURIComponent(path)}`])) : undefined,
  });
}

async function upload(request, env, row, index) {
  const { size, sha256 } = JSON.parse(row.manifest).files[index];
  const body = new Uint8Array(await (await readBody(request, maxBytes)).arrayBuffer());
  check(body.length === size && digest(body) === sha256, 400, "The file doesn't match the size and sha256 in the report.");
  if (!JSON.parse(row.progress)[index].keys.length) {
    const key = await stage(env, row.storage_id, body);
    // Other files of the same report may arrive at the same time.
    for (let attempt = 0; ; attempt++) {
      const progress = JSON.parse(row.progress);
      progress[index].keys = [key];
      try {
        await save(env.DB, row, { progress: JSON.stringify(progress) });
        break;
      } catch (error) {
        if (!(error instanceof Problem) || attempt === 4) throw error;
        row = await owned(env.DB, row.id, row.subject);
      }
    }
  }
  return new Response(null, { status: 204, headers });
}

/** Name a picture's type from its first bytes, never from what the sender says. */
async function pictureType(blob) {
  const start = Buffer.from(await blob.slice(0, 12).arrayBuffer()).toString("latin1");
  if (start.startsWith("\x89PNG\r\n\x1a\n")) return "image/png";
  if (start.startsWith("\xff\xd8\xff")) return "image/jpeg";
  if (/^GIF8[79]a/.test(start)) return "image/gif";
  if (/^RIFF[^]{4}WEBP$/.test(start)) return "image/webp";
}

/** Send a file to save. With `show`, a picture can appear in the report's page. */
async function download(env, row, path, show = false) {
  const file = JSON.parse(row.progress).find(file => file.path === path);
  check(file?.keys.length, 404, missing);
  const body = await fetchFile(env.FILES, file);
  const type = show && await pictureType(body);
  if (type) return new Response(body, { headers: { ...headers, "Content-Type": type, "Content-Disposition": "inline",
    "Content-Security-Policy": "default-src 'none'; style-src 'unsafe-inline'; sandbox", "Cross-Origin-Resource-Policy": "same-origin" } });
  return new Response(body, { headers: { ...headers,
    "Content-Type": "application/octet-stream", "Content-Security-Policy": "sandbox",
    "Content-Disposition": `attachment; filename*=UTF-8''${encodeURIComponent(path.split("/").at(-1)).replace(/['()*]/g, c => "%" + c.charCodeAt(0).toString(16))}` } });
}

async function bundle(env, row) {
  const files = new Map();
  for (const file of JSON.parse(row.progress)) if (file.keys.length) files.set(file.path, await fetchFile(env.FILES, file));
  const packed = await packReport({ markdown: JSON.parse(row.manifest).markdown, files }, true);
  return new Response(packed, { headers: { ...headers, "Content-Type": "application/zip",
    "Content-Disposition": `attachment; filename="${row.id}.ufb"` } });
}

/** What spec/tracker.md says about a report. */
function describe(base, row, messages) {
  return {
    ...addresses(base, row.id), id: row.id, ref: "#" + row.number,
    subject: JSON.parse(row.manifest).subject,
    received: row.received, status: labels[row.status], needsReply: row.status === "needs_info",
    missing: waiting(row), bundle: addresses(base, row.id).report + "/bundle",
    messages: messages ? JSON.parse(row.requests) : undefined,
  };
}

const words = "coalesce(json_extract(manifest,'$.subject'),'') || ' ' || coalesce(json_extract(manifest,'$.message'),'')";

/** Read up to 50 of someone's reports, newest first, after the one with the id `after` or from the row `from`. */
async function history(db, subject, { after, from, query = "" }) {
  const cursor = from ?? (after ? await owned(db, after, subject) : undefined);
  const { results } = await db.prepare(`SELECT * FROM reports WHERE subject=? AND ${current}
    AND (received,storage_id) ${from ? "<=" : "<"} (?,?)
    AND (?='' OR '#' || number = '#' || ltrim(?,'#') OR instr(lower(${words}), lower(?)))
    ORDER BY received DESC,storage_id DESC LIMIT 51`)
    .bind(subject, cursor?.received ?? "Z", cursor?.storage_id ?? "", query, query, query).all();
  const more = results.length > 50 && results.pop();
  return { rows: results, next: more ? results.at(-1).id : undefined };
}

function pageItem(base, row) {
  const { message, files } = JSON.parse(row.manifest);
  return { ...describe(base, row, true), message, files };
}

/** What the pages show beside a report. `row` is the open one, if any. */
async function listing(request, db, subject, base, row) {
  const { searchParams } = new URL(request.url);
  const query = (searchParams.get("q") ?? "").trim().slice(0, 200);
  const after = searchParams.get("after") ?? undefined;
  let from;
  let { rows, next } = await history(db, subject, { after, query });
  // Someone can follow a link to a report that is too old for the first page.
  if (row && !query && !rows.some(({ id }) => id === row.id) && row.status !== "needs_info")
    ({ rows, next } = await history(db, subject, { from: from = row }));
  const part = Boolean(after || from);
  const { results: waiting } = part || query ? { results: [] } : await db.prepare(`SELECT * FROM reports
    WHERE subject=? AND ${current} AND status='needs_info' ORDER BY received DESC,storage_id DESC LIMIT 50`).bind(subject).all();
  const link = (after, q = query) => {
    const text = String(new URLSearchParams({ ...after && { after }, ...q && { q } }));
    return text && "?" + text;
  };
  const items = list => list.map(row => pageItem(base, row));
  return { reports: items(rows), waiting: items(waiting), query, part, next: next && link(next),
    here: link(from ? undefined : after), zone: request.cf?.timezone };
}

/** Add to the conversation. Repeating a message is safe. */
async function say(db, row, message, status) {
  const messages = JSON.parse(row.requests);
  const repeated = messages.find(({ id }) => id === message.id);
  if (repeated) {
    check(repeated.text === message.text && repeated.from === message.from, 409, "This id was already used for a different message.");
    return { revision: row.revision, status: row.status };
  }
  check(message.text.trim() && message.text.length <= 16 << 10, 400, "Write a message of up to 16,384 characters.");
  check(messages.length < 200, 409, "This conversation is full.");
  messages.push({ id: message.id, time: new Date().toISOString(), from: message.from, text: message.text });
  return { revision: await save(db, row, { requests: JSON.stringify(messages), status }), status };
}

// An answer puts the report back in the queue, whatever its status was.
const reply = (db, row, id, text) => say(db, row, { id, from: "reporter", text }, "received");

async function answer(request, db, row) {
  check(kind(request) === "text/markdown", 415, "Reply with text. Send files as a new report.");
  const report = await receive(request);
  check(!report.later.length, 400, "Reply with text. Send files as a new report.");
  await reply(db, row, report.fields.id ?? crypto.randomUUID(), report.message);
  return new Response(null, { status: 204, headers });
}

async function answerForm(request, db, row) {
  check(request.headers.get("Origin") === new URL(request.url).origin, 403, "Reply from the report's own page.");
  const form = new URLSearchParams(await (await readBody(request, 64 << 10)).text());
  check(uuid.test(form.get("id")), 400, "Reply from the report's own page.");
  await reply(db, row, form.get("id"), form.get("text") ?? "");
  return new Response(null, { status: 303, headers: { ...headers, Location: `/tracker/${row.id}#reply` } });
}

async function remove(db, row) {
  // The files expire soon after nothing refers to them.
  await save(db, row, { removed: 1, manifest: "{}", progress: "[]", requests: "[]" });
  return new Response(null, { status: 204, headers });
}

/** The site description. A phone reaches the same things under a `base` of its own. */
export function site(origin, base) {
  return {
    // `audience` is the old name. iPhone builds and apps from before 2026-12-24 still read it.
    name: "Private feedback", visibility: "private", audience: "private", privacy: origin + "/security",
    send: { url: base + "/feedback", accepts: ["text/markdown", "application/zip"], maxBytes, later: true },
    tracker: { page: origin + "/tracker", reports: base + "/reports" },
  };
}

async function userRoute(request, env, subject, prefix) {
  const { DB: db } = env;
  const { origin, pathname } = new URL(request.url);
  const { method } = request;
  const base = origin + prefix;
  // Another site must not use this person's sign-in to change anything.
  const from = request.headers.get("Origin");
  check(method === "GET" || from === null || from === origin, 403, "Another site can't do this.");
  if (method === "GET") {
    if (pathname === "/.well-known/ufb.json") return json(site(origin, base));
    if (pathname === "/security") return security();
    if (pathname === "/" || pathname === "/tracker") {
      const list = await listing(request, db, subject, base);
      return tracker({ ...list, open: list.waiting[0] ?? list.reports[0] });
    }
    if (pathname === "/reports") {
      const { rows, next } = await history(db, subject, { after: new URL(request.url).searchParams.get("after") });
      return json({ reports: rows.map(row => describe(base, row, false)), next: next && `${base}/reports?after=${next}` });
    }
  }
  if (pathname === "/feedback" && method === "POST") return submit(request, env, subject, base);

  const [, folder, id, part, name] = /^\/(tracker|reports)\/([^/]+)(?:\/([a-z]+)(?:\/([^/]+))?)?$/.exec(pathname) ?? [];
  check(folder, 404, missing);
  const row = await owned(db, id, subject);
  const route = [method, folder, part].filter(Boolean).join(" ");
  if (route === "GET tracker") return detail(pageItem(base, row), await listing(request, db, subject, base, row));
  if (route === "POST tracker reply") return answerForm(request, db, row);
  if (route === "GET reports") return json(describe(base, row, true));
  if (route === "POST reports") return answer(request, db, row);
  if (route === "DELETE reports") return remove(db, row);
  if (route === "GET reports bundle") return bundle(env, row);
  if (part === "files" && folder === "reports" && name) {
    const path = decodePath(name);
    if (method === "GET") return download(env, row, path, new URL(request.url).searchParams.has("show"));
    const index = JSON.parse(row.manifest).files.findIndex(file => file.path === path);
    check(index >= 0, 404, missing);
    if (method === "PUT") return upload(request, env, row, index);
  }
  throw new Problem(404, missing);
}

function decodePath(name) {
  try {
    return decodeURIComponent(name);
  } catch {
    throw new Problem(404, missing);
  }
}

async function queue(request, db, pending) {
  const { searchParams } = new URL(request.url);
  const wait = pending ? Number(searchParams.get("wait")) || 0 : 0;
  const deadline = Date.now() + 1000 * Math.min(20, Math.max(0, wait));
  const after = searchParams.get("after");
  const cursor = after === null ? undefined :
    await db.prepare("SELECT received,storage_id FROM reports WHERE revision=?").bind(after).first();
  check(after === null || cursor, 412, "The list changed. Start again.");
  const query = db.prepare(`SELECT id,number,subject AS reporter,revision,status,received,progress FROM reports
    WHERE ${current} ${pending ? "AND status='received'" : ""} AND (received,storage_id) > (?,?)
    ORDER BY received,storage_id LIMIT 51`).bind(cursor?.received ?? "", cursor?.storage_id ?? "");
  for (let i = 0; ; i++) {
    const { results } = await query.all();
    const left = deadline - Date.now();
    if (results.length || left <= 0 || i === 10) {
      const more = results.length > 50 && results.pop();
      return json({
        items: results.map(({ number, progress, ...item }) => ({ ...item, ref: "#" + number, missing: waiting({ progress }).length })),
        next: more ? results.at(-1).revision : undefined,
      });
    }
    await new Promise(resolve => setTimeout(resolve, Math.min(2000, left)));
  }
}

async function syncRoute(request, env) {
  const { DB: db } = env;
  const { pathname } = new URL(request.url);
  const { method } = request;
  if (method === "GET" && ["/sync/pending", "/sync/reports"].includes(pathname))
    return queue(request, db, pathname === "/sync/pending");
  const [, id, part, name] = /^\/sync\/reports\/([^/]+)(?:\/([a-z]+)(?:\/([^/]+))?)?$/.exec(pathname) ?? [];
  check(id, 404, missing);
  // An ID is unique only for its reporter, so a revision names the exact report.
  const revision = /^"([a-f0-9-]{36})"$/.exec(request.headers.get("If-Match"))?.[1];
  const row = revision && await db.prepare(`SELECT * FROM reports WHERE id=? AND revision=? AND ${current}`)
    .bind(id, revision).first();
  check(row, 412, changed);
  const route = [method, part].filter(Boolean).join(" ");
  if (route === "GET") {
    const { markdown, files } = JSON.parse(row.manifest);
    const absent = waiting(row);
    return json({
      id, ref: "#" + row.number, reporter: row.subject, received: row.received, status: row.status, revision, markdown,
      files: files.map(file => ({ ...file, missing: absent.includes(file.path) })), messages: JSON.parse(row.requests),
    });
  }
  if (route === "GET files" && name) return download(env, row, decodePath(name));
  if (route === "POST messages") {
    const { text } = await readJSON(request) ?? {};
    check(typeof text === "string", 400, "Send a text.");
    return json(await say(db, row, { id: crypto.randomUUID(), from: "team", text }, "needs_info"));
  }
  if (route === "POST status") {
    const { status } = await readJSON(request) ?? {};
    check(Object.hasOwn(labels, status), 400, "Use " + Object.keys(labels).join(", ") + ".");
    return json({ revision: await save(db, row, { status }), status });
  }
  throw new Problem(404, missing);
}

/** Use only identities verified at the Worker boundary. */
export async function handle(request, env, identity) {
  try {
    const sync = new URL(request.url).pathname.startsWith("/sync/");
    if (identity?.kind === "sync") {
      check(sync, 404, missing);
      return await syncRoute(request, env);
    }
    check(identity?.kind === "user" && typeof identity.subject === "string" && identity.subject, 403, "Sign in first.");
    check(!sync, 404, missing);
    return await userRoute(request, env, identity.subject, identity.prefix ?? "");
  } catch (error) {
    const status = error instanceof InvalidReport ? 400 : error instanceof ReportTooLarge ? 413 : error.status;
    if (!status) throw error;
    // Someone is looking at this in a browser.
    if (identity?.kind === "user" && /^\/($|tracker)/.test(new URL(request.url).pathname)) return trouble(status, error.message);
    return Response.json({ status, detail: error.message },
      { status, headers: { ...headers, "Content-Type": "application/problem+json" } });
  }
}

/** Delete files that no report refers to. Reports never expire. */
export async function cleanup({ DB, FILES }) {
  const { results } = await DB.prepare("SELECT key FROM objects WHERE purge_after <= ? LIMIT 80").bind(now()).all();
  if (!results.length) return;
  const keys = results.map(row => row.key);
  await FILES.delete(keys);
  await DB.prepare(`DELETE FROM objects WHERE key IN (${keys.map(() => "?").join(",")})`).bind(...keys).run();
}
