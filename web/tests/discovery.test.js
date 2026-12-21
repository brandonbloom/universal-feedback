import { test } from "node:test";
import assert from "node:assert/strict";
import { discover } from "../discovery.js";
import { version } from "../routes.js";
import { Client } from "../client.js";

const form = {
  method: "form",
  url: "/feedback",
  auth: "none",
  accepts: ["text"],
};
const response = (entry) => Response.json({ ufb: version, delivery: [entry] });

test("discover a send-only site without copying identifiers", async () => {
  for (const input of [
    "example.org",
    "https://example.org/private?key=secret#id",
  ]) {
    const site = await discover(input, (url, options) => {
      assert.equal(url, "https://example.org/.well-known/ufb.json");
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
