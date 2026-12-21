import { test } from "node:test";
import assert from "node:assert/strict";
import { discover, evaluateSendChecks, parseDestination } from "../discovery.js";
import { destinationSchema } from "../routes.js";
import { Client } from "../client.js";

const form = {
  method: "form",
  url: "/feedback",
  auth: "none",
  accepts: ["text"],
};
const response = (entry) => Response.json({ $schema: destinationSchema, delivery: [entry] });

test("discover a send-only site without copying identifiers", async () => {
  for (const input of [
    "example.org",
    "https://example.org/private?key=secret#id",
  ]) {
    const site = await discover(input, (url, options) => {
      assert.equal(url, "https://example.org/.well-known/ufb.json");
      assert.equal(options.method, "GET");
      assert.equal(options.credentials, "omit");
      assert.equal(options.redirect, "error");
      assert.equal(options.referrerPolicy, "no-referrer");
      return response(form);
    });
    assert.equal(site.delivery[0].url, "https://example.org/feedback");
    assert.equal(site.tracker, undefined);
  }
});

test("keep discovered API prefixes and fail closed for unsupported authorization", async () => {
  const method = { ...form, method: "resumable", url: "/service/ufb" };
  const site = await discover("example.org", () => response(method));
  assert.equal(
    Client.forDestination(site.delivery[0]).url("submit"),
    "https://example.org/service/ufb/submissions",
  );
  assert.throws(() => Client.forDestination({ ...method, auth: "oauth2" }));
  for (const patch of [
    { auth: "oauth2" },
    { auth: "unknown" },
    { url: "//other.test" },
    { url: "https://other.test/" },
    { url: "javascript:x" },
    { accepts: [] },
  ])
    await assert.rejects(
      discover("example.org", () => response({ ...form, ...patch })),
    );
  await assert.rejects(
    discover("example.org", () =>
      response({ ...form, extra: "a".repeat(32768) }),
    ),
  );
});

test("reject an unknown schema even if the legacy version matches", async () => {
  for (const schema of [undefined, "https://other.example/2026.12.20/destination.schema.json"]) {
    await assert.rejects(discover("example.org", () =>
      Response.json({ $schema: schema, ufb: "2026.12.20", delivery: [form] })),
      /Unsupported UFB site description/);
  }
});

test("offline and explicit discovery return the same validated rules", async () => {
  const rule = { id: "clip", ifMissing: "video", message: "Include a clip?" };
  const doc = { $schema: destinationSchema, delivery: [form] };
  const input = "http://[::1]:8080";
  for (const sendChecks of [undefined, {}, Array(17).fill(rule), [null, { ...rule, extra: true }, rule]]) {
    const descriptor = { ...doc, sendChecks };
    const site = parseDestination(input, JSON.stringify(descriptor));
    assert.deepEqual(await discover(input, () => Response.json(descriptor)), site);
    assert.deepEqual(site.sendChecks, sendChecks?.length === 3 ? [rule] : []);
    assert.equal(evaluateSendChecks("", [], [], site.sendChecks).length, site.sendChecks.length);
  }
});

test("bound offline parsing by UTF-8 bytes and enforce schema and origin", () => {
  const doc = { $schema: destinationSchema, delivery: [form], extra: "😀" };
  const text = JSON.stringify(doc);
  const max = text.padEnd(32768 - 2);
  assert.deepEqual(parseDestination("example.org", max).sendChecks, []);
  assert.throws(() => parseDestination("example.org", max + " "));
  assert.throws(() => parseDestination("http://example.org", text));
  assert.throws(() => parseDestination("example.org", text.replace(destinationSchema, "other")));
  assert.throws(() => parseDestination("example.org", text.replace("/feedback", "https://other.test/")));
});

test("reject unsafe inputs before lookup and reject redirected or cross-origin responses", async () => {
  let calls = 0;
  for (const input of ["http://example.org", "https://user@example.org", "file:///tmp"])
    await assert.rejects(discover(input, () => { calls++; return response(form); }));
  assert.equal(calls, 0);
  for (const [key, value] of [["redirected", true], ["url", "https://other.test/"]])
    await assert.rejects(discover("example.org", () => Object.defineProperty(response(form), key, { value })));
});
