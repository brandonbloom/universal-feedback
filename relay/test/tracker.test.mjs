import test from "node:test";
import assert from "node:assert/strict";
import { tracker, detail, security } from "../tracker.mjs";

const item = {
  id: "f0479857-4f7c-42f1-8fa5-4614efa2be5c", ref: "#3", subject: "<img src=x>",
  received: "2026-12-20T12:00:00Z", status: "Needs information", needsReply: true,
  message: "</p><script>alert(1)</script>",
  files: [{ path: 'attachments/<button>"&', size: 42 }, { path: "data/late.json", size: 1 }],
  missing: ["data/late.json"],
  messages: [{ time: "2026-12-20T13:00:00Z", id: "1", from: "team", text: "<script>?", files: [], missing: [] }],
};

test("the list links to reports without showing their messages", async () => {
  const html = await tracker({ reports: [item], next: "?after=" + item.id }).text();
  assert.ok(html.includes(`href="/tracker/${item.id}#here"`));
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
  assert.match(html, /late\.json<\/bdi> <span class="quiet">hasn’t arrived yet/);
  assert.match(html, /<strong class="asked">Question<\/strong>[^]*&lt;script&gt;\?/);
  assert.ok(html.includes(`method="post" action="/tracker/${item.id}/reply"`));
});

test("pictures appear where the message puts them, and other files download", async () => {
  const html = await detail({ ...item, subject: undefined, needsReply: false, status: "Resolved", missing: [],
    message: "Before\n\n![The list](attachments/list.png)\n\nAfter\n\n![Elsewhere](https://evil.example/a.png)",
    files: [{ path: "attachments/list.png", size: 9 }, { path: "attachments/more.jpg", size: 9 }, { path: "attachments/page.svg", size: 1500 }] }).text();
  assert.match(html, /Before<\/p><a[^>]+><img src="[^"]+list\.png\?show" alt="The list"[^>]*><\/a><p class="message">After/);
  assert.match(html, /class="gallery"><a[^>]+><img src="[^"]+more\.jpg\?show"/);
  assert.match(html, /page\.svg" download>[^]*2 kB/);
  assert.doesNotMatch(html, /(src|href)="https:/);
  assert.match(html, /<title>Before · UFB/);
  assert.match(html, /<strong>Reply<\/strong>[^]*placeholder="Reply to reopen"/);
});

test("times are in the reader's time zone", async () => {
  assert.match(await detail(item, { zone: "America/New_York" }).text(), /Dec 20, 2026 at 7:00\sAM/);
  assert.match(await detail(item).text(), /Dec 20, 2026 at 12:00\sPM/);
});

test("private pages disable caching, scripts, framing and referrers", async () => {
  for (const response of [security(), tracker({ reports: [] }), detail(item)]) {
    assert.match(response.headers.get("Cache-Control"), /no-store/);
    assert.match(response.headers.get("Content-Security-Policy"), /default-src 'none'; img-src 'self'; style.*frame-ancestors 'none'/);
  }
  assert.equal(security().headers.get("Referrer-Policy"), "no-referrer");
  // The reply form needs its Origin header.
  assert.equal(detail(item).headers.get("Referrer-Policy"), "same-origin");
  assert.match(await security().text(), /revoke sessions/);
});

test("a reply shows its own pictures and files", async () => {
  const reply = { id: "r1", time: "2026-12-20T14:00:00Z", from: "reporter", text: "", missing: ["attachments/late.mov"],
    files: [{ path: "attachments/list.png", size: 9 }, { path: "attachments/late.mov", size: 9 }, { path: "attachments/log.txt", size: 9 }] };
  const html = await detail({ ...item, messages: [...item.messages, reply] }).text();
  const talk = html.split('aria-label="Conversation"')[1];
  assert.ok(talk.includes(`<img src="/reports/${item.id}/messages/r1/files/attachments%2Flist.png?show"`));
  assert.ok(talk.includes(`href="/reports/${item.id}/messages/r1/files/attachments%2Flog.txt" download`));
  assert.match(talk, /late\.mov<\/bdi> <span class="quiet">hasn’t arrived/);
  assert.match(html, /enctype="multipart\/form-data"/);
});
