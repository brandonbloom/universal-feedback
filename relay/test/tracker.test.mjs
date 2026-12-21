import test from "node:test";
import assert from "node:assert/strict";
import { tracker, detail, security } from "../tracker.mjs";

const item = {
  id: "f0479857-4f7c-42f1-8fa5-4614efa2be5c",
  report_subject: "<img src=x>",
  received: "2026-12-20T12:00:00Z",
  status: "needs_info",
  manifest: {
    message: "</p><script>alert(1)</script>",
    artifacts: [{ id: "22a52dea-5788-4efe-ae44-a43237d15ac5", name: '<button>"&', mediaType: "image/png", size: 42 }],
  },
};

test("list links to reports, privacy and pagination without disclosing message content", async () => {
  const html = await tracker([item], item.id).text();
  assert.ok(html.includes(`href="/tracker/${item.id}"`));
  assert.ok(html.includes(`href="/tracker?before=${item.id}"`));
  assert.match(html, /href="\/security"/);
  assert.match(html, /Needs information/);
  assert.match(html, /&lt;img src=x&gt;/);
  assert.doesNotMatch(html, /alert|<img/);
  assert.match(await tracker([]).text(), /No completed reports/);
});

test("report displays inert text and links by attachment ID", async () => {
  const html = await detail(item).text();
  assert.doesNotMatch(html, /<script|<button|<img/);
  assert.match(html, /&lt;script&gt;/);
  assert.match(html, /&lt;button&gt;&quot;&amp;/);
  assert.ok(html.includes(`href="/ufb/submissions/${item.id}/artifacts/${item.manifest.artifacts[0].id}" download`));
});

test("private pages disable caching, scripts, framing and referrers", async () => {
  for (const response of [security(), tracker([]), detail(item)]) {
    assert.match(response.headers.get("Cache-Control"), /no-store/);
    assert.equal(response.headers.get("Referrer-Policy"), "no-referrer");
    assert.match(response.headers.get("Content-Security-Policy"), /default-src 'none'.*frame-ancestors 'none'/);
  }
  assert.match(await security().text(), /revoke sessions/);
});

test("open questions prompt the owner for a revision-bound plain text reply", async () => {
  const report = {
    ...item, status: "needs_info", outstanding: 1, revision: "revision-id",
    requests: [{ id: "first", question: "<script>?", asked: item.received }],
  };
  assert.match(await tracker([report]).text(), /1 question needs your reply/);
  const response = detail(report);
  assert.match(response.headers.get("Content-Security-Policy"), /form-action 'self'/);
  assert.equal(response.headers.get("Referrer-Policy"), "same-origin");
  const html = await response.text();
  assert.ok(html.includes(`method="post" action="/tracker/${item.id}/reply"`));
  assert.ok(html.includes("Request for information (RFI)"));
  assert.match(html, /name="requestId" value="first"/);
  assert.match(html, /name="revision" value="revision-id"/);
  assert.match(html, /<textarea id="reply-first" name="reply"/);
  assert.match(html, /&lt;script&gt;\?/);
  Object.assign(report.requests[0], { reply: "<img>", answered: item.received });
  const answered = detail({ ...report, outstanding: 0, status: "received" });
  assert.match(answered.headers.get("Content-Security-Policy"), /form-action 'none'/);
  const history = await answered.text();
  assert.doesNotMatch(history, /<form|<script|<img|needs your reply/);
  assert.match(history, /&lt;img&gt;/);
});
