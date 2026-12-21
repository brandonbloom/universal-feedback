import test from "node:test";
import assert from "node:assert/strict";
import { DatabaseSync } from "node:sqlite";
import { readFileSync } from "node:fs";
import { createHash } from "node:crypto";
import { handle, cleanup } from "../storage.mjs";

const sender = { kind: "user", subject: "one" };
const other = { kind: "user", subject: "two" };
const sync = { kind: "sync" };
const id = crypto.randomUUID();
const part = crypto.randomUUID();
const base = "/ufb/submissions";
const report = base + "/" + id;
const payload = report + "/artifacts/" + part;
const synced = "/sync/submissions/" + id;
const schema = "https://brandonbloom.github.io/universal-feedback/spec/2026.12.20/manifest.schema.json";
const message = { id, $schema: schema, message: "Example" };

function declaration(data) {
  return { ...message, artifacts: [{
    id: part, mediaType: "text/plain", size: data.length, name: "note.txt",
    sha256: createHash("sha256").update(data).digest("hex"),
  }] };
}

function setup(t) {
  const db = new DatabaseSync(":memory:");
  t.after(() => db.close());
  db.exec(readFileSync(new URL("../migrations/0001_reports.sql", import.meta.url), "utf8"));
  db.exec(readFileSync(new URL("../migrations/0002_tracker.sql", import.meta.url), "utf8"));
  db.exec(readFileSync(new URL("../migrations/0003_requests.sql", import.meta.url), "utf8"));
  const objects = new Map();
  const env = {
    DB: {
      prepare(sql) {
        const stmt = db.prepare(sql);
        return {
          bind(...params) {
            return {
              run: () => ({ meta: stmt.run(...params) }),
              first: () => stmt.get(...params),
              all: () => ({ results: stmt.all(...params) }),
            };
          },
          all: () => ({ results: stmt.all() }),
        };
      },
    },
    FILES: {
      put(key, value) { objects.set(key, value.slice()); },
      get(key) { return objects.has(key) && { arrayBuffer: () => objects.get(key).buffer }; },
      delete(keys) { for (const key of keys) objects.delete(key); },
    },
  };
  const call = (path, who = sender, method = "GET", body, revision) => handle(new Request("https://example.org" + path, {
    method, body, headers: { "If-Match": `"${revision}"`, "Content-Type": method === "PUT" ? "application/octet-stream" : "application/json" },
  }), env, who);
  const submit = (data, who) => call(base, who, "POST", JSON.stringify(data));
  const put = (offset, body, who) => call(payload.replace(id, id.toUpperCase()).replace(part, part.toUpperCase()) + "?offset=" + offset, who, "PUT", body);
  const pending = async () => (await (await call("/sync/pending", sync)).json()).items;
  return { call, submit, put, pending, db, env, objects };
}

test("Swift UUID case, declaration retries, isolation and service-only status", async t => {
  const { submit, call, pending, env, db } = setup(t);
  const receipt = await (await submit({ ...message, id: id.toUpperCase() })).json();
  assert.equal(receipt.id, id);
  assert.deepEqual(await (await submit({ ...message, artifacts: [] })).json(), receipt);
  assert.equal((await submit({ ...message, message: "Changed" })).status, 409);
  assert.equal((await call(report, other)).status, 404);
  assert.equal((await call(report, sync)).status, 404);
  assert.equal((await call(synced, sender)).status, 404);
  assert.equal((await call("/sync/pending", sender)).status, 404);
  assert.equal((await submit(message, sync)).status, 404);
  const [{ revision, received }] = await pending();
  assert.deepEqual(await pending(), [{ id, subject: "one", outstanding: 0, revision, received, status: "received" }]);
  assert.equal((await call(synced, sync, "GET", null, revision)).status, 200);
  const change = JSON.stringify({ status: "resolved" });
  assert.equal((await call(synced + "/ack", sync, "POST", null, revision)).status, 404);
  assert.equal((await call(synced + "/status", sender, "POST", change, revision)).status, 404);
  assert.equal((await call(report + "/status", sender, "POST", change, revision)).status, 404);
  for (const bad of ['{"status":"bad"}', '{"status":"resolved","status":"closed"}', '{}', 'invalid']) {
    assert.equal((await call(synced + "/status", sync, "POST", bad, revision)).status, 422);
  }
  assert.equal((await call(synced + "/status", sync, "POST", change, "stale")).status, 412);
  const updates = await Promise.all([1, 2].map(() => call(synced + "/status", sync, "POST", change, revision)));
  assert.deepEqual(updates.map(r => r.status).sort(), [200, 412]);
  const result = await updates.find(r => r.ok).json();
  assert.equal(result.status, "resolved");
  assert.notEqual(result.revision, revision);
  assert.equal((await call(synced, sync, "GET", null, revision)).status, 412);
  assert.deepEqual(await pending(), []);
  db.exec("UPDATE reports SET updated=0");
  await cleanup(env);
  assert.deepEqual((await (await call("/sync/reports", sync)).json()).items, [{ id, subject: "one", outstanding: 0, received, ...result }]);
  assert.equal((await call(report)).status, 200);
});

test("report subjects survive legacy retries without changing the owner", async t => {
  const { submit, db, call } = setup(t);
  const draft = { ...message, subject: "Example subject", subjectSource: "generated" };
  const receipt = await (await submit(draft)).json();
  const row = db.prepare("SELECT manifest,subject FROM reports").get();
  assert.equal(row.subject, sender.subject);
  assert.equal(JSON.parse(row.manifest).subject, draft.subject);
  assert.equal(JSON.parse(row.manifest).$schema, schema);
  assert.ok(!Object.hasOwn(JSON.parse(row.manifest), "ufb"));
  const legacy = { id, ufb: "2026.12.20", message: message.message, title: draft.subject, titleSource: "generated" };
  assert.deepEqual(await (await submit(legacy)).json(), receipt);
  db.prepare("UPDATE reports SET manifest=?").run(JSON.stringify({ ...legacy, artifacts: [] }));
  assert.deepEqual(await (await submit(draft)).json(), receipt);
  const restored = (await (await call(report)).json()).manifest;
  assert.equal(restored.ufb, legacy.ufb);
  assert.equal(restored.title, draft.subject);
  assert.ok(!Object.hasOwn(restored, "$schema"));
  assert.equal((await submit({ ...draft, subject: "changed" })).status, 409);
  assert.match(await (await call("/tracker")).text(), /Example subject/);
  assert.match(await (await call("/tracker/" + id)).text(), /Example subject/);
});

test("legacy clients can read their reports after a canonical retry", async t => {
  const { submit, call } = setup(t);
  const legacy = { id, ufb: "2026.12.20", message: message.message };
  const receipt = await (await submit(legacy)).json();
  assert.deepEqual(await (await submit(message)).json(), receipt);
  assert.deepEqual((await (await call(report)).json()).manifest, { ...legacy, artifacts: [] });
  assert.equal((await submit({ ...message, message: "changed" })).status, 409);
});

test("owner tracker and service lists enforce scope and paginate tied timestamps", async t => {
  const { submit, call, db } = setup(t);
  await submit({ ...message, title: "Unique example" });
  assert.match(await (await call("/")).text(), /Unique example/);
  assert.match(await (await call("/tracker/" + id)).text(), /Unique example/);
  assert.doesNotMatch(await (await call("/tracker", other)).text(), /Unique example/);
  assert.equal((await call("/tracker/" + id, other)).status, 404);
  assert.equal((await call("/tracker?before=" + id, other)).status, 404);
  assert.equal((await call("/security")).status, 200);
  assert.equal((await call("/sync/reports")).status, 404);
  assert.equal((await call("/tracker", sync)).status, 404);
  assert.equal((await call("/security", sync)).status, 404);
  for (let i = 0; i < 50; i++) await submit({ ...message, id: crypto.randomUUID() });
  db.exec("UPDATE reports SET received='2026-12-20T00:00:00Z'");
  const first = await (await call("/sync/reports", sync)).json();
  assert.equal(first.items.length, 50);
  const last = await (await call("/sync/reports?after=" + first.next, sync)).json();
  assert.equal(last.items.length, 1);
  assert.equal(last.next, undefined);
  assert.equal(new Set([...first.items, ...last.items].map(r => r.id)).size, 51);
  const html = await (await call("/tracker")).text();
  assert.ok(html.includes(first.items[1].id));
  const older = await (await call("/tracker?before=" + first.items[1].id)).text();
  assert.ok(older.includes(first.items[0].id));
  assert.ok(!older.includes(first.items[1].id));
});

test("invalid declarations never enter the relay", async t => {
  const { submit, call, pending } = setup(t);
  const m = declaration(Buffer.from("x"));
  for (const patch of [{ id: "bad" }, { artifacts: null }, { unknown: 2 }, { titleSource: "generated" },
    { subjectSource: "generated" }, { subject: "one", title: "two" }, { subject: "two\nlines" },
    { reportingApp: "app" }, { title: "two\nlines" }, { message: " " }, { ufb: "old" },
    { ufb: "2026.12.20" }, { ufb: null }, { $schema: undefined }, { $schema: schema + "#unknown" },
    { $schema: undefined, ufb: "old" },
    { artifacts: [...m.artifacts, ...m.artifacts] }, { artifacts: [{ ...m.artifacts[0], size: 33554433 }] }]) {
    assert.equal((await submit({ ...message, ...patch })).status, 422);
  }
  assert.equal((await call(base, sender, "POST", '{"id":"a",' + JSON.stringify(message).slice(1))).status, 422);
  assert.equal((await submit({ ...message, message: "x".repeat(131072) })).status, 413);
  assert.deepEqual(await pending(), []);
});

test("coalesced uploads, digest reset, sync stream and durable downloads", async t => {
  const { call, submit, put, pending, env, db, objects } = setup(t);
  const chunk = 1 << 20;
  const data = Buffer.alloc(chunk + 5, 123);
  assert.equal((await submit(declaration(data))).status, 200);
  assert.deepEqual(await pending(), []);
  assert.equal((await call(synced, sync)).status, 412);
  assert.equal((await call("/tracker/" + id)).status, 404);
  assert.equal((await call(report + "/status")).status, 404);
  assert.equal((await put(0, data)).status, 413);
  assert.equal((await put(0, data.subarray(0, 1), other)).status, 404);
  assert.equal((await put(0, data.subarray(0, chunk))).status, 200);
  assert.equal((await put(0, "wrong")).status, 409);
  assert.equal((await put(chunk, "wrong")).status, 422);
  assert.deepEqual((await (await call(report)).json()).transfers, [{ id: part, offset: 0, complete: false }]);
  assert.equal((await put(0, data.subarray(0, 5))).status, 200);
  assert.deepEqual(await (await put(5, data.subarray(5))).json(), { id: part, offset: data.length, complete: true });
  const [{ revision, received }] = await pending();
  assert.deepEqual(await pending(), [{ id, subject: "one", outstanding: 0, revision, received, status: "received" }]);
  assert.equal((await call(payload, other)).status, 404);
  db.exec("UPDATE objects SET purge_after=0 WHERE purge_after IS NOT NULL");
  await cleanup(env);
  assert.equal(objects.size, 2);
  const bytes = await (await call(synced + "/artifacts/" + part, sync, "GET", null, revision)).arrayBuffer();
  assert.deepEqual(Buffer.from(bytes), data);
  await call(synced + "/status", sync, "POST", '{"status":"closed"}', revision);
  db.exec("UPDATE reports SET updated=0");
  await cleanup(env);
  assert.equal((await call(report)).status, 200);
  assert.equal(objects.size, 2);
  const file = await call(payload);
  assert.equal(file.headers.get("Content-Disposition"), "attachment");
  assert.deepEqual(Buffer.from(await file.arrayBuffer()), data);
  assert.equal((await call(synced + "/artifacts/" + part, sync, "GET", null, revision)).status, 412);
});

test("only one racing writer advances the offset and stalled uploads expire", async t => {
  const { submit, put, env, db, objects, call } = setup(t);
  await submit(declaration(Buffer.from("ab")));
  const results = await Promise.all([put(0, "a"), put(0, "a")]);
  assert.deepEqual(results.map(r => r.status).sort(), [200, 409]);
  db.exec("UPDATE reports SET updated=0");
  await cleanup(env);
  assert.equal(objects.size, 0);
  assert.equal((await call(report)).status, 404);
});

test("the same client UUID can be used independently by two senders", async t => {
  const { submit, call, pending, db, env, objects } = setup(t);
  for (const who of [sender, other]) {
    const data = Buffer.from(who.subject);
    assert.equal((await submit(declaration(data), who)).status, 200);
    assert.equal((await call(payload + "?offset=0", who, "PUT", data)).status, 200);
  }
  const items = await pending();
  assert.equal(items.length, 2);
  for (const item of items) {
    const file = await call(synced + "/artifacts/" + part, sync, "GET", null, item.revision);
    assert.equal(await file.text(), item.subject);
  }
  assert.equal((await call(synced + "/status", sync, "POST", '{"status":"in_progress"}', items[0].revision)).status, 200);
  await cleanup(env);
  assert.deepEqual(await pending(), [items[1]]);
  assert.equal(objects.size, 2);
});

test("migration preserves old acknowledgements and disables legacy expiry", t => {
  const db = new DatabaseSync(":memory:");
  t.after(() => db.close());
  db.exec(readFileSync(new URL("../migrations/0001_reports.sql", import.meta.url), "utf8"));
  db.prepare("INSERT INTO reports VALUES(?,?,?,?,?,?,?,?,?,?)")
    .run(crypto.randomUUID(), id, "one", "2026-12-20", JSON.stringify(message), "[]", crypto.randomUUID(), 1, 0, 123);
  db.exec(readFileSync(new URL("../migrations/0002_tracker.sql", import.meta.url), "utf8"));
  assert.throws(() => db.exec("DELETE FROM reports WHERE acknowledged <= 999"), /no such column/);
  assert.equal(db.prepare("SELECT bootstrap_acknowledged FROM reports").get().bootstrap_acknowledged, 123);
});

test("only service asks, only owner answers, last reply requeues the report", async t => {
  const { call, submit, pending, env } = setup(t);
  await submit(message);
  await submit(message, other);
  const initial = (await pending()).find(item => item.subject === sender.subject);
  const ask = (revision, question, who = sync) =>
    call(synced + "/requests", who, "POST", JSON.stringify({ question }), revision);
  for (const invalid of [" ", 3, null, "x".repeat(4097)]) {
    assert.equal((await ask(initial.revision, invalid)).status, 422);
  }
  assert.equal((await ask(initial.revision, "First?", sender)).status, 404);
  const first = await (await ask(initial.revision, "First?")).json();
  assert.equal(first.status, "needs_info");
  assert.equal((await ask(initial.revision, "Again?")).status, 412);
  const second = await (await ask(first.revision, "Second?")).json();
  assert.equal((await call(synced + "/status", sync, "POST", '{"status":"resolved"}', second.revision)).status, 409);
  assert.equal((await pending()).length, 1);
  const snapshot = await (await call(synced, sync, "GET", null, second.revision)).json();
  assert.equal(snapshot.outstanding, 2);
  assert.deepEqual(await (await call(report + "/status")).json(), { id, outstanding: 2, status: "needs_info" });
  assert.deepEqual(await (await call(report + "/status", other)).json(), { id, outstanding: 0, status: "received" });
  assert.equal((await call(report + "/status", sync)).status, 404);
  assert.equal(snapshot.requests[0].question, "First?");
  assert.deepEqual((await (await call(report, other)).json()).requests, []);
  const origin = "https://example.org";
  const answer = (revision, requestId, reply, who = sender, from = origin) =>
    handle(new Request(origin + "/tracker/" + id + "/reply", {
      method: "POST", headers: from ? { Origin: from } : {},
      body: new URLSearchParams({ revision, requestId, reply }),
    }), env, who);
  for (const from of ["", origin + ".evil.example", "null"]) {
    assert.equal((await answer(second.revision, first.requestId, "answer", sender, from)).status, 403);
  }
  assert.equal((await answer(second.revision, first.requestId, "answer", other)).status, 412);
  assert.equal((await answer(second.revision, first.requestId, "answer", sync)).status, 404);
  assert.equal((await answer(second.revision, first.requestId, "  ")).status, 422);
  const race = await Promise.all([1, 2].map(() => answer(second.revision, first.requestId, "Yes")));
  assert.deepEqual(race.map(r => r.status).sort(), [303, 412]);
  const partial = await (await call(report)).json();
  assert.equal(partial.outstanding, 1);
  assert.equal(partial.status, "needs_info");
  assert.equal((await answer(partial.revision, first.requestId, "overwrite")).status, 409);
  assert.equal((await answer(partial.revision, second.requestId, "No")).status, 303);
  const ready = (await pending()).find(item => item.subject === sender.subject);
  assert.equal(ready.outstanding, 0);
  const final = await (await call(synced, sync, "GET", null, ready.revision)).json();
  assert.deepEqual(final.requests.map(item => item.reply), ["Yes", "No"]);
});
