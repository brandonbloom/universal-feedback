import { createHash } from "node:crypto";
import { InvalidReport, packReport, parseMarkdown, readReport, ReportTooLarge, writeReport } from "../web/report.js";
import { codeOf, readCode } from "./code.mjs";
import { detail, labels, security, tracker, trouble } from "./tracker.mjs";

const maxBytes = 32 << 20;
const maxText = 512 << 10;
const uuid = /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/;
export const current = "number IS NOT NULL AND removed=0";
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
// D1 stores at most 2 MB in a row.
const maxRow = 19e5;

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
  const text = { manifest: row.manifest, progress: row.progress, requests: row.requests, ...values };
  check(Buffer.byteLength(text.manifest + text.progress + text.requests) <= maxRow, 409, "This conversation is full.");
  const result = await db.prepare(`UPDATE reports SET ${names.map(name => name + "=?,").join("")} revision=?,updated=?
    WHERE storage_id=? AND revision=?`).bind(...Object.values(values), revision, now(), row.storage_id, row.revision).run();
  check(result.meta.changes, 412, changed);
  return revision;
}

/** Make a change that doesn't depend on what else happened to the report meanwhile. */
async function insist(db, row, change) {
  for (let attempt = 0; ; attempt++) {
    try {
      return await change(row);
    } catch (error) {
      if (error.status !== 412 || attempt === 4) throw error;
      row = await owned(db, row.id, row.subject);
    }
  }
}

const find = (db, id, subject) =>
  db.prepare("SELECT * FROM reports WHERE id=? AND subject=?").bind(id, subject).first();

/** What a report is to its reporter. Older reports keep the number they had when everyone shared one count. */
export const ownNumber = "coalesce(own_number,number)";
export const ownRef = row => "#" + (row.own_number ?? row.number);

/**
 * Find a report by its code, whoever sent it, or by the reporter's own number for it.
 * The caller decides who may see it.
 */
export async function lookup(db, name, subject) {
  if (/^#?[1-9]\d{0,6}$/.test(name))
    return db.prepare(`SELECT * FROM reports WHERE subject=? AND ${ownNumber}=?`).bind(subject, Number(name.replace("#", ""))).first();
  const start = readCode(name);
  return start ? db.prepare("SELECT * FROM reports WHERE storage_id>=? AND storage_id<?").bind(start, start + "~").first() : null;
}

/** Pages use a report's code. Apps use its ID, as do links from before there were codes. */
async function owned(db, id, subject) {
  const row = uuid.test(id) ? await find(db, id, subject) : await lookup(db, id, subject);
  check(row?.subject === subject, 404, missing);
  check(row && row.number !== null, 404, missing);
  check(!row.removed, 410, "This report was removed.");
  return row;
}

/**
 * The team reaches other people's reports by code, because an ID is unique only for its reporter.
 * Only pages and downloads use this. Everything that changes a report needs `owned`.
 */
async function readable(db, id, { subject, team }) {
  const row = team && !uuid.test(id) && await lookup(db, id, subject);
  return row && row.number !== null && !row.removed ? row : owned(db, id, subject);
}

async function receive(request) {
  const type = kind(request);
  check(["text/markdown", "application/zip"].includes(type), 415, "Send text/markdown or application/zip.");
  const report = await readReport(await readBody(request, maxBytes), maxBytes);
  check(report.markdown.length <= maxText, 413, "The message is longer than the tracker accepts.");
  check(report.later.reduce((sum, file) => sum + file.size, 0) <= maxBytes, 413, "The files are larger than the tracker accepts.");
  return report;
}

/** List the files of a report, with the bytes of those that came with it. */
async function unpack(report) {
  const bodies = new Map();
  for (const [path, file] of report.files) bodies.set(path, new Uint8Array(await file.arrayBuffer()));
  const files = [
    ...Array.from(bodies, ([path, bytes]) => ({ path, size: bytes.length, sha256: digest(bytes) })),
    ...report.later,
  ].sort((a, b) => a.path < b.path ? -1 : 1);
  return { bodies, files };
}

/** Store files that came with a repeated report and were still missing. Says if there were any. */
async function complete(env, row, stored, bodies) {
  const arrived = stored.filter(file => !file.keys.length && bodies.has(file.path));
  for (const file of arrived) file.keys = [await stage(env, row.storage_id, bodies.get(file.path))];
  return arrived.length > 0;
}

/**
 * Where a report's files are. Those of a reply have its ID as `reply`. They share
 * the report's `progress`, so that the database keeps and expires them with it.
 */
const stored = (progress, reply) => progress.filter(file => file.reply === reply);

async function submit(request, env, subject, base) {
  const report = await receive(request);
  const id = report.fields.id ?? crypto.randomUUID();
  const { bodies, files } = await unpack(report);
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
      if (await complete(env, row, stored(progress), bodies)) await save(env.DB, row, { progress: JSON.stringify(progress) });
      return accepted(base, { ...row, progress: JSON.stringify(progress) });
    }
    const storageID = crypto.randomUUID();
    const progress = [];
    for (const { path } of files)
      progress.push({ path, keys: bodies.has(path) ? [await stage(env, storageID, bodies.get(path))] : [] });
    await env.DB.prepare(`INSERT INTO reports
      (storage_id,id,subject,received,manifest,progress,revision,ready,updated,number,own_number)
      SELECT ?,?,?,?,?,?,?,1,?,coalesce(max(number),0)+1,coalesce(max(${ownNumber}) FILTER (WHERE subject=?),0)+1
      FROM reports WHERE true ON CONFLICT(id,subject) DO NOTHING`)
      .bind(storageID, id, subject, new Date().toISOString(), manifest, JSON.stringify(progress),
        crypto.randomUUID(), now(), subject).run();
    const saved = await find(env.DB, id, subject);
    if (saved?.storage_id === storageID) return accepted(base, saved);
  }
  throw new Problem(503, "Try again.");
}

/** The page is for a browser, which signs in. Only `base` differs for a phone. */
function addresses(base, { id, storage_id }) {
  return { report: `${base}/reports/${id}`, page: `${new URL(base).origin}/tracker/${codeOf(storage_id)}` };
}

export const waiting = (row, reply) => stored(JSON.parse(row.progress), reply).filter(file => !file.keys.length).map(file => file.path);

/** Say where to send files that are still missing. */
function uploads(address, paths) {
  return paths.length ? Object.fromEntries(paths.map(path => [path, `${address}/files/${encodeURIComponent(path)}`])) : undefined;
}

function accepted(base, row) {
  const { report, page } = addresses(base, row);
  return json({ ref: ownRef(row), report, page, uploads: uploads(report, waiting(row)) });
}

/** Find a reply that has files of its own, or the original report. Both have `markdown` and `files`. */
function part(row, reply) {
  if (!reply) return JSON.parse(row.manifest);
  const message = JSON.parse(row.requests).find(({ id }) => id === reply);
  check(message?.files, 404, missing);
  return message;
}

async function upload(request, env, row, reply, path) {
  const file = part(row, reply).files.find(file => file.path === path);
  check(file, 404, missing);
  const body = new Uint8Array(await (await readBody(request, maxBytes)).arrayBuffer());
  check(body.length === file.size && digest(body) === file.sha256, 400, "The file doesn't match the size and sha256 in the report.");
  let key;
  // Other files of the same report may arrive at the same time.
  await insist(env.DB, row, async row => {
    const progress = JSON.parse(row.progress);
    const slot = stored(progress, reply).find(file => file.path === path);
    if (slot.keys.length) return;
    slot.keys = [key ??= await stage(env, row.storage_id, body)];
    await save(env.DB, row, { progress: JSON.stringify(progress) });
  });
  return new Response(null, { status: 204, headers });
}

/** Name a picture's type from its first bytes, never from what the sender says. */
export async function pictureType(blob) {
  const start = Buffer.from(await blob.slice(0, 12).arrayBuffer()).toString("latin1");
  if (start.startsWith("\x89PNG\r\n\x1a\n")) return "image/png";
  if (start.startsWith("\xff\xd8\xff")) return "image/jpeg";
  if (/^GIF8[79]a/.test(start)) return "image/gif";
  if (/^RIFF[^]{4}WEBP$/.test(start)) return "image/webp";
}

/** Send a file to save. With `show`, a picture can appear in the report's page. */
async function download(env, row, reply, path, show = false) {
  const file = stored(JSON.parse(row.progress), reply).find(file => file.path === path);
  check(file?.keys.length, 404, missing);
  const body = await fetchFile(env.FILES, file);
  const type = show && await pictureType(body);
  if (type) return new Response(body, { headers: { ...headers, "Content-Type": type, "Content-Disposition": "inline",
    "Content-Security-Policy": "default-src 'none'; style-src 'unsafe-inline'; sandbox", "Cross-Origin-Resource-Policy": "same-origin" } });
  return new Response(body, { headers: { ...headers,
    "Content-Type": "application/octet-stream", "Content-Security-Policy": "sandbox",
    "Content-Disposition": `attachment; filename*=UTF-8''${encodeURIComponent(path.split("/").at(-1)).replace(/['()*]/g, c => "%" + c.charCodeAt(0).toString(16))}` } });
}

async function bundle(env, row, reply) {
  const { markdown } = part(row, reply);
  const files = new Map();
  for (const file of stored(JSON.parse(row.progress), reply)) if (file.keys.length) files.set(file.path, await fetchFile(env.FILES, file));
  const packed = await packReport({ markdown, files }, true);
  return new Response(packed, { headers: { ...headers, "Content-Type": "application/zip",
    "Content-Disposition": `attachment; filename="${reply ?? row.id}.ufb"` } });
}

/** What spec/tracker.md says about a report. */
function describe(base, row, messages) {
  const { report } = addresses(base, row);
  return {
    ...addresses(base, row), id: row.id, ref: ownRef(row),
    subject: JSON.parse(row.manifest).subject,
    received: row.received, status: labels[row.status], needsReply: row.status === "needs_info",
    missing: waiting(row), bundle: report + "/bundle",
    messages: messages ? JSON.parse(row.requests).map(({ id, time, from, text, files }) =>
      ({ id, time, from, text, bundle: files && `${report}/messages/${id}/bundle` })) : undefined,
  };
}

export const words = "coalesce(json_extract(manifest,'$.subject'),'') || ' ' || coalesce(json_extract(manifest,'$.message'),'')";

/** Read up to 50 of the reports someone may see, newest first, after the one with the id `after` or from the row `from`. */
async function history(db, { subject, team }, { after, from, mine = !team, query = "" }) {
  const cursor = from ?? (after ? await readable(db, after, { subject, team }) : undefined);
  const { results } = await db.prepare(`SELECT * FROM reports WHERE (? OR subject=?) AND ${current}
    AND (received,storage_id) ${from ? "<=" : "<"} (?,?)
    AND (?='' OR '#' || ${ownNumber} = '#' || ltrim(?,'#') OR substr(storage_id,1,11)=? OR instr(lower(${words}), lower(?)))
    ORDER BY received DESC,storage_id DESC LIMIT 51`)
    .bind(mine ? 0 : 1, subject, cursor?.received ?? "Z", cursor?.storage_id ?? "", query, query, readCode(query) ?? "", query).all();
  const more = results.length > 50 && results.pop();
  return { rows: results, next: more ? codeOf(results.at(-1).storage_id) : undefined };
}

/** What a reporter called themselves. It proves nothing. */
function claimed(markdown) {
  const value = /^---\r?\n(?:(?!---)[^\n]*\n)*?from: *([^\r\n]+)/.exec(markdown)?.[1].trim();
  if (!value?.startsWith('"')) return value;
  try { return JSON.parse(value); } catch {}
}

async function pageItem(base, row, subject) {
  const { message, markdown, files } = JSON.parse(row.manifest);
  const messages = JSON.parse(row.requests).map(({ files = [], ...message }) => ({ ...message, files, missing: waiting(row, message.id) }));
  // The original Markdown is retained, including metadata on earlier reports.
  const { fields } = await parseMarkdown(markdown ?? "");
  const app = typeof fields.app === "string" ? fields.app.trim() : undefined;
  const item = { ...describe(base, row, false), id: codeOf(row.storage_id), app, message, files, messages };
  return row.subject === subject ? item :
    { ...item, needsReply: false, reporter: claimed(markdown)?.slice(0, 80) || "Someone else" };
}

/** What the pages show beside a report. `row` is the open one, if any. */
async function listing(request, db, who, base, row) {
  const { subject, team } = who;
  const { searchParams } = new URL(request.url);
  const query = (searchParams.get("q") ?? "").trim().slice(0, 200);
  const after = searchParams.get("after") ?? undefined;
  const mine = !team || searchParams.has("mine");
  let from;
  let { rows, next } = await history(db, who, { after, mine, query });
  // Someone can follow a link to a report that is too old for the first page.
  if (row && !query && !rows.some(({ number }) => number === row.number) && row.status !== "needs_info")
    ({ rows, next } = await history(db, who, { from: from = row, mine }));
  const part = Boolean(after || from);
  const { results: waiting } = part || query ? { results: [] } : await db.prepare(`SELECT * FROM reports
    WHERE subject=? AND ${current} AND status='needs_info' ORDER BY received DESC,storage_id DESC LIMIT 50`).bind(subject).all();
  const link = (after, q = query) => {
    const text = String(new URLSearchParams({ ...after && { after }, ...q && { q }, ...team && mine && { mine: 1 } }));
    return text && "?" + text;
  };
  const items = list => Promise.all(list.map(row => pageItem(base, row, subject)));
  const [reports, needsReply] = await Promise.all([items(rows), items(waiting)]);
  return { reports, waiting: needsReply, query, part, team, mine, next: next && link(next),
    here: link(from ? undefined : after), zone: request.cf?.timezone };
}

const same = (a, b) => a.from === b.from && a.text === b.text && a.markdown === b.markdown &&
  JSON.stringify(a.files) === JSON.stringify(b.files);

/** Add to the conversation. Repeating a message is safe, and can bring files that were missing. */
async function say(env, row, message, status, bodies = new Map()) {
  const messages = JSON.parse(row.requests);
  const progress = JSON.parse(row.progress);
  const repeated = messages.find(({ id }) => id === message.id);
  if (repeated) {
    check(same(repeated, message), 409, "This id was already used for a different message.");
    const revision = await complete(env, row, stored(progress, message.id), bodies)
      ? await save(env.DB, row, { progress: JSON.stringify(progress) }) : row.revision;
    return { revision, status: row.status };
  }
  const { id, from, text, markdown, files } = message;
  check(text.trim() || files, 400, "Write a message or add a file.");
  check(text.length <= 16 << 10, 400, "Write a message of up to 16,384 characters.");
  check(messages.length < 200, 409, "This conversation is full.");
  messages.push({ id, time: new Date().toISOString(), from, text, markdown, files });
  for (const { path } of files ?? [])
    progress.push({ reply: id, path, keys: bodies.has(path) ? [await stage(env, row.storage_id, bodies.get(path))] : [] });
  return { revision: await save(env.DB, row, { requests: JSON.stringify(messages), progress: JSON.stringify(progress), status }), status };
}

/** Add a report to another one as a reply. It goes back in the queue, whatever its status was. */
async function append(env, row, id, report) {
  const { bodies, files } = await unpack(report);
  await insist(env.DB, row, row => say(env, row, { id, from: "reporter", text: report.message,
    ...files.length && { markdown: report.markdown, files } }, "received", bodies));
}

async function answer(request, env, row, base) {
  const report = await receive(request);
  const id = report.fields.id ?? crypto.randomUUID();
  await append(env, row, id, report);
  const paths = waiting(await owned(env.DB, row.id, row.subject), id);
  return paths.length ? json({ uploads: uploads(`${addresses(base, row).report}/messages/${id}`, paths) }) :
    new Response(null, { status: 204, headers });
}

async function answerForm(request, env, row) {
  check(request.headers.get("Origin") === new URL(request.url).origin, 403, "Reply from the report's own page.");
  check(["multipart/form-data", "application/x-www-form-urlencoded"].includes(kind(request)), 415, "Reply from the report's own page.");
  const body = await readBody(request, maxBytes + (64 << 10));
  const form = await new Response(body, { headers: { "Content-Type": request.headers.get("Content-Type") } }).formData()
    .catch(() => { throw new Problem(400, "This isn't a readable form."); });
  const id = form.get("id");
  check(uuid.test(id), 400, "Reply from the report's own page.");
  const message = String(form.get("text") ?? "");
  // A browser sends a nameless, empty file if nobody chose one.
  const files = form.getAll("files").filter(file => typeof file !== "string" && (file.name || file.size));
  if (message.trim() || files.length) await append(env, row, id, await writeReport({ message, fields: { id }, files }));
  return new Response(null, { status: 303, headers: { ...headers, Location: `/tracker/${codeOf(row.storage_id)}#reply` } });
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

async function userRoute(request, env, who, prefix) {
  const { subject } = who;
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
      const list = await listing(request, db, who, base);
      return tracker({ ...list, open: list.waiting[0] ?? list.reports[0] });
    }
    if (pathname === "/reports") {
      const { rows, next } = await history(db, { subject }, { after: new URL(request.url).searchParams.get("after") });
      return json({ reports: rows.map(row => describe(base, row, false)), next: next && `${base}/reports?after=${next}` });
    }
  }
  if (pathname === "/feedback" && method === "POST") return submit(request, env, subject, base);

  const [, folder, id, message, action, name] =
    /^\/(tracker|reports)\/([^/]+)(?:\/messages\/([^/]+)(?=\/))?(?:\/([a-z]+)(?:\/([^/]+))?)?$/.exec(pathname) ?? [];
  check(folder && !(message && folder === "tracker"), 404, missing);
  const route = [method, folder, action].filter(Boolean).join(" ");
  const viewing = ["GET tracker", "GET reports files", "GET reports bundle"].includes(route);
  const row = await (viewing ? readable(db, id, who) : owned(db, id, subject));
  // Links from before there were codes still work. They and the reporter's own number turn into the code.
  if (route === "GET tracker" && id !== codeOf(row.storage_id))
    return new Response(null, { status: 302, headers: { ...headers, Location: `/tracker/${codeOf(row.storage_id)}${new URL(request.url).search}` } });
  if (route === "GET tracker") return detail(await pageItem(base, row, subject), await listing(request, db, who, base, row));
  if (route === "POST tracker reply") return answerForm(request, env, row);
  if (route === "GET reports") return json(describe(base, row, true));
  if (route === "POST reports") return answer(request, env, row, base);
  if (route === "DELETE reports") return remove(db, row);
  if (route === "GET reports bundle") return bundle(env, row, message);
  if (action === "files" && folder === "reports" && name) {
    const path = decodePath(name);
    if (method === "GET") return download(env, row, message, path, new URL(request.url).searchParams.has("show"));
    if (method === "PUT") return upload(request, env, row, message, path);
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
  const query = db.prepare(`SELECT id,storage_id,subject AS reporter,revision,status,received,progress FROM reports
    WHERE ${current} ${pending ? "AND status='received'" : ""} AND (received,storage_id) > (?,?)
    ORDER BY received,storage_id LIMIT 51`).bind(cursor?.received ?? "", cursor?.storage_id ?? "");
  for (let i = 0; ; i++) {
    const { results } = await query.all();
    const left = deadline - Date.now();
    if (results.length || left <= 0 || i === 10) {
      const more = results.length > 50 && results.pop();
      return json({
        items: results.map(({ storage_id, progress, ...item }) => ({ ...item, ref: codeOf(storage_id), missing: JSON.parse(progress).filter(file => !file.keys.length).length })),
        next: more ? results.at(-1).revision : undefined,
      });
    }
    await new Promise(resolve => setTimeout(resolve, Math.min(2000, left)));
  }
}

function checkStatus(status) {
  check(Object.hasOwn(labels, status), 400, "Use " + Object.keys(labels).join(", ") + ".");
}

async function syncRoute(request, env) {
  const { DB: db } = env;
  const { pathname } = new URL(request.url);
  const { method } = request;
  if (method === "GET" && ["/sync/pending", "/sync/reports"].includes(pathname))
    return queue(request, db, pathname === "/sync/pending");
  const [, id, message, action, name] =
    /^\/sync\/reports\/([^/]+)(?:\/messages\/([^/]+)(?=\/))?(?:\/([a-z]+)(?:\/([^/]+))?)?$/.exec(pathname) ?? [];
  check(id, 404, missing);
  // An ID is unique only for its reporter, so a revision names the exact report.
  const revision = /^"([a-f0-9-]{36})"$/.exec(request.headers.get("If-Match"))?.[1];
  const row = revision && await db.prepare(`SELECT * FROM reports WHERE id=? AND revision=? AND ${current}`)
    .bind(id, revision).first();
  check(row, 412, changed);
  const route = [method, action].filter(Boolean).join(" ");
  if (route === "GET") {
    const { markdown, files } = JSON.parse(row.manifest);
    const present = (files, reply) => files.map(file => ({ ...file, missing: waiting(row, reply).includes(file.path) }));
    return json({
      id, ref: codeOf(row.storage_id), reporter: row.subject, received: row.received, status: row.status, revision, markdown,
      files: present(files), messages: JSON.parse(row.requests).map(({ files, ...message }) =>
        ({ ...message, files: files && present(files, message.id) })),
    });
  }
  if (route === "GET files" && name) return download(env, row, message, decodePath(name));
  check(!message, 404, missing);
  if (route === "POST messages") {
    const { text, status = "needs_info" } = await readJSON(request) ?? {};
    check(typeof text === "string", 400, "Send a text.");
    checkStatus(status);
    return json(await say(env, row, { id: crypto.randomUUID(), from: "team", text }, status));
  }
  if (route === "POST status") {
    const { status } = await readJSON(request) ?? {};
    checkStatus(status);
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
    return await userRoute(request, env, identity, identity.prefix ?? "");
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
