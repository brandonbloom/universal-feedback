import test from "node:test";
import assert from "node:assert/strict";
import { DatabaseSync } from "node:sqlite";
import { packReport, readReport, withoutFiles, writeReport } from "../../web/report.js";
import { codeOf, readCode } from "../code.mjs";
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
  /** The code of the nth report that anyone sent. */
  const code = n => codeOf(db.prepare("SELECT storage_id FROM reports ORDER BY rowid LIMIT 1 OFFSET ?").get(n - 1).storage_id);
  return { code, db, env, objects, call, get, send, markdown, pending, post };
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
  const { send, get, call, objects, code } = setup(t);
  const sent = await report({ "Größe #1.txt": "abc" });
  const answer = await (await send(sent)).json();
  assert.deepEqual(answer, { ref: "#1", report: `${origin}/reports/${sent.fields.id}`, page: `${origin}/tracker/${code(1)}#1` });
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
  assert.equal((await (await send(sent, other)).json()).ref, "#1");
  await markdown("---\nsubject: Theirs\n---\nHi", "/feedback", other);
  assert.equal((await get("/reports")).reports.length, 1);
  assert.doesNotMatch(await (await call("/tracker")).text(), /Theirs/);
});

test("tracker pages show the originating app only when supplied by the report", async t => {
  const { markdown, call, send } = setup(t);
  const boss = { kind: "user", subject: "boss", team: true };
  const { page } = await (await markdown('---\napp: "Calendar & <notes>"\n---\nSwipe between days.')).json();
  const facts = html => html.match(/<div class="facts">([^]*?)<\/div>/)[1];
  const render = async (path, who = sender) => {
    const response = await call(path, { who });
    assert.equal(response.status, 200, path);
    return response.text();
  };

  // No subject, and a quoted YAML value such as embedded reports send.
  for (const path of [page, "/tracker"]) {
    const html = await render(path);
    assert.match(facts(html), /App: <bdi>Calendar &amp; &lt;notes&gt;<\/bdi>/);
    assert.match(html.split("</nav>")[0], /<bdi>Calendar &amp; &lt;notes&gt;<\/bdi> · /);
    assert.doesNotMatch(html, /Calendar & <notes>/);
  }
  assert.match(facts(await render(page, boss)), /App: <bdi>Calendar &amp; &lt;notes&gt;<\/bdi>/);

  const withAttachment = await writeReport({
    message: "The image is wrong.",
    fields: { app: "Gallery", subject: "Image" },
    files: [new File(["abc"], "example.txt")],
  });
  const attached = await (await send(withAttachment)).json();
  assert.match(facts(await render(attached.page)), /App: <bdi>Gallery<\/bdi>/);
  for (const source of ["No app metadata", "---\napp: '   '\n---\nBlank app", "---\napp: [One, Two]\n---\nNontext app"]) {
    const { page } = await (await markdown(source)).json();
    assert.doesNotMatch(facts(await render(page)), /App:/);
  }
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
  const { markdown, call, code, db, pending, post } = setup(t);
  const page = async path => (await call(path)).text();
  const listed = html => [...html.split("</nav>")[0].matchAll(/<bdi>([^<]*)/g)].map(([, name]) => name);
  await markdown("---\nsubject: Theirs\n---\nApple", "/feedback", other);
  const old = await (await markdown("---\nsubject: Oldest\n---\nAn apple & 100%")).json();
  for (let i = 0; i < 51; i++) await markdown(`---\nsubject: Later ${i}\n---\nHi`);
  db.exec("UPDATE reports SET received=printf('2026-12-20T00:00:00.%03dZ', rowid)");
  assert.deepEqual(listed(await page("/tracker?q=APPLE")), ["Oldest"]);
  assert.deepEqual(listed(await page("/tracker?q=100%25")), ["Oldest"]);
  assert.deepEqual(listed(await page("/tracker?q=%231")), ["Oldest"]);
  assert.deepEqual(listed(await page("/tracker?q=" + code(2).toLowerCase())), ["Oldest"]);
  assert.deepEqual(listed(await page("/tracker?q=" + code(1))), []);
  assert.match(await page("/tracker?q=%3Cb%3E"), /Nothing matches “&lt;b&gt;”/);
  assert.match(await page("/tracker?q=Later"), /href="\/tracker\?after=[^"&]+&amp;q=Later">Older/);

  const direct = await page(new URL(old.page).pathname);
  assert.deepEqual(listed(direct), ["Oldest"]);
  assert.match(direct, /Newest reports/);
  const item = (await pending()).find(({ ref }) => ref === code(2));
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
  const { send, get, call, code, markdown, pending, post } = setup(t);
  const sent = await report({ "a.txt": "abc" });
  const { report: address } = await (await send(sent)).json();
  const [item] = await pending();
  assert.deepEqual(item, { id: sent.fields.id, ref: code(1), reporter: "one", status: "received", missing: 0,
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
  assert.equal((await call(address, { method: "POST", body: "{}", type: "application/json" })).status, 415);
});

test("a reply can bring files, now or later, and they stay beside the original", async t => {
  const { send, call, get, pending, post, db, env, objects } = setup(t);
  const sent = await report({ "a.txt": "original" });
  const { report: address } = await (await send(sent)).json();
  const original = await (await call(address + "/bundle")).arrayBuffer();
  const say = async (reply, who) => {
    const body = await packReport(reply, true);
    return call(address, { who, method: "POST", body, type: body.type });
  };

  // The same name as in the original, and no words.
  const first = await report({ "a.txt": "added" }, "");
  assert.equal((await say(first, other)).status, 404);
  assert.equal((await say(first)).status, 204);
  assert.equal((await say(first)).status, 204);
  assert.equal((await say(await report({ "more.txt": "more" }, ""))).status, 204);
  const changed = await writeReport({ message: "", fields: { id: first.fields.id }, files: [new File(["changed"], "a.txt")] });
  assert.equal((await say(changed)).status, 409);

  const late = await report({ "clip.mov": "movie", "b.txt": "bee" }, "And this");
  const waiting = await say(await withoutFiles(late));
  assert.equal(waiting.status, 200);
  const { uploads } = await waiting.json();
  assert.deepEqual(Object.keys(uploads), ["attachments/b.txt", "attachments/clip.mov"]);
  const put = (path, body, who) => call(uploads[path], { who, method: "PUT", body });
  assert.equal((await put("attachments/clip.mov", "wrong")).status, 400);
  assert.equal((await put("attachments/clip.mov", "movie", other)).status, 404);
  assert.equal((await pending())[0].missing, 2);
  const both = await Promise.all([put("attachments/clip.mov", "movie"), put("attachments/b.txt", "bee")]);
  assert.deepEqual(both.map(({ status }) => status), [204, 204]);
  assert.equal((await pending())[0].missing, 0);

  const item = await get(address);
  assert.deepEqual(item.missing, []);
  const [one, , two] = item.messages;
  assert.deepEqual(Object.keys(one), ["id", "time", "from", "text", "bundle"]);
  assert.deepEqual([one.text, two.text], ["", "And this"]);
  const saved = await readReport(await (await call(two.bundle)).blob());
  assert.equal(await saved.files.get("attachments/clip.mov").text(), "movie");
  assert.equal((await call(two.bundle, { who: other })).status, 404);
  assert.deepEqual(await (await call(address + "/bundle")).arrayBuffer(), original);
  assert.equal(await (await call(`${address}/files/attachments%2Fa.txt`)).text(), "original");
  assert.equal(await (await call(`${address}/messages/${one.id}/files/attachments%2Fa.txt`)).text(), "added");
  for (const path of [`/messages/${one.id}`, `/messages/${crypto.randomUUID()}/bundle`, `/messages/${one.id}/files/attachments%2Fno`])
    assert.equal((await call(address + path)).status, 404, path);

  const [{ id, revision }] = await pending();
  const read = await get("/sync/reports/" + id, { who: sync, revision });
  assert.deepEqual(read.files.map(({ path }) => path), ["attachments/a.txt"]);
  assert.deepEqual(read.messages[2].files.map(({ path, missing }) => [path, missing]), [["attachments/b.txt", false], ["attachments/clip.mov", false]]);
  const file = `/sync/reports/${id}/messages/${two.id}/files/attachments%2Fb.txt`;
  assert.equal(await (await call(file, { who: sync, revision })).text(), "bee");
  assert.equal((await call(file, { who: sync })).status, 412);
  assert.equal((await post(`/sync/reports/${id}/messages/${two.id}/status`, { status: "closed" }, revision)).status, 404);

  assert.equal((await call(address, { method: "DELETE" })).status, 204);
  assert.equal((await call(two.bundle)).status, 410);
  assert.doesNotMatch(JSON.stringify(db.prepare("SELECT * FROM reports").all()), /And this|clip/);
  db.exec("UPDATE objects SET purge_after=0 WHERE purge_after IS NOT NULL");
  await cleanup(env);
  assert.equal(objects.size, 0);
});

test("replies sent at the same time all arrive, and repeats fill in what was missing", async t => {
  const { markdown, call, get, db, env, objects } = setup(t);
  const { report: address } = await (await markdown("Hi")).json();
  const replies = await Promise.all(["one", "two", "three"].map(name => report({ [name]: name }, name)));
  const say = async reply => call(address, { method: "POST", body: await packReport(reply, true), type: "application/zip" });
  assert.deepEqual((await Promise.all(replies.map(say))).map(({ status }) => status), [204, 204, 204]);
  assert.equal((await get(address)).messages.length, 3);

  const whole = await report({ "late.txt": "late" });
  const without = await withoutFiles(whole);
  assert.equal((await say(without)).status, 200);
  assert.equal((await say({ ...without, files: whole.files })).status, 204);
  // Nothing that a conversation refers to expires.
  db.exec("UPDATE objects SET purge_after=0 WHERE purge_after IS NOT NULL");
  await cleanup(env);
  for (const { bundle } of (await get(address)).messages) assert.equal((await call(bundle)).status, 200);
  assert.equal(objects.size, 4);
});

test("a conversation from before replies had files goes on", async t => {
  const { send, call, get, markdown, db } = setup(t);
  const { report: address } = await (await send(await report({ "a.txt": "abc" }))).json();
  const old = { id: crypto.randomUUID(), time: "2026-12-20T00:00:00.000Z", from: "reporter", text: "Earlier" };
  db.prepare("UPDATE reports SET requests=?").run(JSON.stringify([old]));
  assert.deepEqual((await get(address)).messages, [old]);
  assert.equal((await markdown(`---\nid: ${old.id}\n---\nEarlier`, address)).status, 204);
  assert.equal((await markdown("Now", address)).status, 204);
  assert.deepEqual((await get(address)).messages.map(({ text }) => text), ["Earlier", "Now"]);
  assert.equal((await call(`${address}/messages/${old.id}/bundle`)).status, 404);
});

test("a report has a code for everyone and a number for its reporter", async t => {
  const { send, call, code } = setup(t);
  for (let i = 0; i < 3; i++) await send(await report(), other);
  const sent = await report();
  const { ref, page } = await (await send(sent)).json();
  assert.equal(ref, "#1", "Nobody learns how many others there are");
  assert.match(page, /\/tracker\/[0-9A-HJKMNP-TV-Z]{4}-[0-9A-HJKMNP-TV-Z]{4}#1$/);
  const { pathname } = new URL(page);
  const html = await (await call(page)).text();
  assert.ok(html.includes(">#1</span>") && html.includes(`>${code(4)}</span>`));

  // The number, the ID in older links, and a code as someone types it all lead to one address.
  for (const name of ["1", sent.fields.id, code(4).toLowerCase(), code(4).replace("-", "").replaceAll("0", "o").replaceAll("1", "l")]) {
    const response = await call(`/tracker/${name}?q=example`);
    assert.deepEqual([response.status, response.headers.get("Location")], [302, pathname + "?q=example#1"], name);
  }
  for (const name of [code(1), "2", "4", "0", "UUUU-UUUU", "7K3M"]) assert.equal((await call("/tracker/" + name)).status, 404, name);
  assert.equal((await call(page, { who: other })).status, 404);
  assert.equal((await call(`/reports/${sent.fields.id}`, { method: "DELETE" })).status, 204);
  assert.equal((await call(page)).status, 410);
  assert.equal((await (await send(await report())).json()).ref, "#2");
});

test("codes keep the start of the storage ID", () => {
  assert.equal(codeOf("00000000-0000-4000-8000-000000000000"), "0000-0000");
  assert.equal(codeOf("ffffffff-ffff-4fff-bfff-ffffffffffff"), "ZZZZ-ZZZZ");
  for (let i = 0; i < 100; i++) {
    const id = crypto.randomUUID();
    assert.equal(readCode(codeOf(id)), id.slice(0, 11));
  }
});

test("reports from before own numbers keep theirs, and the next one follows", async t => {
  const { markdown, get, db } = setup(t);
  for (const who of [other, other, sender]) await markdown("Hi", "/feedback", who);
  // As they were when everyone shared one count.
  db.exec("UPDATE reports SET own_number=NULL, number=rowid");
  migrate(db, "0006_own_numbers.sql");
  assert.equal((await get("/reports")).reports[0].ref, "#3");
  assert.equal((await (await markdown("Hi")).json()).ref, "#4");
  assert.equal((await (await markdown("Hi", "/feedback", other)).json()).ref, "#3");
});

test("the reply form works only from this site", async t => {
  const { send, call, get } = setup(t);
  const { report: address, page } = await (await send(await report())).json();
  const [, id] = /name="id" value="([^"]+)"/.exec(await (await call(page)).text());
  const submit = (from, text = "Yes & no") => call(new URL(page).pathname + "/reply", { method: "POST", from,
    type: "application/x-www-form-urlencoded", body: String(new URLSearchParams({ id, text })) });
  for (const from of [undefined, "null", origin + ".evil.example"]) assert.equal((await submit(from)).status, 403);
  const done = await submit(origin);
  assert.deepEqual([done.status, done.headers.get("Location")], [303, new URL(page).pathname + "#reply"]);
  assert.equal((await submit(origin)).status, 303);
  assert.deepEqual((await get(address)).messages.map(m => m.text), ["Yes & no"]);
  assert.match(await (await call(page)).text(), /Yes &amp; no/);
});

test("the reply form takes files, with or without words", async t => {
  const { send, call, get } = setup(t);
  const { report: address, page } = await (await send(await report({ "a.png": "original" }))).json();
  const submit = (text, files) => {
    const body = new FormData();
    body.set("id", crypto.randomUUID());
    body.set("text", text);
    // What a browser sends when nobody chose a file.
    for (const file of files ?? [new File([], "")]) body.append("files", file);
    const request = new Request(new URL(new URL(page).pathname + "/reply", origin), { method: "POST", body, headers: { Origin: origin } });
    return request.arrayBuffer().then(body => call(new URL(page).pathname + "/reply", { method: "POST", from: origin, type: request.headers.get("Content-Type"), body }));
  };
  assert.equal((await submit("Words")).status, 303);
  assert.equal((await submit(" ")).status, 303);
  assert.equal((await submit("", [new File(["one"], "a.png"), new File(["two"], "a.png")])).status, 303);
  const { messages } = await get(address);
  assert.deepEqual(messages.map(({ text, bundle }) => [text, Boolean(bundle)]), [["Words", false], ["", true]]);
  const saved = await readReport(await (await call(messages[1].bundle)).blob());
  assert.deepEqual([...saved.files.keys()], ["attachments/a (2).png", "attachments/a.png"]);
  const html = await (await call(page)).text();
  assert.ok(html.includes(`/messages/${messages[1].id}/files/attachments%2Fa%20(2).png?show`));
  assert.equal((await call(new URL(page).pathname + "/reply", { method: "POST", from: origin, type: "multipart/form-data; boundary=x", body: "junk" })).status, 400);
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
  assert.deepEqual({ ...db.prepare("SELECT * FROM reports").get() }, { ...before, number: null, removed: 0, own_number: null });

  const { db: live, get, call, markdown, env } = setup(t);
  live.prepare(`INSERT INTO reports (storage_id,id,subject,received,manifest,progress,revision,ready,updated)
    VALUES('s',?,'one','2026-12-20','{"message":"Old"}','[]','r',0,0)`).run(id);
  await cleanup(env);
  assert.deepEqual((await get("/reports")).reports, []);
  assert.equal((await call("/reports/" + id)).status, 404);
  assert.equal((await markdown(`---\nid: ${id}\n---\nNew`)).status, 409);
  assert.equal(live.prepare("SELECT manifest FROM reports").get().manifest, '{"message":"Old"}');
});

test("only an operator sees everyone's reports, and can't act as their reporter", async t => {
  const { markdown, send, call, code, get, db } = setup(t);
  const boss = { kind: "user", subject: "boss", team: true };
  await markdown("Mine alone", "/feedback", boss);
  const theirs = await writeReport({ message: "Theirs", fields: { subject: "From two", from: "<b>Kim" }, files: [new File(["abc"], "a.txt")] });
  const { report: address } = await (await send(theirs, other)).json();
  const page = async (path, who) => {
    const response = await call(path, { who });
    return { status: response.status, html: await response.text() };
  };

  const [own, its] = [code(1), code(2)];
  const list = await page("/tracker", boss);
  assert.match(list.html, /From two[^]*&lt;b&gt;Kim[^]*Mine alone/);
  const mine = await page("/tracker?mine=1", boss);
  assert.match(mine.html, /Mine alone/);
  assert.doesNotMatch(mine.html, /From two/);
  const open = await page("/tracker/" + its, boss);
  assert.match(open.html, /<strong><bdi>&lt;b&gt;Kim<\/bdi><\/strong>/);
  assert.doesNotMatch(open.html, /\/reply"|<textarea/);
  assert.ok(open.html.includes(`href="/reports/${its}/bundle"`));
  assert.equal(await (await call(`/reports/${its}/files/attachments%2Fa.txt`, { who: boss })).text(), "abc");
  assert.equal((await call(`/reports/${its}/bundle`, { who: boss })).status, 200);
  assert.match((await page("/tracker?q=theirs", boss)).html, /From two/);

  // Apps list only the operator's own, and nothing that changes a report works.
  assert.equal((await get("/reports", { who: boss })).reports.length, 1);
  for (const path of ["/reports/" + its, "/reports/2", new URL(address).pathname]) {
    assert.equal((await call(path, { who: boss })).status, 404);
    assert.equal((await call(path, { who: boss, method: "DELETE" })).status, 404);
    assert.equal((await markdown("Hi", path, boss)).status, 404);
    assert.equal((await call(path + "/files/attachments%2Fa.txt", { who: boss, method: "PUT", body: "abc" })).status, 404);
  }

  // A question for someone else doesn't wait for the operator.
  db.exec("UPDATE reports SET status='needs_info' WHERE subject='two'");
  const asked = await page("/tracker", boss);
  assert.doesNotMatch(asked.html, /Needs your reply/);
  assert.match(asked.html, /Needs information/);

  // Without the role, numbers and parameters reach nothing more.
  for (const path of ["/tracker/" + own, `/reports/${own}/bundle`, `/reports/${own}/files/a`, "/tracker?after=" + own, "/tracker/2"])
    assert.equal((await page(path, other)).status, 404, path);
  const theirList = await page("/tracker", other);
  assert.doesNotMatch(theirList.html, /Mine alone|Everyone/);
  assert.match(theirList.html, /My feedback/);
});

test("an operator can page through everyone's reports", async t => {
  const { markdown, call } = setup(t);
  for (let i = 1; i <= 52; i++) await markdown("Report " + i, "/feedback", i % 2 ? sender : other);
  const boss = { ...sender, team: true };
  const html = await (await call("/tracker", { who: boss })).text();
  const next = /href="(\/tracker\?after=[^"]+)">Older/.exec(html)[1];
  const older = await (await call(next.replaceAll("&amp;", "&"), { who: boss })).text();
  assert.equal(older.match(/<li/g).length, 2);
});
