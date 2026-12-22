import test from "node:test";
import assert from "node:assert/strict";
import { tracker, detail, security } from "../tracker.mjs";

const item = {
  id: "f0479857-4f7c-42f1-8fa5-4614efa2be5c", ref: "#3", subject: "<img src=x>",
  received: "2026-12-20T12:00:00Z", status: "Needs information", needsReply: true,
  message: "</p><script>alert(1)</script>",
  files: [{ path: 'attachments/<button>"&', size: 42 }, { path: "data/late.json", size: 1 }],
  missing: ["data/late.json"],
  messages: [{ time: "2026-12-20T13:00:00Z", from: "team", text: "<script>?" }],
};

test("the list links to reports without showing their messages", async () => {
  const html = await tracker({ reports: [item], next: "?after=" + item.id }).text();
  assert.ok(html.includes(`href="/tracker/${item.id}"`));
  assert.ok(html.includes(`href="/tracker?after=${item.id}"`));
  assert.match(html, /Needs your reply/);
  assert.match(html, /&lt;img src=x&gt;/);
  assert.doesNotMatch(html, /alert|<img/);
  assert.match(await tracker({ reports: [] }).text(), /No reports yet/);
});

test("a report shows inert text, its files and the conversation", async () => {
  const html = await detail(item).text();
  assert.doesNotMatch(html, /<script|<img/);
  assert.match(html, /&lt;button&gt;&quot;&amp;/);
  assert.ok(html.includes(`href="/reports/${item.id}/files/attachments%2F%3Cbutton%3E%22%26" download`));
  assert.match(html, /late\.json<\/bdi> hasn’t arrived yet/);
  assert.match(html, /<strong>Question<\/strong>[^]*&lt;script&gt;\?/);
  assert.ok(html.includes(`method="post" action="/tracker/${item.id}/reply"`));
});

test("private pages disable caching, scripts, framing and referrers", async () => {
  for (const response of [security(), tracker({ reports: [] }), detail(item)]) {
    assert.match(response.headers.get("Cache-Control"), /no-store/);
    assert.match(response.headers.get("Content-Security-Policy"), /default-src 'none'.*frame-ancestors 'none'/);
  }
  assert.equal(security().headers.get("Referrer-Policy"), "no-referrer");
  // The reply form needs its Origin header.
  assert.equal(detail(item).headers.get("Referrer-Policy"), "same-origin");
  assert.match(await security().text(), /revoke sessions/);
});
