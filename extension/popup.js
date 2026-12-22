import { openComposer } from "./web/composer.js";
import { validateMailbox } from "./web/mail.js";
import { plainText } from "./web/message.js";
import { findSite, sendReport } from "./web/sink.js";
import { captureVisibleTab, selectedPageText } from "./web/extension.js";

const $ = selector => document.querySelector(selector);
const { tabs, scripting, extension, runtime } = globalThis.browser ?? globalThis.chrome;
const activeTab = async () => (await tabs.query({ active: true, currentWindow: true }))[0];
const isPrivate = tab => Boolean(tab?.incognito || extension?.inIncognitoContext);

function element(tag, text, options = {}) {
  const el = Object.assign(document.createElement(tag), options);
  if (text) el.textContent = text;
  return el;
}

// The composer owns the draft. This file adds what only the extension knows:
// the open tab, where to send, and what to keep on this device.
const openButton = element("button", "Open…", { type: "button", className: "plain" });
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

const tool = {
  header: openButton,
  menu,
  chooseDestination,
  capture: captureTab,
  captureLabel: "Screenshot of this tab",
  counter: () => canRemember && remember.checked ? localStorage : null,
  exported: report => rememberFeedback(report),
};
const composer = openComposer({
  standalone: true, tool,
  fields: { via: ["UFB browser extension", runtime?.getManifest?.().version].filter(Boolean).join(" ") },
});
const { draft } = tool;
tool.changed = changed;
composer.addEventListener("close", () => window.close());

/* ---------- Destination ---------- */

// Our own docs send to the collector on this computer, through the page.
const docs = {
  name: "Local collector", audience: "private", docs: true,
  send: { url: "http://127.0.0.1:57704/feedback", accepts: ["text/markdown", "application/zip"], maxBytes: 16 * 1024 ** 2 },
};
// What the chosen site published or the address someone typed, and the tab it
// belongs to, if any. The shown one is what the composer has now.
let site, shown;
let lookupId = 0;

const sameTab = async tab => {
  const current = await activeTab().catch(() => null);
  return current?.id === tab.id && current.url === tab.url && !current.incognito;
};

async function describeTab(tab) {
  if (!tab?.id || isPrivate(tab)) throw Error();
  const page = new URL(tab.url);
  if (page.username || page.password) throw Error();
  if (page.origin === "https://www.brandonbloom.name" && page.pathname.startsWith("/universal-feedback/") ||
      ["http://localhost:8787", "http://127.0.0.1:8787"].includes(page.origin) && page.pathname !== "/demo.html")
    return docs;
  return findSite(publicOrigin(page));
}

// A page must not steer a report to this machine or its private network.
function publicOrigin(page) {
  if (page.protocol !== "https:" || !page.hostname.includes(".") ||
      /(?:^|\.)(?:localhost|local|internal|lan|home\.arpa)\.?$|^[\d.]+$/i.test(page.hostname))
    throw Error("Enter a public website, such as example.org.");
  return page.origin;
}

async function describeAddress(address) {
  // Anyone can get an email, whether or not they know about UFB.
  if (/^[^/\s]+@/.test(address)) return { email: validateMailbox(address) };
  const origin = publicOrigin(new URL(address.includes("://") ? address : "https://" + address));
  return findSite(origin).catch(() => {
    throw Error("This site doesn’t say where to send feedback. Enter an email address instead, or save a copy.");
  });
}

/** Look up a tab or a typed address. The current choice stays until this works. */
async function lookup({ tab, address }) {
  const id = ++lookupId;
  const description = tab ? await describeTab(tab) : await describeAddress(address);
  if (tab && !(await sameTab(tab))) throw Error("The page changed.");
  if (id !== lookupId) return false;
  site = { ...description, tab };
  showDestination();
  return true;
}

function showDestination(missing) {
  if (!site) {
    shown = undefined;
    return draft.setDestination(undefined, { missing });
  }
  const { send, email, name, audience, form, tab } = site;
  // A few sites take text only.
  const possible = !draft.contents.files || !send || send.accepts.includes("application/zip");
  if (shown?.site === site && shown.possible === possible) return;
  shown = { site, possible };
  if (!possible) return draft.setDestination(undefined, { missing: "This site takes text only, without files.", form });
  draft.setDestination({
    name, audience, email, url: send?.url,
    async send(report) {
      if (tab && !(await sameTab(tab)))
        throw Error("The page changed. Go back to it, or edit the draft and choose where to send it again.");
      const answer = await sendReport(site, report, {
        transport: site.docs ? throughPage(tab)
          : (url, options) => fetch(url, { ...options, signal: AbortSignal.timeout(120000) }),
      });
      rememberFeedback(report, new URL(send.url).origin);
      return answer;
    },
  }, { form });
}

// The site suggests a destination. The person decides.
function chooseDestination(suggested = "") {
  const panel = element("dialog", "", { className: "destination" });
  panel.setAttribute("aria-label", "Choose a destination");
  panel.innerHTML = `
    <header><h2>Where should this go?</h2><button type="button" class="plain">Close</button></header>
    <section class="choice" hidden><strong></strong><small></small><small class="address"></small>
      <a target="_blank" rel="noreferrer" hidden>Privacy policy</a></section>
    <form><label for="site-address">Email address or website</label>
      <div class="line"><input id="site-address" inputmode="email" autocapitalize="off" autocomplete="off"
        spellcheck="false" placeholder="sam@example.org"><button>Use</button></div>
      <small>Anyone can get an email. A website is asked where it takes feedback. Your draft isn’t sent yet.</small></form>
    <small role="status"></small>
    <div class="line"><button type="button" id="this-site">Use the open page’s site</button>
      <button type="button" id="no-site">Save a copy instead</button></div>`;
  const find = selector => panel.querySelector(selector);
  const current = find(".choice"), input = find("input"), status = find("[role=status]");
  if (site) {
    current.hidden = false;
    find("strong").textContent = site.name || site.email || new URL(site.send.url).host;
    const [how, address] = current.querySelectorAll("small");
    how.textContent = site.email ? "Writes an ordinary email for you to send from your mail app."
      : site.docs ? "Goes to the collector on this computer."
      : "Sends directly to the site. The name above is the site’s own claim, so check the address.";
    address.textContent = site.email ?? site.send.url;
    const policy = find("a");
    policy.hidden = !site.privacy;
    if (site.privacy) policy.href = site.privacy;
  }
  input.value = suggested;
  find("#no-site").hidden = !site;
  async function use(target) {
    status.textContent = "Looking…";
    try {
      if (await lookup(target)) panel.close();
    } catch (error) {
      status.textContent = error instanceof TypeError || !error.message
        ? "Couldn’t find where this site takes feedback." : error.message;
    }
  }
  find("form").onsubmit = event => {
    event.preventDefault();
    if (input.value.trim()) use({ address: input.value.trim() });
  };
  find("#this-site").onclick = async () => use({ tab: await activeTab() });
  find("#no-site").onclick = () => {
    ++lookupId;
    site = undefined;
    showDestination("Not sending. Save a copy to share it yourself.");
    panel.close();
  };
  find("header button").onclick = () => panel.close();
  panel.onclose = () => panel.remove();
  draft.root.append(panel);
  panel.showModal();
  if (suggested || !site) input.focus();
}

/* ---------- Delivery ---------- */

// Serialized by scripting.executeScript into the top frame's isolated world.
// Only this fixed address accepts the docs Origin. Never expose a response body.
async function postDocs(expected, contentType, encoded) {
  if (location.href !== expected) return false;
  const host = location.origin;
  if (!(host === "https://www.brandonbloom.name" && location.pathname.startsWith("/universal-feedback/")) &&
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

function rememberFeedback(report, recipient) {
  if (!canRemember || !remember.checked) return;
  try {
    const entry = { subject: report.fields.subject, message: plainText(report.message, [...report.files.keys()]).trim(),
      files: report.files.size, recipient, date: Date.now() };
    localStorage.setItem(historyKey, JSON.stringify([entry, ...readHistory()].slice(0, 10)));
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
      list.textContent = "Nothing here yet. Turn on “Remember what I send” in the menu beside Send.";
      return;
    }
    for (const { subject, message, files, recipient, date } of entries) {
      const row = element("details"), summary = element("summary",
        subject || message.split("\n")[0].slice(0, 80) || "Feedback");
      summary.append(element("time", (recipient ? "Sent to " + recipient : "Saved a copy") +
        " · " + new Date(date).toLocaleString()));
      row.append(summary, element("article", message));
      if (files) row.append(element("p", (files === 1 ? "1 file" : files + " files") +
        (recipient ? " sent" : " in the copy")));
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
        if (savedDraft) draft.status("You have a saved draft. Choose Open… to resume it.");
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
  if (site) showDestination();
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
  site = undefined;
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
  showDestination("Choose where to send this draft.");
  draft.status(savedDraft.automatic ? "Draft restored. Changes save as you go." : "Draft restored.");
  draftReady();
  recent.close();
  draft.focus();
};

draftReady();
readTab().finally(openDraftStore);
