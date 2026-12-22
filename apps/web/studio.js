import { emailDraft } from "../web/mail.js";
import { bindFileDrop, bindImagePaste, mountDraftFields, showSuccessfulSend } from "../web/draft-fields.js";
import { recipientNotices } from "../web/send-checks.js";
import { discover } from "../web/discovery.js";
import { version } from "../web/routes.js";
import { Client, compose, confirmEvidence, feedbackReference } from "../web/client.js";
import { archive, bundleFilename } from "../web/archive.js";
import { screenshot, screenRecording } from "../web/collect.js";
import { inspect, validate, verifiedFile } from "./bundle.js";

const $ = (id) => document.getElementById(id);
const attach = chosen => run(() => add(chosen.map(file => ({ file }))));
mountDraftFields($("draft-fields"), { onFiles: attach });
const client = new Client();
const fields = ["message", "subject", "app", "component", "traceId"];
const field = (key) => $(key === "subject" ? "report-subject" : key);
const subject = field("subject");
subject.placeholder = "＋ Subject";
const subjectLabel = document.querySelector("label[for=report-subject]");
subjectLabel.replaceChildren($("generated"));
subject.setAttribute("aria-label", "Subject (optional)");
$("message-box").before(subjectLabel, subject);
const tools = $("tools");
tools.popover = "auto";
const addTool = document.createElement("button");
addTool.textContent = "＋ Add";
addTool.id = "add-tool";
addTool.popoverTargetElement = tools;
tools.before(addTool);
tools.addEventListener("click", e => {
  if (e.target.closest("button")) tools.hidePopover();
}, true);
let subjectSource;
function setSubjectSource(source) {
  subjectSource = source;
  $("generated").hidden = !source;
}
const local = {
  url: location.origin + "/ufb",
  method: "resumable",
  accepts: ["text", "files"],
};
let selected = local, draftRecipient;
// Only a built-in demo can be restored without a fresh discovery.
function recipient() {
  return selected === local ? "local" : selected ? selected.email ?? new URL(selected.url).origin : null;
}

function selectDestination(destination) {
  selected = destination;
  if (!destination || destination === local) $("methods").hidden = true;
  const target = $("target");
  target.replaceChildren();
  if (destination) {
    target.append(destination.email ?? destination.url + " · " + destination.method);
    for (const label of [destination.organization, destination.name]) {
      if (!label) continue;
      const isolated = document.createElement("bdi");
      isolated.textContent = label;
      target.append(" · ", isolated);
    }
  }
  $("delivery-info").hidden = hosted ? !!destination : destination?.url !== local.url;
  $("send").textContent = destination?.email ? "Save email draft" : "Send feedback";
  $("send").disabled = !destination;
}
const hosted = document.body.hasAttribute("data-static");
if (hosted) {
  $("local").hidden = true;
  $("delivery-info").textContent = "Download a bundle locally or find a destination. This site has no receiver.";
}
function routeDraft(destination) {
  selectDestination(destination);
  if (draft || files.length || Object.values(values()).some(Boolean)) {
    draftRecipient ??= recipient();
    persist();
  }
}
selectDestination(hosted ? null : local);
$("domain").oninput = () => {
  $("lookup").textContent = "";
  routeDraft(null);
};
$("local").onclick = () => {
  $("domain").value = "";
  $("lookup").textContent = "";
  routeDraft(local);
};
$("discover").onclick = () =>
  run(async () => {
    selectDestination(null);
    $("lookup").textContent = "Checking site…";
    try {
      const { delivery, tracker, sendChecks, name, organization } = await discover($("domain").value);
      const options = delivery.filter((d) => d.auth === "none");
      if (!options.length) {
        $("lookup").textContent =
          "Sign-in required. OAuth is unavailable in this build.";
        return;
      }
      $("method").replaceChildren(
        ...options.map((d) => new Option(d.method + " · " + d.url)),
      );
      $("methods").hidden = options.length < 2;
      $("method").onchange = () => {
        const destination = options[$("method").selectedIndex];
        routeDraft({ ...destination, sendChecks, name, organization });
        $("lookup").textContent = destination.email ? "Open the .eml file in your mail app to send." :
          "Accepts " +
          destination.accepts.join(" and ") +
          (tracker
            ? ". Tracking offered separately."
            : ". No tracker advertised.");
      };
      $("method").onchange();
    } catch {
      $("lookup").textContent =
        "No compatible destination found. Check the domain or save locally.";
    }
  });

function checkSelection() {
  if (!selected) throw Error("Choose a destination.");
  const { accepts, method } = selected;
  if (
    ((draft.manifest.message || draft.manifest.subject) && !accepts.includes("text")) ||
    (files.length && !accepts.includes("files"))
  )
    throw Error("This destination does not accept the full selection.");
  if (
    method === "form" &&
    draft.manifest.artifacts.some(
      (a) => a.source || (a.profile && a.profile !== "file"),
    )
  )
    throw Error(
      "A simple form cannot preserve collector metadata. Choose resumable delivery.",
    );
}

async function sendForm() {
  const body = new FormData();
  for (const key of [...fields, "subjectSource", "reportingApp", "reportingAppVersion"]) {
    if (draft.manifest[key]) body.append(key, draft.manifest[key]);
  }
  for (const { file } of files) body.append("file", file);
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

let files = [],
  receipts = [],
  draft,
  imported = false,
  busy = false;
let database,
  saved,
  revealed = false,
  revision = 0,
  activeId,
  pendingNote;
const previews = [];

function values() {
  return { ...Object.fromEntries(fields.map((key) => [key, field(key).value])), subjectSource };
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
    recipient: recipient(),
    originalRecipient: draftRecipient,
    files: [...files],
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
  ({ draft, imported } = saved);
  files = [...saved.files];
  draftRecipient = saved.originalRecipient ?? saved.recipient ?? null;
  const demo = saved.recipient === "local" && !hosted;
  selectDestination(demo ? local : null);
  $("domain").value = saved.recipient && saved.recipient !== "local" ? saved.recipient : "";
  $("lookup").textContent = demo ? "" : "Choose a destination for the restored draft.";
  fill(saved.values);
  if (saved.manual) {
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
  persist();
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

function groupFiles(container, name, count) {
  const section = element("details", "");
  section.open = true;
  section.className = "file-group";
  const summary = element("summary", name + " · " + count);
  const list = element("div", "");
  if (name === "Media") list.className = "gallery";
  section.append(summary, list);
  if (count) container.append(section);
  return list;
}

function sizeLabel(bytes) {
  if (bytes < 1000) return bytes + " B";
  return new Intl.NumberFormat(undefined, { maximumFractionDigits: 1 }).format(
    bytes / (bytes < 1e6 ? 1000 : 1e6)
  ) + (bytes < 1e6 ? " KB" : " MB");
}

function commentControls(row, item, media) {
  const { file, notes = [] } = item;
  const button = element("button", notes.length ? "Comments · " + notes.length : "Annotate");
  button.className = "annotate";
  button.setAttribute("aria-label", "Annotate " + file.name);
  button.setAttribute("aria-haspopup", "dialog");
  button.onclick = async () => {
    const position = Array.from($("list").querySelectorAll(".annotate")).indexOf(button);
    await run(async () => {
      const { editMedia } = await import("../web/media-editor.js");
      const edited = await editMedia(document.body, media, file.name, notes);
      if (!edited || JSON.stringify(edited) === JSON.stringify(notes)) return;
      // Replace the entry so a manually saved snapshot retains its original notes.
      files = files.map(entry => entry === item ? { ...entry, notes: edited } : entry);
      changed();
      render();
    });
    $("list").querySelectorAll(".annotate")[position]?.focus();
  };
  row.append(button);
  if (notes.length) {
    const list = element("ol", "");
    for (const { comment, time } of notes) {
      const prefix = time ? [time.start, time.end].filter(Boolean).join(" – ") + " · " : "";
      list.append(element("li", prefix + comment));
    }
    row.append(list);
  }
}

function evidence(container, items, editable) {
  container.replaceChildren();
  const count = items.filter(({ file }) => previewKind(file.type)).length;
  const gallery = groupFiles(container, "Media", count);
  const other = groupFiles(container, "Files", items.length - count);
  items.forEach(({ file, profile, source }, index) => {
    const shelf = previewKind(file.type) ? gallery : other;
    const row = element("article", "");
    const head = element("div", "");
    head.className = "row";
    head.append(element("bdi", file.name));
    if (editable) {
      const remove = element("button", "×");
      remove.setAttribute("aria-label", "Remove " + file.name);
      remove.onclick = () => {
        files.splice(index, 1);
        changed();
        render();
      };
      head.append(remove);
    }
    row.append(
      head,
      element(
        "small",
        [sizeLabel(file.size), profile, source]
          .filter(Boolean)
          .join(" · "),
      ),
    );
    const preview = element("details", "");
    preview.open = true;
    preview.append(element("summary", "Preview"));
    if (previewKind(file.type)) {
      const media = mediaPreview(file);
      previews.push(media.src);
      if (media.tagName === "IMG") {
        const enlarge = element("button", "");
        enlarge.setAttribute("aria-label", "Preview " + file.name);
        enlarge.className = "enlarge";
        enlarge.append(media);
        media.onerror = () => enlarge.replaceWith(element("p", "Preview unavailable."));
        enlarge.onclick = () => {
          const viewer = document.createElement("dialog");
          viewer.className = "viewer";
          viewer.setAttribute("aria-label", file.name);
          viewer.append(media.cloneNode());
          viewer.onclick = () => viewer.close();
          viewer.onclose = () => viewer.remove();
          document.body.append(viewer);
          viewer.showModal();
        };
        row.prepend(enlarge);
      } else row.prepend(media);
      if (editable) commentControls(row, items[index], media);
      shelf.append(row);
      return;
    } else if (/^(text\/|application\/json$)/.test(file.type)) {
      const body = element("pre", "");
      file
        .slice(0, 8192)
        .text()
        .then((text) => {
          body.textContent =
            text + (file.size > 8192 ? "\n… Preview limited to 8 KiB" : "");
        })
        .catch(() => (body.textContent = "Preview unavailable"));
      preview.append(body);
    } else {
      shelf.append(row);
      return;
    }
    row.append(preview);
    shelf.append(row);
  });
}

function fill(data) {
  for (const key of fields) field(key).value = data[key] ?? "";
  $("context").open = Boolean(data.app || data.component || data.traceId);
  setSubjectSource(data.subjectSource);
}

function reporter(manifest) {
  if (!manifest?.reportingApp) return "";
  return manifest.reportingApp + " " + manifest.reportingAppVersion;
}

function render() {
  while (previews.length) URL.revokeObjectURL(previews.pop());
  $("title").textContent = imported ? "Imported bundle" : "New feedback";
  for (const key of fields) field(key).readOnly = imported;
  $("drop").hidden = addTool.hidden = tools.hidden = imported;
  subject.hidden = imported && !subject.value;
  $("edit").hidden = !imported;
  const source = reporter(draft?.manifest);
  if (source) $("context").open = true;
  $("reporting").hidden = !source;
  $("reporting").textContent = source ? "Reporting app · " + source : "";
  $("metadata").hidden = !draft;
  $("json").textContent = draft ? JSON.stringify(draft.manifest, null, 2) : "";
  $("inventory").hidden = !files.length;
  const withNotes = files.some(item => item.notes?.length);
  $("total").textContent = (files.length + Number(withNotes)) + " / 16 files";
  evidence($("list"), files, !imported);
}

function changed() {
  if (files.length || Object.values(values()).some(Boolean)) draftRecipient ??= recipient();
  else draftRecipient = undefined;
  draft = undefined;
  $("metadata").hidden = true;
  $("json").textContent = $("status").textContent = "";
  persist();
}
for (const key of fields) field(key).oninput = () => {
  if (key === "subject") setSubjectSource(undefined);
  changed();
};

function replaceable() {
  return (
    !(draft || files.length || Object.values(values()).some(Boolean)) ||
    confirm("Replace this draft? Download it first if you want to keep a copy.")
  );
}

function reset() {
  files = [];
  imported = false;
  fill({});
  changed();
  render();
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
  }
}

async function load(file) {
  const result = await inspect(file);
  if (!replaceable()) return;
  draft = result;
  draftRecipient = recipient();
  imported = true;
  fill(draft.manifest);
  files = draft.manifest.artifacts.map(({ id, source, profile }) => ({
    file: draft.parts.get(id),
    source,
    profile,
  }));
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
  files.push(...snapshots);
  changed();
  render();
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
bindImagePaste($("message"), () => !busy && !$("modal").open, attach);
bindFileDrop(document, {
  highlight: $("message-box"),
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
  const options = values();
  for (const key of fields) {
    if (key === "subject" && options.subjectSource) continue;
    options[key] = options[key].trim() || undefined;
  }
  if (options.traceId && !/^[a-f0-9]{32}$/.test(options.traceId))
    throw Error("Trace ID must be 32 lowercase hexadecimal digits.");
  const result = await compose({ ...options, files, annotations: mediaNotes() });
  validate(result.manifest);
  draft = result;
  persist();
  render();
}

function checkEvidence(sending = false) {
  const notices = [];
  const comments = mediaNotes();
  const message = [$("message").value, ...comments.map(note => note.comment)].join("\n");
  const types = files.map(({ file }) => file.type);
  if (comments.length) types.push("application/json");
  if (sending && selected) {
    const origin = selected.email ?? new URL(selected.url).origin;
    if (draftRecipient && draftRecipient !== recipient()) {
      const previous = draftRecipient === "local" ? "the local demo" : draftRecipient;
      notices.push("This draft was started for " + previous + ". Send it to " + origin + " instead?");
    }
    if (selected !== local) {
      const details = values();
      notices.push(...recipientNotices({
        recipient: origin, message, subject: details.subject,
        files: types.length,
        metadata: !!(details.app || details.component || details.traceId || draft?.manifest.reportingApp),
      }));
    }
  }
  return confirmEvidence(
    message, types, document.body, [], [], selected?.sendChecks, notices,
    sending && selected?.email ? "Save email draft" : undefined,
  );
}

function toggleActions(open) {
  $("actions").hidden = !open;
  $("more").setAttribute("aria-expanded", String(open));
  if (open) $("actions").querySelector("button:enabled").focus();
}
$("more").onclick = () => toggleActions($("actions").hidden);
document.addEventListener("click", (event) => {
  if (!event.target.closest(".split")) toggleActions(false);
});
document.addEventListener("keydown", (event) => {
  if (event.key === "Escape" && !$("actions").hidden) {
    toggleActions(false);
    $("more").focus();
  }
});
$("save-draft").onclick = () => {
  toggleActions(false);
  $("more").focus();
  if (!files.length && !Object.values(values()).some(Boolean)) {
    $("status").textContent = "Add a note, subject or file to save a draft.";
    return;
  }
  if (saved && !confirm("Replace the saved draft on this device?")) return;
  write(snapshot(!$("remember").checked));
};

$("save").onclick = () =>
  run(async () => {
    toggleActions(false);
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
  const active = $("remember").checked && (files.length || Object.values(values()).some(Boolean));
  $("restore-recent").hidden = !saved || manual;
  $("resume").hidden = !manual && !active;
  const subject = manual ? (revealed && saved.values.subject) : field("subject").value;
  $("resume").textContent = subject ? "Resume draft · " + subject : "Resume saved draft";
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
    toggleActions(false);
    if (!(await checkEvidence(true))) return;
    await prepare();
    checkSelection();
    if (selected.method === "email") {
      const link = document.createElement("a");
      link.href = URL.createObjectURL(await emailDraft({
        email: selected.email, subject: draft.manifest.subject, message: draft.manifest.message,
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
  $("content").append(element("pre", manifest.message || "Files only"));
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

reset();
if (location.hash === "#recent") recent();
