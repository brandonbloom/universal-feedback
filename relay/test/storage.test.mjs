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
const message = { id, ufb: "2026.12.20", message: "Example" };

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

test("Swift UUID case, declaration retries, isolation and service-only ack", async t => {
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
  const [{ revision }] = await pending();
  assert.deepEqual(await pending(), [{ id, subject: "one", revision }]);
  assert.equal((await call(synced, sync, "GET", null, revision)).status, 200);
  assert.equal((await call(synced + "/ack", sync, "POST", null, "stale")).status, 412);
  db.exec("UPDATE reports SET updated=0");
  await cleanup(env);
  assert.deepEqual(await pending(), [{ id, subject: "one", revision }]);
  for (let i = 0; i < 2; i++) assert.equal((await call(synced + "/ack", sync, "POST", null, revision)).status, 204);
  assert.deepEqual(await pending(), []);
  await cleanup(env);
  assert.equal((await call(report)).status, 200);
});

test("invalid declarations never enter the relay", async t => {
  const { submit, call, pending } = setup(t);
  const m = declaration(Buffer.from("x"));
  for (const patch of [{ id: "bad" }, { artifacts: null }, { unknown: 2 }, { titleSource: "generated" },
    { reportingApp: "app" }, { title: "two\nlines" }, { message: " " }, { ufb: "old" },
    { artifacts: [...m.artifacts, ...m.artifacts] }, { artifacts: [{ ...m.artifacts[0], size: 33554433 }] }]) {
    assert.equal((await submit({ ...message, ...patch })).status, 422);
  }
  assert.equal((await call(base, sender, "POST", '{"id":"a",' + JSON.stringify(message).slice(1))).status, 422);
  assert.equal((await submit({ ...message, message: "x".repeat(131072) })).status, 413);
  assert.deepEqual(await pending(), []);
});

test("coalesced uploads, digest reset, sync stream and deferred deletion", async t => {
  const { call, submit, put, pending, env, db, objects } = setup(t);
  const chunk = 1 << 20;
  const data = Buffer.alloc(chunk + 5, 123);
  assert.equal((await submit(declaration(data))).status, 200);
  assert.deepEqual(await pending(), []);
  assert.equal((await call(synced, sync)).status, 412);
  assert.equal((await call(synced + "/ack", sync, "POST")).status, 412);
  assert.equal((await put(0, data)).status, 413);
  assert.equal((await put(0, data.subarray(0, 1), other)).status, 404);
  assert.equal((await put(0, data.subarray(0, chunk))).status, 200);
  assert.equal((await put(0, "wrong")).status, 409);
  assert.equal((await put(chunk, "wrong")).status, 422);
  assert.deepEqual((await (await call(report)).json()).transfers, [{ id: part, offset: 0, complete: false }]);
  assert.equal((await put(0, data.subarray(0, 5))).status, 200);
  assert.deepEqual(await (await put(5, data.subarray(5))).json(), { id: part, offset: data.length, complete: true });
  const [{ revision }] = await pending();
  assert.deepEqual(await pending(), [{ id, subject: "one", revision }]);
  assert.equal((await call(payload, other)).status, 404);
  db.exec("UPDATE objects SET purge_after=0 WHERE purge_after IS NOT NULL");
  await cleanup(env);
  assert.equal(objects.size, 2);
  const bytes = await (await call(synced + "/artifacts/" + part, sync, "GET", null, revision)).arrayBuffer();
  assert.deepEqual(Buffer.from(bytes), data);
  await call(synced + "/ack", sync, "POST", null, revision);
  db.exec("UPDATE reports SET acknowledged=0");
  await cleanup(env);
  assert.equal((await call(report)).status, 404);
  assert.equal(objects.size, 0);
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
  assert.equal((await call(synced + "/ack", sync, "POST", null, items[0].revision)).status, 204);
  db.exec("UPDATE reports SET acknowledged=0 WHERE acknowledged IS NOT NULL");
  await cleanup(env);
  assert.deepEqual(await pending(), [items[1]]);
  assert.equal(objects.size, 1);
  assert.equal((await call(synced + "/ack", sync, "POST", null, items[0].revision)).status, 412);
});
