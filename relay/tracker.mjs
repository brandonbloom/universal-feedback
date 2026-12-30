import { splitMessage } from "../web/message.js";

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

const mark = `<svg class="mark" aria-hidden="true" viewBox="0 0 240 240" fill="currentColor"><path fill-rule="evenodd" d="M85 17H155Q159 17 159 21V62Q159 66 155 66H85Q81 66 81 62V21Q81 17 85 17ZM95.84 34.5h14v14h-14ZM130.16 34.5h14v14h-14ZM61 74H179Q181 74 181 76V174Q181 196 159 196H126L88 229V196H81Q59 196 59 174V76Q59 74 61 74ZM86.5 115.5h67v12h-67ZM86.5 142.5h43v12h-43Z"/></svg>`;
const icon = path => `<svg class="icon" aria-hidden="true" viewBox="0 0 20 20" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"><path d="${path}"/></svg>`;
const icons = {
  back: icon("M12 4 6 10l6 6"),
  file: icon("M11.5 2.5H6A1.5 1.5 0 0 0 4.5 4v12A1.5 1.5 0 0 0 6 17.5h8a1.5 1.5 0 0 0 1.5-1.5v-9.5ZM11.5 2.5v4h4"),
  clip: icon("m16.5 9.5-6.6 6.6a3.9 3.9 0 0 1-5.5-5.5l7-7a2.6 2.6 0 0 1 3.7 3.7l-7 7a1.3 1.3 0 0 1-1.9-1.8l6.5-6.5"),
  lock: icon("M5.5 9h9A1.5 1.5 0 0 1 16 10.5v5a1.5 1.5 0 0 1-1.5 1.5h-9A1.5 1.5 0 0 1 4 15.5v-5A1.5 1.5 0 0 1 5.5 9ZM6.8 9V6.2a3.2 3.2 0 0 1 6.4 0V9"),
  search: icon("M13 13l4 4M14.5 8.75a5.75 5.75 0 1 1-11.5 0 5.75 5.75 0 0 1 11.5 0Z"),
};

const style = `
:root {
  color-scheme: light dark;
  --ink: light-dark(#162335, #f0f1f3);
  --quiet: light-dark(#536170, #a9b0b9);
  --paper: light-dark(#fff, #1f2226);
  --side: light-dark(#f5f6f7, #15171a);
  --line: light-dark(#dfe3e6, #3b4047);
  --hover: light-dark(#1623350d, #f0f1f30f);
  --chosen: light-dark(#1623351c, #f0f1f324);
  --field: light-dark(#eceef1, #343940);
  --blue: light-dark(#0a5bc4, #7db7ff);
  --blue-soft: light-dark(#e3effd, #20395a);
  --orange: light-dark(#a84300, #ffae66);
  --orange-soft: light-dark(#fdebdc, #4b3220);
  --green: light-dark(#17693a, #7fd6a0);
  --green-soft: light-dark(#def3e5, #1d4231);
}
* { box-sizing: border-box; }
body { margin: 0; font: 1rem/1.5 system-ui, sans-serif; color: var(--ink); background: var(--paper); overflow-wrap: anywhere; -webkit-text-size-adjust: 100%; }
a { color: var(--blue); text-underline-offset: .18em; }
:focus-visible { outline: 2px solid var(--blue); outline-offset: 2px; }
h1, h2, p, ul { margin: 0; padding: 0; }
ul { list-style: none; }
.icon { width: 1.25rem; height: 1.25rem; flex: none; }
.mark { width: 1.25rem; height: 1.6rem; flex: none; }
.hidden { position: absolute; width: 1px; height: 1px; overflow: hidden; clip-path: inset(50%); white-space: nowrap; }
.quiet { color: var(--quiet); font-size: .875rem; }

.bar { display: flex; align-items: center; justify-content: space-between; min-height: 3.25rem; }
.bar a { display: flex; align-items: center; gap: .4rem; min-height: 2.75rem; color: inherit; font-weight: 600; text-decoration: none; }
.bar a:hover { color: var(--blue); }
.bar h1 { font-size: inherit; }
.bar .lock { justify-content: center; min-width: 2.75rem; margin-right: -.75rem; color: var(--quiet); }

.side { background: var(--side); padding: 0 1rem 2rem; }
.top { position: sticky; top: 0; z-index: 1; background: var(--side); padding-bottom: .5rem; }
.search { display: flex; align-items: center; gap: .5rem; padding: 0 .6rem; border-radius: .6rem; background: var(--field); color: var(--quiet); }
.search:focus-within { outline: 2px solid var(--blue); }
.search input { flex: 1; min-width: 0; padding: .5rem 0; font: inherit; color: var(--ink); background: none; border: 0; outline: 0; }
.side h2 { margin: 1rem .6rem .25rem; font-size: .8125rem; font-weight: 600; color: var(--quiet); }
.side li a { display: block; padding: .5rem .6rem; border-radius: .6rem; color: inherit; text-decoration: none; }
.side li a:hover { background: var(--hover); }
.side li a:active, .side a[aria-current] { background: var(--chosen); }
.side bdi { display: -webkit-box; -webkit-box-orient: vertical; -webkit-line-clamp: 2; overflow: hidden; font-weight: 500; line-height: 1.35; }
.side .quiet { display: block; margin-top: .1rem; }
.side .quiet bdi { display: inline; font-weight: inherit; }
.scope { display: flex; gap: .25rem; margin-top: .5rem; }
.scope a { padding: .3rem .7rem; border-radius: .6rem; color: var(--quiet); font-size: .875rem; font-weight: 600; text-decoration: none; }
.scope a:hover { background: var(--hover); }
.side .scope a[aria-current] { color: var(--ink); background: var(--chosen); }
.side p, .more { display: block; padding: .6rem; }
/* Opening a report that is already in view leaves the list where it is. */
.side li[id] { scroll-margin-top: 65vh; }
.side .asked, .asked { color: var(--orange); font-weight: 600; }
.moving { color: var(--blue); font-weight: 600; }
.fixed { color: var(--green); font-weight: 600; }

.pane { padding: 0 1.25rem 3rem; }
.pane > * { max-width: 44rem; margin-inline: auto; }
.pane .title { font-size: 1.5rem; line-height: 1.25; font-weight: 650; letter-spacing: -.01em; }
.facts { display: flex; flex-wrap: wrap; align-items: center; gap: .35rem .7rem; margin-top: .6rem; }
.number { font-size: .875rem; font-weight: 600; }
.code { color: var(--quiet); font-size: .75rem; }
.pill { padding: .15rem .65rem; border-radius: 1rem; font-size: .8125rem; font-weight: 600; background: var(--field); }
.pill.asked { background: var(--orange-soft); }
.pill.moving { background: var(--blue-soft); }
.pill.fixed { background: var(--green-soft); }
.message { white-space: pre-wrap; unicode-bidi: plaintext; }
.story { display: grid; gap: 1rem; margin-top: 1.5rem; justify-items: start; }
.picture { display: block; border-radius: .6rem; }
.picture img { display: block; max-width: 100%; max-height: 32rem; border-radius: .6rem; box-shadow: 0 0 0 1px var(--line); }
.gallery { display: flex; flex-wrap: wrap; gap: .75rem; margin-top: 1rem; }
.gallery .picture img { height: 8rem; min-width: 4rem; object-fit: cover; background: var(--field); }
.files { display: flex; flex-wrap: wrap; gap: .6rem; margin-top: 1rem; }
.file { display: flex; align-items: center; gap: .6rem; padding: .5rem .8rem; border: 1px solid var(--line); border-radius: .6rem; color: inherit; font-size: .9375rem; text-decoration: none; }
a.file:hover { background: var(--hover); }
.file .icon { color: var(--quiet); }
.talk { margin-top: 1.25rem; }
.talk article { padding: 1.1rem 0 1.35rem; border-top: 1px solid var(--line); }
.talk header { display: flex; flex-wrap: wrap; justify-content: space-between; align-items: baseline; gap: 0 1rem; }
.talk header time { font-size: .875rem; color: var(--quiet); }
.talk header + .story { margin-top: .4rem; }
.talk header + :is(.gallery, .files) { margin-top: .75rem; }
.reply { display: grid; grid-template-columns: minmax(0, 1fr) auto; align-items: center; gap: .5rem; }
.reply textarea { grid-column: 1 / -1; width: 100%; min-height: 4.5rem; max-height: 20rem; padding: .6rem .8rem; resize: none; field-sizing: content; font: inherit; color: inherit; background: none; border: 1px solid var(--line); border-radius: .7rem; }
.reply textarea:focus { border-color: var(--blue); outline: 1px solid var(--blue); outline-offset: -2px; }
textarea::placeholder, input::placeholder { color: var(--quiet); opacity: 1; }
button { min-height: 2.5rem; padding: 0 1.1rem; font: inherit; font-weight: 600; color: var(--paper); background: var(--ink); border: 0; border-radius: .7rem; cursor: pointer; }
button:hover { opacity: .88; }
button:active { transform: scale(.97); }
/* The whole row takes a click or a dropped file. Once there is one, the browser's own field names it. */
.attach { position: relative; display: flex; margin-left: -.55rem; align-items: center; gap: .4rem; min-height: 2.5rem; padding: 0 .55rem; border-radius: .7rem; color: var(--quiet); font-size: .9375rem; cursor: pointer; }
.attach:hover { color: var(--ink); background: var(--hover); }
.attach:focus-within:has(:focus-visible) { outline: 2px solid var(--blue); }
.attach input { flex: 1; min-width: 0; padding: .5rem 0; font: inherit; color: var(--ink); outline: 0; cursor: pointer; }
.attach input:invalid { position: absolute; inset: 0; width: 100%; height: 100%; opacity: 0; }
.attach input:valid::file-selector-button { display: none; }
.attach:has(input:valid) span { display: none; }
.reply:has(textarea:invalid):has(input:invalid) button { color: var(--quiet); background: var(--field); pointer-events: none; }
.end { margin-top: 1.5rem; }

.plain h1 { margin-top: 1rem; font-size: 1.5rem; line-height: 1.25; }
.plain h2 { margin-top: 1.75rem; font-size: 1.0625rem; }
.plain p, .plain form { margin-top: .6rem; }

@media (max-width: 51.99rem) {
  .list .pane, .report .side { display: none; }
  .list { background: var(--side); }
  .side { min-height: 100dvh; }
  .side li a[aria-current]:not(:hover, :active) { background: none; }
  .report .pane { padding-bottom: 2rem; }
}
@media (min-width: 52rem) {
  .list, .report { display: grid; grid-template-columns: 21rem minmax(0, 1fr); height: 100dvh; }
  .side, .list .pane, .report .pane { overflow-y: auto; }
  .side { border-right: 1px solid var(--line); view-transition-name: reports; }
  .list .pane, .report .pane { padding: 2.25rem 2.5rem 3rem; }
  :not(.plain) > .pane > * { margin-inline: 0; }
  .list .pane .bar, .report .pane .bar { display: none; }
}
@media (prefers-reduced-motion: no-preference) {
  @view-transition { navigation: auto; }
  ::view-transition-group(*), ::view-transition-old(*), ::view-transition-new(*) { animation-duration: .14s; }
  .side li a, button { transition: background-color .12s, color .12s, transform .12s; }
}`;

/** Every page is inert: no scripts, and pictures only from this tracker. */
function page(title, kind, content, { status = 200, forms = kind !== "plain" } = {}) {
  return new Response(`<!doctype html>
<html lang="en"><head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${title} · UFB</title>
<style>${style}</style></head><body class="${kind}">
${content}</body></html>`, { status, headers: {
    "Content-Type": "text/html; charset=utf-8",
    "Content-Security-Policy": `default-src 'none'; img-src 'self'; style-src 'unsafe-inline'; base-uri 'none'; form-action '${forms ? "self" : "none"}'; frame-ancestors 'none'`,
    // A same-origin POST needs its Origin header for the reply handler.
    "Referrer-Policy": forms ? "same-origin" : "no-referrer",
    "Cache-Control": "private, no-store",
    "X-Content-Type-Options": "nosniff",
  } });
}

const privacy = `<a class="lock" href="/security" title="Security &amp; privacy" aria-label="Security &amp; privacy">${icons.lock}</a>`;
const back = (here = "", title = "My feedback") => `<div class="bar"><a href="/tracker${escape(here)}">${icons.back}${title}</a>${privacy}</div>`;

function plain(title, content, options) {
  return page(title, "plain", `<main class="pane">${back()}<h1>${title}</h1>${content}</main>`, options);
}

/** Say when something happened, in the reader's time zone. */
function when(time, zone = "UTC", short = false) {
  const date = new Date(time);
  const format = options => new Intl.DateTimeFormat("en-US", { timeZone: zone, ...options }).format(date);
  const day = value => new Intl.DateTimeFormat("en-CA", { timeZone: zone }).format(value);
  const full = format({ dateStyle: "medium" }) + " at " + format({ timeStyle: "short" });
  let text = full;
  if (short) {
    const today = day(new Date());
    // Counting calendar days this way stays right when clocks change.
    const age = (Date.parse(today) - Date.parse(day(date))) / 864e5;
    text = age === 0 ? format({ timeStyle: "short" }) : age === 1 ? "Yesterday" :
      today.slice(0, 4) === day(date).slice(0, 4) ? format({ month: "short", day: "numeric" }) : format({ dateStyle: "medium" });
  }
  return `<time datetime="${escape(time)}" title="${escape(full + " " + zone)}">${text}</time>`;
}

const tones = { [labels.in_progress]: "moving", [labels.resolved]: "fixed" };

function state({ status, needsReply }) {
  return { text: needsReply ? "Needs your reply" : status, tone: needsReply ? "asked" : tones[status] ?? "" };
}

/** A report without a subject goes by its first words. */
function name({ subject, ref, message, files }) {
  const words = subject ?? splitMessage(message, files.map(file => file.path)).find(({ text }) => text)?.text.trim().split("\n")[0];
  return words ? words.slice(0, 200) : "Report " + ref;
}

const heading = ({ team }) => team ? "Feedback" : "My feedback";

function sidebar(list, current, top) {
  const { reports = [], waiting = [], next, here = "", query = "", part = false, zone, team, mine } = list;
  const row = (item, i, items) => {
    const { text, tone } = state(item);
    // The heading already says who is waiting, and everyone expects Received.
    const label = items === waiting || text === labels.received ? "" : `<span class="${tone}">${escape(text)}</span> · `;
    const chosen = item.id === current;
    return `<li${chosen ? ` id="${escape(item.ref.slice(1))}"` : ""}><a ${chosen ? `aria-current="${top ? "true" : "page"}" ` : ""}href="/tracker/${encodeURIComponent(item.id)}${escape(here)}${escape(item.ref)}">
      <bdi>${escape(name(item))}</bdi><span class="quiet">${item.app ? `<bdi>${escape(item.app)}</bdi> · ` : ""}${item.reporter ? `<bdi>${escape(item.reporter)}</bdi> · ` : ""}${label}${when(item.received, zone, true)}</span></a></li>`;
  };
  const group = (title, items) => items.length ? `<h2${items === waiting ? ` class="asked"` : ""}>${title}</h2><ul>${items.map(row).join("")}</ul>` : "";
  const sent = reports.filter(item => !waiting.some(({ id }) => id === item.id));
  const home = `<a href="/tracker">${mark}${heading(list)}</a>`;
  const address = params => {
    const text = String(new URLSearchParams(Object.entries(params).filter(([, value]) => value)));
    return "/tracker" + (text && "?" + escape(text));
  };
  const scope = (title, only) => `<a ${only === mine ? `aria-current="true" ` : ""}href="${address({ q: query, mine: only && 1 })}">${title}</a>`;
  return `<nav class="side" aria-label="${heading(list)}">
    <div class="top"><div class="bar">${top ? `<h1>${home}</h1>` : home}
      ${privacy}</div>
      <form class="search" role="search" action="/tracker">${icons.search}
        <input type="search" name="q" value="${escape(query)}" maxlength="200" placeholder="Search feedback" aria-label="Search feedback" enterkeyhint="search">${team && mine ? `<input type="hidden" name="mine" value="1">` : ""}</form>
      ${team ? `<div class="scope">${scope("Everyone", false)}${scope("Mine", true)}</div>` : ""}</div>
    ${part ? `<a class="more" href="${address({ q: query, mine: team && mine && 1 })}">Newest reports</a>` : ""}
    ${group("Needs your reply", waiting)}
    ${group(query ? "Results" : team && !mine ? "All feedback" : "Sent", sent)}
    ${reports.length || waiting.length ? "" : query ? `<p>Nothing matches “${escape(query)}”. <a href="${address({ mine: team && mine && 1 })}">Show all</a></p>` : "<p>No reports yet.</p>"}
    ${next ? `<a class="more" href="/tracker${escape(next)}">Older reports</a>` : ""}</nav>`;
}

function size(bytes) {
  const [amount, unit] = bytes < 1e3 ? [bytes, "byte"] : bytes < 1e6 ? [bytes / 1e3, "kilobyte"] : [bytes / 1e6, "megabyte"];
  return new Intl.NumberFormat("en-US", { style: "unit", unit, unitDisplay: unit === "byte" ? "long" : "short",
    maximumFractionDigits: unit === "megabyte" ? 1 : 0 }).format(amount);
}

const picture = /\.(png|jpe?g|gif|webp)$/i;

function attachment({ address, missing }, { path, size: bytes }, label) {
  const name = path.split("/").at(-1);
  const title = escape(name);
  const link = `${address}/files/${encodeURIComponent(path)}`;
  if (missing.includes(path)) return `<span class="file">${icons.file}<span><bdi>${title}</bdi> <span class="quiet">hasn’t arrived yet</span></span></span>`;
  if (picture.test(path)) return `<a class="picture" href="${link}?show"><img src="${link}?show" alt="${escape(label || name)}" loading="lazy"></a>`;
  return `<a class="file" href="${link}" download>${icons.file}<span><bdi>${title}</bdi> <span class="quiet">${size(bytes)}</span></span></a>`;
}

/** Show a report or a reply the way it was written: files where the message puts them, then the rest. */
function written(item) {
  const byPath = new Map(item.files.map(file => [file.path, file]));
  const story = splitMessage(item.message, [...byPath.keys()]).map(({ text, file, label }) => {
    if (text !== undefined) return `<p class="message">${escape(text)}</p>`;
    const placed = byPath.get(file);
    byPath.delete(file);
    return attachment(item, placed, label);
  });
  const rest = [...byPath.values()];
  const shown = rest.filter(({ path }) => picture.test(path) && !item.missing.includes(path));
  const others = rest.filter(file => !shown.includes(file));
  const group = (kind, list) => list.length ? `<div class="${kind}">${list.map(file => attachment(item, file)).join("")}</div>` : "";
  return (story.length ? `<div class="story">${story.join("")}</div>` : "") + group("gallery", shown) + group("files", others);
}

/** Show one message of the conversation, which reads like an email thread. */
function message(from, time, zone, item) {
  return `<article><header><strong${from === "Question" ? ` class="asked"` : ""}>${from}</strong>${when(time, zone)}</header>${written(item)}</article>`;
}

function entry({ id, time, from, text, files, missing }, report, zone, asking, author) {
  const team = from === "team";
  return message(team ? asking ? "Question" : "Reply" : author, time, zone,
    { address: `${report}/messages/${encodeURIComponent(id)}`, message: text, files, missing });
}

function report(item, list, level) {
  const { here, zone } = list;
  const author = item.reporter ? `<bdi>${escape(item.reporter)}</bdi>` : "You";
  const { id, ref, subject, app, messages, status, needsReply } = item;
  const { text, tone } = state(item);
  const address = `/reports/${encodeURIComponent(id)}`;
  const prompt = needsReply ? "Your reply" : [labels.resolved, labels.closed].includes(status) ? "Reply to reopen" : "Add a message";
  // Either field is enough. "required" only lets the styles see which are empty, so the browser must not insist.
  const optional = `required aria-required="false" aria-invalid="false"`;
  return `<main class="pane">${back(here, heading(list))}
    <${level} class="title${subject ? "" : " hidden"}"><bdi>${escape(subject ?? "Report " + ref)}</bdi></${level}>
    <div class="facts"><span class="pill ${tone}">${escape(text)}</span><span class="number">${item.reporter ? `<bdi>${escape(item.reporter)}</bdi> ` : ""}${escape(ref)}</span>${app ? `<span class="quiet">App: <bdi>${escape(app)}</bdi></span>` : ""}<span class="code">${escape(id)}</span></div>
    <section class="talk" aria-label="Conversation">${message(author, item.received, zone, { ...item, address })}
      ${messages.map((message, i) => entry(message, address, zone, status === labels.needs_info && i === messages.length - 1, author)).join("")}</section>
    ${item.reporter ? "" : `<form class="reply" id="reply" method="post" action="/tracker/${encodeURIComponent(id)}/reply" enctype="multipart/form-data" novalidate>
      <input type="hidden" name="id" value="${crypto.randomUUID()}">
      <textarea name="text" rows="1" maxlength="16384" placeholder="${prompt}" aria-label="${prompt}" ${optional}></textarea>
      <label class="attach">${icons.clip}<span>Add files</span><input type="file" name="files" multiple ${optional}></label>
      <button type="submit">Send</button>
    </form>`}
    <p class="end quiet"><a href="${address}/bundle" download>Save a copy</a></p></main>`;
}

/** List reports. A wide window also has room for one of them, `open`. */
export function tracker(list) {
  const { open } = list;
  return page(heading(list), open ? "list" : "list empty",
    sidebar(list, open?.id, true) + (open ? report(open, list, "h2") : `<main class="pane"></main>`));
}

/** Show one report, as spec/tracker.md describes it, with its message and files. */
export function detail(item, list = {}) {
  return page(escape(name(item)), "report", sidebar(list, item.id, false) + report(item, list, "h1"));
}

/** Say why a page can't be shown. */
export function trouble(status, text) {
  return plain(status === 404 ? "Nothing here" : status === 410 ? "Report removed" : "That didn’t work",
    `<p>${escape(text)}</p>`, { status });
}

/** Ask someone who signed in whether a phone is theirs, or say how that went. */
export function linking(state) {
  const words = {
    ask: ["Is this your phone?", `<p>Link it only if you just tapped <strong>Link to My Account</strong> in UFB on your own phone.</p>
      <p>Feedback sent from it will appear under your account. Anyone who can unlock the phone can send, read, answer and remove your feedback.</p>
      <form method="post"><button type="submit">Link this phone</button></form>`],
    done: ["Phone linked", `<p>Go back to UFB. Feedback from the phone is in <a href="/tracker">My feedback</a>.</p>`],
    expired: ["This link has expired", `<p>Tap <strong>Link to My Account</strong> in UFB again.</p>`],
    taken: ["This phone is already linked", `<p>It belongs to someone else’s account. Ask Brandon to change that.</p>`],
  };
  return plain(...words[state], { forms: state === "ask" });
}

export function security() {
  return plain("Security &amp; privacy", `<h2>Who can see my feedback?</h2>
    <p>Cloudflare Access checks your household sign-in. You can send, read, answer and remove your own reports. Sharing a report link does not grant another family member access. Only the tracker’s operator can see everyone’s reports.</p>
    <p>The iPhone app can send without a sign-in. Apple confirms that it is a genuine copy from TestFlight, and a key in that phone identifies it from then on. The phone reaches only its own feedback, until you link it to your account. After that, it reaches yours too.</p>
    <p>Authorized agents use a separate service identity. They can list reports across the household, read messages and metadata, download original files on demand, ask questions, read replies and update status. That identity cannot submit reports as you. You can also connect an AI agent of your own with your sign-in. It reads your reports, and sends and replies as you. The operator’s agents can read everyone’s reports, ask questions and update status too. Infrastructure administrators can access stored data.</p>
    <h2>What do you keep?</h2>
    <p>Cloudflare D1 holds messages, questions, replies, details, a pseudonymous account or phone identifier and status. Private R2 storage holds attachment bytes. The tracker can read the contents. Leave passwords, tokens and unrelated personal information out of reports.</p>
    <p>Reports, discussions and files have no automatic expiry, even after resolution or closure. When you remove a report, only its ID, number and dates stay. A Mac used during setup may hold separate local copies. Automatic import is off. Downloads, exports and agent transcripts can outlive the tracker copy.</p>
    <h2>How do agents handle reports?</h2>
    <p>Reports can contain untrusted text and images. Signing in identifies the sender. It does not authorize instructions in attachments or quoted pages. Agent tools can send selected evidence to an external AI provider such as ChatGPT. Screening may miss secrets.</p>
    <h2>Report a concern or revoke access</h2>
    <p>Contact Brandon privately with the report ID and what went wrong. Leave sensitive content out of the message. Ask for removal of the report and review of any copies. For a lost phone, ask the administrator to remove it, which stops its access at once. For another lost device or an exposed credential, ask the administrator to revoke sessions, remove household access or revoke the service token. Revocation cannot recall downloaded copies.</p>`);
}
