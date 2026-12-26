import { openComposer } from "./web/composer.js";
import { mountDestination, typedMailbox } from "./web/destination.js";
import { matchRepository, repositoryPage } from "./web/destination-names.js";
import { openChoices, placeKey } from "./web/choices.js";
import { autosave, openDrafts } from "./web/drafts.js";
import { icon } from "./web/icons.js";
import { plainText } from "./web/message.js";
import { securityRoute } from "./web/security.js";
import { openSettings } from "./web/settings.js";
import { findSecurityContact, findSite, securityFile, sendReport } from "./web/sink.js";
import { captureVisibleTab, selectedPageText } from "./web/extension.js";

const $ = selector => document.querySelector(selector);
const { tabs, scripting, extension } = globalThis.browser ?? globalThis.chrome;
const activeTab = async () => (await tabs.query({ active: true, currentWindow: true }))[0];
const isPrivate = tab => Boolean(tab?.incognito || extension?.inIncognitoContext);

function element(tag, text, options = {}) {
  const el = Object.assign(document.createElement(tag), options);
  if (text) el.textContent = text;
  return el;
}

// The composer owns the draft. This file adds what only the extension knows:
// the open tab, where to send, and what to keep on this device.
function iconButton(id, title, name) {
  const button = element("button", "", { id, title, type: "button", className: "plain icon-button" });
  button.setAttribute("aria-label", title);
  button.innerHTML = icon(name);
  return button;
}
const header = element("span");
const newButton = iconButton("new", "New feedback", "compose");
const openButton = iconButton("open-recent", "Drafts and history", "history");
const settingsButton = iconButton("settings", "Settings", "gear");
newButton.hidden = true;
header.append(newButton, openButton, settingsButton);

let canRemember = false;
try {
  if (!extension?.inIncognitoContext) {
    localStorage.removeItem("ufb.rememberFeedback"); // A choice that is gone.
    canRemember = true;
  }
} catch { /* Storage restrictions must never block feedback. */ }
// A private window forgets its choices when it closes.
const lasting = () => {
  if (!canRemember) throw Error("Nothing is kept here");
  return localStorage;
};
const choices = openChoices({
  getItem: key => lasting().getItem(key), setItem: (key, value) => lasting().setItem(key, value),
});

// Our own docs send to the collector on this computer, through the page.
const docs = {
  name: "Local collector", visibility: "private", docs: true,
  send: { url: "http://127.0.0.1:57704/feedback", accepts: ["text/markdown", "application/zip"], maxBytes: 16 * 1024 ** 2 },
};

let to;
const tool = {
  header,
  choices,
  settings,
  mountDestination: container => to = mountDestination(container, {
    localName: docs.name, suggestions, edited, enter: choose, done: () => tool.draft.focus(),
  }),
  capture: captureTab,
  markSecurity,
  captureLabel: "Screenshot of this tab",
  counter: () => canRemember ? localStorage : null,
  exported(report) {
    rememberFeedback(report);
    setAside();
  },
  handedOver(report, { email, github }) {
    rememberFeedback(report, email ?? github, true, remembered({ email, github }));
    setAside();
  },
  changed,
  deleted: deleteCurrent,
  leave: () => save(),
};
const composer = openComposer({ standalone: true, tool });
const { draft } = tool;
composer.addEventListener("close", () => window.close());

function settings(pane) {
  openSettings(draft.root, choices, { pane, changed: () => draft.settingsChanged() });
}
settingsButton.onclick = () => settings();

/* ---------- Destination ---------- */

// What the chosen site published or the address someone typed, and the tab it
// belongs to, if any. The shown one is what the composer has now.
let site, shown;
// What the open page's site published, to come back to.
let openSite;
// The page to ask, even if its site published nothing for feedback.
let place, openPlace;
// Set while the draft is marked as a security problem.
let secure;
let lookupId = 0;

const sameTab = async tab => {
  const current = await activeTab().catch(() => null);
  return current?.id === tab.id && current.url === tab.url && !current.incognito;
};

async function describeTab(tab) {
  if (!tab?.id || isPrivate(tab)) throw Error();
  const page = new URL(tab.url);
  if (page.username || page.password) throw Error();
  if (page.origin === "https://ufb.brandonbloom.name" ||
      ["http://localhost:8787", "http://127.0.0.1:8787"].includes(page.origin) && page.pathname !== "/demo.html")
    return docs;
  return findSite(publicOrigin(page));
}

const webPage = address => new URL(address.includes("://") ? address : "https://" + address);

// A page must not steer a report to this machine or its private network.
function publicOrigin(page) {
  if (page.protocol !== "https:" || !page.hostname.includes(".") ||
      /(?:^|\.)(?:localhost|local|internal|lan|home\.arpa)\.?$|^[\d.]+$/i.test(page.hostname))
    throw Error("Enter a public website, such as example.org.");
  return page.origin;
}

async function describeAddress(address) {
  // Anyone can get an email, whether or not they know about UFB.
  const email = typedMailbox(address);
  if (email) return { email };
  const repository = matchRepository(address);
  if (repository) return { github: repository.title };
  if (address.includes("@")) throw Error("Enter an email address, such as sam@example.org.");
  const origin = publicOrigin(webPage(address));
  return findSite(origin).catch(() => {
    throw Error("This site doesn’t say where to send feedback.");
  });
}

/** Look up a tab or a typed address. */
async function lookup({ tab, address }) {
  const id = ++lookupId;
  place = tab ? tab.url : address;
  const description = tab ? await describeTab(tab) : await describeAddress(address);
  if (tab && !(await sameTab(tab))) throw Error("The page changed.");
  const found = { ...description, tab };
  if (tab) openSite = found;
  if (id !== lookupId) return false;
  use(found);
  return true;
}

function use(found) {
  ++lookupId;
  site = found;
  if (choosing) save();
  place = found.docs || found.email && !found.origin ? undefined : place;
  if (found.github) place = { page: repositoryPage(found.github) };
  if (found === openSite) place = openPlace;
  if (secure) return routeSecurity();
  showDestination(undefined, placeName(site));
}

/** Mark the draft as a security problem, or take the mark off and go back to the usual destination. */
function markSecurity(on) {
  if (on) {
    secure = {};
    return routeSecurity();
  }
  secure = undefined;
  ++lookupId;
  if (place?.missing) {
    showDestination("", place.title);
    return to.error(place.missing);
  }
  showDestination(site || !place ? ""
    : "This site doesn’t say where to send feedback.", site ? placeName(site) : undefined);
}

// Only a marked draft makes us read security.txt.
async function routeSecurity() {
  to.error();
  const mark = secure, from = site;
  if (from?.email && !from.origin) mark.route = securityRoute({ typed: from.email });
  else if (from?.docs) mark.route = securityRoute(from);
  else if (!place) mark.route = { kind: "waiting", say: "Marked as a security problem. Choose where to send it." };
  else {
    const id = ++lookupId;
    mark.route = undefined;
    showDestination("");
    let contact, file;
    try {
      const page = webPage(place.page ?? place);
      publicOrigin(page);
      contact = await findSecurityContact(page.href, from);
      // A site has to let the extension read the file, so offer to open it instead.
      if (!contact || contact.from === "ufb.json") file = securityFile(page.href);
    } catch { /* Not a public site, so it has no contact to offer. */ }
    if (id !== lookupId || secure !== mark) return;
    mark.route = { ...securityRoute({ contact, visibility: from?.visibility }), file };
  }
  showDestination(undefined, mark.route.kind === "email" ? mark.route.contact.email : from ? placeName(from) : undefined);
}

const placeName = ({ docs, email, github, origin, name }) => docs ? name : email ?? github ?? new URL(origin).host;

// Typing drops the last destination, so nothing can go there by mistake.
function edited(text, missing, resolved) {
  ++lookupId;
  destined = undefined;
  choosing = true;
  save();
  const email = !missing && typedMailbox(text);
  site = email && { email };
  place = resolved;
  if (secure && resolved?.page) return routeSecurity();
  if (secure) secure.route = email ? securityRoute({ typed: email })
    : { kind: "waiting", say: "Marked as a security problem. Choose where to send it." };
  showDestination(missing);
}

function choose(address) {
  choosing = true;
  to.set(typedMailbox(address) ?? matchRepository(address)?.title ?? address);
  return enter(address);
}

async function enter(address) {
  if (site?.email && site.email === typedMailbox(address)) return true;
  site = undefined;
  showDestination("Checking…");
  const started = lookupId;
  try {
    return await lookup({ address });
  } catch (error) {
    if (lookupId === started + 1 && secure && /^[^@\s]+$/.test(address)) {
      // Many sites have a security.txt and nothing for other feedback.
      await routeSecurity();
      return Boolean(secure?.route?.contact);
    }
    if (lookupId === started + 1) {
      to.error(error instanceof TypeError || !error.message ? "Couldn’t find where this site takes feedback." : error.message);
      showDestination("");
    }
    return false;
  }
}

function suggestions() {
  const places = new Map();
  if (openSite) places.set(placeName(openSite), { detail: "The open page’s site", pick: () => { choosing = true; use(openSite); } });
  for (const { name } of choices.destinations) if (!places.has(name)) places.set(name, { pick: () => choose(name) });
  return [...places].map(([title, place]) => ({ title, ...place }));
}

function showDestination(missing, text) {
  const route = secure?.route;
  if (route?.kind === "email") {
    shown = undefined;
    return draft.setDestination({ email: route.contact.email, ...remembered({ email: route.contact.email }) }, { text, security: secure });
  }
  if (!site || secure && !["typed", "usual"].includes(route?.kind)) {
    shown = undefined;
    return draft.setDestination(undefined, { missing, text, security: secure, checking: secure && !route });
  }
  const { send, email, github, name, visibility, privacy, form, identity, tab } = site;
  // A few sites take text only.
  const possible = !draft.contents.files || !send || send.accepts.includes("application/zip");
  if (shown?.site === site && shown.possible === possible && shown.secure === secure) return;
  shown = { site, possible, secure };
  if (identity?.required) {
    draft.setDestination(undefined, { missing: "", form, text, security: secure });
    return to.error("This site needs to know who is writing, and the extension can’t sign in there.");
  }
  if (!possible) return draft.setDestination(undefined, { missing: "This site takes text only.", blocked: true, form, text, security: secure });
  draft.setDestination({
    name, visibility, privacy, email, github, url: send?.url, ...remembered(site),
    async send(report) {
      if (tab && !(await sameTab(tab)))
        throw Error("The page changed. Go back to it, or edit the draft and choose where to send it again.");
      const answer = await sendReport(site, report, {
        transport: site.docs ? throughPage(tab)
          : (url, options) => fetch(url, { ...options, signal: AbortSignal.timeout(120000) }),
      });
      rememberFeedback(report, site.docs ? new URL(send.url).origin : site.origin, false, remembered(site));
      finish();
      return answer;
    },
  }, { form, text, security: secure });
}

/** What this device calls a place, and the other host that gets its reports, if there is one. */
function remembered({ docs, email, github, origin, send, visibility }) {
  if (docs) return {};
  const forwards = send && new URL(send.url).host;
  return {
    label: placeName({ email, github, origin }), key: placeKey({ email, github, origin, send: send?.url, visibility }),
    forwards: forwards && forwards !== new URL(origin).host ? forwards : undefined,
  };
}

/* ---------- Delivery ---------- */

// Serialized by scripting.executeScript into the top frame's isolated world.
// Only this fixed address accepts the docs Origin. Never expose a response body.
async function postDocs(expected, contentType, encoded) {
  if (location.href !== expected) return false;
  const host = location.origin;
  if (host !== "https://ufb.brandonbloom.name" &&
      !(["http://localhost:8787", "http://127.0.0.1:8787"].includes(host) && location.pathname !== "/demo.html"))
    return false;
  const body = Uint8Array.from(atob(encoded), c => c.charCodeAt(0));
  const response = await fetch("http://127.0.0.1:57704/feedback", {
    method: "POST", credentials: "omit", redirect: "error", referrerPolicy: "no-referrer",
    headers: { "Content-Type": contentType }, body, signal: AbortSignal.timeout(30000),
  });
  return response.ok;
}

function dataURL(blob) {
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => resolve(reader.result);
    reader.onerror = () => reject(reader.error);
    reader.readAsDataURL(blob);
  });
}

function throughPage(tab) {
  return async (url, { body, headers }) => {
    const encoded = (await dataURL(body)).split(",")[1];
    const [result] = await scripting.executeScript({
      target: { tabId: tab.id, frameIds: [0] }, func: postDocs,
      args: [tab.url, headers["Content-Type"], encoded],
    });
    if (result?.result !== true)
      throw Error("Couldn’t reach the collector on this computer. Check that it’s running.");
    return new Response(null, { status: 204 });
  };
}

/* ---------- The open tab ---------- */

async function screenshot(tab) {
  const canvas = document.createElement("canvas");
  await captureVisibleTab(tabs, canvas);
  if (!tab?.id || !(await sameTab(tab))) throw Error("The page changed.");
  const png = await new Promise(resolve => canvas.toBlob(resolve, "image/png"));
  if (!png) throw Error("Couldn’t encode the screenshot.");
  return new File([png], "screenshot.png", { type: "image/png" });
}

async function captureTab() {
  return { file: await screenshot(await activeTab()) };
}

// The toolbar gesture grants activeTab on supported pages. Never read browser
// UI, file URLs, private windows, or a different tab after navigation.
async function readTab(tab, opened) {
  askTab(tab);
  const [image, text] = await Promise.allSettled([
    screenshot(tab),
    scripting?.executeScript?.({ target: { tabId: tab.id, frameIds: [0] }, func: selectedPageText }),
  ]);
  if (!(await sameTab(tab))) return;
  const selected = text.status === "fulfilled" && text.value?.[0]?.result;
  if (typeof selected === "string" && selected.length <= 16384 && selected.trim()) offers.push({
    label: "Selected text", quote: selected,
    file: new File([selected], "selection.txt", { type: "text/plain" }),
  });
  if (image.status === "fulfilled") offers.push({
    label: "Screenshot of this tab", name: "screenshot", file: image.value,
  });
  await opened;
  suggest();
  if (image.status === "fulfilled") offerToPage(tab, image.value);
}

// What the open page offers. A draft that already has one doesn't get it twice.
const offers = [];
function suggest() {
  const taken = new Set(draft.snapshot().files.map(({ file }) => file.name));
  draft.suggest(offers.filter(({ file }) => !taken.has(file.name)).map(offer => ({ ...offer })));
}

/** Ask the open page's site where feedback goes. */
function askTab(tab) {
  draft.setDestination(undefined, { missing: "Checking this site…", checking: true, text: "" });
  const started = lookupId;
  openPlace = tab.url;
  lookup({ tab }).catch(() => {
    if (lookupId === started + 1) showDestination("This site doesn’t say where to send feedback.");
  });
}

// A page that asked for a screenshot gets one only after this review.
async function offerToPage(tab, file) {
  let token;
  try {
    token = await tabs.sendMessage(tab.id, { type: "ufb:pending" }, { frameId: 0 });
  } catch { /* Other sites have no content script. */ }
  if (!token) return;
  const panel = element("dialog", "", { className: "sharing" });
  panel.setAttribute("aria-label", "Share a screenshot with this page?");
  panel.innerHTML = `
    <header><h2>Share a screenshot with this page?</h2></header>
    <p></p><div class="stage"><img alt="Screenshot of this tab"></div>
    <small role="status"></small>
    <div class="line"><button type="button" id="cover">Cover details…</button>
      <button type="button" id="cancel-share">Don’t share</button>
      <button type="button" id="share" class="send">Share with page</button></div>`;
  const find = selector => panel.querySelector(selector);
  find("p").textContent = new URL(tab.url).origin +
    " asked for this. Any script on that page can read and keep it, including private details.";
  const image = find("img");
  const show = () => {
    URL.revokeObjectURL(image.src);
    image.src = URL.createObjectURL(file);
  };
  show();
  find("#cover").onclick = async () => {
    const { coverDetails } = await import("./web/mask-editor.js");
    file = await coverDetails(draft.root, file) ?? file;
    show();
  };
  async function answer(approved) {
    for (const button of panel.querySelectorAll("button")) button.disabled = true;
    let sent = false;
    try {
      const png = approved && await dataURL(file);
      if (await sameTab(tab))
        sent = await tabs.sendMessage(tab.id, { type: "ufb:share", token, png }, { frameId: 0 }) === true;
    } catch { /* Reported below. */ }
    draft.status(!approved ? "Not shared." : sent ? "Screenshot shared with the page."
      : "Couldn’t confirm that the page got the screenshot. Check the page.");
    panel.close();
  }
  find("#share").onclick = () => answer(true);
  find("#cancel-share").onclick = () => answer(false);
  panel.oncancel = event => {
    event.preventDefault();
    answer(false);
  };
  panel.onclose = () => {
    URL.revokeObjectURL(image.src);
    panel.remove();
  };
  draft.root.append(panel);
  panel.showModal();
  find("#cancel-share").focus();
}

/* ---------- History ---------- */

const historyKey = "ufb.exports";
const recent = $("#recent"), clear = $("#clear"), list = $("#exports");

const when = date => new Date(date).toLocaleString(undefined, { dateStyle: "medium", timeStyle: "short" });
const readHistory = () => JSON.parse(localStorage.getItem(historyKey) ?? "[]").slice(0, 10);

// Start with the people that older versions sent to. Those didn't note who could read a site.
try {
  if (choices.isNew) for (const { recipient, date } of readHistory().reverse()) {
    const email = recipient && typedMailbox(recipient);
    if (email) choices.record(placeKey({ email }), email, date);
  }
} catch { /* Unreadable history has nothing to teach. */ }

function rememberFeedback(report, recipient, email, place) {
  // Details of a security problem shouldn't linger on this device.
  if (!canRemember || report.fields.security === "yes") return;
  if (place?.key) choices.record(place.key, place.label);
  try {
    const entry = { id: report.fields.id, email, subject: report.fields.subject, message: plainText(report.message, [...report.files.keys()]).trim(),
      files: report.files.size, recipient, date: Date.now() };
    localStorage.setItem(historyKey, JSON.stringify([entry,
      ...readHistory().filter(old => !(email && old.email && old.id === entry.id))].slice(0, 10)));
  } catch { /* A full store must never turn a sent report into a failure. */ }
}

function renderHistory() {
  list.replaceChildren();
  clear.hidden = true;
  if (!canRemember) {
    list.textContent = "History is unavailable in this window.";
    return;
  }
  try {
    const entries = readHistory();
    if (!entries.length) {
      list.replaceChildren(element("p", "Nothing here yet"));
      return;
    }
    for (const { subject, message, files, recipient, email, date } of entries) {
      const row = element("details"), summary = element("summary",
        subject || message.split("\n")[0].slice(0, 80) || "Feedback");
      summary.append(element("time", (email ? (recipient.includes("@") ? "Opened an email to " : "Opened an issue on ") + recipient
        : recipient ? "Sent to " + recipient.replace("https://", "") : "Saved a copy") +
        " · " + when(date)));
      row.append(summary, element("article", message));
      if (files) row.append(element("p", (files === 1 ? "1 file" : files + " files") +
        (email ? recipient.includes("@") ? " in the email" : "" : recipient ? " sent" : " in the copy")));
      list.append(row);
    }
  } catch {
    list.textContent = "Couldn’t read your history.";
  }
  clear.hidden = false;
}

openButton.onclick = () => {
  $("#draft-error").textContent = "";
  renderDrafts();
  renderHistory();
  recent.showModal();
};
$("#back").innerHTML = icon("back");
$("#back").onclick = () => recent.close();
clear.onclick = () => {
  try {
    localStorage.removeItem(historyKey);
    localStorage.removeItem("ufb.sentCount");
    renderHistory();
    $("#back").focus();
  } catch {
    list.textContent = "Couldn’t clear your history.";
  }
};
$("#studio").onclick = async () => {
  // A new tab closes the popup. Without storage the draft goes with it.
  if (!draft.empty && !await save() && !await draft.askToDelete("Keep writing", "Open Studio and lose this draft?", "Open Studio")) return;
  try {
    await tabs.create({ url: "http://127.0.0.1:57704/app/#recent" });
  } catch {
    $("#studio-note").textContent = "Couldn’t open Studio. Your draft is still here.";
  }
};

/* ---------- Drafts kept on this device ---------- */

let store, drafts = [], opening = true, warned = false, finished = false;
// The open draft's record, without its contents, and the page it was opened on.
let current = { id: crypto.randomUUID() }, page, activeNow;
// Where the open draft was going, until this popup finds that place again.
let destined;
// Whether the person chose that place in this popup.
let choosing = false;

const save = autosave(async () => {
  if (opening) return;
  if (!store) throw Error("No storage");
  const { id } = current;
  if (finished || draft.empty) {
    await store.remove(id);
    drafts = drafts.filter(old => old.id !== id);
    return;
  }
  const saved = {
    ...draft.snapshot(), ...current, edited: Date.now(),
    to: site ? site.docs ? undefined : placeName(site) : destined,
  };
  await store.put(saved);
  drafts = [saved, ...drafts.filter(old => old.id !== id)];
}, error => {
  if (!error || finished) return;
  if (store) draft.status("Couldn’t save this draft. Save a copy instead.", "problem");
  else if (!opening && !warned && !draft.empty) {
    warned = true;
    draft.status("This window can’t keep drafts.");
  }
});

function changed() {
  if (site && !secure) showDestination();
  current.setAside = false;
  newButton.hidden = !store || draft.empty;
  if (!finished) save();
}

function finish() {
  finished = true;
  save();
}

// A draft that was saved as a copy or handed to a mail app waits in the list
// and doesn't come back by itself.
function setAside() {
  current.setAside = true;
  save();
}

/** Put a saved draft in the composer, or an empty one. */
function open(record) {
  const { id, page: from, setAside } = record ?? {};
  current = record ? { id, page: from, setAside } : { id: crypto.randomUUID(), page };
  destined = record?.to;
  choosing = false;
  secure = record?.security ? {} : undefined;
  shown = undefined;
  draft.restore(record ?? { blocks: [""], files: [] });
  newButton.hidden = !store || draft.empty;
}

/** Aim the open draft: at the place it was going, or at the open page's site. */
async function aim() {
  const here = !destined || openSite && destined === placeName(openSite);
  if (here && openSite) return use(openSite);
  if (here && page) return askTab(activeNow);
  site = place = undefined;
  if (here) return secure ? routeSecurity() : showDestination("", "");
  showDestination("Checking…", destined);
  await enter(destined);
}

async function start() {
  const tab = activeNow = await activeTab().catch(() => undefined);
  if (isPrivate(tab)) canRemember = false;
  const readable = tab?.id && !isPrivate(tab) && /^https?:\/\//i.test(tab.url);
  if (readable) page = current.page = new URL(tab.url).origin;
  const opened = canRemember ? loadDrafts().catch(() => { store = undefined; }) : Promise.resolve();
  if (readable) readTab(tab, opened.then(bringBack));
  else {
    showDestination();
    opened.then(bringBack);
  }
}

async function loadDrafts() {
  store = await openDrafts("ufb-popup");
  const old = await store.old("current");
  if (old) await store.put({ ...upgrade(old), id: crypto.randomUUID() });
  drafts = (await store.all()).sort((a, b) => (b.edited ?? 0) - (a.edited ?? 0));
}

// The draft someone was writing on this site comes back by itself for a day.
// Others wait in the list.
function bringBack() {
  opening = false;
  const last = page && drafts.find(old => old.page === page && !old.setAside && Date.now() - old.edited < 864e5);
  if (last && draft.empty) {
    open(last);
    if (secure || destined && destined !== new URL(page).host) aim();
    else if (site) showDestination();
  } else if (!draft.empty) save();
}

// Drafts saved before there could be more than one, and before pictures could
// sit between paragraphs.
function upgrade(saved) {
  if (saved.blocks) return saved;
  const files = [
    saved.png && { file: new File([saved.png], "screenshot.png", { type: "image/png" }) },
    saved.text && { file: new File([saved.text], "selection.txt", { type: "text/plain" }) },
    saved.file && { file: saved.file }, ...(saved.attachments ?? []).map(file => ({ file })),
  ].filter(Boolean);
  return { subject: saved.subject ?? saved.title, blocks: [saved.message ?? ""], files };
}

function renderDrafts() {
  const others = drafts.filter(({ id }) => id !== current.id);
  $("#drafts").hidden = !others.length;
  $("#drafts").replaceChildren(...others.map(record => {
    const { subject, blocks, to, edited } = record;
    const row = element("div", "", { className: "draft" }), label = element("p");
    const title = (subject?.trim() || blocks.find(block => typeof block === "string" && block.trim())?.trim() ||
      "Attachments").slice(0, 100);
    label.append(title, element("time", [to, edited && when(edited)].filter(Boolean).join(" · ")));
    const remove = element("button", "Delete", { className: "plain" }), resume = element("button", "Resume");
    remove.setAttribute("aria-label", "Delete " + title);
    resume.setAttribute("aria-label", "Resume " + title);
    remove.onclick = async () => {
      if (!await draft.askToDelete("Keep draft")) return;
      try {
        await store.remove(record.id);
        drafts = drafts.filter(({ id }) => id !== record.id);
        renderDrafts();
        $("#back").focus();
      } catch {
        $("#draft-error").textContent = "Couldn’t delete the draft.";
      }
    };
    resume.onclick = async () => {
      if (draft.busy || !draft.empty && !await save()) return;
      recent.close();
      open(record);
      aim();
      draft.focus();
    };
    row.append(label, remove, resume);
    return row;
  }));
}

function startOver() {
  open();
  aim();
  suggest();
  draft.focus();
}

newButton.onclick = async () => {
  if (!draft.busy && await save()) startOver();
};

async function deleteCurrent() {
  finished = true;
  const deleted = !store || await save();
  finished = false;
  if (deleted) startOver();
  else draft.status("Couldn’t delete the draft.", "problem");
}

start();
