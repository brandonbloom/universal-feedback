import { openEmail } from "../web/mail.js";
import { mountDestination, typedMailbox } from "../web/destination.js";
import { bindFileDrop, bindImagePaste, mountDraftFields, mountSubject, showSuccessfulSend } from "../web/draft-fields.js";
import { bindMenu, isMedia, mountMedia } from "../web/draft-media.js";
import { mountSuggestions } from "../web/suggestions.js";
import { plainText, splitMessage } from "../web/message.js";
import { mountFrom } from "../web/from.js";
import { offerPrivate, securityPanel, securityRoute } from "../web/security.js";
import { findSecurityContact, findSite, readTracked, replyTracked, securityFile, sendReport } from "../web/sink.js";
import {
  confirmDraft, feedbackReference, prepareReport, recipientNotices, reportFilename, sendProblem,
} from "../web/draft.js";
import { packReport, writeReport } from "../web/report.js";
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
  activeReport,
  pendingNote;

async function attach(chosen) {
  let items = [];
  await run(async () => { items = await add(chosen.map(file => ({ file }))); });
  return items;
}
mountDraftFields($("draft-fields"), { onFiles: attach });
const subject = $("subject");
const title = mountSubject({ field: subject, add: $("add-subject"), changed });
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
bindMenu($("add-tool"), $("tools"), () => busy);
bindMenu($("more"), $("actions"), () => busy, true);
const to = mountDestination($("to-field"), {
  suggestions: () => [
    ...(hosted ? [] : [{ title: local.name, detail: "A receiver on this computer, for sample data", pick: () => pick(local) }]),
    ...used.map(place => ({ title: placeName(place), pick: () => pick(place) })),
  ],
  edited(text, missing, resolved) {
    if (missing) return routeDraft(null, missing, true, resolved);
    const email = typedMailbox(text);
    routeDraft(email ? { email } : null, text.trim() && (text.includes("@") ? "Finish the email address to send this."
      : "Press Enter to ask this website where its feedback goes."), true);
  },
  enter: lookUp,
  done: () => editor.focus(),
});

const from = mountFrom(document, changed);
$("where").after(from.element);
$("say-from").onclick = () => from.open();

// App details arrive with a report. Nobody is asked to type them.
let context = {}, includeContext = true, mention = true;
/** A report's details for display. These come from other software, so show them as text. */
function details({ ufb, id, files, subject, ...rest }) {
  return Object.entries(rest).map(([name, value]) => [name, typeof value === "string" ? value : JSON.stringify(value)]);
}
function renderContext() {
  const section = $("context");
  section.replaceChildren();
  const target = details(context).map(([, value]) => value).join(" / ");
  function line(caption, value, input) {
    const label = element(input ? "label" : "div", "");
    if (input) label.append(input);
    label.append(caption, element("small", value));
    section.append(label);
  }
  if (imported) for (const [name, value] of details(draft?.fields ?? {})) line(name, value);
  else if (target) {
    const check = document.createElement("input");
    check.type = "checkbox";
    check.checked = includeContext;
    check.onchange = () => {
      includeContext = check.checked;
      changed();
    };
    line("Include app details", target, check);
  }
  if (selected?.email) {
    const check = document.createElement("input");
    check.type = "checkbox";
    check.checked = mention;
    check.onchange = () => { mention = check.checked; };
    line("Mention UFB", "One last line with a link", check);
  }
  section.hidden = !section.childElementCount;
}

const local = {
  url: location.origin + "/feedback",
  name: "Local demo",
  later: true,
};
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
    to.set(usual ? placeName(usual) : place?.title ?? place ?? "");
    selectDestination(usual, place?.missing);
    draftRecipient &&= recipient();
  }
  persist();
  editor.focus();
}

// Only a marked draft makes us ask for security.txt.
async function routeSecurity() {
  const mark = secure, site = usual, page = site?.origin ?? place?.page ?? (typeof place === "string" ? place : null);
  if (site === local) mark.route = { kind: "usual", say: "Marked as a security problem. This demo stays on your computer." };
  else if (site?.email && !site.origin) mark.route = securityRoute({ typed: site.email });
  else if (!page) mark.route = waiting;
  else {
    mark.route = undefined;
    use(null, "");
    const started = lookupId;
    const contact = await findSecurityContact(page, site).catch(() => undefined);
    if (started !== lookupId || secure !== mark) return;
    mark.route = securityRoute({ contact, audience: site?.audience });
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
  if (secure) $("notice").after(securityPanel(document, secure.route, {
    undo: () => markSecurity(false),
    message: () => [subject.value, editor.text].filter(Boolean).join("\n\n"),
  }));
}

function showDestination(missing) {
  const target = $("target");
  target.replaceChildren();
  // “To” already shows an email address.
  const address = element("bdi", selected?.url ?? "");
  address.dir = "ltr";
  const named = Boolean(selected?.name);
  if (named) {
    const strong = element("strong", "");
    strong.append(element("bdi", selected.name));
    target.append(strong, " ");
    address.className = "address";
  }
  const audience = { public: "Public", private: "Private" }[selected?.audience];
  if (audience) target.append(named ? "· " : "", audience, " · ");
  target.append(selected ? address : missing ?? "Choose a destination to send this, or save a copy.");
  if (selected?.privacy) {
    const link = element("a", "Privacy policy");
    link.href = selected.privacy;
    link.target = "_blank";
    link.rel = "noopener noreferrer";
    target.append(" · ", link);
  }
  if (!secure && !imported) {
    const mark = element("button", "Security problem?");
    mark.className = "plain";
    mark.id = "security";
    mark.onclick = () => markSecurity(true);
    target.append(" ", mark);
  }
  showSecurity();
  from.learns(selected?.email && "Your email address",
    selected?.identity && (selected.identity.why ?? "This site asks who is writing."));

  let notice = "";
  if (!selected);
  else if (selected === local) notice = "Anyone with access to this demo receiver can read or delete your feedback.";
  else if (selected.email) notice = "They’ll see your email address, like any email. You send it from your mail app.";
  else {
    if (selected.audience === "public") notice = "Anyone can read this report.";
    else if (!audience) notice = "This site hasn’t said who can read reports.";
    if (selected.accepts && !selected.accepts.includes("application/zip")) notice += " It takes text only, without files.";
  }
  $("notice").textContent = notice;
  $("notice").hidden = !notice;
  $("notice").classList.toggle("caution", selected === local || selected?.audience === "public");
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
  $("send").textContent = destination?.email ? "Write email" : "Send";
  $("send").disabled = !destination;
}

// Ask what the new destination wants. Keep the answers so far, even any that it
// didn't ask for, so changing the destination never loses someone's words.
function askDetails(given) {
  formReady = suggested.ask(selected?.form, context, given)
    .catch(() => {
      $("status").textContent = "Couldn’t load the extra questions. You can still send feedback.";
    });
  return formReady;
}

function routeDraft(destination, missing, typing, resolved) {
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
        missing = "This site needs to know who is writing, and Studio can’t sign in there. Enter an email address, or save a copy.";
      else destination = { ...send, ...site };
    } catch {
      missing = "This site doesn’t say where to send feedback. Enter an email address instead, or save a copy.";
    }
  }
  if (started !== lookupId) return false;
  if (destination) await pick(destination);
  else if (secure && !text.includes("@")) {
    place = text;
    await routeSecurity();
  } else {
    if (!text.includes("@")) place = text;
    showDestination(missing);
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
  $("storage").textContent = state ? "Saving…" : "Removing saved data…";
  const failed = () => {
    if (ticket !== revision) return;
    $("save-draft").disabled = false;
    $("storage").textContent = "Storage failed. Older data may remain. Download a copy.";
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
      $("storage").textContent = state?.manual
        ? "Draft saved once · further edits are temporary"
        : state ? "Saved in this browser" : "Temporary · lost on reload";
      saved = state?.manual ? state : undefined;
      $("restore").textContent = "Restore";
      revealed = !!saved;
      $("recover").hidden = !saved;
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
    receipts: manual ? [] : receipts.filter(receipt => receipt.sent?.fields.security !== "yes"),
  };
}

function persist() {
  if ($("remember").checked) write(snapshot(false));
}

$("remember").checked = false;
$("remember").disabled = true;
function unavailable() {
  $("storage").textContent = "Storage unavailable · temporary only";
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
      $("restore").textContent = saved && !saved.manual ? "Restore with autosave" : "Restore";
      $("recover").hidden = !saved;
      $("remember").disabled = !!saved;
      $("save-draft").disabled = !!saved && !saved.manual;
      if ($("modal").open && !$("history").hidden) showDraftEntry();
    };
  };
} catch {
  unavailable();
}

$("remember").onchange = () => {
  if ($("remember").checked) {
    if (saved && !confirm("Replace the saved copy with this draft and remember future edits?")) {
      $("remember").checked = false;
      return;
    }
    persist();
  } else write(null);
};
$("forget").onclick = () => {
  if (confirm("Delete the saved draft and receipts from this browser?"))
    write(null);
};
function restore() {
  if (!saved || !replaceable()) return false;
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
    $("storage").textContent = "Draft restored · further edits are temporary";
  } else {
    const known = new Set(receipts.map((r) => r.id));
    receipts.push(...saved.receipts.filter((r) => !known.has(r.id)));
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
  $("add-tool").hidden = imported;
  $("edit").hidden = !imported;
  $("say-from").hidden = imported;
  $("metadata").hidden = !draft;
  $("json").textContent = draft?.markdown ?? "";
  renderContext();
  media.render();
}

function changed() {
  draft = undefined;
  draftRecipient = hasContent() ? draftRecipient ?? recipient() : undefined;
  $("metadata").hidden = true;
  $("json").textContent = $("status").textContent = "";
  persist();
}

function replaceable() {
  return (
    !hasContent() ||
    confirm("Replace this draft? Download it first if you want to keep a copy.")
  );
}

function reset() {
  imported = false;
  if (secure) {
    secure = undefined;
    to.set(usual ? placeName(usual) : place?.title ?? place ?? "");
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
$("clear").onclick = () => {
  if (replaceable()) reset();
};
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

async function run(action) {
  if (busy) return;
  busy = true;
  const focused = document.activeElement;
  $("status").textContent = $("progress").textContent = "";
  document.querySelector("main").inert = true;
  $("modal").inert = $("modal").open;
  try {
    await action();
  } catch (error) {
    $($("modal").open ? "progress" : "status").textContent = error.message;
  } finally {
    busy = false;
    document.querySelector("main").inert = $("modal").inert = false;
    if ($("modal").open && !$("back").hidden && !$("progress").textContent) $("heading").focus();
    else if (document.activeElement === document.body) focused?.focus({ preventScroll: true });
  }
}

async function load(file) {
  const result = await openReport(file);
  if (!replaceable()) return;
  draft = result;
  imported = true;
  // The report carries its own mark.
  if (secure) {
    secure = undefined;
    to.set(usual ? placeName(usual) : place?.title ?? place ?? "");
  }
  selectDestination(usual, place?.missing);
  draftRecipient = recipient();
  const { blocks, items } = reportItems(draft, splitMessage);
  fill(draft.fields, blocks, items);
  await askDetails([]);
  render();
  persist();
  $("status").textContent = "Report checked on this device. Nothing sent.";
}

async function add(items) {
  if (imported) throw Error("Choose Edit as new draft before adding files.");
  const next = files.concat(items);
  if (
    next.length + Number(next.some(item => item.notes?.length)) > 16 ||
    next.reduce((n, item) => n + item.file.size, 0) > 128 * 1024 ** 2
  )
    throw Error("Choose up to 16 files totaling at most 128 MiB.");
  for (const { file } of items) {
    if (!file.size || !file.name.trim() || [...file.name].length > 128)
      throw Error("Choose nonempty files with names up to 128 characters.");
  }
  // Keep a snapshot even if the user moves or changes the original file.
  const snapshots = [];
  for (const item of items) {
    const { file } = item;
    const copy = new File([await file.arrayBuffer()], file.name, {
      type: file.type,
    });
    snapshots.push({ ...item, file: copy });
  }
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
  highlight: $("composer"),
  enabled: () => !busy && !$("modal").open,
  onFiles: chosen => chosen.length === 1 && /\.ufb$/i.test(chosen[0].name)
    ? run(() => load(chosen[0]))
    : attach(chosen),
  onError: error => { $("status").textContent = error; },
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
      notices.push("These files may be too large to email. Many mail services stop at about 20 MB.");
    if (selected.audience === "public") notices.push("Anyone will be able to read this report.");
  }
  const open = imported ? [] : suggested.choices();
  if (open.length) notices.unshift(open.length === 1
    ? "Your call: this could help, but it won’t be included unless you say so."
    : "Your call: these could help, but they won’t be included unless you say so.");
  const email = sending && selected?.email;
  const verb = email ? "Write email" : sending ? "Send" : "Save";
  return confirmDraft({
    message, types, notices, proceed: verb + " anyway",
    customize(panel) {
      if (open.length) suggested.showChoices(panel, open, verb);
      if (sending && selected?.audience === "public" && !secure && !imported) offerPrivate(document, panel, () => { markNext = true; });
    },
  });
}

$("save-draft").onclick = () => {
  if (!hasContent()) {
    $("status").textContent = "Add a note, subject or file to save a draft.";
    return;
  }
  if (saved && !confirm("Replace the saved draft on this device?")) return;
  write(snapshot(!$("remember").checked));
};

$("save").onclick = () =>
  run(async () => {
    if (!(await checkEvidence())) return;
    await prepare();
    const link = document.createElement("a");
    link.href = URL.createObjectURL(await packReport(draft));
    link.download = reportFilename(draft);
    link.click();
    setTimeout(() => URL.revokeObjectURL(link.href), 30000);
  });

// Keep what was sent for this visit, without file bytes. A tracker can say more.
function rememberSent(answer) {
  const { fields, message, files } = draft;
  receipts.unshift({
    id: answer.ref ?? fields.id, own: !answer.ref, subject: fields.subject, received: new Date().toISOString(),
    to: selected.url, page: answer.page, report: answer.report,
    sent: { fields, message, files: [...files].map(([path, { size }]) => ({ path, size })) },
  });
  persist();
}

function showDraftEntry() {
  const manual = saved?.manual;
  const active = $("remember").checked && hasContent();
  $("restore-recent").hidden = !saved || manual;
  $("resume").hidden = !manual && !active;
  const name = manual ? (revealed && saved.values.subject) : subject.value;
  $("resume").textContent = name ? "Resume draft · " + name : "Resume saved draft";
}

function recent() {
  $("heading").textContent = "Recent feedback";
  $("back").hidden = $("follow").hidden = true;
  $("history").hidden = false;
  showDraftEntry();
  clearReceipt();
  $("destination").textContent = $("progress").textContent = $("note").value = "";
  $("history").replaceChildren();
  if (!receipts.length)
    $("history").append(element("p", "No feedback sent in this session."));
  for (const receipt of receipts) {
    const reference = feedbackReference(receipt.id);
    const button = element("button", (receipt.subject || "Feedback") + " · " + reference);
    button.append(element("small", new Date(receipt.received).toLocaleString() +
      " · " + (receipt.to ?? "")));
    button.onclick = () => receiptView(receipt);
    $("history").append(button);
  }
  if (!$("modal").open) $("modal").showModal();
  $("heading").focus();
  $("modal").scrollTop = 0;
}
$("open").onclick = $("back").onclick = recent;
$("restore-recent").onclick = () => {
  if (restore()) recent();
};
$("resume").onclick = () => {
  if (!saved || restore()) $("close").click();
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
  $("note").value = "";
};
let markNext = false;
$("send").onclick = async () => {
  await run(async () => {
    if (from.problem && !imported) throw Error(from.problem);
    if (!(await checkEvidence(true))) return;
    await prepare();
    if (!selected) throw Error("Choose a destination.");
    if (selected.email) {
      $("status").textContent = await openEmail({ to: selected.email, report: draft, mention });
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
      throw Error(sendProblem(error) + " Your draft is unchanged. Send again to retry.");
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

/** Show a report's text and files. Pictures and videos open on request. */
function showReport({ fields, message, files }) {
  const content = $("content");
  const paths = files.map(({ path }) => path);
  content.append(element("pre", plainText(message, paths).trim() || "Files only"));
  for (const [name, value] of details(fields)) content.append(element("p", name + " · " + value));
  for (const { path, size, file } of files) {
    content.append(element("p", path.split("/").at(-1) + " · " + size.toLocaleString() + " bytes"));
    if (file && previewKind(file.type)) content.append(previewControl(file));
  }
}

function previewControl(file) {
  const kind = previewKind(file.type);
  const container = element("div", "");
  const button = element("button", "View " + kind);
  const body = element("div", "");
  let url;
  function clear() {
    if (url) URL.revokeObjectURL(url);
    url = undefined;
    body.replaceChildren();
    button.textContent = "View " + kind;
    button.setAttribute("aria-expanded", "false");
  }
  clear();
  receiptPreviews.add(clear);
  button.onclick = () => {
    if (url) return clear();
    const media = mediaPreview(file);
    url = media.src;
    body.replaceChildren(media);
    button.textContent = "Hide " + kind;
    button.setAttribute("aria-expanded", "true");
  };
  container.append(button, body);
  return container;
}

async function receiptView(receipt) {
  const { id, to, received, page, report: address } = receipt;
  clearReceipt();
  activeReport = undefined;
  $("history").hidden = $("restore-recent").hidden = $("resume").hidden = true;
  $("back").hidden = false;
  $("follow").hidden = true;
  $("heading").textContent = receipt.subject || "Feedback details";
  $("destination").textContent = to ?? "";
  const short = feedbackReference(id);
  const reference = element("div", "Reference ");
  reference.append(element("code", short));
  if (receipt.own) reference.append(" (from your draft)");
  if (id !== short) {
    const full = document.createElement("details");
    full.append(element("summary", "Full reference"), element("code", id));
    reference.append(full);
  }
  if (page) {
    const link = element("a", "Track this");
    link.href = page;
    link.target = "_blank";
    link.rel = "noopener noreferrer";
    reference.append(" · ", link);
  }
  $("content").replaceChildren(reference, element("p", new Date(received).toLocaleString()));
  $("heading").focus();
  $("modal").scrollTop = 0;
  if (!address) {
    if (receipt.sent) showReport(receipt.sent);
    $("content").append(element("p", "Saved for this session only. Follow-up is unavailable."));
    return;
  }
  // Leaving the detail view cancels the read, even if the same receipt is
  // immediately opened again.
  const controller = new AbortController();
  const cancel = () => controller.abort();
  receiptPreviews.add(cancel);
  const transport = (url, options) =>
    fetch(url, { ...options, signal: controller.signal, cache: "no-store" });
  $("progress").textContent = "Loading feedback…";
  let tracked, copy;
  try {
    tracked = await readTracked(address, transport);
    if (tracked.bundle) copy = await openReport(await (await transport(
      new URL(tracked.bundle, address).href, { credentials: "omit", redirect: "error" })).blob());
    if (controller.signal.aborted) return;
  } catch {
    if (controller.signal.aborted) return;
    $("progress").textContent = "Couldn’t load this report. Showing what you sent.";
    if (receipt.sent) showReport(receipt.sent);
    const retry = element("button", "Retry");
    retry.onclick = () => receiptView(receipt);
    $("content").append(retry);
    return;
  } finally {
    receiptPreviews.delete(cancel);
  }
  $("progress").textContent = "";
  activeReport = address;
  $("follow").hidden = false;
  if (typeof tracked.status === "string") $("content").append(element("p", tracked.status));
  if (copy) showReport({ ...copy, files: [...copy.files].map(([path, file]) => ({ path, size: file.size, file })) });
  else if (receipt.sent) showReport(receipt.sent);
  for (const path of tracked.missing ?? [])
    $("content").append(element("p", String(path).split("/").at(-1) + " · still to come"));
  for (const { from, text } of tracked.messages ?? []) {
    if (typeof text !== "string") continue;
    $("content").append(element("small", from === "team" ? "They wrote" : "You wrote"), element("pre", text));
  }
  $("modal").scrollTop = 0;
}
$("post").onclick = () =>
  run(async () => {
    const message = $("note").value.trim();
    if (!message) throw Error("Write a note first.");
    // Sending the same note again after a failure adds it only once.
    if (pendingNote?.message !== message || pendingNote.address !== activeReport)
      pendingNote = { message, address: activeReport, report: await writeReport({ message }) };
    try {
      await replyTracked(activeReport, pendingNote.report);
    } catch (error) {
      throw Error(sendProblem(error));
    }
    pendingNote = undefined;
    $("content").append(element("small", "You wrote"), element("pre", message));
    $("note").value = "";
    $("progress").textContent = "Note sent.";
  });

if (!hosted) to.set(local.name);
selectDestination(hosted ? null : local);
reset();
if (location.hash === "#recent") recent();
