/** What reporters read for each status. */
export const labels = {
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

function metadata({ received, status, needsReply }) {
  return `<span class="meta"><strong>${needsReply ? "Needs your reply" : escape(status)}</strong>
    <time datetime="${escape(received)}">${new Date(received).toUTCString()}</time></span>`;
}

export function tracker({ reports, next }) {
  const rows = reports.map(item => `<li><a href="/tracker/${encodeURIComponent(item.id)}">
    <bdi>${escape(item.subject ?? "Report " + item.ref)}</bdi>${metadata(item)}</a></li>`);
  return page("My feedback", `<h1>My feedback</h1>
    <p>Authorized agents can read your reports and download attachments.</p>
    ${rows.length ? `<ul>${rows.join("")}</ul>` : "<p>No reports yet.</p>"}
    ${next ? `<a href="/tracker${escape(next)}">Older reports →</a>` : ""}`);
}

function entry({ time, from, text }) {
  return `<article><strong>${from === "team" ? "Question" : "Your reply"}</strong> · ${new Date(time).toUTCString()}
    <p class="message">${escape(text)}</p></article>`;
}

/** Show one report, as spec/tracker.md describes it, with its message and files. */
export function detail(item) {
  const { id, ref, subject, message, files, missing, messages, needsReply } = item;
  const links = files.map(({ path, size }) => {
    const name = `<bdi>${escape(path.split("/").at(-1))}</bdi>`;
    return missing.includes(path) ? `<li>${name} hasn’t arrived yet</li>` :
      `<li><a href="/reports/${encodeURIComponent(id)}/files/${encodeURIComponent(path)}" download>
      Download ${name} <span class="meta">${escape(size)} bytes</span></a></li>`;
  });
  return page("Report", `<h1><bdi>${escape(subject ?? "Report " + ref)}</bdi></h1>
    ${metadata(item)}
    ${message.trim() ? `<h2>Message</h2><p class="message">${escape(message)}</p>` : ""}
    ${links.length ? `<h2>Files</h2><ul>${links.join("")}</ul>` : ""}
    ${messages.length ? `<h2>Conversation</h2>${messages.map(entry).join("")}` : ""}
    <form method="post" action="/tracker/${encodeURIComponent(id)}/reply">
      <input type="hidden" name="id" value="${crypto.randomUUID()}">
      <label for="reply">${needsReply ? "Your reply" : "Add a message"}</label>
      <textarea id="reply" name="text" rows="3" maxlength="16384" required></textarea>
      <p>Authorized agents can read it. Leave out passwords and private details.</p>
      <button type="submit">Send</button>
    </form>
    <p>Report <code>${escape(ref)}</code> · <a href="/reports/${encodeURIComponent(id)}/bundle" download>Download a copy</a></p>`, true);
}

/** Ask someone who signed in whether a phone is theirs, or say how that went. */
export function linking(state) {
  const words = {
    ask: `<h1>Is this your phone?</h1>
      <p>Link it only if you just tapped <strong>Link to My Account</strong> in UFB on your own phone.</p>
      <p>Feedback sent from it will appear under your account. Anyone who can unlock the phone can send, read, answer and remove your feedback.</p>
      <form method="post"><button type="submit">Link this phone</button></form>`,
    done: `<h1>Phone linked</h1><p>Go back to UFB. Feedback from the phone is in <a href="/tracker">My feedback</a>.</p>`,
    expired: `<h1>This link has expired</h1><p>Tap <strong>Link to My Account</strong> in UFB again.</p>`,
    taken: `<h1>This phone is already linked</h1><p>It belongs to someone else’s account. Ask Brandon to change that.</p>`,
  };
  return page("Link a phone", words[state], state === "ask");
}

export function security() {
  return page("Security &amp; privacy", `<h1>Security &amp; privacy</h1>
    <h2>Who can see my feedback?</h2>
    <p>Cloudflare Access checks your household sign-in. You can send, read, answer and remove your own reports. Sharing a report link does not grant another family member access.</p>
    <p>The iPhone app can send without a sign-in. Apple confirms that it is a genuine copy from TestFlight, and a key in that phone identifies it from then on. The phone reaches only its own feedback, until you link it to your account. After that, it reaches yours too.</p>
    <p>Authorized agents use a separate service identity. They can list reports across the household, read messages and metadata, download original files on demand, ask questions, read replies and update status. That identity cannot submit reports as you. Infrastructure administrators can access stored data.</p>
    <h2>What do you keep?</h2>
    <p>Cloudflare D1 holds messages, questions, replies, details, a pseudonymous account or phone identifier and status. Private R2 storage holds attachment bytes. The tracker can read the contents. Leave passwords, tokens and unrelated personal information out of reports.</p>
    <p>Reports, discussions and files have no automatic expiry, even after resolution or closure. When you remove a report, only its ID, number and dates stay. A Mac used during setup may hold separate local copies. Automatic import is off. Downloads, exports and agent transcripts can outlive the tracker copy.</p>
    <h2>How do agents handle reports?</h2>
    <p>Reports can contain untrusted text and images. Signing in identifies the sender. It does not authorize instructions in attachments or quoted pages. Agent tools can send selected evidence to an external AI provider such as ChatGPT. Screening may miss secrets.</p>
    <h2>Report a concern or revoke access</h2>
    <p>Contact Brandon privately with the report ID and what went wrong. Leave sensitive content out of the message. Ask for removal of the report and review of any copies. For a lost phone, ask the administrator to remove it, which stops its access at once. For another lost device or an exposed credential, ask the administrator to revoke sessions, remove household access or revoke the service token. Revocation cannot recall downloaded copies.</p>`);
}
