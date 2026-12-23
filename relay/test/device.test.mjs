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
const good = { key: bytes("key"), hash: Buffer.from(example.hash), app: example.app,
  now: new Date("2026-04-21T12:00:00Z"), installed: 1 };

test("Apple's example is accepted, and any change to it is not", () => {
  const publicKey = attest(object(), good);
  assert.ok(sha256(publicKey.subarray(-65)).equals(good.key));
  const refuse = (change, reason, proof = object()) => assert.throws(() => attest(proof, { ...good, ...change }), reason);
  refuse({ installed: undefined }, /TestFlight/);
  refuse({ hash: Buffer.from("other") }, /something else/);
  refuse({ app }, /different app/);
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
  const session = async device => {
    const text = await challenge();
    return post("/device/session", { key: device.key, challenge: text, proof: device.prove(text) });
  };
  const known = async (...options) => {
    const device = phone(...options);
    accept(device);
    return { ...device, ...await (await session(device)).json() };
  };
  const link = (url, person, options) => linkRoute(request(url, options), env, person);
  const as = (path, subject) => handle(request(path), env, { kind: "user", subject });
  return { db, env, call, post, challenge, accept, session, known, link, as };
}

const text = "text/markdown";

test("a genuine phone sends and follows its own feedback", async t => {
  const { call, known } = setup(t);
  const one = await known("one"), two = await known("two");
  assert.equal(one.reporter, one.subject);
  assert.equal(one.person, undefined);
  const site = await (await call("/device/.well-known/ufb.json", one)).json();
  assert.equal(site.send.url, origin + "/feedback");
  const sent = await call("/device/feedback", { ...one, method: "POST", body: "Hello", type: text });
  assert.equal(sent.status, 200);
  const { report } = await sent.json();
  assert.ok(report.startsWith(origin + "/reports/"));
  const address = report.replace(origin, "/device");
  assert.equal((await call(address, one)).status, 200);
  assert.equal((await call(address, two)).status, 404);
  assert.equal((await call(address)).status, 401);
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
  const { post, challenge, accept, session } = setup(t);
  const device = phone("one");
  assert.equal((await session(device)).status, 404);
  accept(device);
  const words = await challenge();
  const sent = { key: device.key, challenge: words, proof: device.prove(words) };
  assert.equal((await post("/device/session", sent)).status, 200);
  assert.equal((await post("/device/session", sent)).status, 403);
  assert.equal((await post("/device/session", { ...sent, proof: device.prove("other") })).status, 403);
  assert.equal((await post("/device/session", { ...sent, challenge: "made.up" })).status, 400);
  assert.equal((await post("/device/session", { ...sent, proof: "AAAA" })).status, 403);
  assert.equal((await post("/device/session", null)).status, 400);
  assert.equal((await post("/device/keys", sent)).status, 403);
  for (const [options, status] of [[{ from: "1234567890.com.example" }, 403], [{ category: 4 }, 403],
    [{ category: 3 }, 403], [{ category: 0 }, 200]]) {
    const other = phone("other", options);
    accept(other);
    assert.equal((await session(other)).status, status, JSON.stringify(options));
  }
  const impostor = { ...phone("two"), key: device.key };
  assert.equal((await session(impostor)).status, 403);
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
  const { call, known, session, link, as } = setup(t);
  const one = await known("one"), person = "a".repeat(64), other = "b".repeat(64);
  await call("/device/feedback", { ...one, method: "POST", body: "Before", type: text });
  const { url } = await (await call("/device/link", { ...one, method: "POST" })).json();
  assert.ok(url.startsWith(origin + "/link?code="));
  assert.match(await (await link(url, person)).text(), /Is this your phone\?/);
  assert.equal((await link(url, person, { method: "POST", from: "https://example.org" })).status, 403);
  assert.equal((await link(url, person, { method: "POST" })).status, 403);
  assert.deepEqual((await (await as("/reports", person)).json()).reports, []);
  assert.match(await (await link(url, person, { method: "POST", from: origin })).text(), /Phone linked/);
  await call("/device/feedback", { ...one, method: "POST", body: "After", type: text });
  assert.equal((await (await as("/reports", person)).json()).reports.length, 2);
  assert.equal((await (await call("/device/reports", one)).json()).reports.length, 2);
  // The phone keeps its own name, so the app can match what it sent before.
  const renewed = await (await session(one)).json();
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
