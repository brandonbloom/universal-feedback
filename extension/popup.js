import { openComposer } from "./web/composer.js";
import { emailDraft } from "./web/mail.js";
import { version, chunkBytes } from "./web/routes.js";
import { Client } from "./web/client.js";
import { discover, discoverDogfood } from "./web/discovery.js";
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
const composer = openComposer({ standalone: true, tool });
const { draft } = tool;
tool.changed = changed;
composer.addEventListener("close", () => window.close());

/* ---------- Destination ---------- */

const docsForm = {
  url: "http://127.0.0.1:57704/ufb/form", method: "form", auth: "none",
  accepts: ["text", "files"], maxBodyBytes: 8 * 1024 ** 2, docs: true,
};
// What the chosen site published, and the tab it belongs to, if any.
let site, route;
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
      page.origin === "https://www.brandonbloom.name" && page.pathname.startsWith("/universal-feedback/"))
    return { ...await discoverDogfood(page.href), delivery: [docsForm] };
  if (["http://localhost:8787", "http://127.0.0.1:8787"].includes(page.origin) && page.pathname !== "/demo.html")
    return { delivery: [docsForm], sendChecks: [] };
  return discover(publicOrigin(page));
}

// A page must not steer a report to this machine or its private network.
function publicOrigin(page) {
  if (page.protocol !== "https:" || !page.hostname.includes(".") ||
      /(?:^|\.)(?:localhost|local|internal|lan|home\.arpa)\.?$|^[\d.]+$/i.test(page.hostname))
    throw Error("Enter a public website, such as example.org.");
  return page.origin;
}

/** Look up a tab or a typed address. The current choice stays until this works. */
async function lookup({ tab, address }) {
  const id = ++lookupId;
  const description = tab ? await describeTab(tab)
    : await discover(publicOrigin(new URL(address.includes("://") ? address : "https://" + address)));
  if (tab && !(await sameTab(tab))) throw Error("The page changed.");
  if (id !== lookupId) return false;
  const delivery = description.delivery.filter(item => item.auth === "none");
  if (!delivery.length) throw Error("This site asks you to sign in first. Save a bundle instead.");
  site = { ...description, delivery, tab };
  showDestination();
  return true;
}

// Pick the site's first method that takes everything in the draft.
function showDestination(missing) {
  if (!site) {
    route = undefined;
    return draft.setDestination(undefined, { missing });
  }
  const { text, files } = draft.contents;
  const item = site.delivery.find(({ accepts }) =>
    (!text || accepts.includes("text")) && (!files || accepts.includes("files")));
  if (item && item === route?.item && route.site === site) return;
  route = item && { item, site };
  // Answers travel as a file, so a site that takes only text can't have them.
  const form = site.delivery.some(({ accepts }) => accepts.includes("files")) ? site.form : undefined;
  if (!item) return draft.setDestination(undefined, {
    missing: "This site can’t take everything in the draft.", form, sendChecks: site.sendChecks,
  });
  const { tab } = site;
  draft.setDestination({
    url: item.url,
    email: item.email,
    name: site.name ?? (item.docs ? "Local collector" : undefined),
    organization: site.organization,
    audience: item.docs ? "private" : site.audience,
    handoff: item.email && "Email draft downloaded. Open it in your mail app to send it.",
    async send(report) {
      if (tab && !(await sameTab(tab))) throw Error("The page changed. Go back to it, or edit the draft and choose where to send it again.");
      if (item.email) return download(await emailDraft({
        email: item.email, subject: report.subject, message: report.text, bundle: await report.export(),
      }), "feedback.eml");
      const id = await submitReport(report, item, tab);
      rememberFeedback(report, new URL(item.url).origin);
      return { id };
    },
  }, { form, sendChecks: site.sendChecks });
}

function download(blob, name) {
  const link = element("a", "", { href: URL.createObjectURL(blob), download: name });
  link.click();
  setTimeout(() => URL.revokeObjectURL(link.href), 30000);
}

// The site suggests a destination. The person decides.
function chooseDestination(suggested = "") {
  const panel = element("dialog", "", { className: "destination" });
  panel.setAttribute("aria-label", "Choose a destination");
  panel.innerHTML = `
    <header><h2>Where should this go?</h2><button type="button" class="plain">Close</button></header>
    <section class="choice" hidden><strong></strong><small></small><small class="address"></small>
      <a target="_blank" rel="noreferrer" hidden>Privacy policy</a></section>
    <form><label for="site-address">Another site</label>
      <div class="line"><input id="site-address" inputmode="url" autocapitalize="off" autocomplete="off"
        spellcheck="false" placeholder="example.org"><button>Find</button></div>
      <small>Asks the site where it takes feedback. Your draft isn’t sent.</small></form>
    <small role="status"></small>
    <div class="line"><button type="button" id="this-site">Use the open page’s site</button>
      <button type="button" id="no-site">Save a file instead</button></div>`;
  const find = selector => panel.querySelector(selector);
  const current = find(".choice"), input = find("input"), status = find("[role=status]");
  if (route) {
    const { item } = route;
    current.hidden = false;
    find("strong").textContent = [site.organization, site.name].filter(Boolean).join(" · ") ||
      item.email || new URL(item.url).host;
    const [how, address] = current.querySelectorAll("small");
    how.textContent = item.email ? "Makes an email draft for you to send from your mail app."
      : item.docs ? "Goes to the collector on this computer."
      : "Sends directly to the site. The name above is the site’s own claim, so check the address.";
    address.textContent = item.email ?? item.url;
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
    showDestination("Not sending. Save a bundle to share it yourself.");
    panel.close();
  };
  find("header button").onclick = () => panel.close();
  panel.onclose = () => panel.remove();
  draft.root.append(panel);
  panel.showModal();
  if (suggested || !route) input.focus();
}

/* ---------- Delivery ---------- */

// Serialized by scripting.executeScript into the top frame's isolated world.
// Only this fixed endpoint accepts the docs Origin. Never expose a response body.
async function postDocs(expected, key, contentType, encoded) {
  if (location.href !== expected) return false;
  const host = location.origin;
  if (host !== "https://ufb.brandonbloom.name" &&
      !(host === "https://www.brandonbloom.name" && location.pathname.startsWith("/universal-feedback/")) &&
      !(["http://localhost:8787", "http://127.0.0.1:8787"].includes(host) && location.pathname !== "/demo.html"))
    return false;
  const body = Uint8Array.from(atob(encoded), c => c.charCodeAt(0));
  const response = await fetch("http://127.0.0.1:57704/ufb/form", {
    method: "POST", credentials: "omit", redirect: "error", referrerPolicy: "no-referrer",
    headers: { "Idempotency-Key": key, "Content-Type": contentType },
    body, signal: AbortSignal.timeout(30000),
  });
  return response.ok;
}

// A successful form write is final even when its optional receipt is unusable.
// Bound untrusted replies and never follow receipt URLs or render their markup.
async function formReference(response) {
  if (!response.body || !response.headers.get("content-type")?.startsWith("application/json")) return;
  const reader = response.body.getReader();
  const timeout = setTimeout(() => reader.cancel().catch(() => {}), 3000);
  try {
    const bytes = new Uint8Array(8192);
    let size = 0;
    while (true) {
      const { value, done } = await reader.read();
      if (done) break;
      if (size + value.length > bytes.length) return;
      bytes.set(value, size);
      size += value.length;
    }
    const id = JSON.parse(new TextDecoder().decode(bytes.subarray(0, size)))?.id;
    if (typeof id === "string" && /^[A-Za-z0-9._-]{1,128}$/.test(id)) return id;
  } catch {
    return;
  } finally {
    clearTimeout(timeout);
    reader.cancel().catch(() => {});
  }
}

async function submitReport(report, destination, tab) {
  const { files, id } = report;
  const size = files.reduce((total, { file }) => total + file.size, 0);
  const tooLarge = Error("This is too large for the site. Remove a file, or save a bundle instead.");
  if (destination.method === "resumable") {
    const client = Client.forDestination(destination);
    const limits = await client.capabilities();
    if (limits.ufb !== version || (size && (!limits.features?.includes("offset-upload") ||
        !Number.isSafeInteger(limits.maxBytes) || size > limits.maxBytes ||
        (limits.chunkBytes && limits.chunkBytes < Math.min(size, chunkBytes))))) throw tooLarge;
    return (await report.send(client)).id;
  }
  const body = new FormData();
  if (report.text) body.append("message", report.text);
  if (report.subject) body.append("subject", report.subject);
  for (const { file } of files) body.append("file", file);
  const request = new Request(destination.url, {
    method: "POST", body, headers: { "Idempotency-Key": id },
    credentials: "omit", redirect: "error", referrerPolicy: "no-referrer",
    signal: AbortSignal.timeout(30000),
  });
  const max = destination.maxBodyBytes;
  if (size > max) throw tooLarge;
  const payload = max && await request.clone().blob();
  if (payload?.size > max) throw tooLarge;
  if (!destination.docs) {
    const response = await fetch(request);
    if (!response.ok) throw Error("The site refused this report (" + response.status + ").");
    return formReference(response);
  }
  const encoded = await new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => resolve(reader.result.split(",")[1]);
    reader.onerror = () => reject(reader.error);
    reader.readAsDataURL(payload);
  });
  const [result] = await scripting.executeScript({
    target: { tabId: tab.id, frameIds: [0] }, func: postDocs,
    args: [tab.url, id, request.headers.get("Content-Type"), encoded],
  });
  if (result?.result !== true)
    throw Error("Couldn’t reach the collector on this computer. Check that it’s running.");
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
  return { file: await screenshot(await activeTab()), profile: "screenshot" };
}

// The toolbar gesture grants activeTab on supported pages. Never read browser
// UI, file URLs, private windows, or a different tab after navigation.
async function readTab() {
  const tab = await activeTab().catch(() => undefined);
  if (isPrivate(tab)) canRemember = false;
  if (!tab?.id || isPrivate(tab) || !/^https?:\/\//i.test(tab.url))
    return showDestination("No destination for this page.");
  draft.setDestination(undefined, { missing: "Checking this site…", checking: true });
  const started = lookupId;
  lookup({ tab }).catch(() => {
    if (lookupId === started + 1) showDestination("No destination found for this site.");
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
    label: "Screenshot of this tab", name: "screenshot", file: image.value, profile: "screenshot",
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
      const png = approved && await new Promise((resolve, reject) => {
        const reader = new FileReader();
        reader.onload = () => resolve(reader.result);
        reader.onerror = () => reject(reader.error);
        reader.readAsDataURL(file);
      });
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
    const entry = { subject: report.subject, message: report.text ?? "",
      files: report.files.length, recipient, date: Date.now() };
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
      summary.append(element("time", (recipient ? "Sent to " + recipient : "Saved as a bundle") +
        " · " + new Date(date).toLocaleString()));
      row.append(summary, element("article", message));
      if (files) row.append(element("p", (files === 1 ? "1 file" : files + " files") +
        (recipient ? " sent" : " in the bundle")));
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
    retention.textContent = "This window can’t keep drafts. Save a bundle before closing it.";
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
    saved.png && { file: new File([saved.png], "screenshot.png", { type: "image/png" }), profile: "screenshot" },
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
    const problem = remove ? "Couldn’t delete the draft." : "Couldn’t save the draft. Save a bundle instead.";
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
