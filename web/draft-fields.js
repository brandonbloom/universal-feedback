import { bindMenu, iconAction } from "./draft-media.js";
import { icon } from "./icons.js";
import { feedbackReference, nextFeedbackNumber } from "./draft.js";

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

/**
 * Keep text entry, file picking and capture identical in the SDK dialog and
 * Bundle Studio. The host owns capture lifetimes and draft storage.
 * @param {HTMLElement} container Where the message and subject go.
 * @param {object} options
 * @param {HTMLElement} options.toolbar Where the buttons go, beside Send. Everything is
 * added from here. Its #extra menu has #say-from for mountFrom, #add-signature
 * for mountSignature, and whatever mountSuggestions adds.
 * @param {Function} options.onFiles Attaches the files someone chose.
 * @param {Function} [options.locked] Whether edits are paused.
 * @param {boolean} [options.embed] Whether a page owns this draft.
 */
export function mountDraftFields(container, { toolbar, onFiles, locked, embed = false }) {
  container.innerHTML = `
    <div id="message-box">
      <textarea id="message" ${embed ? "autofocus" : ""} rows="4" autocomplete="off"
        maxlength="16384" aria-label="Message" placeholder="What did you notice?"></textarea>
    </div>
    <label for="subject">Subject</label>
    <input id="subject" autocomplete="off" placeholder="Optional">`;
  toolbar.setAttribute("role", "group");
  toolbar.setAttribute("aria-label", "Feedback tools");
  toolbar.innerHTML = `
    <button type="button" id="pick" class="plain icon-button" aria-label="Attach files" title="Attach files">${icon("attach", 20)}</button>
    <input id="files" type="file" multiple hidden>
    <button type="button" id="shoot" class="plain icon-button" aria-label="Capture" title="Capture">${icon("camera", 20)}</button>
    <div id="captures" class="tool-menu">
      <button type="button" id="capture">Screenshot</button>
      <button type="button" id="record">Record screen</button>
      ${embed ? '<button type="button" id="tab" hidden>Add tab screenshot</button>' : ""}
    </div>
    ${embed ? `<button type="button" id="annotate" class="plain icon-button" hidden aria-label="Annotate page" title="Annotate page">${icon("annotate", 20)}</button>` : ""}
    <button type="button" id="add-tool" class="plain icon-button" hidden aria-label="Add more" title="Add more">${icon("plus", 20)}</button>
    <div id="extra" class="tool-menu">
      <button type="button" id="say-from">From</button>
      <button type="button" id="add-signature" hidden>Signature</button>
    </div>`;
  const find = selector => toolbar.querySelector(selector);

  // Detect availability without requesting access. The picker runs only
  // when a person chooses capture, and Attach remains available on denial.
  const canCapture = typeof navigator.mediaDevices?.getDisplayMedia === "function";
  find("#capture").hidden = !canCapture;
  find("#record").hidden = !canCapture || typeof globalThis.MediaRecorder !== "function";
  const shoot = find("#shoot"), captures = find("#captures");
  const ways = () => [...captures.children].filter(way => !way.hidden);
  const update = () => {
    const only = ways();
    shoot.hidden = !only.length;
    shoot.title = only.length === 1 ? only[0].textContent : "Capture";
    shoot.setAttribute("aria-label", shoot.title);
  };
  new MutationObserver(update).observe(captures, { subtree: true, childList: true, attributeFilter: ["hidden"] });
  update();
  bindMenu(shoot, captures, () => {
    if (locked?.()) return true;
    const only = ways();
    if (only.length !== 1) return false;
    only[0].click(); // Nothing to choose from.
    return true;
  });
  const extra = find("#extra"), more = find("#add-tool");
  const count = () => { more.hidden = [...extra.children].every(item => item.hidden); };
  new MutationObserver(count).observe(extra, { subtree: true, childList: true, attributeFilter: ["hidden"] });
  count();
  bindMenu(more, extra, locked);
  const files = find("#files");
  find("#pick").onclick = () => files.click();
  files.onchange = () => {
    const chosen = [...files.files];
    files.value = "";
    if (chosen.length) onFiles(chosen);
  };

  // Use a scoped sheet so Studio can retain its no-inline-styles policy.
  const sheet = new CSSStyleSheet();
  sheet.replaceSync(`
    #message-box textarea{width:100%;display:block;border:0;outline:none!important;margin:0}
    .ask{padding-inline:8px;color:var(--muted);background:none}
    .ask>span{max-width:112px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
    #extra .ask{display:none}
    #subject-row{position:relative;display:flex;align-items:center;gap:0 6px;min-height:40px;border-bottom:1px solid var(--edge)}
    #subject-row label{flex:none;width:calc(var(--labels,64px) - 6px);margin:0;font-size:14px;font-weight:400;color:var(--muted)}
    #subject-row input{flex:1;min-width:0;margin:0;border-radius:0;border:0;outline:none;background:none;padding:8px 0;font-size:14px;font-weight:500}
    #subject-row input::placeholder{font-weight:400}
    #generated{display:flex;align-items:center;gap:5px;font-size:12px;color:var(--muted)}
    @media(max-width:520px){
      .ask{display:none}
      #extra .ask{display:flex}
      #subject-row input{font-size:16px}
      #generated span{position:absolute;width:1px;height:1px;overflow:hidden;clip-path:inset(50%)}
    }
  `);
  const root = container.getRootNode();
  root.adoptedStyleSheets = [...root.adoptedStyleSheets, sheet];
}

/**
 * Show the subject as one quiet row, and say when it was generated.
 * @param {object} options
 * @param {HTMLInputElement} options.field The subject field from mountDraftFields.
 * @param {Function} options.changed Called after an edit or removal.
 */
export function mountSubject({ field, changed }) {
  const container = field.parentNode;
  const label = container.querySelector(`label[for="${field.id}"]`);
  const row = document.createElement("div");
  row.id = "subject-row";
  const generated = document.createElement("span");
  generated.id = "generated";
  generated.innerHTML = icon("sparkle", 14);
  generated.append(document.createElement("span"));
  generated.lastChild.textContent = "Generated";
  const remove = iconAction("Remove subject", "close", undefined, 14);
  row.append(label, field, generated, remove);
  container.prepend(row);
  let source;
  function mark(value) {
    source = value;
    generated.hidden = remove.hidden = !value || field.readOnly;
    row.hidden = field.readOnly && !field.value;
  }
  remove.onclick = () => {
    api.fill();
    changed();
    field.focus();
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
      mark(from);
    },
    /** Show a subject without letting anyone change it. */
    set readOnly(value) {
      field.readOnly = value;
      mark(source);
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
