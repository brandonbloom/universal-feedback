import { test } from "node:test";
import assert from "node:assert/strict";
import { Client } from "@fulbloom/ufb";

test("page session is explicit, pinned and reads a fresh token for each write", async (t) => {
  const previous = globalThis.location;
  t.after(() => {
    if (previous === undefined) delete globalThis.location;
    else globalThis.location = previous;
  });
  globalThis.location = new URL("http://example.test/");
  assert.throws(() => Client.forPageSession(() => "sample"));
  globalThis.location = new URL("https://example.test/");
  const requests = [];
  t.mock.method(globalThis, "fetch", async (url, options) => {
    requests.push({url, ...options});
    return new Response(null, {status: 204});
  });
  let token = "first";
  const client = Client.forPageSession(() => token);
  await client.capabilities();
  await client.request(client.api, "POST", {});
  token = "second";
  await client.request(client.api, "PUT", new Uint8Array(), true);
  assert.deepEqual(requests.map(r => r.headers.get("X-CSRF-Token")), [null, "first", "second"]);
  for (const r of requests) {
    assert.equal(r.url, "https://example.test/ufb");
    assert.equal(r.redirect, "error");
    assert.equal(r.credentials, "same-origin");
    assert.equal(r.mode, "same-origin");
  }
  token = "";
  await assert.rejects(client.request(client.api, "POST", {}), /CSRF/);
  await assert.rejects(client.request("https://other.test/ufb"), /origin/);
  assert.equal(requests.length, 3);
});
