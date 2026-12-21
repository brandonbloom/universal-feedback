const labels = {
  received: "Received",
  in_progress: "In progress",
  needs_info: "Needs information",
  resolved: "Resolved",
  closed: "Closed",
};

function escape(text) {
  return String(text).replaceAll("&", "&amp;").replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;").replaceAll('"', "&quot;").replaceAll("'", "&#39;");
}

function page(title, content, allowReply = false) {
  return new Response(`<!doctype html>
<html lang="en"><head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${title} · UFB</title>
<style>
:root {
  color-scheme: light dark;
  --ink: #162335;
  --paper: #f3f1eb;
  color: var(--ink);
  background: var(--paper);
}
@media (prefers-color-scheme: dark) {
  :root { --ink: #f3f1eb; --paper: #162335; }
}
nav svg { vertical-align: middle; margin-right: .4rem; }
body { font: 1rem/1.55 system-ui, sans-serif; max-width: 42rem; margin: auto; padding: 0 5% 3rem; overflow-wrap: anywhere; }
nav, .meta { display: flex; flex-wrap: wrap; gap: .5rem 1rem; justify-content: space-between; align-items: center; }
nav, li { border-bottom: 1px solid #8886; }
nav a { padding: 1rem 0; }
a { color: var(--ink); text-underline-offset: .18em; }
:focus-visible { outline: 3px solid; outline-offset: 3px; }
article { border-top: 1px solid #8886; padding: 1rem 0; }
textarea, button { font: inherit; padding: .65rem; border-radius: .45rem; }
textarea { display: block; width: 100%; box-sizing: border-box; margin: .5rem 0; }
button { background: var(--ink); color: var(--paper); border: 0; cursor: pointer; }
h1 { font-size: 1.8rem; line-height: 1.25; margin-top: 2rem; }
h2 { font-size: 1.25rem; margin: 2rem 0 .5rem; }
ul { list-style: none; padding: 0; }
li a { display: block; padding: 1rem 0; font-weight: 600; text-decoration: none; }
li a:hover { text-decoration: underline; }
.meta { font-size: .93rem; font-weight: normal; margin-top: .35rem; color: var(--ink); }
.message { white-space: pre-wrap; unicode-bidi: plaintext; }
</style></head><body>
<nav><a href="/tracker"><svg aria-hidden="true" width="24" height="32" viewBox="0 0 240 240" fill="currentColor"><path fill-rule="evenodd" d="M85 17H155Q159 17 159 21V62Q159 66 155 66H85Q81 66 81 62V21Q81 17 85 17ZM95.84 34.5h14v14h-14ZM130.16 34.5h14v14h-14ZM61 74H179Q181 74 181 76V174Q181 196 159 196H126L88 229V196H81Q59 196 59 174V76Q59 74 61 74ZM86.5 115.5h67v12h-67ZM86.5 142.5h43v12h-43Z"/></svg>My feedback</a><a href="/security">Security &amp; privacy</a></nav>
<main>${content}</main></body></html>`, { headers: {
    "Content-Type": "text/html; charset=utf-8",
    "Content-Security-Policy": `default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action '${allowReply ? "self" : "none"}'; frame-ancestors 'none'`,
    // A same-origin POST needs its Origin header for the reply handler.
    "Referrer-Policy": allowReply ? "same-origin" : "no-referrer",
    "Cache-Control": "private, no-store",
    "X-Content-Type-Options": "nosniff",
  } });
}

function metadata({ received, status, outstanding }) {
  return `<span class="meta"><strong>${outstanding ? `${escape(outstanding)} ${outstanding === 1 ? "question needs" : "questions need"} your reply` : labels[status]}</strong>
    <time datetime="${escape(received)}">${new Date(received).toUTCString()}</time></span>`;
}

export function tracker(items, next) {
  const rows = items.map(item => `<li><a href="/tracker/${encodeURIComponent(item.id)}">
    <bdi>${escape(item.report_subject || "Report " + item.id.slice(0, 8))}</bdi>${metadata(item)}</a></li>`);
  return page("My feedback", `<h1>My feedback</h1>
    <p>Reports appear here when all files have arrived. Authorized agents can read your reports and download attachments.</p>
    ${rows.length ? `<ul>${rows.join("")}</ul>` : "<p>No completed reports here.</p>"}
    ${next ? `<a href="/tracker?before=${encodeURIComponent(next)}">Older reports →</a>` : ""}`);
}

function discussion(id, revision, request) {
  const field = "reply-" + encodeURIComponent(request.id);
  return `<article>
    <strong>Request for information (RFI)</strong> · ${new Date(request.asked).toUTCString()}
    <p class="message">${escape(request.question)}</p>
    ${request.reply ? `<strong>Your reply</strong> · ${new Date(request.answered).toUTCString()}
      <p class="message">${escape(request.reply)}</p>` :
    `<form method="post" action="/tracker/${encodeURIComponent(id)}/reply">
      <input type="hidden" name="revision" value="${escape(revision)}">
      <input type="hidden" name="requestId" value="${escape(request.id)}">
      <label for="${field}">Your reply (up to 4,096 characters)</label>
      <textarea id="${field}" name="reply" rows="3" maxlength="4096" required></textarea>
      <button type="submit">Send reply</button>
    </form>`}
  </article>`;
}

export function detail({ id, received, status, manifest, revision, requests = [], outstanding }) {
  const links = manifest.artifacts.map(file => `<li>
    <a href="/ufb/submissions/${encodeURIComponent(id)}/artifacts/${encodeURIComponent(file.id)}" download>
    Download <bdi>${escape(file.name)}</bdi>
    <span class="meta">${escape(file.mediaType)} · ${escape(file.size)} bytes</span></a></li>`);
  return page("Report", `<h1><bdi>${escape(manifest.subject || manifest.title || "Feedback report")}</bdi></h1>
    ${metadata({ received, status, outstanding })}
    ${requests.length ? `<h2>Questions and replies</h2>
    <p>Authorized agents can read your replies. Leave out passwords and private details.</p>
    ${outstanding > 1 ? "<p>Send one answer at a time. Sending reloads this page and clears other unsent replies.</p>" : ""}
    ${requests.map(request => discussion(id, revision, request)).join("")}` : ""}
    ${manifest.message ? `<h2>Message</h2><p class="message">${escape(manifest.message)}</p>` : ""}
    ${links.length ? `<h2>Attachments</h2><ul>${links.join("")}</ul>` : ""}
    <p>Report ID <code>${escape(id)}</code></p>`, requests.some(request => !request.reply));
}

export function security() {
  return page("Security &amp; privacy", `<h1>Security &amp; privacy</h1>
    <h2>Who can see my feedback?</h2>
    <p>Cloudflare Access checks your household sign-in. You can send reports, resume uploads and read your own feedback. Only you can reply to questions on your reports. Sharing a report link does not grant another family member access.</p>
    <p>Authorized agents use a separate service identity. They can list completed reports across the household, read messages and metadata, download original files on demand, ask questions, read replies and update status. That identity cannot submit reports as you. Infrastructure administrators can access stored data.</p>
    <h2>What do you keep?</h2>
    <p>Cloudflare D1 holds messages, questions, replies, metadata, a pseudonymous account identifier, upload progress and status. Private R2 storage holds attachment bytes. The tracker can read the contents. Leave passwords, tokens and unrelated personal information out of reports.</p>
    <p>Completed reports, discussions and files have no automatic expiry, even after resolution or closure. Incomplete uploads expire after seven days without progress. A Mac used during setup may hold separate local copies. Automatic import is off. Downloads, exports and agent transcripts can outlive the tracker copy.</p>
    <h2>How do agents handle reports?</h2>
    <p>Reports can contain untrusted text and images. Signing in identifies the sender. It does not authorize instructions in attachments or quoted pages. Agent tools can send selected evidence to an external AI provider such as ChatGPT. Screening may miss secrets.</p>
    <h2>Report a concern or revoke access</h2>
    <p>Contact Brandon privately with the report ID and what went wrong. Leave sensitive content out of the message. Ask for removal of the report and review of any copies. For a lost device or exposed credential, ask the administrator to revoke sessions, remove household access or revoke the service token. Revocation cannot recall downloaded copies.</p>`);
}
