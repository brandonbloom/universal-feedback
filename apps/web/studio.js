import { emailDraft } from "../web/mail.js";
import { bindFileDrop, bindImagePaste, mountDraftFields, mountSubject, showSuccessfulSend } from "../web/draft-fields.js";
import { bindMenu, bindPopover, isMedia, mountMedia } from "../web/draft-media.js";
import { mountSuggestions } from "../web/suggestions.js";
import { joinMessage, splitMessage } from "../web/message.js";
import { recipientNotices } from "../web/send-checks.js";
import { discover } from "../web/discovery.js";
import { version } from "../web/routes.js";
import { Client, compose, confirmEvidence, feedbackReference } from "../web/client.js";
import { archive, bundleFilename } from "../web/archive.js";
import { screenshot, screenRecording } from "../web/collect.js";
import { inspect, validate, verifiedFile } from "./bundle.js";

const $ = (id) => document.getElementById(id);
const client = new Client();
const hosted = document.body.hasAttribute("data-static");
let receipts = [],
  draft,
  imported = false,
  busy = false;
let database,
  saved,
  revealed = false,
  revision = 0,
  activeId,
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
bindPopover($("change"), $("route"), () => busy, true);

// App details arrive with a report. Nobody is asked to type them.
let context = {}, includeContext = true;
function renderContext() {
  const section = $("context");
  section.replaceChildren();
  const target = [context.app, context.component, context.traceId].filter(Boolean).join(" / ");
  function line(caption, value, input) {
    const label = element(input ? "label" : "div", "");
    if (input) label.append(input);
    label.append(caption, element("small", value));
    section.append(label);
  }
  if (target && imported) line("App details", target);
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
  const source = reporter(draft?.manifest);
  if (source) line("Reporting app", source);
  section.hidden = !section.childElementCount;
}

const local = {
  url: location.origin + "/ufb",
  name: "Local demo",
  method: "resumable",
  accepts: ["text", "files"],
};
let selected, draftRecipient, formReady;
// Only a built-in demo can be restored without a fresh discovery.
function recipient() {
  return selected === local ? "local" : selected ? selected.email ?? new URL(selected.url).origin : null;
}

function showDestination() {
  const target = $("target");
  target.replaceChildren(element("span", "To "));
  const address = element("bdi", selected ? selected.email ?? selected.url : $("domain").value.trim());
  address.dir = "ltr";
  const names = [selected?.organization, selected?.name].filter(Boolean);
  if (names.length) {
    const strong = element("strong", "");
    for (const label of names) {
      if (strong.childNodes.length) strong.append(" · ");
      strong.append(element("bdi", label));
    }
    target.append(strong, " ");
    address.className = "address";
  }
  const audience = { public: "Public", private: "Private" }[selected?.audience];
  if (audience) target.append(names.length ? "· " : "", audience, " · ");
  if (selected) target.append(address);
  else if (address.textContent) target.append(address, " · Not checked yet");
  else target.append(element("strong", "Nobody yet"));
  if (selected?.privacy) {
    const link = element("a", "Privacy policy");
    link.href = selected.privacy;
    link.target = "_blank";
    link.rel = "noopener noreferrer";
    target.append(" · ", link);
  }
  $("change").textContent = selected ? "Change" : "Choose…";

  let notice = "";
  if (!selected) notice = "Choose a destination to send this, or save a bundle.";
  else if (selected === local) notice = "Anyone with access to this demo receiver can read or delete your feedback.";
  else {
    if (selected.audience === "public") notice = "Anyone can read this report.";
    else if (!audience) notice = "This site hasn’t said who can read reports.";
    if (!selected.accepts.includes("files")) notice += " It takes text only, without files.";
    if (selected.email) notice += " You’ll get an email draft to send from your mail app.";
  }
  $("notice").textContent = notice;
  $("notice").hidden = !notice;
  $("notice").classList.toggle("caution", selected === local || selected?.audience === "public");
}

function selectDestination(destination) {
  selected = destination;
  if (!destination || destination === local) $("methods").hidden = true;
  showDestination();
  $("send").textContent = destination?.email ? "Save email draft" : "Send";
  $("send").disabled = !destination;
}

// Ask what the new destination wants. Keep the answers so far, even any that it
// didn't ask for, so changing the destination never loses someone's words.
function askDetails(given) {
  formReady = suggested.ask(selected?.form ?? [], context.app ? { app: context.app } : {}, given)
    .catch(() => {
      $("status").textContent = "Couldn’t load the extra questions. You can still send feedback.";
    });
  return formReady;
}

function routeDraft(destination) {
  selectDestination(destination);
  // A prepared draft holds answers to the last destination's questions.
  if (!imported) draft = undefined;
  if (hasContent()) draftRecipient ??= recipient();
  return askDetails().then(persist);
}
if (hosted) $("local").hidden = true;
$("domain").oninput = () => {
  $("lookup").textContent = "";
  if (selected) routeDraft(null);
  else showDestination();
};
$("local").onclick = () => {
  $("domain").value = "";
  $("lookup").textContent = "";
  $("route").hidePopover();
  routeDraft(local);
};
$("route").onsubmit = event => {
  event.preventDefault();
  run(async () => {
    selectDestination(null);
    $("lookup").textContent = "Checking site…";
    let site;
    try {
      site = await discover($("domain").value);
    } catch {
      $("lookup").textContent = "No feedback destination found. Check the domain, or save a bundle.";
      return;
    }
    const options = site.delivery.filter((d) => d.auth === "none");
    if (!options.length) {
      $("lookup").textContent = "This site needs sign-in, which Studio doesn’t support yet. Save a bundle instead.";
      return;
    }
    $("lookup").textContent = "";
    $("method").replaceChildren(
      ...options.map((d) => new Option(d.method + " · " + d.url)),
    );
    const { sendChecks, name, organization, audience, privacy, form } = site;
    const choose = () => routeDraft({
      ...options[$("method").selectedIndex], sendChecks, name, organization, audience, privacy, form,
    });
    $("method").onchange = choose;
    await choose();
    $("methods").hidden = options.length < 2;
    if (options.length < 2) $("route").hidePopover();
  });
};

function checkSelection() {
  if (!selected) throw Error("Choose a destination.");
  const { accepts, method } = selected;
  if (
    ((draft.manifest.message || draft.manifest.subject) && !accepts.includes("text")) ||
    (files.length && !accepts.includes("files"))
  )
    throw Error("This destination does not accept the full selection.");
  if (method !== "form") return;
  if (mediaNotes().length)
    throw Error("This destination can’t keep comments on pictures and videos. Save a bundle to share them.");
  if (imported && draft.manifest.artifacts.some(
    (a) => a.source || (a.profile && !["file", "details"].includes(a.profile)),
  ))
    throw Error("This destination can’t keep the report’s details about its files. Save a bundle to share them.");
}

// Outside a bundle, a picture's place in the message is marked by its name.
function plainMessage() {
  return joinMessage(editor.blocks(), file => file.name) || draft.manifest.message;
}

async function sendForm() {
  const body = new FormData();
  for (const key of ["message", "subject", "subjectSource", "app", "component", "traceId",
    "reportingApp", "reportingAppVersion"]) {
    const value = key === "message" ? plainMessage() : draft.manifest[key];
    if (value) body.append(key, value);
  }
  for (const { id } of draft.manifest.artifacts) body.append("file", draft.parts.get(id));
  const request = new Request(selected.url, {
    method: "POST",
    body,
    credentials: "omit",
    redirect: "error",
    referrerPolicy: "no-referrer",
    headers: { "Idempotency-Key": draft.manifest.id },
  });
  if (
    selected.maxBodyBytes &&
    (await request.clone().blob()).size > selected.maxBodyBytes
  )
    throw Error("The complete form exceeds this destination’s size limit.");
  const controller = new AbortController();
  const response = await fetch(request, { signal: controller.signal });
  if (!response.ok)
    throw Error("Form delivery returned " + response.status + ".");
  // A receipt is optional. Never turn an accepted write into a retry if the
  // destination sends an empty, slow, oversized or malformed response.
  if (!response.headers.get("content-type")?.startsWith("application/json")) return;
  const timeout = setTimeout(() => controller.abort(), 3000);
  try {
    const reader = response.body.getReader();
    const bytes = new Uint8Array(8192);
    let size = 0;
    while (true) {
      const { done, value } = await reader.read();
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
    controller.abort();
  }
}

function values() {
  return { message: editor.text, subject: subject.value, subjectSource: title.source, ...context };
}

function hasContent() {
  return Boolean(draft || files.length || editor.text || subject.value || suggested.details?.edited);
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
    answers: suggested.details?.given(),
    includeContext,
    recipient: recipient(),
    originalRecipient: draftRecipient,
    files: files.map(({ file, profile, source, field, notes }) => ({ file, profile, source, field, notes })),
    draft,
    imported,
    manual,
    receipts: manual ? [] : receipts.filter((r) => !r.manifest),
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
      // Upgrade only the local copy, without rewriting storage until the user saves.
      if (saved) {
        for (const item of [saved.values, saved.draft?.manifest, ...saved.receipts]) {
          if (!item) continue;
          if (item.title != null) item.subject ??= item.title;
          if (item.titleSource != null) item.subjectSource ??= item.titleSource;
          delete item.title;
          delete item.titleSource;
        }
      }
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
  $("domain").value = saved.recipient && saved.recipient !== "local" ? saved.recipient : "";
  selectDestination(demo ? local : null);
  $("lookup").textContent = demo ? "" : "Check the destination for the restored draft.";
  const items = saved.files.map(item => ({ ...item }));
  fill(saved.values, (saved.blocks ?? [saved.values.message ?? ""])
    .map(block => typeof block === "number" ? items[block] : block), items);
  includeContext = saved.includeContext ?? true;
  if (manual) {
    revealed = true;
    $("storage").textContent = "Draft restored · further edits are temporary";
  } else {
    const known = new Set(receipts.filter((r) => !r.manifest).map((r) => r.id));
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
  context = {};
  for (const key of ["app", "component", "traceId"])
    if (data[key] && (key !== "traceId" || /^[a-f0-9]{32}$/.test(data[key]))) context[key] = data[key];
  includeContext = true;
  subject.readOnly = imported;
  title.fill(data.subject, data.subjectSource);
  media.set(blocks, items);
}

function reporter(manifest) {
  if (!manifest?.reportingApp) return "";
  return manifest.reportingApp + " " + manifest.reportingAppVersion;
}

function render() {
  $("title").textContent = imported ? "Imported bundle" : "New feedback";
  $("composer").classList.toggle("imported", imported);
  title.readOnly = imported;
  $("add-tool").hidden = imported;
  $("edit").hidden = !imported;
  $("metadata").hidden = !draft;
  $("json").textContent = draft ? JSON.stringify(draft.manifest, null, 2) : "";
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
  if (files.some(item => item.profile === "annotations")) {
    $("status").textContent = "This report has anchored comments. Keep the original file IDs by sending or saving it unchanged.";
    return;
  }
  imported = false;
  changed();
  render();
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
  const result = await inspect(file);
  if (!replaceable()) return;
  draft = result;
  draftRecipient = recipient();
  imported = true;
  const { artifacts, message = "" } = draft.manifest;
  const placed = new Map();
  const items = artifacts.map(({ id, source, profile }) => {
    const item = { file: draft.parts.get(id), source, profile: profile === "file" ? undefined : profile };
    if (isMedia(item)) placed.set("artifacts/" + id, item);
    return item;
  });
  fill(draft.manifest, splitMessage(message, [...placed.keys()])
    .map(block => block.file ? placed.get(block.file) : block.text), items);
  await askDetails([]);
  render();
  persist();
  $("status").textContent = "Bundle checked locally. Nothing sent.";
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

// The SDK resolves each exact File to its artifact ID when preparing the draft.
// Retrying an unchanged draft reuses both the IDs and the generated sidecar.
function mediaNotes() {
  return files.flatMap(({ file, notes = [] }) => notes.map(note => ({ ...note, file })));
}

async function prepare() {
  if (draft) return;
  await formReady;
  const result = await compose({
    ...(includeContext && context),
    message: editor.blocks(),
    subject: title.source ? subject.value : subject.value.trim() || undefined,
    subjectSource: title.source,
    files: media.items,
    annotations: mediaNotes(),
    details: suggested.details?.values(),
  });
  validate(result.manifest);
  draft = result;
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
        metadata: Boolean((includeContext && Object.keys(context).length) || answers.length ||
          draft?.manifest.reportingApp),
      }));
    }
    if (selected.audience === "public") notices.push("Anyone will be able to read this report.");
  }
  const open = imported ? [] : suggested.choices();
  if (open.length) notices.unshift(open.length === 1
    ? "Your call: this could help, but it won’t be included unless you say so."
    : "Your call: these could help, but they won’t be included unless you say so.");
  const email = sending && selected?.email;
  return confirmEvidence(
    message, types, document.body, [], [], selected?.sendChecks, notices,
    email ? "Save email draft" : sending ? "Send anyway" : "Save anyway", panel => {
      if (open.length) suggested.showChoices(panel, open, email ? "Save email draft" : sending ? "Send" : "Save");
    },
  );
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
    link.href = URL.createObjectURL(await archive(draft));
    link.download = bundleFilename(draft.manifest.subject, draft.manifest.id);
    link.click();
    setTimeout(() => URL.revokeObjectURL(link.href), 30000);
  });

// Remote destinations need not offer a tracker. Retain only a session copy
// of the sent declaration, without file bytes or a background lookup.
function rememberRemote(id, localReference = false) {
  const { manifest } = draft;
  receipts.unshift({
    id, subject: manifest.subject, received: new Date().toISOString(),
    url: selected.url, manifest, localReference,
  });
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
      " · " + (receipt.url || local.url)));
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
$("send").onclick = () =>
  run(async () => {
    if (!(await checkEvidence(true))) return;
    await prepare();
    checkSelection();
    if (selected.method === "email") {
      const link = document.createElement("a");
      link.href = URL.createObjectURL(await emailDraft({
        email: selected.email, subject: draft.manifest.subject, message: plainMessage(),
        bundle: await archive(draft),
      }));
      link.download = "feedback.eml";
      link.click();
      setTimeout(() => URL.revokeObjectURL(link.href), 30000);
      $("status").textContent = "Email draft requested. Nothing sent.";
      return;
    }
    if (selected.method === "form") {
      $("status").textContent = "Sending form…";
      const receiptId = await sendForm();
      const reference = receiptId || draft.manifest.id;
      rememberRemote(reference, !receiptId);
      reset();
      showSuccessfulSend($("status"), reference, !receiptId);
      return;
    }
    const sender =
      selected === local ? client : Client.forDestination(selected);
    if (selected !== local) {
      const limits = await sender.capabilities();
      if (
        limits.ufb !== version ||
        (files.length &&
          (!limits.features?.includes("offset-upload") ||
            draft.manifest.artifacts.reduce((bytes, artifact) => bytes + artifact.size, 0) >
              limits.maxBytes))
      )
        throw Error("This destination cannot accept the complete report.");
    }
    $("status").textContent = "Sending declaration…";
    try {
      const receipt = await sender.submit(draft.manifest);
      if (selected === local && !receipts.some((r) => !r.manifest && r.id === receipt.id)) {
        receipts.unshift({ id: receipt.id, received: receipt.received, subject: draft.manifest.subject });
        persist();
      }
      await sender.resume(draft, ({ artifact, offset }) => {
        $("status").textContent =
          artifact.name +
          " · " +
          Math.floor((offset * 100) / artifact.size) +
          "%";
      });
      if (selected !== local) rememberRemote(receipt.id);
      reset();
      showSuccessfulSend($("status"), receipt.id);
    } catch (error) {
      throw Error(
        error.message +
          " Delivery may be partial. Send again without edits to retry.",
      );
    }
  });

// Receipt media is loaded on demand and never included in draft persistence.
const receiptPreviews = new Set();

function clearReceipt() {
  for (const dispose of receiptPreviews) dispose();
  receiptPreviews.clear();
  $("content").replaceChildren();
}

function previewControl(id, artifact) {
  const kind = previewKind(artifact.mediaType);
  const container = element("div", "");
  const button = element("button", "View " + kind);
  const body = element("div", "");
  let request, url;
  function clear() {
    request?.abort();
    request = undefined;
    if (url) URL.revokeObjectURL(url);
    url = undefined;
    body.replaceChildren();
    button.textContent = "View " + kind;
    button.setAttribute("aria-expanded", "false");
  }
  clear();
  receiptPreviews.add(clear);
  button.onclick = async () => {
    if (request) return clear();
    request = new AbortController();
    const { signal } = request;
    button.textContent = "Hide " + kind;
    button.setAttribute("aria-expanded", "true");
    body.textContent = "Loading…";
    try {
      const response = await fetch(client.url("download", id, artifact.id), {
        signal, cache: "no-store", redirect: "error", mode: "same-origin",
      });
      if (!response.ok) throw Error();
      const file = await verifiedFile(artifact, await response.arrayBuffer());
      if (signal.aborted) return;
      const media = mediaPreview(file);
      url = media.src;
      body.replaceChildren(media);
    } catch {
      if (signal.aborted) return;
      clear();
      body.textContent = "Could not load or verify this attachment. Try again.";
    }
  };
  container.append(button, body);
  return container;
}

async function receiptView(receipt) {
  const { id, url, received } = receipt;
  clearReceipt();
  activeId = undefined;
  $("history").hidden = $("restore-recent").hidden = $("resume").hidden = true;
  $("back").hidden = false;
  $("follow").hidden = true;
  $("heading").textContent = receipt.subject || "Feedback details";
  $("destination").textContent = url || local.url;
  const short = feedbackReference(id);
  const reference = element("div", "Reference ");
  reference.append(element("code", short));
  if (receipt.localReference) reference.append(" (from your draft)");
  if (id !== short) {
    const details = document.createElement("details");
    details.append(element("summary", "Full reference"), element("code", id));
    reference.append(details);
  }
  $("content").replaceChildren(reference, element("p", new Date(received).toLocaleString()));
  $("heading").focus();
  $("modal").scrollTop = 0;
  let result = receipt;
  if (!receipt.manifest) {
    // Leaving the detail view cancels the read, even if the same receipt
    // is immediately opened again.
    const controller = new AbortController();
    const cancel = () => controller.abort();
    receiptPreviews.add(cancel);
    $("progress").textContent = "Loading feedback…";
    try {
      const reader = new Client(location.origin, (path, options) =>
        fetch(path, { ...options, signal: controller.signal, cache: "no-store" }));
      result = await reader.read(id);
      if (controller.signal.aborted) return;
      if (result.id !== id || result.manifest.id !== id ||
          !Array.isArray(result.notes) || !Array.isArray(result.transfers) ||
          result.notes.some(note => typeof note?.message !== "string") ||
          result.transfers.some(item => typeof item?.id !== "string"))
        throw Error();
      // The local prototype serializes absent subject fields as null.
      for (const key of ["subject", "subjectSource"])
        if (result.manifest[key] === null) delete result.manifest[key];
      validate(result.manifest);
    } catch {
      if (controller.signal.aborted) return;
      $("progress").textContent = "Could not load or verify this report. Showing the saved receipt.";
      const retry = element("button", "Retry");
      retry.onclick = () => receiptView(receipt);
      $("content").append(retry);
      return;
    } finally {
      receiptPreviews.delete(cancel);
    }
    $("progress").textContent = "";
    activeId = id;
    $("follow").hidden = false;
  }
  const { manifest } = result;
  $("heading").textContent = manifest.subject || "Feedback details";
  const names = new Map((manifest.artifacts ?? []).map(({ id, name }) => ["artifacts/" + id, name]));
  $("content").append(element("pre", splitMessage(manifest.message ?? "", [...names.keys()])
    .map(block => block.text ?? names.get(block.file)).join("\n\n") || "Files only"));
  if (manifest.subjectSource) $("content").prepend(element("small", "Generated subject"));
  for (const [label, value] of [
    ["App", manifest.app], ["Reporting app", reporter(manifest)],
    ["Component", manifest.component], ["Trace ID", manifest.traceId],
  ]) {
    if (value) $("content").append(element("p", label + " · " + value));
  }
  for (const file of manifest.artifacts ?? []) {
    const transfer = result.transfers?.find((t) => t.id === file.id);
    const state = transfer ? (transfer.complete ? "complete" : "incomplete") : "";
    $("content").append(element("p",
      [file.name, file.size.toLocaleString() + " bytes", file.profile, file.source, state]
        .filter(Boolean).join(" · ")));
    if (!receipt.manifest && transfer?.complete && previewKind(file.mediaType))
      $("content").append(previewControl(id, file));
  }
  for (const note of result.notes ?? [])
    $("content").append(element("pre", note.message));
  if (receipt.manifest)
    $("content").append(element("p", "Saved for this session only. Follow-up is unavailable."));
  $("modal").scrollTop = 0;
}
$("post").onclick = () =>
  run(async () => {
    const message = $("note").value.trim();
    if (!message) throw Error("Write a note first.");
    if (pendingNote?.message !== message || pendingNote.receiver !== activeId)
      pendingNote = { message, receiver: activeId, id: crypto.randomUUID() };
    await client.note(activeId, message, pendingNote.id);
    pendingNote = undefined;
    $("content").append(element("pre", message));
    $("note").value = "";
    $("progress").textContent = "Note sent.";
  });

selectDestination(hosted ? null : local);
reset();
if (location.hash === "#recent") recent();
