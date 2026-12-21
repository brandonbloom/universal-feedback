import { test } from "node:test";
import assert from "node:assert/strict";
import { emailDraft } from "@fulbloom/ufb/mail";
import { parseDestination } from "../discovery.js";
import { destinationSchema } from "../routes.js";

const email = "team+feedback@example.org";
const bundle = new Blob(["example bytes"]);
const parse = fields => parseDestination("example.org", JSON.stringify({ $schema: destinationSchema, email, ...fields }));

test("only an absent delivery key enables email", () => {
  assert.equal(parse({}).delivery[0].email, email);
  for (const delivery of [null, false, [], [{}], [{method:"email", url:"mailto:" + email}], [{method:"form", url:"mailto:" + email, accepts:["text"], auth:"none"}]])
    assert.throws(() => parse({ delivery }));
  const delivery = [{ method:"form", url:"/submit", accepts:["text"], auth:"none" }];
  assert.equal(parse({ delivery }).delivery[0].method, "form");
});

test("one mailbox and no header injection", async () => {
  for (const address of [email + "\n", email + "\r\nBcc: " + email, email + "," + email, "mailto:" + email, "é@example.org", "a..b@example.org", "a".repeat(65) + "@example.org"]) {
    assert.throws(() => parse({ email: address }));
    await assert.rejects(emailDraft({ email: address, bundle }));
  }
  await assert.rejects(emailDraft({ email, bundle, subject: "Hi\r\nBcc: bad@example.org" }));
  await assert.rejects(emailDraft({ email, bundle: new Blob([new Uint8Array(16 * 1024 * 1024 + 1)]) }), /16 MiB/);
});

test("UTF-8 subject is folded, message and bundle are separate base64 parts", async () => {
  const subject = "Hello 🌐".repeat(10);
  const message = "Line 1\nBcc: innocent@example.org";
  const text = await (await emailDraft({ email, subject, message, bundle })).text();
  assert.equal([...text.matchAll(/=\?UTF-8\?B\?(.+?)\?=/g)].map(m => Buffer.from(m[1], "base64").toString()).join(""), subject);
  assert.ok(text.split("\r\n").every(line => line.length <= 78));
  assert.ok(text.includes(Buffer.from(message.replace("\n", "\r\n")).toString("base64")));
  assert.ok(text.includes(Buffer.from(await bundle.text()).toString("base64")));
  assert.ok(!text.includes("Bcc:"));
});
