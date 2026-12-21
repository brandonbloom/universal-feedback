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
  const title = embed ? "title" : "report-title";
  container.innerHTML = `
    <div id="message-box">
      <textarea id="message" ${embed ? "autofocus" : ""} rows="4" autocomplete="off"
        maxlength="16384" aria-label="Message" placeholder="What did you notice?"></textarea>
      <div id="tools">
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
          <button type="button" id="annotate" hidden>Annotate page</button>
          <div id="extra"></div>` : ""}
      </div>
    </div>
    <label for="${title}">Title (optional) <span id="generated" hidden>· Generated</span></label>
    <input id="${title}" autocomplete="off" placeholder="Summarize the issue">`;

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
    #message-box{border:1px solid var(--edge);border-radius:12px}
    #message-box:focus-within{border-color:var(--brand);box-shadow:0 0 0 2px var(--tint)}
    #message-box[data-file-drag]{outline:3px dashed var(--brand);outline-offset:3px}
    #message-box textarea{width:100%;display:block;resize:vertical;border:0;outline:none!important;padding:14px;min-height:90px;margin:0}
    #tools{display:flex;align-items:center;flex-wrap:wrap;border-top:1px solid var(--edge);padding:5px;gap:2px}
    #tools button{display:inline-flex;align-items:center;justify-content:center;gap:6px;color:var(--brand);border:0;background:transparent;padding:7px 9px;font-size:13px}
    #tools button:hover{background:var(--tint)}
    #extra{display:contents}
    #draft-fields label{display:flex;align-items:center;gap:8px;font-weight:600;font-size:14px;margin:16px 0 6px}
    #generated{font-size:12px;color:var(--brand)}
    #draft-fields input:not([hidden]){width:100%;margin:0}
  `);
  const root = container.getRootNode();
  root.adoptedStyleSheets = [...root.adoptedStyleSheets, sheet];
}
