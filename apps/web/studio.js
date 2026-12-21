import { Client, compose } from "/web/client.js";
import { archive } from "/web/archive.js";
import { screenshot } from "/web/collect.js";
import { inspect, validate } from "./bundle.js";

const $ = (id) => document.getElementById(id);
const client = new Client();
const fields = ["message", "app", "component", "traceId"];
const target = location.origin + "/ufb";
$("target").textContent = target;
let files = [],
  receipts = [],
  draft,
  imported = false,
  busy = false;
let database,
  saved,
  revision = 0,
  activeId,
  pendingNote;
const previews = [];

function values() {
  return Object.fromEntries(fields.map((key) => [key, $(key).value]));
}

function write(state) {
  const ticket = ++revision;
  $("storage").textContent = state ? "Saving…" : "Removing saved data…";
  const failed = () => {
    if (ticket === revision)
      $("storage").textContent =
        "Storage failed. Older data may remain. Download a copy.";
  };
  try {
    const tx = database.transaction("local", "readwrite");
    const store = tx.objectStore("local");
    if (state) store.put(state, "session");
    else store.delete("session");
    tx.onabort = failed;
    tx.oncomplete = () => {
      if (ticket !== revision) return;
      $("storage").textContent = state
        ? "Saved in this browser"
        : "Temporary · lost on reload";
      if (!state) {
        saved = undefined;
        $("recover").hidden = true;
        $("remember").disabled = false;
      }
    };
  } catch {
    failed();
  }
}

function persist() {
  if ($("remember").checked)
    write({ values: values(), files, draft, imported, receipts });
}

$("remember").checked = false;
$("remember").disabled = true;
function unavailable() {
  $("storage").textContent = "Storage unavailable · temporary only";
}
try {
  const request = indexedDB.open("ufb-studio", 1);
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
      $("recover").hidden = !saved;
      $("remember").disabled = !!saved;
    };
  };
} catch {
  unavailable();
}

$("remember").onchange = () => {
  if ($("remember").checked) persist();
  else write(null);
};
$("forget").onclick = () => {
  if (confirm("Delete the saved draft and receipts from this browser?"))
    write(null);
};
$("restore").onclick = () => {
  if (!replaceable()) return;
  ({ files, receipts, draft, imported } = saved);
  fill(saved.values);
  saved = undefined;
  $("remember").disabled = false;
  $("remember").checked = true;
  $("recover").hidden = true;
  render();
  persist();
};

function element(tag, text) {
  const el = document.createElement(tag);
  el.textContent = text;
  return el;
}

function evidence(container, items, editable) {
  container.replaceChildren();
  items.forEach(({ file, profile }, index) => {
    const row = element("article", "");
    const head = element("div", "");
    head.className = "row";
    head.append(element("bdi", file.name));
    if (editable) {
      const remove = element("button", "Remove");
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
        [file.type || "binary", file.size.toLocaleString() + " bytes", profile]
          .filter(Boolean)
          .join(" · "),
      ),
    );
    const preview = element("details", "");
    preview.append(element("summary", "Preview"));
    if (/^image\/(png|jpeg|webp|gif)$/.test(file.type)) {
      const image = element("img", "");
      image.alt = file.name;
      image.src = URL.createObjectURL(file);
      previews.push(image.src);
      preview.append(image);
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
      row.append(element("p", "No preview for this format."));
      container.append(row);
      return;
    }
    row.append(preview);
    container.append(row);
  });
}

function fill(data) {
  for (const key of fields) $(key).value = data[key] ?? "";
  $("context").open = !!(data.app || data.component || data.traceId);
}

function render() {
  while (previews.length) URL.revokeObjectURL(previews.pop());
  $("title").textContent = imported ? "Imported bundle" : "New feedback";
  for (const key of fields) $(key).readOnly = imported;
  $("drop").hidden = imported;
  $("edit").hidden = !imported;
  $("metadata").hidden = !draft;
  $("json").textContent = draft ? JSON.stringify(draft.manifest, null, 2) : "";
  $("total").textContent = files.length + " / 16 files";
  evidence($("list"), files, !imported);
  $("receipts").hidden = !receipts.length;
  $("history").replaceChildren();
  for (const receipt of receipts) {
    const button = element(
      "button",
      new Date(receipt.received).toLocaleString() +
        " · " +
        receipt.id.slice(0, 8),
    );
    button.onclick = () => run(() => receiptView(receipt.id));
    $("history").append(button);
  }
}

function changed() {
  draft = undefined;
  $("metadata").hidden = true;
  $("json").textContent = $("status").textContent = "";
  persist();
}
for (const key of fields) $(key).oninput = changed;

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
  }
}

async function load(file) {
  const result = await inspect(file);
  if (!replaceable()) return;
  draft = result;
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
    next.length > 16 ||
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
$("capture").onclick = () => run(async () => add([await screenshot()]));
$("open").onclick = () => $("bundle").click();
$("attach").onclick = () => $("files").click();
for (const key of ["bundle", "files"]) {
  $(key).onchange = (event) => {
    const selected = [...event.target.files];
    event.target.value = "";
    if (selected.length)
      run(() =>
        key === "bundle"
          ? load(selected[0])
          : add(selected.map((file) => ({ file }))),
      );
  };
}
document.ondragover = (event) => event.preventDefault();
document.ondrop = (event) => {
  event.preventDefault();
  const selected = [...event.dataTransfer.files];
  if (!selected.length || $("modal").open) return;
  run(() =>
    selected.length === 1 && /\.ufb$/i.test(selected[0].name)
      ? load(selected[0])
      : add(selected.map((file) => ({ file }))),
  );
};

async function prepare() {
  if (draft) return;
  const options = values();
  for (const key of fields) options[key] = options[key].trim() || undefined;
  if (options.traceId && !/^[a-f0-9]{32}$/.test(options.traceId))
    throw Error("Trace ID must be 32 lowercase hexadecimal digits.");
  const result = await compose({ ...options, files });
  validate(result.manifest);
  draft = result;
  persist();
  render();
}

$("save").onclick = () =>
  run(async () => {
    await prepare();
    const link = document.createElement("a");
    link.href = URL.createObjectURL(await archive(draft));
    link.download = draft.manifest.id + ".ufb";
    link.click();
    setTimeout(() => URL.revokeObjectURL(link.href), 30000);
  });

function dialog(title, review) {
  $("heading").textContent = title;
  $("destination").textContent = target;
  $("content").replaceChildren();
  $("send").hidden = !review;
  $("follow").hidden = review;
  $("modal").inert = false;
  $("modal").showModal();
  $("modal").scrollTop = 0;
}
$("modal").oncancel = (event) => {
  if (busy) event.preventDefault();
};
$("close").onclick = () => $("modal").close();
$("modal").onclose = () => {
  $("content").replaceChildren();
  $("note").value = "";
  render();
};
$("review").onclick = () =>
  run(async () => {
    await prepare();
    dialog(imported ? "Send imported bundle?" : "Review delivery", true);
    $("content").append(
      element(
        "p",
        "The shared receiver will get this entire manifest and all listed files. Check for private information first.",
      ),
      element("pre", JSON.stringify(draft.manifest, null, 2)),
    );
    const list = element("div", "");
    evidence(list, files, false);
    $("content").append(list);
  });

$("send").onclick = () =>
  run(async () => {
    $("progress").textContent = "Sending manifest…";
    try {
      const receipt = await client.submit(draft.manifest);
      if (!receipts.some((r) => r.id === receipt.id)) {
        receipts.unshift({ id: receipt.id, received: receipt.received });
        persist();
      }
      await client.resume(draft, ({ artifact, offset }) => {
        $("progress").textContent =
          artifact.name +
          " · " +
          Math.floor((offset * 100) / artifact.size) +
          "%";
      });
      $("modal").close();
      reset();
      $("status").textContent = "Delivered · " + receipt.id;
    } catch (error) {
      throw Error(
        error.message +
          " Delivery may be partial. Send again without edits to retry.",
      );
    }
  });

async function receiptView(id) {
  const result = await client.read(id);
  activeId = id;
  dialog("Receipt", false);
  $("content").append(
    element("code", id),
    element("p", result.received),
    element("pre", result.manifest.message || "Files only"),
  );
  for (const transfer of result.transfers)
    $("content").append(
      element(
        "p",
        transfer.id + (transfer.complete ? " · complete" : " · incomplete"),
      ),
    );
  for (const note of result.notes)
    $("content").append(element("pre", note.message));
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
