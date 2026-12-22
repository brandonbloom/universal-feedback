import { feedbackReference, nextFeedbackNumber } from "./client.js";

// Only handle image files deliberately pasted into the active message field.
// Ordinary text and HTML pastes stay with the browser.
export function bindImagePaste(message, enabled, onFiles) {
  message.addEventListener("paste", event => {
    if (!enabled() || message.matches(":disabled, [readonly]") || event.defaultPrevented) return;
    const images = [...(event.clipboardData?.files ?? [])].filter(file =>
      /^image\/(png|jpeg|gif|webp)$/i.test(file.type));
    if (!images.length) return;
    event.preventDefault();
    event.stopPropagation();
    onFiles(images);
  });
}

// Prevent a file from navigating away even when the draft is locked. Leave
// ordinary text drags to the browser, and never traverse dropped directories.
export function bindFileDrop(target, { enabled, onFiles, onError, highlight }) {
  const clear = () => highlight?.removeAttribute("data-file-drag");
  function handle(event) {
    const transfer = event.dataTransfer;
    if (!transfer?.types.includes("Files")) return;
    event.preventDefault();
    event.stopPropagation();
    const allowed = enabled(event);
    highlight?.toggleAttribute("data-file-drag", allowed && event.type !== "drop");
    if (!allowed) {
      transfer.dropEffect = "none";
      return;
    }
    transfer.dropEffect = "copy";
    if (event.type !== "drop") return;
    const files = [...transfer.files];
    if (!files.length || [...transfer.items].some(item => item.webkitGetAsEntry?.()?.isDirectory)) {
      onError?.("Drop individual files instead of folders.");
      return;
    }
    onFiles(files);
  }
  target.addEventListener("dragenter", handle, true);
  target.addEventListener("dragover", handle, true);
  target.addEventListener("drop", handle, true);
  target.addEventListener("dragend", clear, true);
  target.addEventListener("dragleave", event => {
    if (!target.contains(event.relatedTarget)) clear();
  }, true);
}

// Keep text entry, file picking and the capture toolbar identical in the SDK
// dialog and Bundle Studio. The host owns capture lifetimes and draft storage.
export function mountDraftFields(container, { onFiles, embed = false }) {
  container.innerHTML = `
    <div id="message-box">
      <textarea id="message" ${embed ? "autofocus" : ""} rows="4" autocomplete="off"
        maxlength="16384" aria-label="Message" placeholder="What did you notice?"></textarea>
      <div id="tools" role="group" aria-label="Feedback tools">
        <button type="button" id="pick">
          <svg aria-hidden="true" width="16" height="16" viewBox="0 0 24 24" fill="none"
            stroke="currentColor" stroke-width="2" stroke-linecap="round">
            <path d="m20 11-8.5 8.5a6 6 0 0 1-8.5-8.5L12 2a4 4 0 0 1 5.7 5.7l-9 9a2 2 0 0 1-2.8-2.8L14 6"/>
          </svg>Attach
        </button>
        <input id="files" type="file" multiple hidden>
        <button type="button" id="capture">Screenshot</button>
        <button type="button" id="record">Record screen</button>
        ${embed ? `<button type="button" id="tab" hidden>Add tab screenshot</button>
          <button type="button" id="annotate" hidden>Annotate page</button>` : ""}
        <div id="extra"></div>
      </div>
    </div>
    <label for="subject">Subject (optional) <span id="generated" hidden>· Generated</span></label>
    <input id="subject" autocomplete="off" placeholder="Summarize the issue">`;

  // Detect availability without requesting access. The picker runs only
  // when a person chooses capture, and Attach remains available on denial.
  const canCapture = typeof navigator.mediaDevices?.getDisplayMedia === "function";
  container.querySelector("#capture").hidden = !canCapture;
  container.querySelector("#record").hidden = !canCapture || typeof globalThis.MediaRecorder !== "function";
  const files = container.querySelector("#files");
  container.querySelector("#pick").onclick = () => files.click();
  files.onchange = () => {
    const chosen = [...files.files];
    files.value = "";
    if (chosen.length) onFiles(chosen);
  };

  // Use a scoped sheet so Studio can retain its no-inline-styles policy.
  const sheet = new CSSStyleSheet();
  sheet.replaceSync(`
    #message-box textarea{width:100%;display:block;border:0;outline:none!important;margin:0}
    #tools[popover]{position:fixed;inset:auto;margin:0;background:var(--paper);color:var(--ink);box-shadow:0 6px 30px #16233533;border:1px solid var(--edge);border-radius:12px;padding:5px;gap:2px;max-height:65dvh;overflow:auto}
    #tools[popover]:not(:popover-open),#tools button[hidden]{display:none}
    #tools[popover]:popover-open{display:grid}
    #tools button{display:inline-flex;align-items:center;justify-content:start;gap:6px;color:var(--ink);border:0;background:transparent;padding:7px 9px;font-size:13px}
    #tools button:hover{background:var(--tint)}
    #extra{display:contents}
    #generated{font-size:12px;color:var(--brand)}
    #subject-row{display:flex;align-items:center;border-bottom:1px solid var(--edge)}
    #subject-row>div{flex:1;min-width:0}
    #subject-row label{display:flex;align-items:center;gap:8px;margin:6px 0 0;font-size:12px;font-weight:400;color:var(--muted)}
    #subject-row input{width:100%;margin:0;border-radius:0;border:0;padding:3px 0 8px}
    @media(max-width:520px){#subject-row input{font-size:16px}}
  `);
  const root = container.getRootNode();
  root.adoptedStyleSheets = [...root.adoptedStyleSheets, sheet];
}

/**
 * Keep the subject out of the way until someone adds one.
 * @param {object} options
 * @param {HTMLInputElement} options.field The subject field from mountDraftFields.
 * @param {HTMLButtonElement} options.add Button that shows the field.
 * @param {Function} options.changed Called after an edit or removal.
 */
export function mountSubject({ field, add, changed }) {
  const container = field.parentNode;
  const label = container.querySelector(`label[for="${field.id}"]`);
  const generated = label.querySelector("#generated");
  const row = document.createElement("div");
  row.id = "subject-row";
  const text = document.createElement("div");
  text.append(label, field);
  const remove = document.createElement("button");
  remove.type = "button";
  remove.className = "plain";
  remove.textContent = "×";
  remove.setAttribute("aria-label", "Remove subject");
  row.append(text, remove);
  container.prepend(row);
  let source;
  function show(visible) {
    row.hidden = !visible;
    add.hidden = visible || field.readOnly;
    remove.hidden = field.readOnly;
  }
  function mark(value) {
    source = value;
    generated.hidden = !value;
  }
  add.onclick = () => {
    show(true);
    field.focus();
  };
  remove.onclick = () => {
    api.fill();
    changed();
    add.focus();
  };
  field.oninput = () => {
    mark(undefined);
    changed();
  };
  field.onkeydown = event => {
    if (event.key === "Enter" && !event.isComposing) event.preventDefault();
  };
  const api = {
    /** "generated" until the person edits a suggested subject. */
    get source() { return source; },
    fill(value, from) {
      field.value = value ?? "";
      show(Boolean(value));
      mark(from);
    },
    /** Show a subject without letting anyone change it. */
    set readOnly(value) {
      field.readOnly = value;
      show(Boolean(field.value));
    },
  };
  api.fill();
  return api;
}

// Remove only this confirmation. A later error or another send owns its own UI.
export function showSuccessfulSend(status, id, local = false, storage = undefined) {
  const notice = document.createElement("span");
  const details = document.createElement("button");
  details.type = "button";
  details.textContent = "#" + nextFeedbackNumber(storage);
  details.title = "Show feedback details";
  details.setAttribute("aria-label", "Feedback " + details.textContent + " details");
  details.setAttribute("aria-expanded", "false");
  const panel = document.createElement("span");
  panel.hidden = true;
  const code = document.createElement("code");
  const short = feedbackReference(id);
  code.textContent = short;
  panel.append(document.createElement("br"), "Reference ", code);
  if (local) panel.append(" (from your draft)");
  if (short !== id) {
    const expand = document.createElement("button");
    expand.type = "button";
    expand.textContent = "Full";
    expand.setAttribute("aria-label", "Show full reference");
    expand.onclick = () => {
      const full = code.textContent === short;
      code.textContent = full ? id : short;
      expand.textContent = full ? "Short" : "Full";
      expand.setAttribute("aria-label", full ? "Show short reference" : "Show full reference");
    };
    panel.append(" ", expand);
  }
  notice.append("Feedback ", details, " sent", panel);
  status.replaceChildren(notice);
  let timer;
  function schedule() {
    clearTimeout(timer);
    if (notice.isConnected && !document.hidden && panel.hidden && !notice.matches(":focus-within, :hover"))
      timer = setTimeout(() => notice.remove(), 3000);
  }
  document.addEventListener("visibilitychange", schedule);
  const observer = new MutationObserver(() => {
    if (notice.parentNode === status) return;
    clearTimeout(timer);
    document.removeEventListener("visibilitychange", schedule);
    observer.disconnect();
  });
  observer.observe(status, { childList: true });
  details.onclick = () => {
    panel.hidden = !panel.hidden;
    details.setAttribute("aria-expanded", String(!panel.hidden));
    schedule();
  };
  notice.onpointerenter = () => clearTimeout(timer);
  notice.addEventListener("focusin", () => clearTimeout(timer));
  notice.addEventListener("focusout", () => queueMicrotask(schedule));
  notice.onpointerleave = schedule;
  schedule();
}
