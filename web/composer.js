import { bindFileDrop, bindImagePaste, mountDraftFields } from "./draft-fields.js";
import { mountMessage } from "./message-editor.js";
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
  suggestions = [],
  form,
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
    --ink:#162335;--muted:#536170;--paper:white;--soft:#f3f1eb;--edge:#dadddd;--brand:var(--ufb-accent,#162335);--on-brand:var(--ufb-on-accent,#f3f1eb);--tint:#e9ecee;
    font-size:15px;line-height:1.45;font-family:var(--ufb-font,system-ui,sans-serif);color:var(--ink);background:var(--paper);
    width:min(590px,96vw);max-width:96vw;max-height:94dvh;border:1px solid var(--edge);
    border-radius:19px;padding:20px;box-shadow:0 20px 50px #16233533,0 3px 8px #16233514;overflow-wrap:anywhere;overscroll-behavior:contain
  }
  dialog::backdrop{background:#16233552;backdrop-filter:blur(4px)}
  .composer{padding:0}
  .composer[open]{display:flex;flex-direction:column}
  .composer.wide{width:min(800px,96vw)}
  .composer>header,.composer>output:not(:empty),#proposal{padding-inline:20px}
  dialog[data-file-drag]{outline:3px dashed var(--brand);outline-offset:-6px}
  @media(prefers-color-scheme:dark){
    dialog{color-scheme:dark;--ink:#f3f1eb;--muted:#bcc5cf;--paper:#213145;--soft:#2b3c51;--edge:#475566;--brand:var(--ufb-accent,#f3f1eb);--on-brand:var(--ufb-on-accent,#162335);--tint:#334457}
  }
  [hidden]{display:none!important}
  :focus-visible{outline:3px solid var(--brand);outline-offset:2px}
  h2{margin:0;font-size:20px;line-height:1.2;letter-spacing:-.4px}
  button,summary{font-weight:600;font-size:14px;font-family:inherit;cursor:pointer;color:var(--brand)}
  button{display:inline-flex;align-items:center;justify-content:center;gap:6px;padding:9px 12px;background:var(--tint);border:0;border-radius:9px;min-height:38px}
  button:hover:not(:disabled),summary:hover{filter:brightness(.9)}
  button:disabled{opacity:.6;cursor:default}
  .plain{background:none;color:var(--muted);padding-inline:6px}
  .plain:hover:not(:disabled){background:var(--tint)}
  .send,[aria-pressed=true]{background:var(--brand);color:var(--on-brand)}
  .send{min-width:84px;padding-inline:20px;min-height:42px}
  .line,header,footer{display:flex;align-items:center;gap:8px;flex-wrap:wrap}
  header,footer,.end{justify-content:space-between}
  .line{margin-top:12px}
  .composer>header{padding-block:12px 4px;flex:none}
  .composer:not(.sent)>header h2{font-size:15px;letter-spacing:0}
  form{display:flex;flex-direction:column;min-height:0;margin:0}
  #scroll{overflow:auto;overscroll-behavior:contain;min-height:0;padding:0 20px 14px;scrollbar-width:thin}
  #where{display:flex;align-items:baseline;gap:4px 8px;flex-wrap:wrap;margin:0 20px;padding:4px 0 6px;border-bottom:1px solid var(--edge);flex:none}
  #where>div{flex:1 1 200px;min-width:0}
  #where span,#where .address{color:var(--muted);font-size:13px}
  #where bdi{unicode-bidi:isolate}
  #where strong{font-weight:600}
  #notice{margin:8px 20px;font-size:14px;border-left:3px solid #cc9142;padding-left:10px;flex:none}
  small{display:block;margin-top:6px;color:var(--muted);font-size:13px}
  fieldset{margin:0;border:none;padding:0;min-width:0}
  input,textarea,select{min-width:0;max-width:100%;font:inherit;color:inherit;background:var(--paper);border:1px solid var(--edge);border-radius:10px;padding:10px 12px;accent-color:var(--brand)}
  input::placeholder,textarea::placeholder{color:var(--muted);opacity:1}
  input[type=checkbox]{width:17px;height:17px;margin:0;flex:none}
  #annotations{border-top:1px solid var(--edge);padding-top:8px}
  #annotations ol{padding-left:24px}#annotations li{margin:.8em 0}
  #annotations p{white-space:pre-wrap;margin:0}#annotations small{margin:4px 0}

  #subject-row{display:flex;align-items:center;border-bottom:1px solid var(--edge)}
  #subject-row>div{flex:1;min-width:0}
  #draft-fields #message-box{border:0;box-shadow:none}
  #draft-fields label[for=subject]{margin:6px 0 0;font-size:12px;font-weight:400;color:var(--muted)}
  #draft-fields #subject{border-radius:0;border:0;padding:3px 0 8px}
  #story{padding:6px 0 8px;display:flow-root}
  #message-box #story textarea{font-size:17px;line-height:1.5;min-height:0;padding:7px 0;border-radius:0;resize:none;field-sizing:content;background:transparent}
  #message-box #message{min-height:66px}
  #message-box #message:not(:last-child){min-height:0}
  #story:has(.placed) textarea:focus-visible{box-shadow:inset 0 -1px var(--edge)}
  #story .continuation::placeholder{font-size:14px;color:var(--muted)}

  .attachment{position:relative;min-width:0}
  .placed{margin:4px 0;text-align:center}
  .placed .thumbnail{border-radius:9px;box-shadow:0 0 0 1px var(--edge),0 2px 6px #16233514}
  .placed video{margin:auto;max-width:100%}
  .placed ol,.placed small{text-align:left}
  .attachment ol{margin:6px 0;padding-left:22px;font-size:13px}
  .attachment.before{box-shadow:0 -3px var(--brand)}.attachment.after{box-shadow:0 3px var(--brand)}
  #story textarea.before{box-shadow:inset 0 3px var(--brand)}#story textarea.after{box-shadow:inset 0 -3px var(--brand)}
  img,video{display:block;max-width:100%;max-height:min(46dvh,420px);border-radius:9px}
  .thumbnail{cursor:zoom-in;padding:0;background:transparent;min-width:0;max-width:100%}
  .handle{position:absolute;top:6px;right:6px;cursor:grab;min-width:38px;background:var(--paper);font-size:18px;box-shadow:0 1px 6px #16233540}
  @media(hover:hover){.attachment:not(:hover,:focus-within) .handle{opacity:0}}
  .moving #items,.moving #story{outline:1px dashed var(--muted);outline-offset:3px;border-radius:9px}
  .moving #items:empty{display:block;padding:14px;text-align:center;color:var(--muted)}
  .moving #items:empty::after{content:"Drop here to move it below the message"}

  #form,#context,#items>details,#items>div{border-top:1px solid var(--edge)}
  #form{font-size:14px}
  .details-group{position:relative;padding:8px 0}
  .details-group+.details-group{border-top:1px solid var(--edge)}
  .details-group>strong{display:block;font-weight:600;padding:3px 0}
  .detail label{display:grid;grid-template-columns:minmax(96px,30%) minmax(0,1fr);align-items:baseline;gap:8px}
  .detail label span{color:var(--muted)}
  .detail :is(input,textarea,select){width:100%;background:transparent;border-color:transparent;border-radius:6px;padding:5px 6px;field-sizing:content;resize:none}
  .detail :is(input,textarea,select):is(:hover,:focus){background:var(--soft)}
  .detail small{margin:0 0 4px calc(max(96px,30%) + 14px);font-size:12px}
  .detail>button+small{margin-left:6px}
  .omit{position:absolute;right:0;bottom:auto;min-height:32px}
  .details-group>details{padding-right:36px}
  .details-group>details~.omit{top:4px}
  .details-group>strong~.omit{top:auto;bottom:6px}
  summary small{display:inline;margin:0 0 0 8px;font-weight:400}
  details[open]>summary small{display:none}
  #context{font-size:14px;padding:8px 0}
  #context label{cursor:pointer;display:flex;align-items:center;gap:9px;padding:4px 0}
  #context small{margin:0 0 0 auto;text-align:right;min-width:0;text-wrap:balance}
  #items{font-size:14px}
  #items>details,#items>div{padding:6px 0 10px}
  #items summary,#privacy summary{padding:6px 0;color:var(--ink)}
  #items .line{margin-top:0;justify-content:space-between;font-size:13px;gap:5px;flex-wrap:nowrap}
  #items .attachment bdi{flex:1;min-width:0}
  #items .attachment small{flex:none;margin:0;font-size:12px}
  .gallery{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(200px,100%),1fr));gap:12px;padding-top:4px}
  .gallery .thumbnail{display:block;width:100%}
  .gallery .thumbnail,.gallery video{width:100%;aspect-ratio:16/10;background:var(--soft);border:1px solid var(--edge);border-radius:9px;overflow:hidden}
  .gallery img{width:100%;height:100%;max-height:none;object-fit:contain;border-radius:0}
  .comments{position:absolute;top:8px;left:8px;background:#101a28da;color:white;font-size:12px;border-radius:6px;padding:3px 8px;pointer-events:none}
  pre{white-space:pre-wrap;max-height:115px;overflow:auto;font-size:13px;margin:4px 0 10px;color:var(--muted)}

  #suggestions{margin:0 -20px;padding:8px 20px;background:var(--soft);border-block:1px solid var(--edge);font-size:14px}
  #suggestions>.line{margin:0;min-height:32px}
  #suggestions>.line strong{font-weight:600;font-size:13px}
  .suggestion{display:flex;align-items:center;gap:6px;padding:3px 0}
  .suggestion>div{flex:1;min-width:0}
  .suggestion bdi{display:-webkit-box;-webkit-box-orient:vertical;-webkit-line-clamp:2;overflow:hidden}
  .suggestion small{margin:0;font-size:12px}
  .suggestion button{min-width:36px;min-height:34px;padding:4px 9px;font-size:16px}
  .suggestion .plain{color:var(--brand)}
  #privacy{margin-top:8px}
  #privacy summary{font-size:13px;color:var(--muted);font-weight:400}
  #privacy .line{margin-top:4px}
  #identifier{flex:1 1 155px}

  form>footer{border-top:1px solid var(--edge);padding:9px 20px 12px;gap:4px;justify-content:flex-start;flex:none}
  #split,form>footer>#export{margin-left:auto}
  #split{display:flex;position:relative}
  #split>.send{border-radius:9px 0 0 9px}
  #split>#more{min-width:42px;padding:0;border-radius:0 9px 9px 0;border-left:1px solid var(--on-brand)}
  #actions{position:absolute;bottom:calc(100% + 5px);right:0;min-width:160px;padding:4px;
    background:var(--paper);border:1px solid var(--edge);border-radius:12px;box-shadow:0 4px 16px #16233526}
  #actions button{width:100%;color:var(--ink);background:transparent}
  #actions button:hover{background:var(--tint)}
  .lightbox{width:96vw;max-height:96dvh}
  .lightbox div{overflow:auto;max-height:74dvh}
  .lightbox img{max-width:none;max-height:none}
  .lightbox video{width:100%;max-height:74dvh}
  .composer>output{display:block;color:var(--ink);font-size:14px;flex:none}
  .composer>output:not(:empty){padding-block:2px 12px}
  #proposal{overflow:auto;padding-bottom:16px}

  .evidence-warning{width:min(430px,94vw)}
  .evidence-warning>strong{font-size:19px;letter-spacing:-.4px}
  .evidence-warning p{margin:10px 0}
  .evidence-warning>button{margin-top:10px}
  .choice{border-bottom:1px solid var(--edge);padding:10px 0;margin-bottom:12px}
  .choice .line{margin-top:8px}
  .choice small{margin-top:2px}
  .choice details summary{font-size:13px;padding:4px 0}

  .sent[open]{display:block;width:min(320px,94vw);text-align:center;padding:22px 16px 16px}
  .sent>header{display:block;margin:0;padding:0}
  .sent h2{margin:6px 0 0;font-size:20px;text-wrap:balance}
  .sent #details{font:inherit;letter-spacing:inherit;min-height:44px;min-width:44px;padding:0 5px;vertical-align:baseline;text-decoration:underline;text-underline-offset:3px}
  .sent #details:hover{background:var(--tint);color:var(--brand)}
  .sent #submitted{margin:14px 0;padding:12px;background:var(--soft);border-radius:10px;white-space:pre-wrap;text-align:start;font-size:14px;max-height:30dvh;overflow:auto}
  .sent #reference{overflow-wrap:anywhere;margin:16px 0 18px;color:var(--muted)}
  .sent #reference code{font:600 15px ui-monospace,monospace;user-select:all;color:var(--ink)}
  .sent #reference span{display:block;margin-top:8px;font:13px ui-monospace,monospace;user-select:all}
  .sent #close{min-height:44px;min-width:120px;margin-bottom:6px}
  .sent>output{position:absolute;width:1px;height:1px;padding:0;overflow:hidden;clip-path:inset(50%)}
  #success-icon{display:none}
  .sent #success-icon{display:block;margin:auto;background:var(--tint);color:var(--brand);border-radius:50%;padding:11px}

  .tool-menu,#tools[popover]{position:fixed;inset:auto;margin:0;background:var(--paper);color:var(--ink);box-shadow:0 6px 30px #16233533;border:1px solid var(--edge);border-radius:12px;padding:5px;max-height:65dvh;overflow:auto}
  #tools[popover]:not(:popover-open){display:none}
  #tools[popover]:popover-open,.tool-menu:popover-open{display:grid}
  .tool-menu button,#tools[popover] button{justify-content:start;color:var(--ink)}
  .media-editor{width:min(800px,96vw)}
  .media-editor .stage{position:relative;width:fit-content;margin:auto}
  .media-editor img{cursor:crosshair}
  .stage button{position:absolute;transform:translate(-50%,-50%);border-radius:50%;padding:0;min-width:30px;min-height:30px;background:var(--brand);color:var(--on-brand)}
  .media-editor textarea{width:80%;vertical-align:middle}
  .media-editor li{margin-top:8px}
  @media(max-width:520px){
    dialog{padding:16px;border-radius:16px}
    .composer>header,.composer>output:not(:empty),#proposal,form>footer{padding-inline:14px}
    #scroll{padding-inline:14px}
    #where,#notice{margin-inline:14px}
    #suggestions{margin-inline:-14px;padding-inline:14px}
    input,textarea,select,#draft-fields #subject,.detail :is(input,textarea,select){font-size:16px}
    #context label{flex-wrap:wrap}
    #context small{flex-basis:100%;margin:-6px 0 0 26px;text-align:left}
    form>footer{gap:0}
    button,.suggestion button{min-height:42px}
    .suggestion button{min-width:42px}
    .send{padding-inline:14px;min-width:72px}
  }
  </style><dialog class="composer" aria-label="Send feedback">
  <svg id="success-icon" aria-hidden="true" width="50" height="50" viewBox="0 0 24 24" fill="none">
    <path d="m5 12 4.5 4.5L19 7" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round"/>
  </svg>
  <header><h2>Feedback</h2><button class="plain" id="close">Cancel</button></header>
  <form><div id="scroll"><fieldset>
  <div id="draft-fields"></div>
  <div id="form" hidden></div>
  <div id="context" hidden></div>
  <section id="annotations" aria-label="Page annotations" hidden>
    <small>annotations.json · Check comments and page locations for private details. No automatic redaction.</small>
    <ol></ol>
  </section>
  <div id="items"></div>
  <section id="suggestions" hidden aria-label="Suggestions">
    <div class="line end"><strong></strong><button type="button" class="plain" id="include-all">Add all</button></div>
    <div id="offers"></div>
  </section>
  <details id="privacy" hidden><summary>Privacy controls</summary>
  <div class="line"><input id="identifier" maxlength="128" aria-label="Identifier to remove" placeholder="Identifier to remove" autocomplete="off" spellcheck="false">
  <button type="button" id="scrub">Preview scrub</button></div>
  <small>Preview whole, case-sensitive matches in the subject, note, filenames and text files. Applying clears page and reporting details and file sources. Text and JSON only, up to 4 MiB each.</small>
  </details></fieldset></div>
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
    const items = chosen.map(file => ({ file }));
    files.push(...items);
    if (items.length === 1) place(items[0]);
    render();
    status.textContent = chosen.length === 1 ? "File attached." : chosen.length + " files attached.";
  }
  mountDraftFields($("#draft-fields"), { embed: true, onFiles: attach });
  const files = [], objectURLs = new Set();
  const isMedia = ({ file }) =>
    /^(image\/(png|jpeg|webp|gif)|video\/(mp4|webm|quicktime))$/.test(file.type.split(";")[0]);
  const story = document.createElement("div");
  story.id = "story";
  $("#message").before(story);
  const editor = mountMessage(story, $("#message"), {
    show: item => mediaBlock(item, true),
    changed() {
      syncPrivacy();
      prepared = undefined;
    },
    prepareField: field => bindImagePaste(field, () => dialog.open && !$("form").hidden &&
      root.querySelectorAll("dialog[open]").length === 1, attach),
  });
  const place = item => { if (isMedia(item)) editor.insert(item); };
  bindFileDrop(root, {
    highlight: dialog,
    enabled: event => dialog.open && dialog.contains(event.target) && !outside(event) &&
      !$("form").hidden && !$("fieldset").disabled && root.querySelectorAll("dialog[open]").length === 1,
    onFiles: attach,
    onError: error => { status.textContent = error; },
  });
  const attachments = () => [...editor.items, ...files.filter(item => !editor.has(item))];
  // Hide the request for a file while a file or a suggestion already covers it.
  const answered = name => files.some(item => item.field === name) ||
    offers.some(offer => offer.field?.name === name);
  function detach(item) {
    files.splice(files.indexOf(item), 1);
    if (editor.has(item)) editor.remove(item);
    if (item.suggestion) item.suggestion.state = "out";
    if (item.field) details.attach(item.field, answered(item.field));
    render();
  }

  let includeApp = Boolean(app || component),
    includeReporter = Boolean(reportingApp),
    frozen,
    prepared,
    busy = false;
  const heading = $("#subject");
  const headingLabel = $("#draft-fields label");
  const subjectRow = document.createElement("div");
  subjectRow.id = "subject-row";
  const subjectFields = document.createElement("div");
  subjectFields.append(headingLabel, heading);
  const removeSubject = document.createElement("button");
  removeSubject.type = "button";
  removeSubject.className = "plain";
  removeSubject.textContent = "×";
  removeSubject.setAttribute("aria-label", "Remove subject");
  removeSubject.onclick = () => {
    fillSubject();
    syncPrivacy();
    prepared = undefined;
    $("#add-subject").focus();
  };
  subjectRow.append(subjectFields, removeSubject);
  $("#draft-fields").prepend(subjectRow);
  function subjectVisible(value) {
    subjectRow.hidden = !value;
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
  let moving, movingTo;
  const clearMark = () => {
    for (const marked of story.querySelectorAll(".before, .after")) marked.classList.remove("before", "after");
    movingTo = undefined;
  };
  const clearMove = () => {
    moving = undefined;
    clearMark();
    dialog.classList.remove("moving");
  };
  dialog.addEventListener("dragend", clearMove);
  story.addEventListener("dragover", event => {
    if (!moving) return;
    event.preventDefault();
    clearMark();
    const block = event.target.closest(".attachment, textarea");
    if (!block) return;
    const box = block.getBoundingClientRect();
    movingTo = { block, after: event.clientY > box.top + box.height / 2 };
    block.classList.add(movingTo.after ? "after" : "before");
  });
  $("#items").addEventListener("dragover", event => {
    if (!moving) return;
    event.preventDefault();
    clearMark();
  });
  story.addEventListener("drop", event => {
    if (!moving || $("fieldset").disabled) return;
    event.preventDefault();
    if (movingTo) editor.drop(moving, movingTo.block, movingTo.after);
    clearMove();
    render();
  });
  $("#items").addEventListener("drop", event => {
    if (!moving || $("fieldset").disabled) return;
    event.preventDefault();
    if (editor.has(moving)) editor.remove(moving);
    clearMove();
    render();
  });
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
    $("#privacy").hidden = !(heading.value || editor.text || attachments().length || $("#identifier").value);
  }
  $("#identifier").oninput = syncPrivacy;
  heading.oninput = () => {
    syncPrivacy();
    subjectSource = undefined;
    $("#generated").hidden = true;
    prepared = undefined;
  };
  const retry = $("#retry");
  const opening = (Array.isArray(message) ? message : [message]).map(block =>
    typeof block === "string" ? block : { file: block.file, profile: block.profile, source: block.source });
  files.push(...opening.filter(block => typeof block !== "string"));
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
    dialog.setAttribute("aria-label", "Create feedback");
    $("#send").hidden = true;
    $("#export").className = "send";
  } else {
    const endpoint = new URL(delivery?.url || client.base, location.origin);
    const form = $("form");
    const audience = { public: "Public", private: "Private" }[delivery?.audience];
    if (standalone) {
      const row = document.createElement("div");
      row.id = "where";
      const to = document.createElement("div");
      const caption = document.createElement("span");
      caption.textContent = "To ";
      to.append(caption);
      const names = [delivery?.organization, delivery?.name].filter(Boolean);
      if (names.length) {
        const strong = document.createElement("strong");
        for (const label of names) {
          const name = document.createElement("bdi");
          name.textContent = label;
          if (strong.childNodes.length) strong.append(" · ");
          strong.append(name);
        }
        to.append(strong, " ");
      }
      const address = document.createElement("bdi");
      address.dir = "ltr";
      if (names.length) address.className = "address";
      address.textContent = endpoint.origin + (endpoint.pathname === "/" ? "" : endpoint.pathname);
      if (audience) to.append(...(names.length ? ["· " + audience + " ", address] : [address, " · " + audience]));
      else to.append(address);
      row.append(to, $("#add-subject"));
      form.insertBefore(row, $("#scroll"));
    }
    const warning = delivery?.notice || (delivery?.audience === "public" && "Anyone can read this report.");
    if (warning) {
      const notice = document.createElement("p");
      notice.id = "notice";
      notice.textContent = warning;
      form.insertBefore(notice, $("#scroll"));
    }
  }
  function clear() {
    for (const url of objectURLs) URL.revokeObjectURL(url);
    objectURLs.clear();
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

  function action(label, caption, click) {
    const button = document.createElement("button");
    button.type = "button";
    button.className = "plain";
    if (label !== caption) button.setAttribute("aria-label", label);
    button.textContent = caption;
    button.onclick = click;
    return button;
  }

  // One element per file, so moving a video between places keeps its position.
  function mediaElement(item) {
    if (item.element) return item.element;
    const { file } = item;
    const el = document.createElement(file.type.startsWith("image") ? "img" : "video");
    if (el.tagName === "VIDEO") el.controls = true;
    else el.alt = file.name;
    el.setAttribute("aria-label", file.name);
    el.onload = fitWidth;
    el.src = URL.createObjectURL(file);
    objectURLs.add(el.src);
    return item.element = el;
  }

  // Give a large placed picture more room.
  function fitWidth() {
    dialog.classList.toggle("wide", editor.items.some(({ element }) =>
      element?.tagName === "IMG" && element.naturalWidth >= 700 &&
      element.naturalWidth > element.naturalHeight));
  }

  function mediaBlock(item, placed) {
    const { file } = item;
    const el = mediaElement(item);
    const block = document.createElement("div");
    block.className = placed ? "attachment placed" : "attachment";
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
    const handle = item.handle = action("Actions for " + file.name, "⠿", null);
    handle.className = "handle";
    handle.title = "Actions · Drag to move";
    handle.popoverTargetElement = popup;
    handle.draggable = true;
    handle.ondragstart = event => {
      event.dataTransfer.setData("application/x-ufb-move", "");
      event.dataTransfer.effectAllowed = "move";
      moving = item;
      // Changing the page during dragstart cancels the drag in Chromium.
      requestAnimationFrame(() => { if (moving) dialog.classList.add("moving"); });
    };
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
    const change = (caption, run) => action(caption, caption, () => {
      run();
      render();
      item.handle.focus();
    });
    popup.append(action("Annotate", "Annotate…", edit), action("Preview", "Preview…", enlarge));
    if (placed) {
      const up = change("Move up", () => editor.move(item, -1));
      const down = change("Move down", () => editor.move(item, 1));
      popup.addEventListener("beforetoggle", () => {
        up.disabled = !editor.canMove(item, -1);
        down.disabled = !editor.canMove(item, 1);
      });
      popup.append(up, down, change("Move to gallery", () => editor.remove(item)),
        action("Remove " + file.name, "Remove", () => {
          detach(item);
          editor.focus();
        }));
    } else popup.append(change("Put in message", () => editor.insert(item)));
    bindMenu(handle, popup);
    block.append(handle, popup);
    if (!placed) block.append(caption(item));
    if (item.notes?.length) {
      const badge = document.createElement("span");
      badge.className = "comments";
      badge.textContent = item.notes.length + (item.notes.length === 1 ? " comment" : " comments");
      const notes = document.createElement("ol");
      for (const note of item.notes) {
        const li = document.createElement("li");
        li.textContent = (note.time ? [note.time.start, note.time.end].filter(Boolean).join(" – ") + " · " : "") + note.comment;
        notes.append(li);
      }
      block.append(badge, notes);
    }
    describe(item, block);
    return block;
  }

  function describe({ profile, source }, block) {
    if (!profile && !source) return;
    const metadata = document.createElement("small");
    metadata.textContent = [profile, source].filter(Boolean).join(" · ");
    block.append(metadata);
  }

  function caption(item) {
    const { file } = item;
    const row = document.createElement("div");
    row.className = "line";
    const label = document.createElement("bdi");
    label.textContent = file.name;
    const size = document.createElement("small");
    const unit = file.size >= 1e6 ? 2 : file.size >= 1000 ? 1 : 0;
    size.textContent = (file.size / 1000 ** unit).toLocaleString(undefined,
      { maximumFractionDigits: 1 }) + [" B", " KB", " MB"][unit];
    size.title = file.size.toLocaleString() + " B";
    row.append(label, size, action("Remove " + file.name, "×", () => detach(item)));
    return row;
  }

  function fileBlock(item) {
    const { file } = item;
    const block = document.createElement("div");
    block.className = "attachment";
    const row = caption(item);
    row.insertAdjacentHTML("afterbegin", '<svg aria-hidden="true" width="18" height="22" viewBox="0 0 18 22" fill="none" stroke="currentColor"><path d="M2 1h9l5 5v15H2zM11 1v6h5M5 11h8M5 15h6"/></svg>');
    block.append(row);
    if (isText(file.type)) block.append(excerpt(file));
    describe(item, block);
    return block;
  }

  function excerpt(file) {
    const pre = document.createElement("pre");
    pre.tabIndex = 0;
    pre.setAttribute("aria-label", "Preview of " + file.name);
    file.slice(0, 4096).text().then(
      t => pre.textContent = t + (file.size > 4096 ? "… (preview truncated)" : ""),
      () => pre.textContent = "Preview unavailable.");
    return pre;
  }

  // App and page details are known in advance, so one line can leave them out.
  function renderContext() {
    const section = $("#context");
    section.replaceChildren();
    function context(id, caption, value, enabled, change) {
      const label = document.createElement("label"),
        check = document.createElement("input"),
        details = document.createElement("small");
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
      section.append(label);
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
    section.hidden = !section.childElementCount;
  }

  function render() {
    syncPrivacy();
    prepared = undefined;
    const items = $("#items");
    const collapsed = new Set([...items.querySelectorAll("details:not([open])")].map(section => section.id));
    items.replaceChildren();
    renderContext();
    editor.refresh();
    fitWidth();
    const loose = files.filter(item => !editor.has(item));
    const gallery = document.createElement("div");
    gallery.className = "gallery";
    gallery.append(...loose.filter(isMedia).map(item => mediaBlock(item, false)));
    const others = loose.filter(item => !isMedia(item)).map(fileBlock);
    for (const [title, contents, count] of [
      ["Media", [gallery], gallery.childElementCount], ["Files", others, others.length],
    ]) {
      if (!count) continue;
      const section = document.createElement("details");
      section.id = "shelf-" + title.toLowerCase();
      section.open = !collapsed.has(section.id);
      const summary = document.createElement("summary");
      summary.textContent = title + " · " + count;
      section.append(summary, ...contents);
      items.append(section);
    }
    if (files.length) {
      const warning = document.createElement("div");
      const text = document.createElement("small");
      text.textContent = "Check files and media metadata for private details. No automatic redaction.";
      warning.append(text);
      items.append(warning);
    }
    renderOffers();
  }
  const add = (item) => {
    if (dialog.open && !busy && !frozen && !proposal) {
      const added = { ...item };
      files.push(added);
      place(added);
      render();
    }
  };
  // Late collector results must never change the draft after a review boundary.
  let generation = 0,
    proposal;
  async function gather(collect) {
    const pending = generation;
    let timer;
    const timeout = new Promise((_, reject) => {
      timer = setTimeout(reject, 5000);
    });
    try {
      const item = await Promise.race([Promise.resolve().then(collect), timeout]);
      if (pending !== generation) return;
      if (!(item?.file instanceof File) || !item.file.size || item.file.size > 4 * 1024 ** 2)
        throw Error();
      return { file: item.file, profile: item.profile, source: item.source };
    } catch {
      if (pending === generation)
        status.textContent = "Collection failed, timed out or exceeded 4 MiB.";
    } finally {
      clearTimeout(timer);
    }
  }
  for (const { label, collect } of collectors) {
    const button = action(label, "+ " + label, async () => {
      button.disabled = true;
      const item = await gather(collect);
      if (item) add(item);
      button.disabled = false;
    });
    $("#extra").append(button);
  }

  // Suggestions wait below the draft. An undecided one is simply left out.
  let details, offers = [];
  if (selectedText.length <= 16384 && selectedText.trim()) offers.push({
    label: "Selected text", quote: selectedText,
    file: new File([selectedText], "selection.txt", { type: "text/plain" }),
  });
  for (const { label, why, name, file, collect, important, profile, source } of suggestions)
    if (label || name) offers.push({ label, why, name, file, collect, important, profile, source });

  const formReady = form?.length ? import("./form.js").then(tools => {
    if (!dialog.open) return;
    const fields = tools.validateForm(form).flatMap(group => group.fields);
    for (const offer of offers) {
      const field = fields.find(field => field.name === offer.name && field.file);
      if (!field) continue;
      offer.field = field;
      offer.label ||= field.label;
      offer.why ||= field.why;
      offer.important ??= field.important;
    }
    details = tools.mountForm($("#form"), form, {
      known: Object.fromEntries(Object.entries({ app }).filter(([, value]) => value)),
      changed() {
        prepared = undefined;
        renderOffers();
      },
      chooseFile(field) {
        const input = document.createElement("input");
        input.type = "file";
        input.accept = field.file.join();
        input.onchange = () => {
          const before = files.length;
          attach([...input.files]);
          for (const item of files.slice(before)) {
            item.field = field.name;
            item.source = field.name;
          }
          details.attach(field.name, answered(field.name));
          render();
        };
        input.click();
      },
    });
    details.fits = tools.fitsField;
    for (const field of details.offers())
      offers.push({ label: field.label, why: field.why, quote: field.value, important: true, field, answer: field.value });
    for (const offer of offers) if (offer.field?.file) details.attach(offer.field.name, answered(offer.field.name));
    renderOffers();
  }).catch(() => { status.textContent = "Couldn’t load the extra questions. You can still send feedback."; })
    : undefined;

  const relevant = offer => !offer.field || details.shown().some(field => field.name === offer.field.name);
  const usable = () => offers.filter(offer => (offer.answer || offer.file || offer.collect) && relevant(offer));

  async function include(offer) {
    if (offer.state === "in" || offer.pending) return;
    if (offer.answer) details.set(offer.field.name, offer.answer);
    else {
      offer.pending = true;
      const item = offer.file ? { file: offer.file, profile: offer.profile, source: offer.source }
        : await gather(offer.collect);
      offer.pending = false;
      if (!item) return;
      if (files.length >= 16) {
        status.textContent = "Remove a file to make room for this one.";
        return;
      }
      item.suggestion = offer;
      if (offer.field) item.source = item.field = offer.field.name;
      files.push(item);
      place(item);
    }
    offer.state = "in";
    render();
  }
  function exclude(offer) {
    if (offer.state === "in") {
      const item = files.find(item => item.suggestion === offer);
      if (item) detach(item);
      if (offer.answer) details.set(offer.field.name, "");
    }
    offer.state = "out";
    render();
  }
  function renderOffers() {
    const open = usable().filter(offer => !offer.state);
    const section = $("#suggestions");
    section.hidden = !open.length;
    section.querySelector("strong").textContent = "Suggested · " + open.length;
    $("#include-all").hidden = open.length < 2;
    $("#offers").replaceChildren(...open.map(offer => {
      const row = document.createElement("div");
      row.className = "suggestion";
      const text = document.createElement("div");
      const name = document.createElement("bdi");
      name.dir = "auto";
      name.textContent = offer.label;
      text.append(name);
      if (offer.quote) {
        const quote = document.createElement("bdi");
        quote.className = "quote";
        quote.dir = "auto";
        quote.textContent = offer.quote;
        const line = document.createElement("small");
        line.append(quote);
        text.append(line);
      }
      if (offer.why) {
        const why = document.createElement("small");
        why.textContent = offer.why;
        text.append(why);
      }
      const settle = run => async () => {
        await run(offer);
        ($("#offers button") ?? $("#add-tool")).focus();
      };
      row.append(text, action("Include " + offer.label, "＋", settle(include)),
        action("Leave out " + offer.label, "×", settle(exclude)));
      return row;
    }));
    // A dismissed suggestion stays within reach in the Add menu.
    for (const button of $("#extra").querySelectorAll(".offer")) button.remove();
    for (const offer of usable().filter(offer => offer.state === "out")) {
      const button = action(offer.label, "+ " + offer.label, () => include(offer));
      button.classList.add("offer");
      $("#extra").append(button);
    }
  }
  $("#include-all").onclick = async () => {
    const open = usable().filter(offer => !offer.state);
    for (const offer of open) await include(offer);
    $("#add-tool").focus();
  };

  function importantChoices() {
    const choices = usable().filter(offer => offer.important && !offer.state);
    const values = details?.values() ?? {};
    const unanswered = (details?.shown() ?? []).filter(field => field.important &&
      !offers.some(offer => offer.field?.name === field.name) &&
      (field.file ? !attachments().some(({ file }) => details.fits(field, file.type)) : !values[field.name]));
    return [...choices, ...unanswered.map(field => ({ label: field.label, why: field.why, ask: field }))];
  }
  function showChoices(panel, choices, verb) {
    const proceed = [...panel.querySelectorAll("button")].at(-1);
    const relabel = () => {
      proceed.textContent = choices.every(({ state, ask }) => state && !ask) ? verb
        : verb + (choices.length === 1 ? " without it" : " as is");
    };
    const rows = choices.map(choice => {
      const row = document.createElement("div");
      row.className = "choice";
      row.setAttribute("role", "group");
      row.setAttribute("aria-label", choice.label);
      const name = document.createElement("bdi");
      name.textContent = choice.label;
      row.append(name);
      if (choice.why) {
        const why = document.createElement("small");
        why.textContent = choice.why;
        row.append(why);
      }
      const line = document.createElement("div");
      line.className = "line";
      if (choice.ask) {
        line.append(action("Add " + choice.label, "Add it", () => {
          panel.close();
          details.focus(choice.ask.name);
        }));
        line.firstChild.className = "";
      } else {
        const look = document.createElement("details");
        const summary = document.createElement("summary");
        summary.textContent = "See what would be sent";
        look.append(summary);
        look.ontoggle = async () => {
          if (!look.open || look.childElementCount > 1) return;
          let body;
          if (choice.answer) {
            body = document.createElement("pre");
            body.textContent = choice.answer;
          } else {
            // Show and send the same bytes.
            if (!choice.file) {
              const item = await gather(choice.collect);
              if (item) Object.assign(choice, item);
            }
            if (!choice.file) return;
            body = isText(choice.file.type) ? excerpt(choice.file) : document.createElement("small");
            if (body.tagName === "SMALL") body.textContent = choice.file.name + " · " + choice.file.size.toLocaleString() + " B";
          }
          look.append(body);
        };
        const yes = action("Include " + choice.label, "Include", async () => {
          await include(choice);
          problem.textContent = choice.state ? "" : "Couldn’t add this. You can still send without it.";
          mark();
        });
        const no = action("Leave out " + choice.label, "Leave out", () => {
          exclude(choice);
          mark();
        });
        const mark = () => {
          yes.setAttribute("aria-pressed", String(choice.state === "in"));
          no.setAttribute("aria-pressed", String(choice.state === "out"));
          relabel();
        };
        const problem = document.createElement("small");
        problem.setAttribute("role", "status");
        yes.className = no.className = "";
        mark();
        line.append(yes, no, problem);
        row.append(look);
      }
      row.append(line);
      return row;
    });
    panel.querySelector("p").after(...rows);
    relabel();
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
      editor.set([result.message]);
      for (const [name, value] of Object.entries(result.answers)) details.set(name, value);
      fillSubject(result.subject, result.subjectSource);
      files.splice(0, files.length, ...result.files);
      // Keep only reviewed files. Never offer the original again after a scrub.
      const settled = offers;
      offers = [];
      for (const { field } of settled) if (field?.file) details.attach(field.name, answered(field.name));
      includeApp = includeReporter = false;
      render();
      status.textContent =
        result.count +
        " matches replaced locally. Check the draft before sharing.";
    } else status.textContent = "Original draft kept.";
    editor.focus();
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
      result.answers = {};
      for (const [name, value] of Object.entries(details?.values() ?? {})) {
        const answer = await scrub({ message: value }, identifier.value);
        result.answers[name] = answer.message;
        result.count += answer.count;
      }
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
      for (const [name, value] of Object.entries(result.answers)) show(details.label(name), value);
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
      message: editor.text,
      subject: heading.value.trim() ? heading.value : undefined,
      subjectSource,
    };
  }
  async function draft() {
    if (prepared) return prepared;
    await formReady;
    const builder = new ReportBuilder({
      ...textFields(),
      message: editor.blocks(),
      app: includeApp ? app : undefined,
      component: includeApp ? component : undefined,
      reportingApp: includeReporter ? reportingApp : undefined,
      reportingAppVersion: includeReporter ? reportingAppVersion : undefined,
      files: attachments(),
    });
    builder.details = details?.values() ?? {};
    // Only the reviewed protocol fields leave the editor. Never include
    // local marker state or references to page nodes.
    for (const { comment, page } of annotations) builder.annotate({ comment, page });
    for (const { file, notes = [] } of files)
      for (const note of notes) builder.annotate({ ...note, file });
    prepared = await builder.prepare();
    return prepared;
  }
  const checkEvidence = async (sending = false) => {
    await formReady;
    const notices = [];
    const types = attachments().map(({ file }) => file.type);
    const comments = files.flatMap(item => item.notes || []);
    if (annotations.length || comments.length) types.push("application/json");
    const answers = Object.values(details?.values() ?? {});
    const message = [editor.text, ...answers, ...[...annotations, ...comments].map(entry => entry.comment)].join("\n");
    if (sending) {
      const url = new URL(delivery?.url || client.base, location.origin);
      const docsCollector = url.href === "http://127.0.0.1:57704/ufb/form";
      if (url.origin !== location.origin && !docsCollector)
        notices.push(...recipientNotices({
          recipient: url.origin, ...textFields(), message, files: types.length,
          metadata: includeApp || includeReporter || answers.length > 0,
        }));
      if (delivery?.audience === "public") notices.push("Anyone will be able to read this report.");
    }
    // Ordinary suggestions are easy to ignore. Important ones ask for a choice
    // once, and leaving them out never prevents sending.
    const open = importantChoices(types);
    if (open.length) notices.unshift(open.length === 1
      ? "Your call: this could help, but it won’t be included unless you say so."
      : "Your call: these could help, but they won’t be included unless you say so.");
    return confirmEvidence(message, types, root, [], sendChecks, [], notices,
      sending ? "Send anyway" : "Save anyway", panel => {
        if (open.length) showChoices(panel, open, sending ? "Send" : "Save");
      });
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
      const placed = new Set(editor.text ? editor.items.map(item => item.file) : []);
      submitted.textContent = [report.subject, report.text,
        ...report.files.filter(({ file }) => !placed.has(file)).map(({ file }) => file.name)]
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
    const hasDraft = heading.value || editor.text || attachments().length ||
      annotations.length || details?.edited || frozen;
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
  editor.set(opening.filter(block => typeof block === "string" || isMedia(block)));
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
