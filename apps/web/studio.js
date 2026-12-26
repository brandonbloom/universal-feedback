import { openEmail } from "../web/mail.js";
import { openIssue } from "../web/issue.js";
import { matchRepository, repositoryPage } from "../web/destination-names.js";
import { openChoices, placeKey } from "../web/choices.js";
import { openSettings } from "../web/settings.js";
import { askToSend, matchScreenshot, rememberedPlace, sendQuestions, settle } from "../web/send-check.js";
import { destinationPlugins, mountDestination, typedMailbox } from "../web/destination.js";
import { destinationDetails } from "../web/destination-details.js";
import { bindFileDrop, bindImagePaste, mountDraftFields, mountSubject, showSuccessfulSend } from "../web/draft-fields.js";
import { action, bindMenu, iconAction, isMedia, mountMedia } from "../web/draft-media.js";
import { icon } from "../web/icons.js";
import { mountSignature } from "../web/signature.js";
import { mountSuggestions } from "../web/suggestions.js";
import { plainText, splitMessage } from "../web/message.js";
import { mountFrom } from "../web/from.js";
import { offerPrivate, securityPanel, securityRoute } from "../web/security.js";
import { findSecurityContact, findSite, readTracked, replyTracked, securityFile, sendReport } from "../web/sink.js";
import {
  feedbackReference, prepareReport, reportFilename, sendProblem,
} from "../web/draft.js";
import { packReport } from "../web/report.js";
import { screenshot, screenRecording } from "../web/collect.js";
import { openReport, reportItems } from "./bundle.js";

const $ = (id) => document.getElementById(id);
const hosted = document.body.hasAttribute("data-static");
const replies = new WeakMap(); // The unfinished reply to each sent report.
let receipts = [],
  draft,
  imported = false,
  busy = false;
let database, activeReport;
let storage;
try { storage = localStorage; } catch { /* This page remembers its choices until it closes. */ }
const choices = openChoices(storage);

async function attach(chosen) {
  let items = [];
  await run(async () => { items = await add(chosen.map(file => ({ file }))); });
  return items;
}
mountDraftFields($("draft-fields"), { toolbar: $("toolbar"), onFiles: attach, locked: () => busy });
const subject = $("subject");
const title = mountSubject({ field: subject, changed });
const media = mountMedia({
  surface: $("composer"),
  first: $("message"),
  shelves: $("items"),
  changed,
  rendered: () => suggested.render(),
  hold: (edit, failure) => run(() => edit().catch(() => { throw Error(failure); })),
  locked: () => busy,
  readOnly: () => imported,
  locationRule: () => choices.location(remembered()?.key),
  detached: item => suggested.detached(item),
  prepareField: field => bindImagePaste(field, () => !busy && !$("modal").open, attach),
});
const { editor, files } = media;
const suggested = mountSuggestions({
  section: $("suggestions"),
  form: $("form"),
  menu: $("extra"),
  trigger: $("add-tool"),
  media,
  gather: async () => {},
  attach,
  changed,
  report: text => { $("status").textContent = text; },
});
bindMenu($("more"), $("actions"), () => busy, true);
const local = {
  url: location.origin + "/feedback",
  name: "Local demo",
  later: true,
};
const to = mountDestination($("to-field"), {
  localName: local.name,
  suggestions: () => [
    ...(hosted ? [] : [{ title: local.name, detail: "A receiver on this computer, for sample data", pick: () => pick(local) }]),
    // A place from this visit is still known. Ask any other one again.
    ...[...new Set([...used.map(placeName), ...choices.destinations.map(({ name }) => name)])].map(title => {
      const place = used.find(place => placeName(place) === title);
      return { title, pick: () => place ? pick(place) : (to.set(title), lookUp(title)) };
    }),
  ],
  edited(text, missing, resolved) {
    const email = !missing && typedMailbox(text);
    routeDraft(email ? { email } : null, missing, true, resolved);
  },
  enter: lookUp,
  done: () => editor.focus(),
});

to.onproblem = () => renderSend();
const from = mountFrom(document, changed, $("say-from"));
$("where").after(from.element, $("subject-row"));
// Leaving the signature out changes the email, not the report.
const signature = mountSignature(document, {
  add: $("add-signature"), changed: () => editor.focus(), usual: () => choices.signature,
});
function settings(pane) {
  openSettings(document, choices, { pane, changed() {
    // A draft that was prepared for sending has the old choices in it.
    if (!imported) draft = undefined;
    signature.render();
    media.render();
    showDestination($("target").textContent);
  } });
}
$("settings").innerHTML = icon("gear");
$("settings").onclick = () => settings();
$("extra").append(action("Signature settings…", "Signature settings…", () => settings("signature")));
$("context").after(signature.element);

// App details arrive with a report. Nobody is asked to type them.
let context = {}, includeContext = true;
const known = { url: "URL", os: "OS", time: "Written" };
/** Name a detail the way an email does. */
function caption(name) {
  const words = name.replace(/([a-z0-9])([A-Z])/g, "$1 $2").replace(/[-_]+/g, " ").toLowerCase();
  return known[words] ?? words.charAt(0).toUpperCase() + words.slice(1);
}
function moment(value) {
  const time = new Date(value);
  return isNaN(time) ? String(value) : time.toLocaleString(undefined, {
    month: "short", day: "numeric", hour: "numeric", minute: "2-digit",
    ...(time.getFullYear() !== new Date().getFullYear() && { year: "numeric" }),
  });
}
/** A date for a list: the time today, Yesterday, then the day. */
function day(value) {
  const time = new Date(value), now = new Date();
  if (time.toDateString() === now.toDateString())
    return time.toLocaleTimeString(undefined, { hour: "numeric", minute: "2-digit" });
  now.setDate(now.getDate() - 1);
  if (time.toDateString() === now.toDateString()) return "Yesterday";
  return time.toLocaleDateString(undefined, {
    month: "short", day: "numeric",
    ...(time.getFullYear() !== new Date().getFullYear() && { year: "numeric" }),
  });
}
function fact(name, ...value) {
  const row = element("div", "");
  const shown = element("span", "");
  row.className = "fact";
  shown.append(...value);
  row.append(element("span", name), " ", shown);
  return row;
}
/** A report's details for display. These come from other software, so show them as text. */
function details({ ufb, id, files, subject, ...rest }) {
  return Object.entries(rest).map(([name, value]) => [caption(name),
    name === "time" ? moment(value) : typeof value === "string" ? value : JSON.stringify(value)]);
}
function renderContext() {
  const section = $("context");
  section.replaceChildren();
  const target = details(context).map(([, value]) => value).join(" / ");
  if (imported) for (const [name, value] of details(draft?.fields ?? {})) section.append(fact(name, value));
  else if (target) {
    const label = element("label", ""), check = document.createElement("input");
    check.type = "checkbox";
    check.checked = includeContext;
    check.onchange = () => {
      includeContext = check.checked;
      changed();
    };
    label.append(check, "Include app details", element("small", target));
    section.append(label);
  }
  section.hidden = !section.childElementCount;
}

// Where the draft goes now, and the usual destination that a security problem sets aside.
// A website or a resolved destination without delivery can still name a security contact.
let selected, usual, place, secure;
let draftRecipient, formReady, lookupId = 0;
// Destinations used in this visit, newest first.
let used = [];
const placeName = ({ name, email, github, origin }) => email ?? github ?? (origin ? new URL(origin).host : name);
const github = destinationPlugins.find(({ id }) => id === "github");
const show = site => to.set(placeName(site), site.github && github);
// Only a built-in demo can be restored without a fresh discovery.
function recipient() {
  return selected === local ? "local" : selected ? selected.email ?? selected.github ?? new URL(selected.url).origin : null;
}

/** What this browser calls the place in “To”, and the other host that gets its reports, if there is one. */
function remembered(site = selected) {
  if (!site || site === local) return;
  const { email, github, origin, url, visibility } = site, name = placeName(site);
  const host = url && new URL(url).host;
  return {
    name, email, github, visibility, key: placeKey({ email, github, origin, send: url, visibility }),
    forwards: host && host !== new URL(origin).host ? host : undefined,
  };
}

const waiting = { kind: "waiting", say: "Marked as a security problem. Choose where to send it." };

/** Mark the draft as a security problem, or take the mark off and go back to the usual destination. */
async function markSecurity(on) {
  if (busy || imported) return;
  secure = on ? {} : undefined;
  draft = undefined;
  if (on) await routeSecurity();
  else {
    usual ? show(usual) : to.set(place?.title ?? place ?? "", place?.plugin);
    selectDestination(usual, place?.missing);
    draftRecipient &&= recipient();
  }
  save();
  editor.focus();
}

// Only a marked draft makes us ask for security.txt.
async function routeSecurity() {
  to.error();
  const mark = secure, site = usual, page = site?.github ? repositoryPage(site.github) : site?.origin ?? place?.page ?? (typeof place === "string" ? place : null);
  if (site === local) mark.route = { kind: "usual", say: "Marked as a security problem." };
  else if (site?.email && !site.origin) mark.route = securityRoute({ typed: site.email });
  else if (!page) mark.route = waiting;
  else {
    mark.route = undefined;
    use(null, "");
    const started = lookupId;
    const contact = await findSecurityContact(page, site).catch(() => undefined);
    if (started !== lookupId || secure !== mark) return;
    mark.route = securityRoute({ contact, visibility: site?.visibility });
    // Most sites don't let another page read the file, so offer to open it.
    if (!contact || contact.from === "ufb.json")
      mark.route.file = securityFile(page);
  }
  const { kind, contact } = mark.route;
  if (kind === "email") to.set(contact.email);
  use(kind === "email" ? { email: contact.email } : ["typed", "usual"].includes(kind) ? site : null, "");
  if (hasContent()) draftRecipient = recipient();
}

function showSecurity() {
  document.querySelector(".security")?.remove();
  if (secure) $("where").after(securityPanel(document, secure.route, {
    undo: () => markSecurity(false),
    message: () => [subject.value, editor.text].filter(Boolean).join("\n\n"),
  }));
}

// Whether the place in “To” insists on an account, which Studio doesn’t have.
let refused = false, failed = false;

function showDestination(missing) {
  const target = $("target");
  if (!secure && place?.missing) {
    to.error(place.missing);
    missing = "";
  }
  const email = selected?.email, demo = selected === local;
  target.textContent = selected ? "" : missing ?? "";
  target.hidden = !target.textContent;

  const marks = [];
  if (!secure && !imported) {
    const mark = action("Security problem?", "Security problem?", () => markSecurity(true));
    mark.id = "security";
    marks.push(mark);
  }
  $("about").replaceChildren(...(selected || place) && marks.length ? destinationDetails(document, {
    name: selected?.name, address: selected?.url ?? (selected?.github && repositoryPage(selected.github)), visibility: selected?.visibility, privacy: selected?.privacy,
    quiet: !selected || demo || Boolean(email), choices: marks,
    ...(selected && !demo && { trusted: choices.trusts(remembered().key), trust: on => choices.setTrust(remembered().key, remembered().name, on) }),
  }) : []);
  showSecurity();
  from.learns(email ? "Your email address" : selected?.github && "Your GitHub account");
  renderSend();
}

/** One main button: what this draft can do next. */
function renderSend() {
  const save = !selected && !secure && Boolean(place?.missing || refused);
  const [name, text] = save ? ["", "Save"] : failed ? ["retry", "Retry"]
    : selected?.email ? ["mail", "Open email"] : ["send", selected?.github ? "Open issue" : "Send"];
  $("send").innerHTML = name && icon(name, 16);
  $("send").append(text);
  $("send").disabled = !hasContent() || !(selected || save);
  $("save").hidden = save;
  const textOnly = selected?.accepts && !selected.accepts.includes("application/zip");
  $("reason").textContent = $("status").textContent || secure || save ? ""
    : !selected ? to.problem : textOnly && files.length ? "This site doesn’t take files." : "";
  signature.email = Boolean(selected?.email);
  signature.locked = busy;
  $("clear").hidden = !imported && !hasContent();
  $("clear").textContent = imported ? "Close" : "Delete draft";
}

function selectDestination(destination, missing) {
  usual = destination;
  if (secure) routeSecurity();
  else use(destination, missing);
}

function use(destination, missing) {
  ++lookupId;
  selected = destination;
  showDestination(missing);
  renderContext();
}

// Ask what the new destination wants. Keep the answers so far, even any that it
// didn't ask for, so changing the destination never loses someone's words.
function askDetails(given) {
  formReady = suggested.ask(selected?.form, context, given)
    .catch(() => {
      $("status").textContent = "Couldn’t load the site’s questions.";
    });
  return formReady;
}

function routeDraft(destination, missing, typing, resolved) {
  refused = failed = false;
  place = resolved;
  selectDestination(destination, missing);
  // A prepared draft holds answers to the last destination's questions.
  if (!imported) draft = undefined;
  if (destination && !typing && hasContent()) draftRecipient ??= recipient();
  return askDetails().then(save);
}
function pick(destination) {
  show(destination);
  return routeDraft(destination);
}
function remember(destination) {
  if (destination === local || draft?.fields.security === "yes") return;
  const { key, name } = remembered(destination);
  choices.record(key, name);
  used = [destination, ...used.filter(place => placeName(place) !== placeName(destination))].slice(0, 5);
}
async function lookUp(text) {
  if (selected?.email && selected.email === typedMailbox(text)) return true;
  routeDraft(null, "Checking…");
  const started = lookupId;
  const email = typedMailbox(text), repository = matchRepository(text)?.title;
  let destination = email ? { email } : repository && { github: repository }, missing;
  if (!destination && text.includes("@")) missing = "Check the email address.";
  else if (!destination) {
    try {
      // Anyone can get an email, whether or not they know about UFB.
      const { send, ...site } = await findSite(text);
      if (site.identity?.required)
        missing = "This site needs to know who is writing, and Studio can’t sign in there.";
      else destination = { ...send, ...site };
    } catch {
      missing = "This site doesn’t say where to send feedback.";
    }
  }
  if (started !== lookupId) return false;
  if (destination) await pick(destination);
  else if (secure && !text.includes("@")) {
    place = text;
    await routeSecurity();
  } else {
    if (!text.includes("@")) place = text;
    to.error(missing);
    refused = !text.includes("@");
    showDestination("");
  }
  return Boolean(selected);
}

function values() {
  return { message: editor.text, subject: subject.value, subjectSource: title.source, ...context, ...(from.value && { from: from.value }) };
}

function hasContent() {
  return Boolean(draft || files.length || editor.text || subject.value || from.value || suggested.details?.edited);
}

// Everything is saved as someone writes. Files are stored apart from the words,
// so that saving a sentence doesn’t copy a video again.
const stored = new Map();
let saves = 0;

function save() {
  if (!database) return;
  const turn = ++saves;
  try {
    const tx = database.transaction("local", "readwrite"), store = tx.objectStore("local");
    const kept = new Set();
    const keep = file => {
      if (!stored.has(file)) {
        stored.set(file, crypto.randomUUID());
        store.put(file, stored.get(file));
      }
      kept.add(file);
      return stored.get(file);
    };
    store.put(snapshot(keep), "session");
    for (const [file, key] of stored) if (!kept.has(file)) {
      store.delete(key);
      stored.delete(file);
    }
    tx.onabort = () => {
      unsaved();
      // A later save counted on this one’s files.
      if (turn !== saves) save();
    };
    tx.oncomplete = () => { if (turn === saves) $("storage").textContent = ""; };
    tx.commit();
  } catch {
    unsaved();
  }
}

function unsaved(reason) {
  // A failed save stored none of its files, so the next one starts over.
  stored.clear();
  $("storage").textContent = typeof reason === "string" ? reason : "Couldn’t save this draft in this browser.";
}

function snapshot(keep) {
  const items = list => list.map(item => item.file ? { ...item, file: keep(item.file) } : item);
  const report = report => report && { ...report, files: [...report.files].map(([path, file]) => [path, keep(file)]) };
  return {
    draft: hasContent() ? {
      values: values(),
      // Text, or the position of a placed file in the list below.
      blocks: editor.blocks().map(block => typeof block === "string" ? block
        : files.findIndex(item => item.file === block.file)),
      answers: suggested.given(),
      includeContext,
      recipient: recipient(),
      security: Boolean(secure),
      originalRecipient: draftRecipient,
      files: items(files.map(({ file, field, data, notes, keepsLocation }) => ({ file, field, data, notes, keepsLocation }))),
      report: report(draft),
      imported,
    } : undefined,
    // Details of a security problem shouldn’t linger on this device after it is reported.
    receipts: receipts.filter(receipt => receipt.sent?.fields.security !== "yes").map(receipt => {
      const reply = replies.get(expire(receipt));
      return { ...receipt, reply: reply && { text: reply.text, items: items(reply.items), report: report(reply.report) } };
    }),
  };
}

// What a report left out is offered for 30 days.
function expire(receipt) {
  if (receipt.left && Date.now() - Date.parse(receipt.received) > 30 * 864e5) delete receipt.left;
  return receipt;
}

const finished = request => new Promise((resolve, reject) => {
  request.onsuccess = () => resolve(request.result);
  request.onerror = () => reject(request.error);
});

/** Bring back what this browser saved, then keep saving to it. */
async function resume() {
  // Two tabs would overwrite each other’s draft, so the first one saves.
  const first = !navigator.locks || await new Promise(resolve => {
    navigator.locks.request(hosted ? "ufb-studio-pages" : "ufb-studio", { signal: AbortSignal.timeout(500) },
      () => { resolve(true); return new Promise(() => {}); }).catch(error => resolve(error.name !== "TimeoutError"));
  });
  if (!first) return unsaved("Not saving. Studio is open in another tab.");
  try {
    const request = indexedDB.open(hosted ? "ufb-studio-pages" : "ufb-studio", 1);
    request.onupgradeneeded = () => request.result.createObjectStore("local");
    const opened = await finished(request);
    const store = opened.transaction("local").objectStore("local");
    const [keys, values] = await Promise.all([finished(store.getAllKeys()), finished(store.getAll())]);
    const found = new Map(keys.map((key, i) => [key, values[i]]));
    let saved = found.get("session");
    found.delete("session");
    for (const [key, file] of found) stored.set(file, key);
    // An earlier version kept the draft’s parts and files in one record.
    if (saved?.values) saved = { draft: { ...saved, report: undefined, imported: false }, receipts: saved.receipts ?? [] };
    if (saved) await restore(saved, found);
    database = opened;
  } catch {
    unsaved("This browser can’t save drafts.");
  }
}

async function restore({ draft: saved, receipts: sent }, found) {
  const items = list => list.map(item => typeof item.file === "string" ? { ...item, file: found.get(item.file) } : item);
  const report = report => report && { ...report, files: new Map(report.files.map(([path, key]) => [path, found.get(key)])) };
  receipts = sent.map(({ reply, ...receipt }) => {
    if (reply) replies.set(receipt, { receipt, text: reply.text, items: items(reply.items), report: report(reply.report) });
    return expire(receipt);
  });
  if (!saved) return;
  draft = report(saved.report);
  imported = saved.imported;
  draftRecipient = saved.originalRecipient ?? saved.recipient ?? undefined;
  const demo = saved.recipient === "local" && !hosted;
  const address = saved.recipient && saved.recipient !== "local" ? saved.recipient : "";
  const email = typedMailbox(address), repository = matchRepository(address)?.title;
  secure = saved.security ? {} : undefined;
  to.set(demo ? local.name : address.replace("https://", ""));
  // Coming back must not contact a website.
  selectDestination(demo ? local : email ? { email } : repository ? { github: repository } : null, address && !email && !repository
    ? "Press Enter in “To” to check this website again." : undefined);
  const placed = items(saved.files);
  fill(saved.values, (saved.blocks ?? [saved.values.message ?? ""])
    .map(block => typeof block === "number" ? placed[block] : block).filter(block => typeof block === "string" || block?.file),
  placed.filter(({ file }) => file));
  includeContext = saved.includeContext ?? true;
  render();
  await askDetails(saved.answers ?? []);
}

function element(tag, text) {
  const el = document.createElement(tag);
  el.textContent = text;
  return el;
}

function previewKind(type) {
  type = type.split(";")[0];
  if (/^image\/(png|jpeg|webp|gif)$/.test(type)) return "image";
  if (/^video\/(mp4|webm|quicktime)$/.test(type)) return "video";
}

function mediaPreview(file) {
  const image = previewKind(file.type) === "image";
  const media = element(image ? "img" : "video", "");
  if (image) media.alt = file.name;
  else {
    media.controls = true;
    media.playsInline = true;
    media.preload = "metadata";
    media.setAttribute("aria-label", file.name);
  }
  media.onerror = () => media.replaceWith(element("p", "Preview unavailable."));
  media.src = URL.createObjectURL(file);
  return media;
}

function fill(data, blocks, items) {
  const { ufb, id, time, files: listed, subject: heading, subjectSource, message, ...others } = data;
  context = others;
  takeFrom();
  includeContext = true;
  subject.readOnly = imported;
  title.fill(typeof heading === "string" ? heading : undefined, subjectSource);
  media.set(blocks, items);
}

// A saved report shows its own From among its details.
function takeFrom() {
  from.value = imported ? undefined : context.from;
  if (!imported) delete context.from;
}

function render() {
  $("title").textContent = imported ? "Saved report" : "New feedback";
  $("composer").classList.toggle("imported", imported);
  title.readOnly = imported;
  $("toolbar").hidden = imported;
  $("edit").hidden = !imported;
  $("metadata").hidden = !imported;
  $("json").textContent = draft?.markdown ?? "";
  renderContext();
  media.render();
  renderSend();
}

function changed() {
  draft = undefined;
  draftRecipient = hasContent() ? draftRecipient ?? recipient() : undefined;
  failed = false;
  $("metadata").hidden = true;
  $("json").textContent = $("status").textContent = "";
  renderSend();
  save();
}

/** Ask before losing something. Resolves to whether to go ahead. */
async function ask(question, verb, keep = "Cancel") {
  const dialog = document.createElement("dialog");
  dialog.className = "ask";
  dialog.setAttribute("aria-label", question);
  const buttons = element("div", ""), cancel = element("button", keep), proceed = element("button", verb);
  buttons.className = "end";
  proceed.className = "danger";
  cancel.onclick = () => dialog.close();
  proceed.onclick = () => dialog.close("yes");
  buttons.append(cancel, proceed);
  dialog.append(element("strong", question), buttons);
  document.body.append(dialog);
  const closed = new Promise(resolve => { dialog.onclose = resolve; });
  dialog.showModal();
  await closed;
  dialog.remove();
  return dialog.returnValue === "yes";
}

async function replaceable() {
  // Closing an opened report loses nothing. The file is still there.
  return imported || !hasContent() ||
    ask("Delete this draft?", "Delete draft", "Keep writing");
}

function reset() {
  imported = false;
  if (secure) {
    secure = undefined;
    usual ? show(usual) : to.set(place?.title ?? place ?? "", place?.plugin);
    selectDestination(usual, place?.missing);
  }
  fill({}, [""], []);
  changed();
  render();
  // Forget the last draft's answers before saving over it.
  askDetails([]).then(() => {
    if (!hasContent()) draftRecipient = undefined;
    renderSend();
    save();
  });
}
$("clear").onclick = async () => {
  if (!(await replaceable())) return;
  reset();
  editor.focus();
};
$("composer").addEventListener("keydown", event => {
  if (event.key !== "Enter" || !(event.metaKey || event.ctrlKey) || event.isComposing) return;
  event.preventDefault();
  if (!$("send").disabled) $("send").click();
});
$("edit").onclick = () => {
  if (files.some(item => item.data === "annotations.json")) {
    $("status").textContent = "This report has comments on its files. Send or save it unchanged to keep them.";
    return;
  }
  imported = false;
  const marked = context.security === "yes";
  if (marked) delete context.security;
  takeFrom();
  changed();
  render();
  showDestination();
  if (marked) markSecurity(true);
};

let opened = false; // A report was just opened, so start at its title.
async function run(action) {
  if (busy) return;
  busy = true;
  const focused = document.activeElement;
  $("status").textContent = $("progress").textContent = "";
  $("progress").className = "";
  // Leave the status out, so that it can still be announced.
  const locked = document.querySelectorAll("main > :not(#composer), #composer > :not(footer), footer > :not(#status, #reason)");
  for (const part of locked) part.inert = true;
  $("modal").inert = $("modal").open;
  try {
    await action();
  } catch (error) {
    const place = $($("modal").open ? "progress" : "status");
    place.textContent = error.message;
    if (place === $("progress")) place.className = "problem";
  } finally {
    busy = false;
    for (const part of locked) part.inert = false;
    $("modal").inert = false;
    renderSend();
    if ($("modal").open && !$("back").hidden && !$("progress").textContent) $("heading").focus();
    else if (opened) $("title").focus();
    else if (document.activeElement === document.body) focused?.focus({ preventScroll: true });
    opened = false;
  }
}

async function load(file) {
  const result = await openReport(file);
  if (!(await replaceable())) return;
  draft = result;
  imported = true;
  // The report carries its own mark.
  if (secure) {
    secure = undefined;
    usual ? show(usual) : to.set(place?.title ?? place ?? "", place?.plugin);
  }
  selectDestination(usual, place?.missing);
  draftRecipient = recipient();
  const { blocks, items } = reportItems(draft, splitMessage);
  fill(draft.fields, blocks, items);
  await askDetails([]);
  render();
  save();
  opened = true;
}

/** Check files and copy them, in case the originals move or change. */
async function copies(items, present) {
  const next = present.concat(items);
  if (
    next.length + Number(next.some(item => item.notes?.length)) > 16 ||
    next.reduce((n, item) => n + item.file.size, 0) > 128 * 1024 ** 2
  )
    throw Error("Choose up to 16 files totaling at most 128 MiB.");
  for (const { file } of items) {
    if (!file.size || !file.name.trim() || [...file.name].length > 128)
      throw Error("Choose nonempty files with names up to 128 characters.");
  }
  const snapshots = [];
  for (const item of items) {
    const { file } = item;
    const copy = new File([await file.arrayBuffer()], file.name, {
      type: file.type,
    });
    snapshots.push({ ...item, file: copy });
  }
  return snapshots;
}

async function add(items) {
  if (imported) throw Error("Choose Edit as new draft before adding files.");
  const snapshots = await copies(items, files);
  // One picture belongs where someone is writing. Several start in the gallery.
  for (const item of snapshots) media.add(item, snapshots.length === 1);
  media.update();
  return snapshots;
}
$("record").onclick = () => run(async () => {
  const item = await screenRecording();
  if (item) await add([item]);
});
$("capture").onclick = () => run(async () => add([await screenshot()]));
$("open-file").onclick = () => $("bundle").click();
$("bundle").onchange = (event) => {
  const [bundle] = event.target.files;
  event.target.value = "";
  if (bundle) run(() => load(bundle));
};
bindFileDrop(document, {
  highlight: {
    toggleAttribute(name, on) { $(replying() ? "modal" : "composer").toggleAttribute(name, on); },
    removeAttribute(name) { for (const id of ["modal", "composer"]) $(id).removeAttribute(name); },
  },
  enabled: () => !busy && (!$("modal").open || replying()),
  onFiles: chosen => replying() ? addToReply(chosen.map(file => ({ file }))) : chosen.length === 1 && /\.ufb$/i.test(chosen[0].name)
    ? run(() => load(chosen[0]))
    : attach(chosen),
  onError: error => {
    $(replying() ? "progress" : "status").textContent = error;
    if (replying()) $("progress").className = "problem";
  },
});

function mediaNotes() {
  return files.flatMap(({ notes = [] }) => notes);
}

// Sending an unchanged draft again sends the same report.
async function prepare() {
  if (draft) return;
  await formReady;
  const { message, items } = await media.outgoing();
  draft = await prepareReport({
    message,
    fields: {
      ...(includeContext && context),
      subject: subject.value.trim() ? subject.value : undefined,
      from: from.value,
      ...suggested.details?.values(),
      ...(secure && { security: "yes" }),
    },
    items,
  });
  save();
  render();
}

// What the panel started instead of sending.
let next;
function follow() {
  const act = next;
  next = undefined;
  act?.();
}

/** Ask everything that only the person can say, in one panel. Resolves to whether to go ahead. */
async function check(sending = false) {
  await formReady;
  const comments = mediaNotes(), types = files.map(({ file }) => file.type);
  if (comments.length) types.push("application/json");
  const answers = Object.values(imported ? {} : suggested.details?.values() ?? {});
  const known = sending ? remembered() : undefined;
  const place = sending && {
    ...(known ? rememberedPlace(known, choices) : { name: local.name, quiet: true }),
    instead: draftRecipient && draftRecipient !== recipient() ? draftRecipient === "local" ? "the local demo" : draftRecipient.replace("https://", "") : undefined,
  };
  const located = imported ? [] : await media.undecided();
  const questions = await sendQuestions({
    texts: [editor.text, subject.value, from.value ?? "", ...answers, ...comments.map(note => note.comment)],
    files: files.map(({ file }) => file), types, locations: located.map(({ file }) => file.name),
    kept: media.marks.kept, fixed: imported,
  }, place || undefined);
  const undecided = imported ? [] : suggested.choices(questions.some(({ screenshot }) => screenshot) ? "screenshot" : undefined);
  if (!questions.length && !undecided.length) return true;
  const name = known?.name ?? local.name, email = known?.email;
  const verb = email ? "Open email" : known?.github ? "Open issue" : sending ? "Send" : "Save";
  const said = await askToSend(document, {
    title: !sending ? "Save a copy?" : email ? `Email ${name}?` : known?.github ? `Open an issue on ${name}?` : `Send to ${name}?`,
    questions: matchScreenshot(questions, undecided), verb, place: known?.name, trusts: true,
    capture: imported || $("capture").hidden ? undefined : () => { next = () => $("capture").click(); },
    customize(panel, list, go) {
      if (undecided.length) suggested.showChoices(panel, list, go, undecided, verb);
      if (known?.visibility === "public" && !secure && !imported)
        offerPrivate(document, panel, () => { next = () => markSecurity(true); });
    },
  });
  if (!said) return false;
  settle(questions, said, { media, located, replace }, known, choices);
  if (said.trust) showDestination();
  return true;
}

/** Change everything the person typed outside the message. */
function replace(change) {
  if (subject.value !== change(subject.value)) title.fill(change(subject.value));
  if (from.value) from.value = change(from.value);
  for (const note of mediaNotes()) note.comment = change(note.comment);
  for (const field of $("form").querySelectorAll("input, textarea")) if (field.value !== change(field.value)) {
    field.value = change(field.value);
    field.dispatchEvent(new Event("input", { bubbles: true }));
  }
}

const saveCopy = async () => {
  await run(async () => {
    if (!(await check())) return;
    await prepare();
    const link = document.createElement("a");
    link.href = URL.createObjectURL(await packReport(draft));
    link.download = reportFilename(draft);
    link.click();
    setTimeout(() => URL.revokeObjectURL(link.href), 30000);
  });
  follow();
};

$("save").onclick = saveCopy;

/** Details this draft knew but left out, in case they turn out to matter. */
function leftOut() {
  if (imported) return [];
  const answers = (suggested.details?.given() ?? [])
    .filter(({ field, value, shown }) => shown && field.value && !value).map(({ field }) => field)
    .concat(suggested.details?.offers() ?? []);
  return [
    ...(!includeContext && Object.keys(context).length ? [{ label: "App details", fields: context }] : []),
    ...answers.map(({ name, label, value }) => ({ label, fields: { [name]: value } })),
  ];
}

// Keep what was sent for this visit, without file bytes. A tracker can say more.
function rememberSent(answer) {
  const { fields, message, files } = draft;
  receipts.unshift({
    id: answer.ref ?? fields.id, own: !answer.ref, subject: fields.subject, received: new Date().toISOString(),
    to: selected.url, page: answer.page, report: answer.report,
    ...(answer.report && { left: leftOut() }),
    sent: { fields, message, files: [...files].map(([path, { size }]) => ({ path, size })) },
  });
  save();
}

function showDraftEntry() {
  $("drafts").hidden = !hasContent();
  $("resume").replaceChildren(element("strong", subject.value || editor.text.split("\n").find(line => line.trim())?.trim() || "Your draft"),
    element("small", "Resume writing"));
}

/** The subject, or the first words of the message. */
function receiptTitle({ subject, sent }) {
  const words = sent && plainText(sent.message, sent.files.map(({ path }) => path)).split("\n").find(line => line.trim());
  return subject || words?.trim() || "Feedback";
}
function receiptPlace({ to: address }) {
  return !address ? "" : address === local.url ? local.name : new URL(address).host;
}

function recent() {
  $("heading").textContent = "Recent feedback";
  $("back").hidden = $("follow").hidden = true;
  $("history").hidden = false;
  showDraftEntry();
  $("delete-all").hidden = !receipts.length;
  clearReceipt();
  $("progress").className = $("progress").textContent = "";
  $("history").replaceChildren();
  if (receipts.length) $("history").append(element("h3", "Sent"));
  else {
    const empty = element("div", "");
    empty.className = "empty";
    empty.append(element("strong", "Nothing sent yet"));
    $("history").append(empty);
  }
  for (const receipt of receipts) {
    const button = element("button", "");
    button.append(element("strong", receiptTitle(receipt)),
      element("small", receiptPlace(receipt) + " · " + day(receipt.received)));
    button.onclick = () => receiptView(receipt);
    $("history").append(button);
  }
  if (!$("modal").open) $("modal").showModal();
  $("heading").focus();
  $("modal").scrollTop = 0;
}
$("open").onclick = $("back").onclick = recent;
$("resume").onclick = () => $("close").click();
$("delete-all").onclick = async () => {
  if (!(await ask("Delete " + (hasContent() ? "your draft and " : "") + "the feedback you sent from this browser?", "Delete all"))) return;
  receipts = [];
  reset();
  recent();
};
$("modal").oncancel = (event) => {
  if (busy) event.preventDefault();
};
$("close").onclick = () => {
  $("modal").close();
  $("message").focus();
};
$("modal").onclose = () => {
  if (location.hash === "#recent")
    history.replaceState(null, "", location.pathname + location.search);
  clearReceipt();
  $("history").replaceChildren();
};
$("send").onclick = async () => {
  if ($("save").hidden) return saveCopy();
  await run(async () => {
    if (from.problem && !imported) throw Error(from.problem);
    if (!(await check(true))) return;
    await prepare();
    if (!selected) throw Error("Choose a destination.");
    if (selected.email) {
      $("status").textContent = await openEmail({ to: selected.email, report: draft, signature: signature.text });
      remember(selected);
      return;
    }
    if (selected.github) {
      $("status").textContent = await openIssue({ repository: selected.github, report: draft });
      remember(selected);
      return;
    }
    $("status").textContent = "Sending feedback…";
    let answer;
    try {
      answer = await sendReport({ send: selected }, draft, {
        stored({ missing }) {
          if (missing.length) $("status").textContent = "Message sent. Sending files…";
        },
      });
    } catch (error) {
      failed = true;
      throw Error(sendProblem(error));
    }
    remember(selected);
    rememberSent(answer);
    const { id, own } = receipts[0];
    reset();
    showSuccessfulSend($("status"), id, own);
  });
  follow();
};

// Receipt media is loaded on demand and never included in draft saveence.
const receiptPreviews = new Set();

function clearReceipt() {
  for (const dispose of receiptPreviews) dispose();
  receiptPreviews.clear();
  $("content").replaceChildren();
}

/** Show a report the way it was written, with its files in place. */
function showReport({ fields, message, files }, content) {
  const rest = new Map(files.map(file => [file.path, file]));
  for (const { text, file: path } of splitMessage(message, [...rest.keys()])) {
    if (path) {
      content.append(showFile(rest.get(path)));
      rest.delete(path);
    } else content.append(element("pre", text));
  }
  for (const file of rest.values()) content.append(showFile(file));
  const facts = element("div", "");
  facts.append(...details(fields).filter(([name]) => name !== known.time).map(([name, value]) => fact(name, value)));
  if (facts.childElementCount) content.append(facts);
}
const listed = report => ({ ...report, files: [...report.files].map(([path, file]) => ({ path, size: file.size, file })) });

/** A picture or video, or the name and size of a file that can't be shown. */
function showFile({ path, size, file }) {
  if (file && previewKind(file.type)) {
    const media = mediaPreview(file), url = media.src;
    receiptPreviews.add(() => URL.revokeObjectURL(url));
    return media;
  }
  const row = element("div", "");
  row.className = "file";
  const unit = size >= 1e6 ? 2 : size >= 1000 ? 1 : 0;
  row.append(element("bdi", path.split("/").at(-1)), element("small",
    (size / 1000 ** unit).toLocaleString(undefined, { maximumFractionDigits: 1 }) + [" B", " KB", " MB"][unit]));
  return row;
}

/** One entry of the conversation, starting with the report itself. */
function said(who, time, report) {
  const entry = element("article", ""), head = element("header", "");
  entry.className = who === "Question" ? "said question" : who === "You" ? "said mine" : "said";
  head.append(element("strong", who));
  if (time) head.append(element("small", moment(time)));
  entry.append(head);
  showReport(report, entry);
  return entry;
}

async function receiptView(receipt) {
  const { id, to, received, page, report: address } = receipt;
  clearReceipt();
  activeReport = undefined;
  $("history").hidden = $("drafts").hidden = $("delete-all").hidden = true;
  $("back").hidden = false;
  $("follow").hidden = true;
  $("heading").textContent = receiptTitle(receipt);
  const short = feedbackReference(id);
  const value = [element("code", short)];
  if (receipt.own) value.push(" (from your draft)");
  if (page) {
    const link = element("a", "Track this");
    link.href = page;
    link.target = "_blank";
    link.rel = "noopener noreferrer";
    value.push(" · ", link);
  }
  if (id !== short) {
    const full = document.createElement("details");
    full.append(element("summary", "Full reference"), element("code", id));
    value.push(full);
  }
  const facts = element("div", "");
  if (to) facts.append(fact("To", receiptPlace(receipt)));
  facts.append(fact("Reference", ...value));
  const original = report => $("content").append(said("You", received, report));
  $("content").replaceChildren(facts);
  $("heading").focus();
  $("modal").scrollTop = 0;
  if (!address) {
    if (receipt.sent) original(receipt.sent);
    return;
  }
  // Leaving the detail view cancels the read, even if the same receipt is
  // immediately opened again.
  const controller = new AbortController();
  const cancel = () => controller.abort();
  receiptPreviews.add(cancel);
  const transport = (url, options) =>
    fetch(url, { ...options, signal: controller.signal, cache: "no-store" });
  const fetchReport = async path => openReport(await (await transport(
    new URL(path, address).href, { credentials: "omit", redirect: "error" })).blob());
  $("progress").className = "";
  $("progress").textContent = "Loading feedback…";
  let tracked, copy;
  try {
    tracked = await readTracked(address, transport);
    if (tracked.bundle) copy = await fetchReport(tracked.bundle);
    if (controller.signal.aborted) return;
  } catch {
    if (controller.signal.aborted) return;
    $("progress").textContent = "Couldn’t load this report.";
    if (receipt.sent) original(receipt.sent);
    const retry = element("button", "Retry");
    retry.onclick = () => receiptView(receipt);
    $("content").append(retry);
    return;
  } finally {
    receiptPreviews.delete(cancel);
  }
  $("progress").textContent = "";
  activeReport = address;
  startReply(receipt);
  if (typeof tracked.status === "string") $("content").firstChild.append(fact("Status", tracked.status));
  if (copy) original(listed(copy));
  else if (receipt.sent) original(receipt.sent);
  for (const path of tracked.missing ?? [])
    $("content").lastChild.append(element("p", String(path).split("/").at(-1) + " · still to come"));
  const messages = (tracked.messages ?? []).filter(({ text }) => typeof text === "string");
  messages.forEach(({ from, time, text, bundle }, i) => {
    const question = tracked.needsReply === true && i === messages.length - 1;
    const who = from !== "team" ? "You" : question ? "Question" : "Reply";
    let entry = said(who, time, { fields: {}, message: text, files: [] });
    $("content").append(entry);
    if (!bundle) return;
    // The words are enough to read on while the files arrive.
    receiptPreviews.add(cancel);
    fetchReport(bundle).then(report => {
      const full = said(who, time, listed(report));
      entry.replaceWith(full);
      entry = full;
    }).catch(() => {
      if (!controller.signal.aborted) entry.append(element("small", "Couldn’t load the files."));
    });
  });
  $("modal").scrollTop = 0;
}

// A reply is only ever added below the report. An unfinished one waits with its report.
let reply;
const replying = () => $("modal").open && !$("follow").hidden;

function startReply(receipt) {
  expire(receipt);
  reply = replies.get(receipt) ?? { receipt, items: [] };
  replies.set(receipt, reply);
  $("note").value = reply.text ?? "";
  $("follow").hidden = false;
  renderReply();
}

function renderReply() {
  const { items, receipt } = reply;
  $("additions").replaceChildren(...items.map(item => {
    const chip = element("div", "");
    chip.className = "addition";
    if (item.file && previewKind(item.file.type) === "image") {
      const picture = mediaPreview(item.file);
      picture.onload = () => URL.revokeObjectURL(picture.src);
      chip.append(picture);
    } else if (item.file) chip.innerHTML = icon("file", 16);
    const name = element("bdi", item.label ?? item.file.name);
    if (item.fields) name.title = details(item.fields).map(([key, value]) => key + ": " + value).join("\n");
    chip.append(name, iconAction("Remove " + name.textContent, "close", () => {
      items.splice(items.indexOf(item), 1);
      changeReply();
      $("note").focus();
    }, 14));
    return chip;
  }));
  const left = (receipt.left ?? []).filter(item => !items.includes(item));
  $("reply-add").hidden = !left.length;
  $("reply-extra").replaceChildren(...left.map(item => action(item.label, item.label, () => {
    items.push(item);
    changeReply();
    $("note").focus();
  })));
  if (left.length) $("reply-extra").append(document.createElement("hr"), action("Clear unsent", "Clear unsent", () => {
    receipt.left = receipt.left.filter(item => items.includes(item));
    renderReply();
    save();
    $("note").focus();
  }));
  $("post").disabled = !$("note").value.trim() && !items.length;
}

// Sending the same reply again after a failure adds it only once. An edited one is new.
function changeReply() {
  reply.text = $("note").value;
  reply.report = undefined;
  renderReply();
  save();
}

const addToReply = items => run(async () => {
  reply.items.push(...await copies(items, reply.items.filter(item => item.file)));
  changeReply();
});

$("reply-pick").innerHTML = icon("attach", 20);
$("reply-shoot").innerHTML = icon("camera", 20);
$("reply-add").innerHTML = icon("plus", 20);
$("reply-pick").onclick = () => $("reply-files").click();
$("reply-files").onchange = event => {
  const chosen = [...event.target.files];
  event.target.value = "";
  if (chosen.length) addToReply(chosen.map(file => ({ file })));
};
$("reply-shoot").hidden = $("reply-capture").hidden = $("capture").hidden;
$("reply-record").hidden = $("record").hidden;
bindMenu($("reply-shoot"), $("reply-captures"), () => busy);
bindMenu($("reply-add"), $("reply-extra"), () => busy);
$("reply-capture").onclick = async () => {
  let item;
  await run(async () => { item = await screenshot(); });
  if (item) await addToReply([item]);
};
$("reply-record").onclick = async () => {
  let item;
  await run(async () => { item = await screenRecording(); });
  if (item) await addToReply([item]);
};
bindImagePaste($("note"), () => !busy, chosen => addToReply(chosen.map(file => ({ file }))));
$("note").oninput = changeReply;
$("note").onkeydown = event => {
  if (event.key !== "Enter" || !(event.metaKey || event.ctrlKey) || event.isComposing) return;
  event.preventDefault();
  if (!$("post").disabled) $("post").click();
};
$("post").onclick = () => run(async () => {
  const { items, receipt } = reply;
  const attached = items.filter(item => item.file);
  reply.report ??= await prepareReport({
    // Trackers show a reply's words and files, so details go in as words.
    message: [[$("note").value.trim(), items.flatMap(item => details(item.fields ?? {}))
      .map(([name, value]) => name + ": " + value).join("\n")].filter(Boolean).join("\n\n"),
    ...attached.map(({ file }) => ({ file }))],
    items: attached,
  });
  try {
    await replyTracked(activeReport, reply.report);
  } catch (error) {
    throw Error(sendProblem(error));
  }
  $("content").append(said("You", Date.now(), listed(reply.report)));
  receipt.left = receipt.left?.filter(item => !items.includes(item));
  replies.delete(receipt);
  startReply(receipt);
  save();
  // The reply is in view, so only a screen reader needs to be told.
  $("progress").className = "spoken";
  $("progress").textContent = "Reply sent.";
  $("content").lastChild.scrollIntoView();
});

if (!hosted) to.set(local.name);
selectDestination(hosted ? null : local);
reset();
// Wait for the draft, so that nobody starts another one over it.
$("composer").inert = true;
await formReady;
await resume();
$("composer").inert = false;
if (location.hash === "#recent") recent();
