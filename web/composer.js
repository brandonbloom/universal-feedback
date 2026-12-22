import { bindFileDrop, bindImagePaste, mountDraftFields } from "./draft-fields.js";
import { recipientNotices } from "./send-checks.js";
import { isText, Client, feedbackReference, nextFeedbackNumber, ReportBuilder, validateReportMetadata, confirmEvidence } from "./client.js";

export function openComposer({
  app,
  component,
  reportingApp,
  reportingAppVersion,
  separateReportingApp = false,
  standalone = separateReportingApp,
  delivery,
  extensionBridge,
  visualFeedback = false,
  client = new Client(),
  exportOnly = false,
  collectors = [],
  message = "",
  selectedText = "",
  sendChecks = [],
  subject,
  subjectSource,
  onSent,
} = {}) {
  validateReportMetadata({ subject, subjectSource, reportingApp, reportingAppVersion });
  const host = document.createElement("div");
  const root = host.attachShadow({ mode: "open" });
  root.innerHTML = `<style>
  :host{all:initial}
  *{box-sizing:border-box}
  dialog{
    --ink:#162335;--muted:#536170;--paper:white;--soft:#f3f1eb;--edge:#cccfcf;--brand:var(--ufb-accent,#162335);--on-brand:var(--ufb-on-accent,#f3f1eb);--tint:#e4e8eb;
    font-size:15px;line-height:1.45;font-family:var(--ufb-font,system-ui,sans-serif);color:var(--ink);background:var(--paper);
    width:min(560px,96vw);max-width:96vw;max-height:94dvh;border:1px solid var(--edge);
    border-radius:20px;padding:24px;box-shadow:0 18px 80px #16233540;overflow-wrap:anywhere;overscroll-behavior:contain
  }
  dialog::backdrop{background:#16233552;backdrop-filter:blur(4px)}
  dialog[data-file-drag]{outline:3px dashed var(--brand);outline-offset:-6px}
  @media(prefers-color-scheme:dark){
    dialog{color-scheme:dark;--ink:#f3f1eb;--muted:#bcc5cf;--paper:#213145;--soft:#334457;--edge:#475566;--brand:var(--ufb-accent,#f3f1eb);--on-brand:var(--ufb-on-accent,#162335);--tint:#334457}
  }
  [hidden]{display:none!important}
  :focus-visible{outline:3px solid var(--brand);outline-offset:2px}
  h2{margin:0;font-size:23px;line-height:1.2;letter-spacing:-.6px}
  button,summary{font-weight:600;font-size:14px;font-family:inherit;cursor:pointer;color:var(--brand)}
  button{display:inline-flex;align-items:center;justify-content:center;gap:6px;padding:9px 12px;background:var(--tint);border:0;border-radius:9px;min-height:38px}
  button:hover:not(:disabled),summary:hover{filter:brightness(.9)}
  button:disabled{opacity:.6;cursor:default}
  .plain{background:none;color:var(--muted);padding-inline:6px}
  .send,[aria-pressed=true]{background:var(--brand);color:var(--on-brand)}
  .send{min-width:100px;padding-inline:20px;min-height:42px}
  .line,header,footer{display:flex;align-items:center;gap:8px;flex-wrap:wrap}
  header,footer,.end{justify-content:space-between}
  .line{margin-top:12px}
  header{margin-bottom:14px}
  #where,#notice{margin:0 0 14px;font-size:14px}
  #where bdi{unicode-bidi:isolate}
  #notice{border-left:3px solid currentColor;padding-left:10px}
  small{display:block;margin-top:6px;color:var(--muted);font-size:13px}
  fieldset{margin:0;border:none;padding:0;min-width:0}
  input,textarea{min-width:0;max-width:100%;font:inherit;color:inherit;background:var(--paper);border:1px solid var(--edge);border-radius:10px;padding:10px 12px;accent-color:var(--brand)}
  input::placeholder,textarea::placeholder{color:var(--muted)}
  input[type=checkbox]{width:17px;height:17px;margin:0;flex:none}
  #annotations ol{padding-left:24px}#annotations li{margin:.8em 0}
  #annotations p{white-space:pre-wrap;margin:0}#annotations small{margin:4px 0}
  #suggestions{margin-top:16px;border:1px solid var(--edge);border-radius:12px;padding:12px 14px;font-size:14px}
  #suggestions .line{margin-top:0}#suggestions .plain{font-size:13px;padding:6px 0;min-height:28px;color:var(--brand)}
  #suggestions pre{font:inherit;background:var(--soft);padding:10px;border-radius:6px;margin:6px 0 10px}
  #suggestions span{margin-left:auto;color:var(--muted);font-size:13px}
  #items{display:grid;grid-template-columns:minmax(0,1fr);gap:8px;margin-top:14px;font-size:14px}
  #items:empty{display:none}
  #items label{cursor:pointer;display:flex;align-items:center;gap:9px}
  #items small{margin:0 0 0 auto;text-align:right;min-width:0;text-wrap:balance}
  #items .line{margin-top:0;justify-content:space-between}
  #privacy{margin-top:14px}
  #privacy summary{font-size:14px;padding:7px 0;color:var(--muted)}
  #privacy .line{margin-top:4px}
  #identifier{flex:1 1 155px}
  img,video{display:block;max-width:100%;max-height:min(42dvh,360px);border-radius:10px}
  pre{white-space:pre-wrap;max-height:115px;overflow:auto;font-size:13px}
  footer{margin-top:16px;border-top:1px solid var(--edge);padding-top:14px}
  footer{justify-content:flex-end}
  #split{display:flex;position:relative}
  #split>.send{border-radius:9px 0 0 9px}
  #split>#more{min-width:44px;padding:0;border-radius:0 9px 9px 0;border-left:1px solid var(--on-brand)}
  #actions{position:absolute;bottom:calc(100% + 5px);right:0;min-width:160px;padding:4px;
    background:var(--paper);border:1px solid var(--edge);border-radius:12px;box-shadow:0 4px 16px #16233526}
  #actions button{width:100%;color:var(--ink);background:transparent}
  #actions button:hover{background:var(--tint)}
  .thumbnail{cursor:zoom-in;padding:0;background:transparent;justify-self:start;min-width:0}
  .lightbox{width:96vw;max-height:96dvh}
  .lightbox div{overflow:auto;max-height:74dvh}
  .lightbox img{max-width:none;max-height:none}
  .lightbox video{width:100%;max-height:74dvh}
  output{display:block;color:var(--ink);font-size:14px}
  output:not(:empty){margin-top:12px}
  .sent{width:min(320px,94vw);text-align:center;padding:22px 16px 16px}
  .sent header{display:block;margin:0}
  .sent h2{margin:6px 0 0;font-size:20px;text-wrap:balance}
  .sent #details{font:inherit;letter-spacing:inherit;min-height:44px;min-width:44px;padding:0 5px;vertical-align:baseline;text-decoration:underline;text-underline-offset:3px}
  .sent #details:hover{background:var(--tint);color:var(--brand)}
  .sent #submitted{margin:14px 0;padding:12px;background:var(--soft);border-radius:10px;white-space:pre-wrap;text-align:start;font-size:14px;max-height:30dvh;overflow:auto}
  .sent #reference{overflow-wrap:anywhere;margin:16px 0 18px;color:var(--muted)}
  .sent #reference code{font:600 15px ui-monospace,monospace;user-select:all;color:var(--ink)}
  .sent #reference span{display:block;margin-top:8px;font:13px ui-monospace,monospace;user-select:all}
  .sent #close{min-height:44px;min-width:120px;margin-bottom:6px}
  .sent output{position:absolute;width:1px;height:1px;overflow:hidden;clip-path:inset(50%)}
  #success-icon{display:none}
  .sent #success-icon{display:block;margin:auto;background:var(--tint);color:var(--brand);border-radius:50%;padding:11px}
  @media(max-width:520px){
    dialog{padding:16px;border-radius:16px}
    textarea,#subject,#identifier{font-size:16px}
    #items label{flex-wrap:wrap}
    #items small{flex-basis:100%;margin:-6px 0 0 26px;text-align:left;text-wrap:balance}
    button,#suggestions .plain{min-height:42px}
  }
  dialog:not(.sent)>header{margin-bottom:6px}
  dialog:not(.sent)>header h2{font-size:18px}
  form footer{position:sticky;bottom:0;z-index:2;background:var(--paper);padding-block:8px;gap:6px}
  #split,form footer>#export{margin-left:auto}
  #message-box #message{min-height:80px;font-size:16px;field-sizing:content}
  #draft-fields #message-box{border:0;box-shadow:none}
  #message-box textarea#message{padding:10px 0}
  #message-box textarea#message:focus-visible{box-shadow:inset 0 -1px var(--edge)}
  #draft-fields label[for=subject]{margin:0}
  #draft-fields #subject{border-radius:0;border:0;border-bottom:1px solid var(--edge);padding:7px 0}
  #suggestions{border:0;background:var(--soft);padding:8px 12px}
  #suggestions pre{margin:0;padding:6px 0}
  #suggestions button{min-height:32px}
  #items .attachment{position:relative;min-width:0;margin-top:8px}
  #items .attachment bdi{flex:1}
  #items .attachment small{flex:none;margin:0;font-size:12px}
  #items .attachment .line{font-size:13px;gap:5px}
  #items summary{padding:6px 0}
  .gallery{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(200px,100%),1fr));gap:12px}
  .attachment .thumbnail,.attachment video{width:100%;background:var(--soft)}
  .gallery .thumbnail,.gallery video{aspect-ratio:16/10}
  .gallery img{height:100%;object-fit:contain}
  .handle{position:absolute;top:4px;right:4px;cursor:grab;min-width:38px;background:var(--paper);font-size:18px;box-shadow:0 2px 5px #0002}
  @media(hover:hover){.attachment:not(:hover,:focus-within) .handle{opacity:0}}
  .tool-menu,#tools[popover]{position:fixed;inset:auto;margin:0;background:var(--paper);color:var(--ink);box-shadow:0 6px 30px #16233533;border:1px solid var(--edge);border-radius:12px;padding:5px;max-height:65dvh}
  #tools[popover]:not(:popover-open){display:none}
  #tools[popover]:popover-open,.tool-menu:popover-open{display:grid}
  .tool-menu button,#tools[popover] button{justify-content:start}
  .moving #items,.moving #message-box{outline:1px dashed var(--brand)}
  .media-editor{width:min(800px,96vw)}
  .media-editor .stage{position:relative;width:fit-content;margin:auto}
  .media-editor img{cursor:crosshair}
  .stage button{position:absolute;transform:translate(-50%,-50%);border-radius:50%;padding:0;min-width:30px;min-height:30px;background:var(--brand);color:var(--on-brand)}
  .media-editor textarea{width:80%;vertical-align:middle}
  .media-editor li{margin-top:8px}
  </style><dialog aria-label="Send feedback">
  <svg id="success-icon" aria-hidden="true" width="50" height="50" viewBox="0 0 24 24" fill="none">
    <path d="m5 12 4.5 4.5L19 7" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round"/>
  </svg>
  <header><h2>Send feedback</h2><button class="plain" id="close">Cancel</button></header>
  <form><fieldset>
  <div id="draft-fields"></div>
  <section id="annotations" aria-label="Page annotations" hidden>
    <small>annotations.json · Check comments and page locations for private details. No automatic redaction.</small>
    <ol></ol>
  </section>
  <div id="items"></div>
  <section id="suggestions" hidden aria-label="Suggestions">
    <div class="line end"><strong>Suggestions</strong><div class="line">
      <button type="button" class="plain" id="include-all">Add all</button>
      <button type="button" class="plain" id="exclude-all">Exclude all</button>
    </div></div>
    <small>Selected text · selection.txt</small>
    <pre dir="auto" tabindex="0"></pre>
    <div class="line"><button type="button" id="include" aria-pressed="false" aria-label="Include">＋</button>
    <button type="button" id="exclude" aria-pressed="false" aria-label="Exclude">×</button>
    <span aria-live="polite">Undecided</span></div>
  </section>
  <details id="privacy" hidden><summary>Privacy controls</summary>
  <div class="line"><input id="identifier" maxlength="128" aria-label="Identifier to remove" placeholder="Identifier to remove" autocomplete="off" spellcheck="false">
  <button type="button" id="scrub">Preview scrub</button></div>
  <small>Preview whole, case-sensitive matches in the subject, note, filenames and text files. Applying clears page and reporting details and file sources. Text and JSON only, up to 4 MiB each.</small>
  </details></fieldset>
  <footer><button type="button" id="add-tool" class="plain">＋ Add</button>
  <button type="button" id="add-subject" class="plain">＋ Subject</button><div id="split">
  <button class="send" id="send">Send</button>
  <button type="button" id="retry" class="send" hidden>Retry delivery</button>
  <button type="button" class="send" id="more" aria-label="More actions" aria-expanded="false" aria-controls="actions">
    <svg aria-hidden="true" width="16" height="16" viewBox="0 0 16 16"><path d="m3 6 5 5 5-5" fill="none" stroke="currentColor" stroke-width="2"/></svg>
  </button>
  <div id="actions" hidden><button type="button" id="export">Save bundle</button></div>
  </div></footer></form>
  <section hidden id="proposal"><h3 tabindex="-1">Preview changes</h3>
  <p>Applying drops page and reporting details and file sources. Edited files become plain text. Excerpts show the first match in each file.</p>
  <div id="results"></div>
  <div class="line"><button id="discard">Keep original</button><button id="apply" class="send">Apply changes</button></div></section>
  <output role="status"></output>
  </dialog>`;
  const $ = (s) => root.querySelector(s),
    dialog = $("dialog"),
    status = $("output");
  function attach(chosen) {
    const next = [...attachments().map(item => item.file), ...chosen];
    if (next.length > 16 || next.reduce((sum, file) => sum + file.size, 0) > 128 * 1024 ** 2) {
      status.textContent = "Choose up to 16 files totaling 128 MiB or less.";
      return;
    }
    if (chosen.some(file => !file.size || !file.name.trim() || [...file.name].length > 128)) {
      status.textContent = "Choose nonempty files with names up to 128 characters.";
      return;
    }
    files.push(...chosen.map(file => ({ file, inline: chosen.length === 1 })));
    render();
    status.textContent = chosen.length === 1 ? "File attached." : chosen.length + " files attached.";
  }
  mountDraftFields($("#draft-fields"), { embed: true, onFiles: attach });
  bindImagePaste($("#message"), () => dialog.open && !$("form").hidden &&
    root.querySelectorAll("dialog[open]").length === 1, attach);
  bindFileDrop(root, {
    highlight: dialog,
    enabled: event => dialog.open && dialog.contains(event.target) && !outside(event) &&
      !$("form").hidden && !$("fieldset").disabled && root.querySelectorAll("dialog[open]").length === 1,
    onFiles: attach,
    onError: error => { status.textContent = error; },
  });
  const files = [],
    previews = new Set();
  const suggestions = $("#suggestions");
  let selection, included, choose;
  if (selectedText.length <= 16384 && selectedText.trim()) {
    selection = { file: new File([selectedText], "selection.txt", { type: "text/plain" }) };
    suggestions.hidden = false;
    $("#suggestions pre").textContent = selectedText;
    choose = value => {
      included = value;
      syncPrivacy();
      prepared = undefined;
      $("#include").setAttribute("aria-pressed", String(value));
      $("#exclude").setAttribute("aria-pressed", String(!value));
      $("#suggestions span").textContent = value ? "Included" : "Excluded";
    };
    $("#include").onclick = $("#include-all").onclick = () => choose(true);
    $("#exclude").onclick = $("#exclude-all").onclick = () => choose(false);
  }
  const attachments = () => selection && included ? [...files, selection] : files;
  let includeApp = Boolean(app || component),
    includeReporter = Boolean(reportingApp),
    frozen,
    prepared,
    busy = false;
  const heading = $("#subject");
  const headingLabel = $("#draft-fields label");
  $("#draft-fields").prepend(headingLabel, heading);
  function subjectVisible(value) {
    heading.hidden = headingLabel.hidden = !value;
    $("#add-subject").hidden = value;
  }
  $("#add-subject").onclick = () => {
    subjectVisible(true);
    heading.focus();
  };
  function bindMenu(trigger, menu) {
    menu.addEventListener("beforetoggle", event => {
      if (event.newState !== "open") return;
      if ($("fieldset").disabled) return event.preventDefault();
      requestAnimationFrame(() => {
        if (!menu.matches(":popover-open")) return;
        const box = trigger.getBoundingClientRect();
        menu.style.left = Math.max(6, Math.min(innerWidth - menu.offsetWidth - 6, box.left)) + "px";
        menu.style.top = Math.max(6, box.bottom + menu.offsetHeight < innerHeight
          ? box.bottom : box.top - menu.offsetHeight) + "px";
      });
    });
    menu.addEventListener("click", event => {
      if (event.target.closest("button")) menu.hidePopover();
    });
  }
  const menu = $("#tools");
  menu.popover = "auto";
  $("#add-tool").popoverTargetElement = menu;
  $("footer").insertBefore($("#annotate"), $("#add-subject"));
  bindMenu($("#add-tool"), menu);
  let moving;
  const clearMove = () => {
    moving = undefined;
    dialog.classList.remove("moving");
  };
  dialog.addEventListener("dragend", clearMove);
  for (const [target, inline] of [[$("#message-box"), true], [$("#items"), false]]) {
    target.addEventListener("dragover", event => {
      if (moving) event.preventDefault();
    });
    target.addEventListener("drop", event => {
      if (!moving || $("fieldset").disabled) return;
      event.preventDefault();
      moving.inline = inline;
      clearMove();
      render();
    });
  }
  function fillSubject(text, source) {
    subjectVisible(Boolean(text));
    heading.value = text ?? "";
    subjectSource = source;
    $("#generated").hidden = !source;
  }
  fillSubject(subject, subjectSource);
  heading.onkeydown = (event) => {
    if (event.key === "Enter" && !event.isComposing) event.preventDefault();
  };
  function syncPrivacy() {
    $("#privacy").hidden = !(heading.value || $("textarea").value || attachments().length || $("#identifier").value);
  }
  $("#identifier").oninput = syncPrivacy;
  heading.oninput = () => {
    syncPrivacy();
    subjectSource = undefined;
    $("#generated").hidden = true;
    prepared = undefined;
  };
  $("textarea").oninput = () => {
    syncPrivacy();
    prepared = undefined;
  };
  const retry = $("#retry");
  $("textarea").value = message;
  const more = $("#more"), actions = $("#actions");
  function showActions(open) {
    actions.hidden = !open;
    more.setAttribute("aria-expanded", String(open));
    if (open) $("#export").focus();
  }
  more.onclick = () => showActions(actions.hidden);
  dialog.addEventListener("focusin", e => {
    if (!$("#split").contains(e.target)) showActions(false);
  });
  dialog.addEventListener("pointerdown", e => {
    if (!$("#split").contains(e.target)) showActions(false);
  });
  if (exportOnly) {
    $("footer").append($("#export"));
    $("#split").hidden = true;
    $("h2").textContent = "Create feedback";
    dialog.setAttribute("aria-label", "Create feedback");
    $("#send").hidden = true;
    $("#export").className = "send";
  } else {
    const endpoint = new URL(delivery?.url || client.base, location.origin);
    const form = $("form");
    if (standalone) {
      const row = document.createElement("div");
      row.id = "where";
      row.append("To: ");
      for (const label of [delivery?.organization, delivery?.name].filter(Boolean)) {
        const name = document.createElement("bdi");
        name.textContent = label;
        row.append(name, " · ");
      }
      const address = document.createElement("bdi");
      address.dir = "ltr";
      address.textContent = endpoint.origin + (endpoint.pathname === "/" ? "" : endpoint.pathname);
      row.append(address);
      form.insertBefore(row, $("fieldset"));
    }
    if (delivery?.notice) {
      const notice = document.createElement("p");
      notice.id = "notice";
      notice.textContent = delivery.notice;
      form.insertBefore(notice, $("fieldset"));
    }
  }
  function clear() {
    for (const url of previews) URL.revokeObjectURL(url);
    previews.clear();
  }
  let annotations = [];
  const annotate = $("#annotate");
  annotate.hidden = !visualFeedback;
  function renderAnnotations() {
    annotate.textContent = annotations.length ? "Edit annotations" : "Annotate page";
    $("#annotations").hidden = !annotations.length;
    const list = $("#annotations ol");
    list.replaceChildren();
    annotations.forEach(({ comment, page }, index) => {
      const item = document.createElement("li");
      const note = document.createElement("p");
      note.dir = "auto";
      note.textContent = comment;
      const target = document.createElement("small");
      const point = page.viewport;
      target.textContent = [
        page.selector, page.frame, page.url, page.quote,
        point && `Point (${point.x}, ${point.y}) in ${point.width} × ${point.height}`,
      ].filter(Boolean).join(" · ");
      const remove = document.createElement("button");
      remove.type = "button";
      remove.textContent = "Remove";
      remove.setAttribute("aria-label", "Remove annotation " + (index + 1));
      remove.onclick = () => {
        annotations.splice(index, 1);
        prepared = undefined;
        renderAnnotations();
        annotate.focus();
      };
      item.append(note, target, remove);
      list.append(item);
    });
  }

  annotate.onclick = async () => {
    if (!visualFeedback || !dialog.open || busy || frozen || proposal) return;
    generation++;
    busy = true;
    lockDraft();
    status.textContent = "";
    let suspended = false;
    try {
      const { editAnnotations } = await import("./visual-feedback.js");
      if (!dialog.open) return;
      // A modal makes the page inert. Consume this temporary close before
      // the host can interpret it as dismissal of the draft.
      await new Promise(resolve => {
        dialog.addEventListener("close", event => {
          event.stopImmediatePropagation();
          resolve();
        }, { capture: true, once: true });
        dialog.close();
      });
      suspended = true;
      const edited = await editAnnotations(annotations, { design: visualFeedback.design === true });
      if (edited) {
        annotations = edited;
        prepared = undefined;
        renderAnnotations();
      }
    } catch {
      status.textContent = "Couldn’t open the page editor. Your draft is still here.";
    } finally {
      busy = false;
      lockDraft();
      if (host.isConnected && (dialog.open || suspended)) {
        if (!dialog.open) dialog.showModal();
        annotate.focus();
      }
    }
  };

  function preview(el, name) {
    const viewer = document.createElement("dialog");
    viewer.className = "lightbox";
    viewer.setAttribute("aria-label", name);
    viewer.innerHTML = '<header><strong></strong><button type="button">Close preview</button></header><div tabindex="0"></div>';
    viewer.querySelector("strong").textContent = name;
    viewer.querySelector("button").onclick = () => viewer.close();
    viewer.onclose = () => viewer.remove();
    if (el.tagName === "VIDEO") el.pause();
    viewer.querySelector("div").append(el.cloneNode());
    root.append(viewer);
    viewer.showModal();
  }

  function render() {
    syncPrivacy();
    prepared = undefined;
    clear();
    const items = $("#items");
    const collapsed = new Set([...items.querySelectorAll("details:not([open])")].map(section => section.id));
    items.replaceChildren();

    function context(id, caption, value, enabled, change) {
      const label = document.createElement("label"),
        check = document.createElement("input"),
        details = document.createElement("small"),
        group = document.createElement("div");
      check.type = "checkbox";
      check.checked = enabled;
      check.onchange = () => {
        change(check.checked);
        prepared = undefined;
      };
      details.id = id;
      details.textContent = value;
      check.setAttribute("aria-describedby", id);
      check.setAttribute("aria-label", caption);
      label.append(check, caption, details);
      group.append(label);
      items.append(group);
    }
    const reporter = [reportingApp, reportingAppVersion].filter(Boolean).join(" ");
    const target = [app, component].filter(Boolean).join(" / ");
    if (separateReportingApp) {
      if (target) context("app-details", "Include app details", target,
        includeApp, checked => { includeApp = checked; });
      if (reporter) context("reporting-app", "Include reporting app", reporter,
        includeReporter, checked => { includeReporter = checked; });
    } else if (target || reporter) {
      const details = app && app === reportingApp
        ? [reporter, component].filter(Boolean).join(" / ")
        : [target, reporter].filter(Boolean).join(" · ");
      context("page-details", "Include page details", details,
        includeApp || includeReporter, checked => {
          includeApp = checked && Boolean(target);
          includeReporter = checked && Boolean(reporter);
        });
    }
    const media = document.createElement("details");
    const docs = document.createElement("details");
    const gallery = document.createElement("div");
    gallery.className = "gallery";
    const inline = document.createElement("div");
    function action(label, caption, click) {
      const button = document.createElement("button");
      button.type = "button";
      button.className = "plain";
      button.setAttribute("aria-label", label);
      button.textContent = caption;
      button.onclick = click;
      return button;
    }
    files.forEach((item, index) => {
      const { file, profile, source } = item;
      const row = document.createElement("div");
      const label = document.createElement("bdi");
      label.textContent = file.name;
      const size = document.createElement("small");
      const unit = file.size >= 1e6 ? 2 : file.size >= 1000 ? 1 : 0;
      size.textContent = (file.size / 1000 ** unit).toLocaleString(undefined,
        { maximumFractionDigits: 1 }) + [" B", " KB", " MB"][unit];
      size.title = file.size.toLocaleString() + " B";
      const remove = action("Remove " + file.name, "×", () => {
        files.splice(index, 1);
        render();
      });
      row.className = "line";
      row.append(label, size, remove);
      const block = document.createElement("div");
      block.className = "attachment";
      if (/^(image\/(png|jpeg|webp|gif)|video\/(mp4|webm|quicktime))$/.test(file.type)) {
        const el = document.createElement(file.type.startsWith("image") ? "img" : "video");
        el.controls = true;
        el.alt = file.name;
        el.src = URL.createObjectURL(file);
        previews.add(el.src);
        const enlarge = () => preview(el, file.name);
        if (el.tagName === "IMG") {
          const open = action("Enlarge " + file.name, "", enlarge);
          open.className = "thumbnail";
          open.append(el);
          block.append(open);
        } else block.append(el);
        const popup = document.createElement("div");
        popup.popover = "auto";
        popup.className = "tool-menu";
        const handle = action("Actions for " + file.name, "⠿", null);
        handle.className = "handle";
        handle.title = "Actions · Drag to move";
        handle.popoverTargetElement = popup;
        handle.draggable = true;
        handle.ondragstart = event => {
          event.dataTransfer.setData("application/x-ufb-move", String(index));
          event.dataTransfer.effectAllowed = "move";
          moving = item;
          dialog.classList.add("moving");
        };
        const move = item.inline ? "Move to gallery" : "Insert inline";
        const edit = async () => {
          if (busy || frozen || proposal) return;
          generation++;
          busy = true;
          lockDraft();
          try {
            const { editMedia } = await import("./media-editor.js");
            if (!dialog.open) return;
            const notes = await editMedia(root, el, file.name, item.notes || []);
            if (notes) {
              item.notes = notes;
              render();
            }
          } catch {
            status.textContent = "Couldn’t open annotations. Your draft is unchanged.";
          } finally {
            busy = false;
            lockDraft();
          }
        };
        popup.append(action("Annotate", "Annotate…", edit),
          action("Preview", "Preview…", enlarge),
          action(move, move, () => { item.inline = !item.inline; render(); }));
        bindMenu(handle, popup);
        block.append(handle, popup, row);
        if (item.notes?.length) {
          const notes = document.createElement("ol");
          for (const note of item.notes) {
            const li = document.createElement("li");
            li.textContent = (note.time ? [note.time.start, note.time.end].filter(Boolean).join(" – ") + " · " : "") + note.comment;
            notes.append(li);
          }
          block.append(notes);
        }
        (item.inline ? inline : gallery).append(block);
      } else {
        row.insertAdjacentHTML("afterbegin", '<svg aria-hidden="true" width="18" height="22" viewBox="0 0 18 22" fill="none" stroke="currentColor"><path d="M2 1h9l5 5v15H2zM11 1v6h5M5 11h8M5 15h6"/></svg>');
        block.append(row);
        if (isText(file.type)) {
          const pre = document.createElement("pre");
          file.slice(0, 4096).text().then(
            t => pre.textContent = t + (file.size > 4096 ? "… (preview truncated)" : ""),
            () => pre.textContent = "Preview unavailable.");
          block.append(pre);
        }
        docs.append(block);
      }
      if (profile || source) {
        const metadata = document.createElement("small");
        metadata.textContent = [profile, source].filter(Boolean).join(" · ");
        block.append(metadata);
      }
    });
    inline.id = "inline-media";
    if (inline.childElementCount) items.prepend(inline);
    for (const [section, title, contents] of [[media, "Media", gallery], [docs, "Files", docs]]) {
      if (!contents.childElementCount) continue;
      section.id = "shelf-" + title.toLowerCase();
      section.open = !collapsed.has(section.id);
      const summary = document.createElement("summary");
      summary.textContent = title + " · " + contents.childElementCount;
      section.prepend(summary);
      if (section !== contents) section.append(contents);
      items.append(section);
    }
    if (files.length) {
      const warning = document.createElement("small");
      warning.textContent = "Check files and media metadata for private details. No automatic redaction.";
      items.append(warning);
    }
  }
  const add = (item) => {
    if (dialog.open && !busy && !frozen && !proposal) {
      files.push({ ...item, inline: true });
      render();
    }
  };
  // Late collector results must never change the draft after a review boundary.
  let generation = 0,
    proposal;
  for (const { label, collect } of collectors) {
    const button = document.createElement("button");
    button.type = "button";
    button.textContent = "+ " + label;
    button.onclick = async () => {
      button.disabled = true;
      let timer;
      const pending = generation;
      const timeout = new Promise((_, reject) => {
        timer = setTimeout(reject, 5000);
      });
      try {
        const item = await Promise.race([collect(), timeout]);
        if (pending !== generation) return;
        if (
          !(item?.file instanceof File) ||
          !item.file.size ||
          item.file.size > 4 * 1024 ** 2
        )
          throw Error();
        add({ file: item.file, profile: item.profile, source: item.source });
      } catch {
        if (pending === generation)
          status.textContent =
            "Collection failed, timed out or exceeded 4 MiB.";
      } finally {
        clearTimeout(timer);
        button.disabled = false;
      }
    };
    $("#extra").append(button);
  }

  const identifier = $("#identifier");
  function finishPreview(apply) {
    const result = proposal;
    proposal = undefined;
    $("#proposal").hidden = true;
    $("#results").replaceChildren();
    $("form").hidden = false;
    lockDraft();
    identifier.value = "";
    if (apply) {
      $("textarea").value = result.message;
      fillSubject(result.subject, result.subjectSource);
      files.splice(0, files.length, ...result.files);
      // Keep only reviewed files. Never offer the original again after a scrub.
      selection = undefined;
      suggestions.hidden = true;
      suggestions.replaceChildren();
      includeApp = includeReporter = false;
      render();
      status.textContent =
        result.count +
        " matches replaced locally. Check the draft before sharing.";
    } else status.textContent = "Original draft kept.";
    $("textarea").focus();
  }
  $("#discard").onclick = () => finishPreview(false);
  $("#apply").onclick = () => finishPreview(true);
  identifier.onkeydown = (event) => {
    if (event.key === "Enter" && !event.isComposing) {
      event.preventDefault();
      $("#scrub").click();
    }
  };
  $("#scrub").onclick = async () => {
    if (busy || frozen || proposal) return;
    if (annotations.length || files.some(item => item.notes?.length)) {
      status.textContent = "Remove page annotations and media comments before scrubbing. Their comments and locations aren’t scrubbed.";
      return;
    }
    generation++;
    busy = true;
    lockDraft();
    try {
      const { scrub } = await import("./privacy.js");
      const result = await scrub(
        { ...textFields(), files: attachments() },
        identifier.value,
      );
      if (!dialog.open) return;
      const results = $("#results");
      function show(label, text) {
        const pre = document.createElement("pre");
        pre.textContent = text;
        results.append(label, pre);
      }
      if (result.subject) show("Subject · " + result.subjectCount + " matches", result.subject);
      show(
        "Note · " + result.messageCount + " matches",
        result.message || "(empty)",
      );
      result.files.forEach(({ file, profile }, i) => {
        const change = result.changes[i];
        show(
          [
            file.name,
            file.size + " B",
            profile,
            file.type,
            change.nameCount + " in name",
            change.bodyCount + " in contents",
            change.metadataRemoved && "metadata changed",
          ]
            .filter(Boolean)
            .join(" · "),
          change.excerpt,
        );
      });
      proposal = result;
      $("form").hidden = true;
      $("#proposal").hidden = false;
      $("h3").focus();
      status.textContent = result.count + " matches. No changes applied yet.";
    } catch (err) {
      status.textContent = err.message;
    } finally {
      busy = false;
      lockDraft();
    }
  };
  function lockDraft() {
    $("fieldset").disabled = busy || Boolean(frozen) || Boolean(proposal);
    $("#send").disabled = $("#add-tool").disabled = $("#add-subject").disabled = $("fieldset").disabled;
    annotate.disabled = $("fieldset").disabled;
    if ($("fieldset").disabled) {
      for (const popup of root.querySelectorAll(":popover-open")) popup.hidePopover();
    }
    more.disabled = $("#export").disabled = busy || Boolean(proposal);
    if (busy) showActions(false);
  }
  function ready() {
    if (busy || proposal) return false;
    if (identifier.value) {
      $("#privacy").open = true;
      identifier.focus();
      status.textContent = "Preview the scrub or clear the identifier first.";
      return false;
    }
    generation++;
    return true;
  }
  // Never leave a shared stream running while a module downloads. On a slow
  // connection the browser may require a fresh click to open the picker.
  let tools;
  async function loadCaptureTools() {
    try {
      tools = await import("./collect.js");
    } catch {
      status.textContent = "Capture unavailable. Attach a file instead.";
      return false;
    }
    if (navigator.userActivation && !navigator.userActivation.isActive) {
      status.textContent = "Ready. Choose the capture tool again.";
      return false;
    }
    return true;
  }
  $("#capture").onclick = async () => {
    const pending = generation;
    try {
      if (!tools && !(await loadCaptureTools())) return;
      if (pending !== generation || !dialog.open) return;
      dialog.style.visibility = "hidden";
      const item = await tools.screenshot();
      if (pending === generation) add(item);
    } catch {
      status.textContent = "Capture unavailable. Attach a screenshot instead.";
    } finally {
      dialog.style.visibility = "";
    }
  };
  $("#record").onclick = async () => {
    busy = true;
    generation++;
    lockDraft();
    $("#close").disabled = true;
    status.textContent = "";
    let item;
    try {
      if (!tools && !(await loadCaptureTools())) return;
      if (dialog.open) item = await tools.screenRecording(root);
    } catch (error) {
      status.textContent = error.message;
    } finally {
      busy = false;
      lockDraft();
      $("#close").disabled = false;
    }
    if (item) add(item);
  };
  function textFields() {
    return {
      message: $("textarea").value,
      subject: heading.value.trim() ? heading.value : undefined,
      subjectSource,
    };
  }
  async function draft() {
    if (prepared) return prepared;
    const builder = new ReportBuilder({
      ...textFields(),
      app: includeApp ? app : undefined,
      component: includeApp ? component : undefined,
      reportingApp: includeReporter ? reportingApp : undefined,
      reportingAppVersion: includeReporter ? reportingAppVersion : undefined,
      files: attachments(),
    });
    // Only the reviewed protocol fields leave the editor. Never include
    // local marker state or references to page nodes.
    for (const { comment, page } of annotations) builder.annotate({ comment, page });
    for (const { file, notes = [] } of files)
      for (const note of notes) builder.annotate({ ...note, file });
    prepared = await builder.prepare();
    return prepared;
  }
  const checkEvidence = async (sending = false) => {
    let notices = [];
    const types = attachments().map(({ file }) => file.type);
    const comments = files.flatMap(item => item.notes || []);
    if (annotations.length || comments.length) types.push("application/json");
    const message = [$("textarea").value, ...[...annotations, ...comments].map(entry => entry.comment)].join("\n");
    if (sending) {
      const url = new URL(delivery?.url || client.base, location.origin);
      const docsCollector = url.href === "http://127.0.0.1:57704/ufb/form";
      if (url.origin !== location.origin && !docsCollector)
        notices = recipientNotices({
          recipient: url.origin, ...textFields(), message, files: types.length,
          metadata: includeApp || includeReporter,
        });
    }
    const pending = selection && included === undefined;
    let resolveSelection = false;
    const proceed = await confirmEvidence(message, types,
      root, pending ? ["Selected text"] : [], sendChecks, [], notices, "Continue", panel => {
        if (!pending) return;
        const include = document.createElement("button");
        include.type = "button";
        include.textContent = "Add selected text";
        include.onclick = () => {
          resolveSelection = true;
          panel.close();
        };
        panel.append(include);
      });
    if (resolveSelection) {
      choose(true);
      return false;
    }
    return proceed;
  };
  $("#export").onclick = async () => {
    showActions(false);
    if (!ready()) return;
    busy = true;
    lockDraft();
    try {
      if (!(await checkEvidence())) return;
      const link = document.createElement("a");
      const report = frozen || await draft();
      const { bundleFilename } = await import("./archive.js");
      link.href = URL.createObjectURL(await report.export());
      link.download = bundleFilename(report.subject);
      link.click();
      setTimeout(() => URL.revokeObjectURL(link.href), 30000);
    } catch (err) {
      status.textContent = err.message;
    } finally {
      busy = false;
      lockDraft();
    }
  };
  function confirmDelivery(receipt, report) {
    dialog.classList.add("sent");
    dialog.setAttribute("aria-label", "Feedback sent");
    status.textContent = "Feedback sent";
    const done = $("#close");
    done.hidden = true;
    done.textContent = "Done";
    done.className = "send";
    const details = document.createElement("button");
    details.id = "details";
    details.textContent = "#" + nextFeedbackNumber();
    details.title = "Show feedback and reference";
    $("h2").replaceChildren("Feedback ", details, " sent");
    details.focus();

    // Focus the action for keyboard users, then listen for deliberate input.
    // The pointer may already be over this smaller dialog when it appears.
    let timer;
    const stop = () => {
      clearTimeout(timer);
      document.removeEventListener("visibilitychange", schedule);
    };
    function schedule() {
      clearTimeout(timer);
      if (!document.hidden) timer = setTimeout(() => {
        if (dialog.open) dialog.close();
      }, 3000);
    }
    document.addEventListener("visibilitychange", schedule);
    dialog.addEventListener("close", stop, { once: true });
    dialog.addEventListener("pointerdown", stop, { once: true });
    dialog.addEventListener("keydown", stop, { once: true });
    details.addEventListener("focus", stop, { once: true });
    schedule();

    details.onclick = () => {
      stop();
      const received = typeof receipt?.id === "string" && /^[A-Za-z0-9._-]{1,128}$/.test(receipt.id);
      const id = received ? receipt.id : report.id;
      const short = feedbackReference(id);
      const reference = document.createElement("div");
      reference.id = "reference";
      const code = document.createElement("code");
      code.textContent = short;
      reference.append(received ? "Reference " : "Your copy ", code);
      if (short !== id) {
        const full = document.createElement("span");
        full.textContent = id;
        reference.append(full);
      }
      const submitted = document.createElement("div");
      submitted.id = "submitted";
      submitted.dir = "auto";
      submitted.textContent = [report.subject, report.message, ...report.files.map(({file}) => file.name)]
        .filter(Boolean).join("\n");
      details.replaceWith(details.textContent);
      done.before(submitted, reference);
      done.setAttribute("aria-describedby", "reference");
      done.hidden = false;
      done.focus();
    };
  }
  async function send() {
    if (exportOnly || !ready()) return;
    busy = true;
    lockDraft();
    $("#close").disabled = true;
    retry.disabled = true;
    let receipt;
    try {
      if (!frozen && !(await checkEvidence(true))) return;
      frozen ??= await draft();
      status.textContent = "Sending feedback…";
      receipt = delivery ? await delivery.send(frozen) : await frozen.send(client, {
        accepted() {
          status.textContent = "Received. Uploading evidence…";
        },
        progress({ artifact, offset, eta }) {
          const percent = Math.floor((offset * 100) / artifact.size);
          status.textContent = `Received · ${artifact.name} · ${percent}% · ${eta}s left`;
        },
      });
    } catch (err) {
      status.textContent = err.message;
      if (frozen) {
        $("#send").hidden = true;
        retry.hidden = false;
      }
      return;
    } finally {
      busy = false;
      lockDraft();
      retry.disabled = false;
      $("#close").disabled = false;
    }
    generation++;
    clear();
    $("form").hidden = retry.hidden = true;

    if (dialog.open) confirmDelivery(receipt, frozen);
    onSent?.(receipt);
  }
  retry.onclick = send;
  $("form").onsubmit = (e) => {
    e.preventDefault();
    send();
  };
  function dismiss() {
    if (busy || !dialog.open) return;
    if (proposal) return finishPreview(false);
    const hasDraft = heading.value || $("textarea").value || attachments().length ||
      annotations.length || frozen;
    if (!hasDraft || dialog.classList.contains("sent")) return dialog.close();

    const warning = document.createElement("dialog");
    warning.setAttribute("aria-labelledby", "discard-title");
    warning.setAttribute("aria-describedby", "discard-details");
    warning.innerHTML = `
      <h2 id="discard-title">Discard feedback?</h2>
      <p id="discard-details">Closing will discard this draft. To keep a copy, return to the draft and choose Save bundle.</p>
      <form method="dialog" class="line end">
        <button autofocus value="keep">Keep draft open</button>
        <button class="plain" value="discard">Discard</button>
      </form>`;
    warning.onclose = () => {
      warning.remove();
      if (warning.returnValue === "discard") dialog.close();
    };
    root.append(warning);
    warning.showModal();
  }
  dialog.oncancel = (event) => {
    event.preventDefault();
    if (!actions.hidden) {
      showActions(false);
      more.focus();
      return;
    }
    dismiss();
  };
  $("#close").onclick = dismiss;
  // Backdrop events target the dialog itself, as do clicks on its padding.
  // Require both ends outside so dragging from a field cannot dismiss it.
  function outside(event) {
    if (event.target !== dialog) return false;
    const rect = dialog.getBoundingClientRect();
    return event.clientX < rect.left || event.clientX >= rect.right ||
      event.clientY < rect.top || event.clientY >= rect.bottom;
  }
  let startedOutside = false;
  dialog.onpointerdown = event => {
    startedOutside = event.isPrimary && event.button === 0 && outside(event);
  };
  dialog.onclick = event => {
    if (startedOutside && outside(event)) dismiss();
    startedOutside = false;
  };
  dialog.onclose = () => {
    generation++;
    clear();
    host.remove();
  };
  render();
  document.body.append(host);
  dialog.showModal();
  if (extensionBridge) {
    const button = $("#tab");
    extensionBridge().then((bridge) => {
      if (!bridge || !dialog.open) return;
      button.hidden = false;
      button.onclick = async () => {
        const pending = generation;
        button.disabled = true;
        status.textContent = "Open the UFB extension and share a screenshot with this draft.";
        try {
          const file = await bridge.requestScreenshot();
          if (!dialog.open || pending !== generation) return;
          if (!(file instanceof File) || file.type !== "image/png" || !file.size)
            throw Error();
          add({ file, profile: "screenshot" });
          status.textContent = "Screenshot added.";
        } catch {
          if (dialog.open && pending === generation)
            status.textContent = "No screenshot shared. Try again or attach a file.";
        } finally {
          button.disabled = false;
        }
      };
    }).catch(() => { /* The standard composer works without the extension. */ });
  }
  return dialog;
}
