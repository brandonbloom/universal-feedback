import { openComposer } from "./web/composer.js";
import { mountDestination, typedMailbox } from "./web/destination.js";
import { icon } from "./web/icons.js";
import { plainText } from "./web/message.js";
import { securityRoute } from "./web/security.js";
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
const openButton = element("button", "", { type: "button", className: "plain icon-button", title: "Drafts and history" });
openButton.setAttribute("aria-label", "Drafts and history");
openButton.innerHTML = icon("history");
const menu = element("div");
menu.innerHTML = `
  <button type="button" id="save-draft" disabled>Save draft</button>
  <label><input id="autosave" type="checkbox" disabled> Autosave this draft</label>
  <label><input id="remember" type="checkbox" disabled> Remember what I send</label>
  <small id="retention">Drafts keep the message and included files on this device. History keeps the last 10 messages and where they went, without files.</small>`;
const remember = menu.querySelector("#remember");
const autosave = menu.querySelector("#autosave");
const saveDraft = menu.querySelector("#save-draft");
const retention = menu.querySelector("#retention");

// Our own docs send to the collector on this computer, through the page.
const docs = {
  name: "Local collector", visibility: "private", docs: true,
  send: { url: "http://127.0.0.1:57704/feedback", accepts: ["text/markdown", "application/zip"], maxBytes: 16 * 1024 ** 2 },
};

let to;
const tool = {
  header: openButton,
  menu,
  mountDestination: container => to = mountDestination(container, {
    localName: docs.name, suggestions, edited, enter, done: () => tool.draft.focus(),
  }),
  capture: captureTab,
  markSecurity,
  captureLabel: "Screenshot of this tab",
  counter: () => canRemember && remember.checked ? localStorage : null,
  exported: report => rememberFeedback(report),
  emailed: (report, address) => rememberFeedback(report, address, true),
};
const composer = openComposer({ standalone: true, tool });
const { draft } = tool;
tool.changed = changed;
composer.addEventListener("close", () => window.close());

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
  if (address.includes("@")) throw Error("Enter an email address, such as sam@example.org.");
  const origin = publicOrigin(webPage(address));
  return findSite(origin).catch(() => {
    throw Error("This site doesn’t say where to send feedback. Enter an email address instead, or save a copy.");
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
  place = found.docs || found.email && !found.origin ? undefined : place;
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
  showDestination(site || !place ? "Enter a destination or save a copy."
    : "This site doesn’t say where to send feedback. Any email address works.", site ? placeName(site) : undefined);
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

const placeName = ({ docs, email, origin, name }) => docs ? name : email ?? new URL(origin).host;

// Typing drops the last destination, so nothing can go there by mistake.
function edited(text, missing, resolved) {
  ++lookupId;
  const email = !missing && typedMailbox(text);
  site = email && { email };
  place = resolved;
  if (secure && resolved?.page) return routeSecurity();
  if (secure) secure.route = email ? securityRoute({ typed: email })
    : { kind: "waiting", say: "Marked as a security problem. Choose where to send it." };
  showDestination(missing);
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
  if (openSite) places.set(placeName(openSite), { detail: "The open page’s site", pick: () => use(openSite) });
  let sent = [];
  try {
    if (canRemember) sent = readHistory();
  } catch { /* Unreadable history has nothing to suggest. */ }
  for (const { recipient } of sent) {
    // Our own collector takes feedback only from our docs.
    if (!recipient || recipient === new URL(docs.send.url).origin) continue;
    const title = recipient.replace("https://", "");
    if (!places.has(title)) places.set(title, { pick: () => enter(title) });
  }
  return [...places].map(([title, place]) => ({ title, ...place }));
}

function showDestination(missing, text) {
  const route = secure?.route;
  if (route?.kind === "email") {
    shown = undefined;
    return draft.setDestination({ email: route.contact.email }, { text, security: secure });
  }
  if (!site || secure && !["typed", "usual"].includes(route?.kind)) {
    shown = undefined;
    return draft.setDestination(undefined, { missing, text, security: secure, checking: secure && !route });
  }
  const { send, email, name, visibility, privacy, form, identity, tab } = site;
  // A few sites take text only.
  const possible = !draft.contents.files || !send || send.accepts.includes("application/zip");
  if (shown?.site === site && shown.possible === possible && shown.secure === secure) return;
  shown = { site, possible, secure };
  if (identity?.required) {
    draft.setDestination(undefined, { missing: "", form, text, security: secure });
    return to.error("This site needs to know who is writing, and the extension can’t sign in there. Enter an email address, or save a copy.");
  }
  if (!possible) return draft.setDestination(undefined, { missing: "This site takes text only, without files.", blocked: true, form, text, security: secure });
  draft.setDestination({
    name, visibility, privacy, email, identity, url: send?.url,
    async send(report) {
      if (tab && !(await sameTab(tab)))
        throw Error("The page changed. Go back to it, or edit the draft and choose where to send it again.");
      const answer = await sendReport(site, report, {
        transport: site.docs ? throughPage(tab)
          : (url, options) => fetch(url, { ...options, signal: AbortSignal.timeout(120000) }),
      });
      rememberFeedback(report, site.docs ? new URL(send.url).origin : site.origin);
      return answer;
    },
  }, { form, text, security: secure });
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
async function readTab() {
  const tab = await activeTab().catch(() => undefined);
  if (isPrivate(tab)) canRemember = false;
  if (!tab?.id || isPrivate(tab) || !/^https?:\/\//i.test(tab.url))
    return showDestination("Send to any email address.");
  draft.setDestination(undefined, { missing: "Checking this site…", checking: true });
  const started = lookupId;
  openPlace = tab.url;
  lookup({ tab }).catch(() => {
    if (lookupId === started + 1) showDestination("This site doesn’t say where to send feedback. Any email address works.");
  });
  const [image, text] = await Promise.allSettled([
    screenshot(tab),
    scripting?.executeScript?.({ target: { tabId: tab.id, frameIds: [0] }, func: selectedPageText }),
  ]);
  if (restored || !(await sameTab(tab))) return;
  const offers = [];
  const selected = text.status === "fulfilled" && text.value?.[0]?.result;
  if (typeof selected === "string" && selected.length <= 16384 && selected.trim()) offers.push({
    label: "Selected text", quote: selected,
    file: new File([selected], "selection.txt", { type: "text/plain" }),
  });
  if (image.status === "fulfilled") offers.push({
    label: "Screenshot of this tab", name: "screenshot", file: image.value,
  });
  draft.suggest(offers);
  if (image.status === "fulfilled") offerToPage(tab, image.value);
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
const preferenceKey = "ufb.rememberFeedback";
const recent = $("#recent"), clear = $("#clear"), list = $("#exports");
let canRemember = false;
try {
  if (!extension?.inIncognitoContext) {
    remember.checked = localStorage.getItem(preferenceKey) === "yes";
    canRemember = true;
  }
} catch { /* Storage restrictions must never block feedback. */ }

remember.onchange = () => {
  try {
    localStorage.setItem(preferenceKey, remember.checked ? "yes" : "no");
  } catch {
    draft.status("Couldn’t save this choice.");
  }
};

const readHistory = () => JSON.parse(localStorage.getItem(historyKey) ?? "[]").slice(0, 10);

function rememberFeedback(report, recipient, email) {
  // Details of a security problem shouldn't linger on this device.
  if (!canRemember || !remember.checked || report.fields.security === "yes") return;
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
      list.replaceChildren(element("p", "Nothing here yet. Turn on “Remember what I send” in the menu beside Send."));
      return;
    }
    for (const { subject, message, files, recipient, email, date } of entries) {
      const row = element("details"), summary = element("summary",
        subject || message.split("\n")[0].slice(0, 80) || "Feedback");
      summary.append(element("time", (email ? "Opened an email to " + recipient
        : recipient ? "Sent to " + recipient.replace("https://", "") : "Saved a copy") +
        " · " + new Date(date).toLocaleString(undefined, { dateStyle: "medium", timeStyle: "short" })));
      row.append(summary, element("article", message));
      if (files) row.append(element("p", (files === 1 ? "1 file" : files + " files") +
        (email ? " in the email" : recipient ? " sent" : " in the copy")));
      list.append(row);
    }
  } catch {
    list.textContent = "Couldn’t read your history.";
  }
  clear.hidden = false;
}

openButton.onclick = () => {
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
  try {
    await tabs.create({ url: "http://127.0.0.1:57704/app/#recent" });
  } catch {
    $("#studio-note").textContent = "Couldn’t open Studio. Your draft is still here.";
  }
};

/* ---------- Drafts kept on this device ---------- */

let database, savedDraft;
let editingSaved = false, restored = false, writing = false, revision = 0;
// Copy each file once. A file on disk can change after it was chosen.
const copies = new WeakMap();

function draftReady() {
  saveDraft.disabled = !database || writing || draft.empty;
  autosave.disabled = !database;
  remember.disabled = !canRemember;
  $("#restore-draft").disabled = $("#delete-draft").disabled = writing;
  $("#saved-draft").hidden = !savedDraft;
  $("#draft-label").textContent = savedDraft ? (savedDraft.subject?.trim() ||
    savedDraft.blocks.find(block => typeof block === "string" && block.trim())?.trim() || "Attachments").slice(0, 100) : "";
}

function openDraftStore() {
  const unavailable = () => {
    database = undefined;
    retention.textContent = "This window can’t keep drafts. Save a copy before closing it.";
    draftReady();
  };
  if (!canRemember) return unavailable();
  try {
    const request = indexedDB.open("ufb-popup", 1);
    request.onupgradeneeded = () => request.result.createObjectStore("drafts");
    request.onerror = unavailable;
    request.onsuccess = () => {
      const read = request.result.transaction("drafts").objectStore("drafts").get("current");
      read.onerror = unavailable;
      read.onsuccess = () => {
        database = request.result;
        savedDraft = read.result && upgrade(read.result);
        if (savedDraft) draft.status("You have a saved draft. Resume it from Drafts and history.");
        draftReady();
      };
    };
  } catch {
    unavailable();
  }
}

// Drafts saved before pictures could sit between paragraphs.
function upgrade(saved) {
  if (saved.blocks) return saved;
  const files = [
    saved.png && { file: new File([saved.png], "screenshot.png", { type: "image/png" }) },
    saved.text && { file: new File([saved.text], "selection.txt", { type: "text/plain" }) },
    saved.file && { file: saved.file }, ...(saved.attachments ?? []).map(file => ({ file })),
  ].filter(Boolean);
  return { subject: saved.subject ?? saved.title, blocks: [saved.message ?? ""], files, automatic: saved.automatic };
}

function changed() {
  if (site && !secure) showDestination();
  if (autosave.checked) persist();
  else if (editingSaved) draft.status("Unsaved changes.");
  draftReady();
}

async function persist({ remove = false, dismiss = false } = {}) {
  const ticket = ++revision;
  const snapshot = remove ? undefined : { ...draft.snapshot(), automatic: autosave.checked, site: site?.origin };
  writing = true;
  draft.status(remove ? "Deleting draft…" : "Saving draft…");
  $("#restore-error").textContent = "";
  draftReady();
  try {
    for (const item of snapshot?.files ?? []) {
      const { file } = item;
      if (!copies.has(file)) copies.set(file, file.arrayBuffer().then(bytes =>
        new File([bytes], file.name, { type: file.type })));
      item.file = await copies.get(file);
    }
    if (ticket !== revision) return;
    await new Promise((resolve, reject) => {
      const tx = database.transaction("drafts", "readwrite");
      const drafts = tx.objectStore("drafts");
      if (snapshot) drafts.put(snapshot, "current");
      else drafts.delete("current");
      tx.onabort = () => reject(tx.error);
      tx.oncomplete = resolve;
    });
    if (ticket !== revision) return;
    savedDraft = snapshot;
    editingSaved = Boolean(snapshot);
    draft.status(remove ? "Draft deleted. What you see here isn’t saved."
      : snapshot.automatic ? "Draft autosaved on this device." : "Draft saved on this device.");
    if (dismiss) window.close();
  } catch {
    if (ticket !== revision) return;
    const problem = remove ? "Couldn’t delete the draft." : "Couldn’t save the draft. Save a copy instead.";
    $("#restore-error").textContent = remove ? problem : "";
    draft.status(problem);
  } finally {
    if (ticket === revision) writing = false;
    draftReady();
  }
}

const canReplace = () => !savedDraft || editingSaved || confirm("Replace the saved draft on this device?");
saveDraft.onclick = () => { if (canReplace()) persist({ dismiss: true }); };
autosave.onchange = () => {
  if (autosave.checked && !canReplace()) autosave.checked = false;
  else if (autosave.checked || editingSaved) persist();
};
$("#delete-draft").onclick = () => {
  if (writing || !confirm("Delete the saved draft and its files?")) return;
  autosave.checked = false;
  persist({ remove: true });
};
$("#restore-draft").onclick = () => {
  if (!savedDraft || writing) return;
  if (!draft.empty && !confirm("Replace what you’re writing with the saved draft?")) return;
  // The draft may be about another page, so its destination needs a choice.
  ++lookupId;
  site = place = undefined;
  secure = savedDraft.security ? { route: { kind: "waiting", say: "Marked as a security problem. Choose where to send it." } } : undefined;
  restored = true;
  autosave.checked = false;
  try {
    draft.restore(savedDraft);
  } catch {
    $("#restore-error").textContent = "Couldn’t open the saved draft.";
    return;
  }
  autosave.checked = Boolean(savedDraft.automatic);
  editingSaved = true;
  showDestination("Choose where to send this draft.", "");
  draft.status(savedDraft.automatic ? "Draft restored. Changes save as you go." : "Draft restored.");
  draftReady();
  recent.close();
  draft.focus();
};

draftReady();
readTab().finally(openDraftStore);
