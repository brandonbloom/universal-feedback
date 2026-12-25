import test from "node:test";
import assert from "node:assert/strict";
import { DatabaseSync } from "node:sqlite";
import { packReport, readReport, withoutFiles, writeReport } from "../../web/report.js";
import { cleanup, handle } from "../storage.mjs";
import { local, migrate } from "./local.mjs";

const sender = { kind: "user", subject: "one" };
const other = { kind: "user", subject: "two" };
const sync = { kind: "sync" };
const origin = "https://feedback.example.org";

function setup(t) {
  const { db, env, objects } = local();
  t.after(() => db.close());
  const call = (path, { who = sender, method = "GET", body, type, revision, from } = {}) => {
    const headers = {};
    if (type) headers["Content-Type"] = type;
    if (revision) headers["If-Match"] = `"${revision}"`;
    if (from) headers.Origin = from;
    return handle(new Request(new URL(path, origin), { method, body, headers }), env, who);
  };
  const get = async (path, options) => {
    const response = await call(path, options);
    assert.equal(response.status, 200, path);
    return response.json();
  };
  const send = async (report, who) => {
    const body = await packReport(report);
    return call("/feedback", { who, method: "POST", body, type: body.type });
  };
  const markdown = (text, path = "/feedback", who) => call(path, { who, method: "POST", body: text, type: "text/markdown" });
  const pending = async () => (await get("/sync/pending", { who: sync })).items;
  const post = (path, value, revision, who = sync) =>
    call(path, { who, method: "POST", body: JSON.stringify(value), type: "application/json", revision });
  return { db, env, objects, call, get, send, markdown, pending, post };
}

const report = (files = {}, message = "Example") => writeReport({
  message, fields: { subject: "A subject" }, files: Object.entries(files).map(([name, text]) => new File([text], name)),
});

test("a site description points only to this tracker", async t => {
  const { get, call } = setup(t);
  const site = await get("/.well-known/ufb.json");
  assert.equal(site.send.url, origin + "/feedback");
  assert.equal(site.visibility, "private");
  assert.equal(site.audience, "private", "Older apps read this name");
  assert.equal(site.tracker.reports, origin + "/reports");
  assert.equal((await call("/.well-known/ufb.json", { who: sync })).status, 404);
  assert.equal((await call("/ufb")).status, 404);
});

test("reports are kept as sent and repeats are recognized", async t => {
  const { send, get, call, objects } = setup(t);
  const sent = await report({ "Größe #1.txt": "abc" });
  const answer = await (await send(sent)).json();
  assert.deepEqual(answer, { ref: "#1", report: `${origin}/reports/${sent.fields.id}`, page: `${origin}/tracker/${sent.fields.id}` });
  assert.deepEqual(await (await send(sent)).json(), answer);
  assert.equal(objects.size, 1);
  const changed = await writeReport({ message: "Changed", fields: sent.fields });
  assert.equal((await send(changed)).status, 409);

  const tracked = await get(answer.report);
  assert.equal(tracked.subject, "A subject");
  assert.equal(tracked.status, "Received");
  assert.deepEqual([tracked.missing, tracked.messages, tracked.needsReply], [[], [], false]);
  const copy = await readReport(await (await call(tracked.bundle)).blob());
  assert.equal(copy.markdown, sent.markdown);
  const file = await call(answer.report + "/files/" + encodeURIComponent("attachments/Größe #1.txt"));
  assert.equal(await file.text(), "abc");
  assert.equal(file.headers.get("Content-Disposition"), "attachment; filename*=UTF-8''Gr%C3%B6%C3%9Fe%20%231.txt");
  assert.equal(file.headers.get("Content-Security-Policy"), "sandbox");
});

test("two sends at once store one report", async t => {
  const { send, get, env, objects, db } = setup(t);
  const sent = await report({ "a.txt": "abc" });
  const answers = await Promise.all([send(sent), send(sent)]);
  assert.deepEqual(await answers[0].json(), await answers[1].json());
  assert.equal((await get("/reports")).reports.length, 1);
  db.exec("UPDATE objects SET purge_after=0 WHERE purge_after IS NOT NULL");
  await cleanup(env);
  assert.equal(objects.size, 1);
});

test("a report can list a file that it contains", async t => {
  const { send, get, call } = setup(t);
  const listed = await writeReport({ message: "Hi", fields: { subject: "Listed", files: [{ path: "attachments/a.txt", size: "3" }] },
    files: [new File(["abc"], "a.txt")] });
  const { report: address, page } = await (await send(listed)).json();
  assert.equal((await get(address)).subject, "Listed");
  assert.match(await (await call(page)).text(), /Hi<\/p>/);
});

test("bad reports are refused with a reason", async t => {
  const { markdown, call, pending } = setup(t);
  assert.equal((await markdown(" ")).status, 400);
  assert.equal((await markdown("---\nid: 45\n---\nHi")).status, 400);
  assert.equal((await markdown("x".repeat((512 << 10) + 1))).status, 413);
  const wrong = await call("/feedback", { method: "POST", body: "{}", type: "application/json" });
  assert.equal(wrong.status, 415);
  assert.match((await wrong.json()).detail, /text\/markdown/);
  const zip = await call("/feedback", { method: "POST", body: "PK nonsense", type: "application/zip" });
  assert.equal(zip.status, 400);
  assert.deepEqual(await pending(), []);
});

test("the message is safe before its files arrive", async t => {
  const { send, get, call, env, db } = setup(t);
  const whole = await report({ "a.txt": "first", "b.txt": "second" });
  const { uploads, report: address } = await (await send(await withoutFiles(whole))).json();
  assert.deepEqual(Object.keys(uploads), ["attachments/a.txt", "attachments/b.txt"]);
  assert.deepEqual((await get(address)).missing, Object.keys(uploads));
  const put = (path, body, who) => call(uploads[path], { who, method: "PUT", body });
  assert.equal((await put("attachments/a.txt", "fjrst")).status, 400);
  assert.equal((await put("attachments/a.txt", "first and more")).status, 400);
  assert.equal((await put("attachments/a.txt", "first", other)).status, 404);
  assert.equal((await call(address + "/files/attachments%2Fc.txt", { method: "PUT", body: "x" })).status, 404);

  const both = await Promise.all([put("attachments/a.txt", "first"), put("attachments/b.txt", "second")]);
  assert.deepEqual(both.map(r => r.status), [204, 204]);
  assert.equal((await put("attachments/a.txt", "first")).status, 204);
  assert.deepEqual((await get(address)).missing, []);
  db.exec("UPDATE objects SET purge_after=0 WHERE purge_after IS NOT NULL");
  await cleanup(env);
  const copy = await readReport(await (await call(address + "/bundle")).blob());
  assert.equal(await copy.files.get("attachments/b.txt").text(), "second");
});

test("people reach only their own reports, from this site", async t => {
  const { send, call, get, markdown } = setup(t);
  const sent = await report();
  const { report: address, page } = await (await send(sent)).json();
  for (const path of [address, address + "/bundle", page]) {
    assert.equal((await call(path, { who: other })).status, 404);
    assert.equal((await call(path, { who: sync })).status, 404);
  }
  assert.equal((await call(address, { who: other, method: "DELETE" })).status, 404);
  assert.equal((await call(address, { method: "DELETE", from: "https://evil.example" })).status, 403);
  assert.equal((await call("/sync/reports")).status, 404);
  assert.equal((await handle(new Request(origin + "/reports"), {}, undefined)).status, 403);

  // The same ID can come from two people.
  assert.equal((await (await send(sent, other)).json()).ref, "#2");
  await markdown("---\nsubject: Theirs\n---\nHi", "/feedback", other);
  assert.equal((await get("/reports")).reports.length, 1);
  assert.doesNotMatch(await (await call("/tracker")).text(), /Theirs/);
});

test("lists come in pages, newest first, also with equal times", async t => {
  const { markdown, get, call, db } = setup(t);
  for (let i = 0; i < 51; i++) await markdown("Hi");
  db.exec("UPDATE reports SET received='2026-12-20T00:00:00Z'");
  const first = await get("/reports");
  const rest = await get(first.next);
  assert.deepEqual([first.reports.length, rest.reports.length, rest.next], [50, 1, undefined]);
  assert.equal(new Set([...first.reports, ...rest.reports].map(r => r.id)).size, 51);
  assert.equal(first.reports[0].messages, undefined);
  assert.match(await (await call("/tracker")).text(), /Older reports/);
  const queue = await get("/sync/reports", { who: sync });
  const later = await get("/sync/reports?after=" + queue.next, { who: sync });
  assert.deepEqual([queue.items.length, later.items.length, later.next], [50, 1, undefined]);
});

test("a person finds reports by words or number, and old ones by address", async t => {
  const { markdown, call, db, pending, post } = setup(t);
  const page = async path => (await call(path)).text();
  const listed = html => [...html.split("</nav>")[0].matchAll(/<bdi>([^<]*)/g)].map(([, name]) => name);
  await markdown("---\nsubject: Theirs\n---\nApple", "/feedback", other);
  const old = await (await markdown("---\nsubject: Oldest\n---\nAn apple & 100%")).json();
  for (let i = 0; i < 51; i++) await markdown(`---\nsubject: Later ${i}\n---\nHi`);
  db.exec("UPDATE reports SET received=printf('2026-12-20T00:00:00.%03dZ', number)");
  assert.deepEqual(listed(await page("/tracker?q=APPLE")), ["Oldest"]);
  assert.deepEqual(listed(await page("/tracker?q=100%25")), ["Oldest"]);
  assert.deepEqual(listed(await page("/tracker?q=%232")), ["Oldest"]);
  assert.match(await page("/tracker?q=%3Cb%3E"), /Nothing matches “&lt;b&gt;”/);
  assert.match(await page("/tracker?q=Later"), /href="\/tracker\?after=[^"&]+&amp;q=Later">Older/);

  const direct = await page(new URL(old.page).pathname);
  assert.deepEqual(listed(direct), ["Oldest"]);
  assert.match(direct, /Newest reports/);
  const item = (await pending()).find(({ ref }) => ref === "#2");
  await post(`/sync/reports/${item.id}/messages`, { text: "Which?" }, item.revision);
  assert.equal(listed(await page("/tracker"))[0], "Oldest");
});

test("only real pictures are shown, and the rest is saved", async t => {
  const { send, call } = setup(t);
  const files = { "a.png": "\x89PNG\r\n\x1a\n....", "b.png": "<script>alert(1)</script>" };
  const { report: address } = await (await send(await writeReport({ message: "Hi", fields: {},
    files: Object.entries(files).map(([name, text]) => new File([Buffer.from(text, "latin1")], name)) }))).json();
  const read = async (name, show = "?show") => {
    const { headers } = await call(`${address}/files/attachments%2F${name}${show}`);
    return [headers.get("Content-Type"), headers.get("Content-Disposition").split(";")[0]];
  };
  assert.deepEqual(await read("a.png"), ["image/png", "inline"]);
  assert.deepEqual(await read("a.png", ""), ["application/octet-stream", "attachment"]);
  assert.deepEqual(await read("b.png"), ["application/octet-stream", "attachment"]);
});

test("someone in a browser gets a page when something is wrong", async t => {
  const { call } = setup(t);
  const response = await call("/tracker/" + crypto.randomUUID());
  assert.equal(response.status, 404);
  assert.match(response.headers.get("Content-Type"), /html/);
  assert.match(await response.text(), /Nothing here/);
});

test("the team asks, the reporter answers and the report returns to the queue", async t => {
  const { send, get, call, markdown, pending, post } = setup(t);
  const sent = await report({ "a.txt": "abc" });
  const { report: address } = await (await send(sent)).json();
  const [item] = await pending();
  assert.deepEqual(item, { id: sent.fields.id, ref: "#1", reporter: "one", status: "received", missing: 0,
    received: item.received, revision: item.revision });
  const path = "/sync/reports/" + item.id;
  assert.equal((await call(path, { who: sync })).status, 412);
  const read = await get(path, { who: sync, revision: item.revision });
  assert.equal(read.markdown, sent.markdown);
  assert.deepEqual(read.files.map(f => [f.path, f.size, f.missing]), [["attachments/a.txt", 3, false]]);
  const file = await call(path + "/files/attachments%2Fa.txt", { who: sync, revision: item.revision });
  assert.equal(await file.text(), "abc");

  assert.equal((await post(path + "/messages", { text: " " }, item.revision)).status, 400);
  assert.equal((await post(path + "/messages", null, item.revision)).status, 400);
  assert.equal((await post(path + "/messages", { text: "Which?" }, item.revision, sender)).status, 404);
  const races = await Promise.all([1, 2].map(() => post(path + "/messages", { text: "Which screen?" }, item.revision)));
  assert.deepEqual(races.map(r => r.status).sort(), [200, 412]);
  assert.deepEqual(await pending(), []);
  assert.equal((await get(address)).needsReply, true);

  const reply = "---\nid: 5f0c4c0e-54a3-4c9c-9b7e-3a3ce9f2a911\n---\nThe board";
  assert.equal((await markdown(reply, address)).status, 204);
  assert.equal((await markdown(reply, address)).status, 204);
  assert.equal((await markdown(reply + "!", address)).status, 409);
  const { messages, needsReply } = await get(address);
  assert.deepEqual(messages.map(m => [m.from, m.text]), [["team", "Which screen?"], ["reporter", "The board"]]);
  assert.equal(needsReply, false);
  const [again] = await pending();
  const done = await post(path + "/status", { status: "resolved" }, again.revision);
  assert.equal((await done.json()).status, "resolved");
  assert.equal((await post(path + "/status", { status: "toString" }, again.revision)).status, 412);
  assert.equal((await get(address)).status, "Resolved");
  assert.equal((await call(address, { method: "POST", body: "PK", type: "application/zip" })).status, 415);
});

test("the reply form works only from this site", async t => {
  const { send, call, get } = setup(t);
  const { report: address, page } = await (await send(await report())).json();
  const [, id] = /name="id" value="([^"]+)"/.exec(await (await call(page)).text());
  const submit = (from, text = "Yes & no") => call(page + "/reply", { method: "POST", from,
    type: "application/x-www-form-urlencoded", body: String(new URLSearchParams({ id, text })) });
  for (const from of [undefined, "null", origin + ".evil.example"]) assert.equal((await submit(from)).status, 403);
  const done = await submit(origin);
  assert.deepEqual([done.status, done.headers.get("Location")], [303, new URL(page).pathname + "#reply"]);
  assert.equal((await submit(origin)).status, 303);
  assert.deepEqual((await get(address)).messages.map(m => m.text), ["Yes & no"]);
  assert.match(await (await call(page)).text(), /Yes &amp; no/);
});

test("removing keeps only the ID", async t => {
  const { send, call, get, pending, db, env, objects } = setup(t);
  const sent = await report({ "a.txt": "abc" });
  const { report: address } = await (await send(sent)).json();
  assert.equal((await call(address, { method: "DELETE" })).status, 204);
  assert.equal((await call(address)).status, 410);
  assert.equal((await send(sent)).status, 410);
  assert.deepEqual([(await get("/reports")).reports, await pending()], [[], []]);
  assert.doesNotMatch(JSON.stringify(db.prepare("SELECT * FROM reports").all()), /Example|a\.txt/);
  db.exec("UPDATE objects SET purge_after=0 WHERE purge_after IS NOT NULL");
  await cleanup(env);
  assert.equal(objects.size, 0);
  assert.equal((await (await send(await report())).json()).ref, "#2");
});

test("older rows stay as they are and out of sight", async t => {
  const db = new DatabaseSync(":memory:");
  t.after(() => db.close());
  migrate(db, "", "0003_requests.sql");
  const id = crypto.randomUUID();
  db.prepare(`INSERT INTO reports (storage_id,id,subject,received,manifest,progress,revision,ready,updated)
    VALUES('s',?,'one','2026-12-20','{"message":"Old"}','[]','r',1,0)`).run(id);
  const before = { ...db.prepare("SELECT * FROM reports").get() };
  migrate(db, "0003_requests.sql");
  assert.deepEqual({ ...db.prepare("SELECT * FROM reports").get() }, { ...before, number: null, removed: 0 });

  const { db: live, get, call, markdown, env } = setup(t);
  live.prepare(`INSERT INTO reports (storage_id,id,subject,received,manifest,progress,revision,ready,updated)
    VALUES('s',?,'one','2026-12-20','{"message":"Old"}','[]','r',0,0)`).run(id);
  await cleanup(env);
  assert.deepEqual((await get("/reports")).reports, []);
  assert.equal((await call("/reports/" + id)).status, 404);
  assert.equal((await markdown(`---\nid: ${id}\n---\nNew`)).status, 409);
  assert.equal(live.prepare("SELECT manifest FROM reports").get().manifest, '{"message":"Old"}');
});
