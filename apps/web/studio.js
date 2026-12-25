import { openEmail } from "../web/mail.js";
import { mountDestination, typedMailbox } from "../web/destination.js";
import { destinationDetails } from "../web/destination-details.js";
import { bindFileDrop, bindImagePaste, mountDraftFields, mountSubject, showSuccessfulSend } from "../web/draft-fields.js";
import { action, bindMenu, iconAction, isMedia, mountMedia } from "../web/draft-media.js";
import { icon } from "../web/icons.js";
import { mountSignature } from "../web/signature.js";
import { mountSuggestions } from "../web/suggestions.js";
import { plainText, splitMessage } from "../web/message.js";
import { askedBy, mountFrom } from "../web/from.js";
import { offerPrivate, securityPanel, securityRoute } from "../web/security.js";
import { findSecurityContact, findSite, readTracked, replyTracked, securityFile, sendReport } from "../web/sink.js";
import {
  confirmDraft, feedbackReference, prepareReport, recipientNotices, reportFilename, sendProblem,
} from "../web/draft.js";
import { packReport } from "../web/report.js";
import { screenshot, screenRecording } from "../web/collect.js";
import { openReport, reportItems } from "./bundle.js";

const $ = (id) => document.getElementById(id);
const hosted = document.body.hasAttribute("data-static");
let receipts = [],
  draft,
  imported = false,
  busy = false;
let database,
  saved,
  revealed = false,
  revision = 0,
  activeReport;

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
    ...used.map(place => ({ title: placeName(place), pick: () => pick(place) })),
  ],
  edited(text, missing, resolved) {
    const email = !missing && typedMailbox(text);
    routeDraft(email ? { email } : null, missing, true, resolved);
  },
  enter: lookUp,
  done: () => editor.focus(),
});

to.onproblem = () => renderSend();
const from = mountFrom(document, changed);
$("where").after(from.element, $("subject-row"));
// Leaving the signature out changes the email, not the report.
const signature = mountSignature(document, { add: $("sign"), changed: () => editor.focus() });
$("context").after(signature.element);
$("say-from").onclick = () => from.open();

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
const placeName = ({ name, email, origin }) => email ?? (origin ? new URL(origin).host : name);
// Only a built-in demo can be restored without a fresh discovery.
function recipient() {
  return selected === local ? "local" : selected ? selected.email ?? new URL(selected.url).origin : null;
}

const waiting = { kind: "waiting", say: "Marked as a security problem. Choose where to send it." };

/** Mark the draft as a security problem, or take the mark off and go back to the usual destination. */
async function markSecurity(on) {
  if (busy || imported) return;
  secure = on ? {} : undefined;
  draft = undefined;
  if (on) await routeSecurity();
  else {
    to.set(usual ? placeName(usual) : place?.title ?? place ?? "", place?.plugin);
    selectDestination(usual, place?.missing);
    draftRecipient &&= recipient();
  }
  persist();
  editor.focus();
}

// Only a marked draft makes us ask for security.txt.
async function routeSecurity() {
  to.error();
  const mark = secure, site = usual, page = site?.origin ?? place?.page ?? (typeof place === "string" ? place : null);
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

  const choices = [];
  if (!secure && !imported) {
    const mark = action("Security problem?", "Security problem?", () => markSecurity(true));
    mark.id = "security";
    choices.push(mark);
  }
  $("about").replaceChildren(...(selected || place) && choices.length ? destinationDetails(document, {
    name: selected?.name, address: selected?.url, visibility: selected?.visibility, privacy: selected?.privacy,
    quiet: !selected || demo || Boolean(email), choices,
  }) : []);
  showSecurity();
  from.learns(email && "Your email address", { reason: askedBy(selected?.identity) });
  renderSend();
}

/** One main button: what this draft can do next. */
function renderSend() {
  const save = !selected && !secure && Boolean(place?.missing || refused);
  const [name, text] = save ? ["", "Save"] : failed ? ["retry", "Retry"]
    : selected?.email ? ["mail", "Open email"] : ["send", "Send"];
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
  $("clear").textContent = imported ? "Close" : "Start over";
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
  return askDetails().then(persist);
}
function pick(destination) {
  to.set(placeName(destination));
  return routeDraft(destination);
}
function remember(destination) {
  if (destination === local) return;
  used = [destination, ...used.filter(place => placeName(place) !== placeName(destination))].slice(0, 5);
}
async function lookUp(text) {
  if (selected?.email && selected.email === typedMailbox(text)) return true;
  routeDraft(null, "Checking…");
  const started = lookupId;
  const email = typedMailbox(text);
  let destination = email && { email }, missing;
  if (!email && text.includes("@")) missing = "Check the email address.";
  else if (!email) {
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

function write(state) {
  const ticket = ++revision;
  $("save-draft").disabled = true;
  $("storage").textContent = "";
  const failed = () => {
    if (ticket !== revision) return;
    $("save-draft").disabled = false;
    $("storage").textContent = state ? "Couldn’t save in this browser." : "Couldn’t delete the saved copy.";
  };
  try {
    const tx = database.transaction("local", "readwrite");
    const store = tx.objectStore("local");
    if (state) store.put(state, "session");
    else store.delete("session");
    tx.onabort = failed;
    tx.oncomplete = () => {
      if (ticket !== revision) return;
      $("save-draft").disabled = false;
      $("storage").textContent = state?.manual ? "Draft saved" : state ? "Saved" : "";
      saved = state?.manual ? state : undefined;
      revealed = !!saved;
      showSaved();
      $("remember").disabled = false;
      if ($("modal").open && !$("history").hidden) showDraftEntry();
    };
  } catch {
    failed();
  }
}

function snapshot(manual) {
  return {
    values: values(),
    // Text, or the position of a placed file in the list below.
    blocks: editor.blocks().map(block => typeof block === "string" ? block
      : files.findIndex(item => item.file === block.file)),
    answers: suggested.given(),
    includeContext,
    recipient: recipient(),
    security: Boolean(secure),
    originalRecipient: draftRecipient,
    files: files.map(({ file, field, data, notes }) => ({ file, field, data, notes })),
    draft,
    imported,
    manual,
    // Details of a security problem shouldn’t linger on this device after it is reported.
    receipts: manual ? [] : receipts.filter(receipt => receipt.sent?.fields.security !== "yes").map(expire),
  };
}

// What a report left out is offered for 30 days.
function expire(receipt) {
  if (receipt.left && Date.now() - Date.parse(receipt.received) > 30 * 864e5) delete receipt.left;
  return receipt;
}

function showSaved() {
  $("recover").hidden = !saved;
  $("kept").textContent = saved?.manual ? "Saved draft"
    : "Saved draft and sent feedback";
}

function persist() {
  if ($("remember").checked) write(snapshot(false));
}

$("remember").checked = false;
$("remember").disabled = true;
function unavailable() {
  $("storage").textContent = "This browser can’t save feedback.";
}
try {
  const request = indexedDB.open(hosted ? "ufb-studio-pages" : "ufb-studio", 1);
  request.onupgradeneeded = () => request.result.createObjectStore("local");
  request.onerror = unavailable;
  request.onsuccess = () => {
    database = request.result;
    const read = database
      .transaction("local")
      .objectStore("local")
      .get("session");
    read.onerror = unavailable;
    read.onsuccess = () => {
      saved = read.result;
      // A finished report in the older format can't be sent any more. Its text and files stay.
      if (saved?.draft?.manifest) Object.assign(saved, { draft: undefined, imported: false });
      showSaved();
      $("remember").disabled = !!saved;
      $("save-draft").disabled = !!saved && !saved.manual;
      if ($("modal").open && !$("history").hidden) showDraftEntry();
    };
  };
} catch {
  unavailable();
}

$("remember").onchange = async () => {
  const box = $("remember");
  if (box.checked && saved) {
    // Nothing is remembered until the question is answered.
    box.checked = false;
    if (!(await ask("Replace the saved draft?", "Replace"))) return;
    box.checked = true;
  }
  if (box.checked) persist();
  else write(null);
};
$("forget").onclick = async () => {
  if (await ask(saved.manual ? "Forget the saved draft?" : "Forget the saved draft and sent feedback?", "Forget"))
    write(null);
};
async function restore() {
  if (!saved || !(await replaceable())) return false;
  const { answers, manual } = saved;
  ({ draft, imported } = saved);
  draftRecipient = saved.originalRecipient ?? saved.recipient ?? null;
  const demo = saved.recipient === "local" && !hosted;
  const address = saved.recipient && saved.recipient !== "local" ? saved.recipient : "";
  const email = typedMailbox(address);
  secure = saved.security ? {} : undefined;
  place = undefined;
  to.set(demo ? local.name : address.replace("https://", ""));
  selectDestination(demo ? local : email ? { email } : null, address
    ? "Press Enter in “To” to check this website again." : "Choose where to send the restored draft.");
  const items = saved.files.map(item => ({ ...item }));
  fill(saved.values, (saved.blocks ?? [saved.values.message ?? ""])
    .map(block => typeof block === "number" ? items[block] : block), items);
  includeContext = saved.includeContext ?? true;
  if (manual) {
    revealed = true;
    $("storage").textContent = "";
  } else {
    const known = new Set(receipts.map((r) => r.id));
    receipts.push(...saved.receipts.filter((r) => !known.has(r.id)).map(expire));
    saved = undefined;
    $("remember").checked = true;
    $("recover").hidden = true;
  }
  $("remember").disabled = $("save-draft").disabled = false;
  $("status").textContent = "";
  render();
  askDetails(answers ?? []).then(persist);
  return true;
}
$("restore").onclick = restore;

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
  $("say-from").hidden = imported;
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
  persist();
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
    to.set(usual ? placeName(usual) : place?.title ?? place ?? "", place?.plugin);
    selectDestination(usual, place?.missing);
  }
  fill({}, [""], []);
  changed();
  render();
  // Forget the last draft's answers before saving over it.
  askDetails([]).then(() => {
    if (!hasContent()) draftRecipient = undefined;
    persist();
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
    to.set(usual ? placeName(usual) : place?.title ?? place ?? "", place?.plugin);
  }
  selectDestination(usual, place?.missing);
  draftRecipient = recipient();
  const { blocks, items } = reportItems(draft, splitMessage);
  fill(draft.fields, blocks, items);
  await askDetails([]);
  render();
  persist();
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
  draft = await prepareReport({
    message: editor.blocks(),
    fields: {
      ...(includeContext && context),
      subject: subject.value.trim() ? subject.value : undefined,
      from: from.value,
      ...suggested.details?.values(),
      ...(secure && { security: "yes" }),
    },
    items: media.items,
  });
  persist();
  render();
}

async function checkEvidence(sending = false) {
  await formReady;
  const notices = [];
  const comments = mediaNotes();
  const answers = Object.values(imported ? {} : suggested.details?.values() ?? {});
  const message = [editor.text, ...answers, ...comments.map(note => note.comment)].join("\n");
  const types = files.map(({ file }) => file.type);
  if (comments.length) types.push("application/json");
  if (sending && selected) {
    const origin = selected.email ?? new URL(selected.url).origin;
    if (draftRecipient && draftRecipient !== recipient()) {
      const previous = draftRecipient === "local" ? "the local demo" : draftRecipient;
      notices.push("This draft was started for " + previous + ". Send it to " + origin + " instead?");
    }
    if (selected !== local) {
      notices.push(...recipientNotices({
        recipient: origin, message, subject: subject.value,
        files: types.length,
        metadata: Boolean((includeContext && Object.keys(context).length) || answers.length),
      }));
    }
    if (selected.email && files.reduce((sum, { file }) => sum + file.size, 0) > 14e6)
      notices.push("These files may be too large to email.");
    if (selected.visibility === "public") notices.push("Anyone will be able to read this report.");
  }
  const open = imported ? [] : suggested.choices();
  if (open.length) notices.unshift(open.length === 1 ? "Include this?" : "Include these?");
  const email = sending && selected?.email;
  const verb = email ? "Open email" : sending ? "Send" : "Save";
  return confirmDraft({
    message, types, notices, proceed: verb + " anyway",
    customize(panel) {
      if (open.length) suggested.showChoices(panel, open, verb);
      if (sending && selected?.visibility === "public" && !secure && !imported) offerPrivate(document, panel, () => { markNext = true; });
    },
  });
}

$("save-draft").onclick = async () => {
  if (!hasContent()) {
    $("status").textContent = "Add a note, subject or file to save a draft.";
    return;
  }
  if (saved && !(await ask("Replace the saved draft?", "Replace"))) return;
  write(snapshot(!$("remember").checked));
};

const saveCopy = () =>
  run(async () => {
    if (!(await checkEvidence())) return;
    await prepare();
    const link = document.createElement("a");
    link.href = URL.createObjectURL(await packReport(draft));
    link.download = reportFilename(draft);
    link.click();
    setTimeout(() => URL.revokeObjectURL(link.href), 30000);
  });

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
  persist();
}

function showDraftEntry() {
  const manual = saved?.manual;
  const active = $("remember").checked && hasContent();
  $("restore-recent").hidden = !saved || manual;
  $("resume").hidden = !manual && !active;
  $("drafts").hidden = $("restore-recent").hidden && $("resume").hidden;
  const name = manual ? (revealed && saved.values.subject) : subject.value;
  $("resume").replaceChildren(element("strong", name || (manual ? "Saved draft" : "Your draft")), element("small", "Resume writing"));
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
$("restore-recent").onclick = async () => {
  if (await restore()) recent();
};
$("resume").onclick = async () => {
  if (!saved || await restore()) $("close").click();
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
let markNext = false;
$("send").onclick = async () => {
  if ($("save").hidden) return saveCopy();
  await run(async () => {
    if (from.problem && !imported) throw Error(from.problem);
    if (!(await checkEvidence(true))) return;
    await prepare();
    if (!selected) throw Error("Choose a destination.");
    if (selected.email) {
      $("status").textContent = await openEmail({ to: selected.email, report: draft, mention: signature.included });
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
  if (markNext) markSecurity(true);
  markNext = false;
};

// Receipt media is loaded on demand and never included in draft persistence.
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
  $("history").hidden = $("drafts").hidden = true;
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
const replies = new WeakMap();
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
    persist();
    $("note").focus();
  }));
  $("post").disabled = !$("note").value.trim() && !items.length;
}

// Sending the same reply again after a failure adds it only once. An edited one is new.
function changeReply() {
  reply.text = $("note").value;
  reply.report = undefined;
  renderReply();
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
  persist();
  // The reply is in view, so only a screen reader needs to be told.
  $("progress").className = "spoken";
  $("progress").textContent = "Reply sent.";
  $("content").lastChild.scrollIntoView();
});

if (!hosted) to.set(local.name);
selectDestination(hosted ? null : local);
reset();
if (location.hash === "#recent") recent();
