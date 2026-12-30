import assert from "node:assert/strict";
import { createHash, generateKeyPairSync, sign } from "node:crypto";
import { readFileSync } from "node:fs";
import test from "node:test";
import { assertion, attest, decode } from "../appattest.mjs";
import { deviceRoute, linkRoute } from "../device.mjs";
import { handle } from "../storage.mjs";
import worker from "../worker.mjs";
import { local } from "./local.mjs";

const origin = "https://feedback.fulbloom.com";
const app = "1234567890.com.fulbloom.ufb";
const sha256 = (...parts) => createHash("sha256").update(Buffer.concat(parts.map(p => Buffer.from(p)))).digest();

function cbor(value) {
  const head = (kind, n) => n < 24 ? Buffer.from([kind << 5 | n]) : n < 256 ? Buffer.from([kind << 5 | 24, n]) :
    Buffer.from([kind << 5 | 25, n >> 8, n & 255]);
  if (typeof value === "string") return Buffer.concat([head(3, Buffer.byteLength(value)), Buffer.from(value)]);
  if (Buffer.isBuffer(value)) return Buffer.concat([head(2, value.length), value]);
  if (Array.isArray(value)) return Buffer.concat([head(4, value.length), ...value.map(cbor)]);
  const entries = Object.entries(value);
  return Buffer.concat([head(5, entries.length), ...entries.flat().map(cbor)]);
}

// Apple's own example, from the page that it names. An operating system's executable made it.
const example = JSON.parse(readFileSync(new URL("attestation.json", import.meta.url)));
const bytes = name => Buffer.from(example[name], "base64");
const object = (change = {}) => cbor({ fmt: "apple-appattest", authData: bytes("data"),
  attStmt: { x5c: [bytes("leaf"), bytes("issuer")], receipt: Buffer.alloc(0) }, ...change });
const good = { key: bytes("key"), hash: Buffer.from(example.hash), apps: [{ id: example.app, installed: [1] }],
  now: new Date("2026-04-21T12:00:00Z") };

test("Apple's example is accepted, and any change to it is not", () => {
  const publicKey = attest(object(), good);
  assert.ok(sha256(publicKey.subarray(-65)).equals(good.key));
  const refuse = (change, reason, proof = object()) => assert.throws(() => attest(proof, { ...good, ...change }), reason);
  refuse({ apps: [{ id: example.app, installed: [2, 3] }] }, /accepted way/);
  refuse({ hash: Buffer.from("other") }, /something else/);
  refuse({ apps: [{ id: app, installed: [1] }] }, /different app/);
  // It came from a phone, so nothing about a Mac is asked.
  attest(object(), { ...good, apps: [{ id: app, installed: [2] }, { id: example.app, installed: [1], mac: true }] });
  refuse({ key: Buffer.alloc(32) }, /different key/);
  refuse({ now: new Date("2026-05-01") }, /expired/);
  refuse({ now: new Date("2026-04-01") }, /expired/);
  refuse({}, /something else/, object({ authData: Buffer.concat([bytes("data").subarray(0, 36), Buffer.from([1]), bytes("data").subarray(37)]) }));
  refuse({}, /Apple/, object({ attStmt: { x5c: [bytes("leaf"), bytes("leaf")] } }));
  refuse({}, /unexpected/, object({ attStmt: { x5c: [bytes("leaf")] } }));
  refuse({}, /unexpected/, object({ fmt: "none" }));
  refuse({}, /cut short/, object().subarray(0, 900));
  refuse({}, /./, Buffer.alloc(0));
});

test("hostile data can't exhaust the reader", () => {
  assert.throws(() => decode(Buffer.alloc(5000, 0x81)), /deeply/);
  assert.throws(() => decode(Buffer.from([0x9a, 255, 255, 255, 255])), /unexpected/);
  assert.throws(() => decode(Buffer.from([0x5a, 255, 255, 255, 255])), /short/);
});

/** A phone whose key was accepted already, since only Apple can make the first proof. */
function phone(name, { from = app, category = 2 } = {}) {
  const { privateKey, publicKey } = generateKeyPairSync("ec", { namedCurve: "P-256" });
  const spki = publicKey.export({ type: "spki", format: "der" });
  const key = sha256(spki.subarray(-65)).toString("base64");
  let count = 0;
  const prove = challenge => {
    const counter = Buffer.alloc(4);
    counter.writeUInt32BE(++count);
    const installed = Buffer.alloc(4);
    installed.writeUInt32LE(category);
    const data = Buffer.concat([sha256(from), Buffer.from([0]), counter,
      category ? cbor({ apple_validation_category_01: installed }) : Buffer.alloc(0)]);
    const signature = sign("sha256", sha256(data, sha256(challenge)), privateKey);
    return cbor({ signature, authenticatorData: data }).toString("base64");
  };
  return { name, key, spki, prove, subject: sha256("device:" + key).toString("hex") };
}

function setup(t) {
  const { db, env } = local();
  t.after(() => db.close());
  t.mock.method(console, "warn", () => {});
  env.APP_TEAM = "1234567890";
  const request = (path, { method = "GET", token, body, type, from } = {}) => {
    const headers = {};
    if (token) headers.Authorization = "Bearer " + token;
    if (type) headers["Content-Type"] = type;
    if (from) headers.Origin = from;
    return new Request(new URL(path, origin), { method, body, headers });
  };
  // Go through the Worker, so that its own checks apply too.
  const call = (path, options) => worker.fetch(request(path, options), env);
  const post = (path, value) => call(path, { method: "POST", body: JSON.stringify(value), type: "application/json" });
  const challenge = async () => (await (await call("/device/challenge")).json()).challenge;
  const accept = device => db.prepare("INSERT INTO devices VALUES(?,?,0,0,NULL)").run(device.subject, device.spki.toString("base64"));
  const start = async (device, step = "token") => {
    const text = await challenge();
    return post("/device/" + step, { key: device.key, challenge: text, proof: device.prove(text) });
  };
  const known = async (...options) => {
    const device = phone(...options);
    accept(device);
    const answer = await (await start(device)).json();
    return { ...device, ...answer, token: answer.access_token };
  };
  const link = (url, person, options) => linkRoute(request(url, options), env, person);
  const as = (path, subject, options) => handle(request(path, options), env, { kind: "user", subject });
  return { db, env, call, post, challenge, accept, start, known, link, as };
}

const text = "text/markdown";

test("a genuine phone sends and follows its own feedback", async t => {
  const { call, known } = setup(t);
  const one = await known("one"), two = await known("two");
  assert.equal(one.reporter, one.subject);
  assert.equal(one.person, undefined);
  assert.deepEqual([one.token_type, one.expires_in], ["Bearer", 900]);
  const site = await (await call("/device/.well-known/ufb.json", one)).json();
  // Everything that the token works for is under the resource.
  assert.equal(site.send.url, origin + "/device/feedback");
  const file = "---\nfiles:\n  - path: attachments/a.txt\n    later: \"true\"\n" +
    `    sha256: ${"0".repeat(64)}\n    size: "1"\n---\nHello`;
  const sent = await call(site.send.url, { ...one, method: "POST", body: file, type: text });
  assert.equal(sent.status, 200);
  const { report: address, page, uploads } = await sent.json();
  assert.ok(address.startsWith(origin + "/device/reports/"));
  assert.ok(uploads["attachments/a.txt"].startsWith(address + "/files/"));
  assert.ok(page.startsWith(origin + "/tracker/"));
  const { reports } = await (await call(site.tracker.reports, one)).json();
  assert.deepEqual(reports.map(item => item.report), [address]);
  assert.equal((await call(address, one)).status, 200);
  assert.equal((await call(address, two)).status, 404);
  const refused = await call(address);
  assert.deepEqual([refused.status, refused.headers.get("WWW-Authenticate")], [401, "Bearer"]);
});

test("anyone can read how to prove a phone", async t => {
  const { call } = setup(t);
  const answer = await call("/device/.well-known/ufb.json");
  assert.equal(answer.status, 200);
  const { send, identity } = await answer.json();
  assert.deepEqual(identity, { required: true, resource: origin + "/device/",
    device: { "apple-app-attest": { url: origin + "/device/" } } });
  assert.ok(send.url.startsWith(identity.resource));
  assert.equal((await call("/device/.well-known/ufb.json", { token: "made.up" })).status, 401);
});

test("the first app version keeps working", async t => {
  const { call, accept, start, known } = setup(t);
  const one = phone("one");
  accept(one);
  const { token, seconds, reporter } = await (await start(one, "session")).json();
  assert.deepEqual([seconds, reporter], [900, one.subject]);
  const described = await call("/device/.well-known/ufb.json", { token });
  assert.equal(described.headers.get("X-UFB-Reporter"), one.subject);
  // It adds /device to each address itself.
  assert.equal((await described.json()).send.url, origin + "/feedback");
  const { report } = await (await call("/device/feedback", { token, method: "POST", body: "Hello", type: text })).json();
  assert.ok(report.startsWith(origin + "/reports/"));
  assert.equal((await call(report.replace(origin, "/device"), { token })).status, 200);
  const two = await known("two");
  assert.equal((await call(report.replace(origin, "/device"), two)).status, 404);
});

test("a phone reaches nothing else", async t => {
  const { call, known } = setup(t);
  const one = await known("one");
  for (const path of ["/device/sync/reports", "/device/tracker", "/device/security", "/device/link", "/device/",
    "/device//sync/reports", "/device/reports/../sync/reports", "/device/device/challenge", "/device/reportsx"])
    assert.equal((await call(path, one)).status, 404, path);
  // A phone's session means nothing outside /device/.
  for (const path of ["/tracker", "/reports", "/sync/reports", "/link", "/device/../sync/reports", "/device/%2e%2e/reports"])
    assert.equal((await call(path, one)).status, 403, path);
});

test("proofs work once, for this app, from TestFlight", async t => {
  const { env, post, challenge, accept, start } = setup(t);
  const device = phone("one");
  assert.equal((await start(device)).status, 404);
  accept(device);
  const words = await challenge();
  const sent = { key: device.key, challenge: words, proof: device.prove(words) };
  assert.equal((await post("/device/token", sent)).status, 200);
  assert.equal((await post("/device/token", sent)).status, 403);
  assert.equal((await post("/device/token", { ...sent, proof: device.prove("other") })).status, 403);
  assert.equal((await post("/device/token", { ...sent, challenge: "made.up" })).status, 400);
  assert.equal((await post("/device/token", { ...sent, proof: "AAAA" })).status, 403);
  assert.equal((await post("/device/token", null)).status, 400);
  assert.equal((await post("/device/keys", sent)).status, 403);
  for (const [options, status] of [[{ from: "1234567890.com.example" }, 403], [{ category: 4 }, 403],
    [{ category: 3 }, 403], [{ category: 0 }, 200]]) {
    const other = phone("other", options);
    accept(other);
    assert.equal((await start(other)).status, status, JSON.stringify(options));
  }
  // The tracker's settings can name more of the team's apps.
  const example = (name, category) => phone(name, { from: "1234567890.com.example." + name, category });
  const unknown = example("one", 2);
  accept(unknown);
  assert.equal((await start(unknown)).status, 403);
  env.APP_BUNDLES = "com.example.one, com.example.two:developer,not an app";
  for (const [name, category, status] of [["one", 2, 200], ["one", 3, 403], ["two", 2, 200], ["two", 3, 200],
    ["two", 4, 403], ["three", 3, 403]]) {
    const other = example(name, category);
    accept(other);
    assert.equal((await start(other)).status, status, `${name} ${category}`);
  }
  delete env.APP_BUNDLES;
  const impostor = { ...phone("two"), key: device.key };
  assert.equal((await start(impostor)).status, 403);
  assert.throws(() => assertion(Buffer.alloc(0), {}));
});

test("tokens end, and are good for one purpose", async t => {
  const { call, known, challenge, db } = setup(t);
  const one = await known("one");
  const get = token => call("/device/reports", { token });
  assert.equal((await get(one.token)).status, 200);
  assert.equal((await get(await challenge())).status, 401);
  assert.equal((await get(one.token.replace(/.$/, c => c === "A" ? "B" : "A"))).status, 401);
  assert.equal((await get(one.token.replace(one.subject, "0".repeat(64)))).status, 401);
  t.mock.timers.enable({ apis: ["Date"], now: Date.now() + 16 * 60_000 });
  assert.equal((await get(one.token)).status, 401);
  t.mock.timers.reset();
  db.prepare("DELETE FROM devices WHERE subject=?").run(one.subject);
  assert.equal((await get(one.token)).status, 401);
});

test("a person links their phone and gets its feedback", async t => {
  const { call, known, start, link, as } = setup(t);
  const one = await known("one"), person = "a".repeat(64), other = "b".repeat(64);
  await call("/device/feedback", { ...one, method: "POST", body: "Before", type: text });
  await as("/feedback", person, { method: "POST", body: "Mine", type: text });
  const { url } = await (await call("/device/link", { ...one, method: "POST" })).json();
  assert.ok(url.startsWith(origin + "/link?code="));
  assert.match(await (await link(url, person)).text(), /Is this your phone\?/);
  assert.equal((await link(url, person, { method: "POST", from: "https://example.org" })).status, 403);
  assert.equal((await link(url, person, { method: "POST" })).status, 403);
  assert.deepEqual((await (await as("/reports", person)).json()).reports.map(({ ref }) => ref), ["#1"]);
  assert.match(await (await link(url, person, { method: "POST", from: origin })).text(), /Phone linked/);
  await call("/device/feedback", { ...one, method: "POST", body: "After", type: text });
  assert.deepEqual((await (await as("/reports", person)).json()).reports.map(({ ref }) => ref).sort(), ["#1", "#2", "#3"]);
  assert.equal((await (await call("/device/reports", one)).json()).reports.length, 3);
  // The phone keeps its own name, so the app can match what it sent before.
  const renewed = await (await start(one)).json();
  assert.deepEqual([renewed.reporter, renewed.person], [one.subject, person]);
  assert.match(await (await link(url, other, { method: "POST", from: origin })).text(), /already linked/);
  assert.match(await (await link(url, person)).text(), /Phone linked/);
  assert.match(await (await link("/link?code=" + one.token, person)).text(), /expired/);
  assert.match(await (await link("/link", person)).text(), /expired/);
});

test("phones have to sign in when no team is set", async t => {
  const { env, call } = setup(t);
  delete env.APP_TEAM;
  assert.equal((await call("/device/challenge")).status, 403);
});
