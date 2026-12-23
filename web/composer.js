import { bindFileDrop, bindImagePaste, mountDraftFields, mountSubject } from "./draft-fields.js";
import { action, bindMenu, isMedia, mountMedia } from "./draft-media.js";
import { askedBy, mountFrom } from "./from.js";
import { mountSuggestions } from "./suggestions.js";
import {
  confirmDraft, feedbackReference, missingEvidence, nextFeedbackNumber, prepareReport, recipientNotices,
  reportFilename, sendProblem, validateSubject,
} from "./draft.js";
import { plainText } from "./message.js";
import { packReport } from "./report.js";

export function openComposer({
  fields = {},
  standalone = false,
  delivery,
  extensionBridge,
  visualFeedback = false,
  exportOnly = false,
  collectors = [],
  suggestions = [],
  form,
  message = "",
  selectedText = "",
  subject,
  subjectSource,
  onSent,
  // For our own standalone tools, such as the extension popup. Holds nodes and
  // handlers from the tool, and gets a "draft" object to steer the composer.
  tool,
} = {}) {
  validateSubject(subject);
  if (!delivery && !tool) delivery = { url: "/feedback" };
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
  #where>#from{flex:1 0 100%;order:1;padding-bottom:0}
  form>#from{margin:0 20px;flex:none}
  #where span,#where .address{color:var(--muted);font-size:13px}
  #where small{margin:0;font-size:12px}
  #where button{align-self:center}
  #where>#add-subject{min-height:0;padding-block:4px}
  #where bdi{unicode-bidi:isolate}
  #where strong{font-weight:600}
  #where a{color:var(--brand);font-size:13px}
  .tool #where{display:block}
  .tool #target{padding-left:32px}
  #notice{margin:8px 20px;font-size:14px;border-left:3px solid #cc9142;padding-left:10px;flex:none}
  small{display:block;margin-top:6px;color:var(--muted);font-size:13px}
  fieldset{margin:0;border:none;padding:0;min-width:0}
  input,textarea,select{min-width:0;max-width:100%;font:inherit;color:inherit;background:var(--paper);border:1px solid var(--edge);border-radius:10px;padding:10px 12px;accent-color:var(--brand)}
  input::placeholder,textarea::placeholder{color:var(--muted);opacity:1}
  input[type=checkbox]{width:17px;height:17px;margin:0;flex:none}
  #annotations{border-top:1px solid var(--edge);padding-top:8px}
  #annotations ol{padding-left:24px}#annotations li{margin:.8em 0}
  #annotations p{white-space:pre-wrap;margin:0}#annotations small{margin:4px 0}

  #context{border-top:1px solid var(--edge)}
  #context{font-size:14px;padding:8px 0}
  #context label{cursor:pointer;display:flex;align-items:center;gap:9px;padding:4px 0}
  #context small{margin:0 0 0 auto;text-align:right;min-width:0;text-wrap:balance}
  #privacy{margin-top:8px}
  #privacy summary{padding:6px 0}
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
  #actions button{width:100%;justify-content:start;white-space:nowrap;color:var(--ink);background:transparent}
  #actions button:hover{background:var(--tint)}
  #results pre{white-space:pre-wrap;max-height:115px;overflow:auto;font-size:13px;margin:4px 0 10px;color:var(--muted)}
  .composer>output{display:block;color:var(--ink);font-size:14px;flex:none}
  .composer>output:not(:empty){padding-block:2px 12px}
  #proposal{overflow:auto;padding-bottom:16px}

  .evidence-warning{width:min(430px,94vw)}
  .evidence-warning>strong{font-size:19px;letter-spacing:-.4px}
  .evidence-warning p{margin:10px 0}
  .evidence-warning>button{margin-top:10px}
  .sent[open]{display:block;width:min(320px,94vw);text-align:center;padding:22px 16px 16px}
  .sent>header{display:block;margin:0;padding:0}
  .sent h2{margin:6px 0 0;font-size:20px;text-wrap:balance}
  .sent #details{font:inherit;letter-spacing:inherit;min-height:44px;min-width:44px;padding:0 5px;vertical-align:baseline;text-decoration:underline;text-underline-offset:3px}
  .sent #details:hover{background:var(--tint);color:var(--brand)}
  .sent #submitted{margin:14px 0;padding:12px;background:var(--soft);border-radius:10px;white-space:pre-wrap;text-align:start;font-size:14px;max-height:30dvh;overflow:auto}
  .sent #reference{overflow-wrap:anywhere;margin:16px 0 18px;color:var(--muted)}
  .sent #reference code{font:600 15px ui-monospace,monospace;user-select:all;color:var(--ink)}
  .sent #reference span{display:block;margin-top:8px;font:13px ui-monospace,monospace;user-select:all}
  .sent #reference a{color:var(--brand)}
  .sent #close{min-height:44px;min-width:120px;margin-bottom:6px}
  .sent>output{position:absolute;width:1px;height:1px;padding:0;overflow:hidden;clip-path:inset(50%)}
  #success-icon{display:none}
  .sent #success-icon{display:block;margin:auto;background:var(--tint);color:var(--brand);border-radius:50%;padding:11px}

  #security{min-height:0;padding:2px 6px;font-size:13px}
  .composer.tool{width:100%;height:100%;max-width:none;max-height:none;border:0;border-radius:0;box-shadow:none;overscroll-behavior:none}
  .tool #message-box #message:last-child{min-height:120px}
  .tool.sent[open]{display:flex;align-items:center;justify-content:center}
  .tool.sent #success-icon{margin:0}
  .tool>form,.tool>form>#scroll{flex:1}
  .tool #actions{width:280px;max-width:92vw}
  .tool #actions button{justify-content:start}
  .tool #actions label{display:flex;align-items:center;gap:8px;padding:7px 12px;font-size:14px;cursor:pointer}
  .tool #actions small{padding:2px 12px 8px;font-size:12px}
  .sharing{width:min(460px,96vw)}
  .sharing p{margin:10px 0}
  .sharing .stage img{display:block;max-width:100%;max-height:46dvh;border-radius:9px;border:1px solid var(--edge)}
  .sharing .send{margin-left:auto}
  @media(max-width:520px){
    dialog{padding:16px;border-radius:16px}
    .composer>header,.composer>output:not(:empty),#proposal,form>footer{padding-inline:14px}
    #scroll{padding-inline:14px}
    #where,#notice,form>#from{margin-inline:14px}
    input,textarea,select{font-size:16px}
    #context label{flex-wrap:wrap}
    #context small{flex-basis:100%;margin:-6px 0 0 26px;text-align:left}
    form>footer{gap:0}
    button{min-height:42px}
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
  <section id="suggestions" hidden></section>
  <details id="privacy" hidden><summary>Privacy controls</summary>
  <div class="line"><input id="identifier" maxlength="128" aria-label="Identifier to remove" placeholder="Identifier to remove" autocomplete="off" spellcheck="false">
  <button type="button" id="scrub">Preview scrub</button></div>
  <small>Preview whole, case-sensitive matches in the subject, note, filenames and text files. Applying clears app details. Text and JSON only, up to 4 MiB each.</small>
  </details></fieldset></div>
  <footer><button type="button" id="add-tool" class="plain">＋ Add</button>
  <button type="button" id="add-subject" class="plain">＋ Subject</button><div id="split">
  <button class="send" id="send">Send</button>
  <button type="button" id="edit" class="plain" hidden>Edit</button>
  <button type="button" id="retry" class="send" hidden>Retry delivery</button>
  <button type="button" class="send" id="more" aria-label="More actions" aria-expanded="false" aria-controls="actions">
    <svg aria-hidden="true" width="16" height="16" viewBox="0 0 16 16"><path d="m3 6 5 5 5-5" fill="none" stroke="currentColor" stroke-width="2"/></svg>
  </button>
  <div id="actions" hidden><button type="button" id="export">Save a copy</button>
  <button type="button" id="say-from">Say who this is from</button>
  <button type="button" id="mark-security" hidden>This is a security problem</button></div>
  </div></footer></form>
  <section hidden id="proposal"><h3 tabindex="-1">Preview changes</h3>
  <p>Applying drops app details. Edited files become plain text. Excerpts show the first match in each file.</p>
  <div id="results"></div>
  <div class="line"><button id="discard">Keep original</button><button id="apply" class="send">Apply changes</button></div></section>
  <output role="status"></output>
  </dialog>`;
  const $ = (s) => root.querySelector(s),
    dialog = $("dialog"),
    status = $("output");
  function attach(chosen) {
    const next = [...media.files.map(item => item.file), ...chosen];
    if (next.length > 16 || next.reduce((sum, file) => sum + file.size, 0) > 128 * 1024 ** 2) {
      status.textContent = "Choose up to 16 files totaling 128 MiB or less.";
      return [];
    }
    if (chosen.some(file => !file.size || !file.name.trim() || [...file.name].length > 128)) {
      status.textContent = "Choose nonempty files with names up to 128 characters.";
      return [];
    }
    const items = chosen.map(file => ({ file }));
    for (const item of items) media.add(item, items.length === 1);
    media.render();
    status.textContent = chosen.length === 1 ? "File attached." : chosen.length + " files attached.";
    return items;
  }
  function edited() {
    syncPrivacy();
    prepared = undefined;
    tool?.changed?.();
  }
  mountDraftFields($("#draft-fields"), { embed: true, onFiles: attach });
  let destination,
    generation = 0,
    proposal,
    frozen,
    prepared,
    busy = false;
  const media = mountMedia({
    surface: dialog,
    first: $("#message"),
    shelves: $("#items"),
    changed: edited,
    rendered() {
      syncPrivacy();
      prepared = undefined;
      renderContext();
      suggested.render();
    },
    async hold(edit, failure) {
      if (busy || frozen || proposal) return;
      generation++;
      busy = true;
      lockDraft();
      try {
        await edit();
      } catch {
        status.textContent = failure;
      } finally {
        busy = false;
        lockDraft();
      }
    },
    locked: () => $("fieldset").disabled,
    detached: item => suggested.detached(item),
    prepareField: field => bindImagePaste(field, () => dialog.open && !$("form").hidden &&
      root.querySelectorAll("dialog[open]").length === 1, attach),
  });
  const { editor, files } = media;
  bindFileDrop(root, {
    highlight: dialog,
    enabled: event => dialog.open && dialog.contains(event.target) && !outside(event) &&
      !$("form").hidden && !$("fieldset").disabled && root.querySelectorAll("dialog[open]").length === 1,
    onFiles: attach,
    onError: error => { status.textContent = error; },
  });
  const emailNotice = "They’ll see your email address, like any email.";
  const { via, from: name, ...about } = fields;
  const from = mountFrom(root, edited);
  from.value = name;
  $("form").insertBefore(from.element, $("#scroll"));
  $("#say-from").onclick = () => {
    showActions(false);
    from.open();
  };
  let includeApp = true, includeVia = true, mention = true;
  // The mark for a security problem, and the owner's destination to come back to.
  let secure, usual, markNext = false, panels = 0;
  const canMark = () => !exportOnly && Boolean(tool ? tool.markSecurity : delivery?.security);
  const heading = $("#subject");
  const title = mountSubject({
    field: heading,
    add: $("#add-subject"),
    changed: edited,
  });
  const menu = $("#tools");
  $("footer").insertBefore($("#annotate"), $("#add-subject"));
  bindMenu($("#add-tool"), menu, () => $("fieldset").disabled);
  title.fill(subject, subjectSource);
  function syncPrivacy() {
    $("#privacy").hidden = !(heading.value || editor.text || files.length || $("#identifier").value);
  }
  $("#identifier").oninput = syncPrivacy;
  const retry = $("#retry");
  const opening = (Array.isArray(message) ? message : [message]).map(block =>
    typeof block === "string" ? block : { file: block.file });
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
  } else if (!tool) showDestination();
  function showDestination({ missing, checking } = {}) {
    for (const old of root.querySelectorAll("#target, #notice, .security")) old.remove();
    const form = $("form");
    const nowhere = !delivery;
    $("#send").textContent = delivery?.email ? "Write email" : "Send";
    // Without a destination, saving is the main thing left to do.
    const save = nowhere && !checking;
    $("#send").hidden = save || Boolean(frozen);
    if (save) $("#send").before($("#export"));
    else actions.prepend($("#export"));
    $("#export").className = save ? "send" : "";
    $("#mark-security").hidden = standalone || Boolean(secure) || !canMark();
    const audience = { public: "Public", private: "Private" }[delivery?.audience];
    if (standalone) {
      const to = document.createElement("div");
      to.id = "target";
      const caption = document.createElement("span");
      caption.textContent = tool ? "" : "To ";
      to.append(caption);
      const named = Boolean(delivery?.name);
      if (named) {
        const strong = document.createElement("strong");
        const name = document.createElement("bdi");
        name.textContent = delivery.name;
        strong.append(name);
        to.append(strong, " ");
      }
      const address = document.createElement("bdi");
      address.dir = "ltr";
      if (named) address.className = "address";
      // “To” already shows an email address.
      address.textContent = tool && delivery?.email ? "" : recipient(true);
      if (nowhere) caption.textContent = missing ?? "";
      else if (audience) to.append(...(named ? ["· " + audience + " ", address] : [address, " · " + audience]));
      else {
        to.append(address);
        const unstated = document.createElement("small");
        unstated.textContent = delivery.email ? emailNotice : "It hasn’t said who can read reports.";
        to.append(unstated);
      }
      if (delivery?.privacy) {
        const policy = document.createElement("a");
        policy.textContent = "Privacy policy";
        policy.href = delivery.privacy;
        policy.target = "_blank";
        policy.rel = "noreferrer";
        to.append(" ", policy);
      }
      if (canMark() && !secure) {
        const mark = action("Security problem?", "Security problem?", () => markSecurity(true));
        mark.id = "security";
        mark.className = "plain";
        to.append(" ", mark);
      }
      let row = $("#where");
      if (!row) {
        row = document.createElement("div");
        row.id = "where";
        form.insertBefore(row, $("#scroll"));
        if (tool) {
          const field = document.createElement("div");
          row.append(field);
          destination = tool.mountDestination(field);
          destination.input.setAttribute("aria-describedby", "target");
        }
      }
      row.append(to);
      if (!tool) row.append($("#add-subject"));
    }
    if (standalone) $("#where").append(from.element);
    if (delivery?.email) from.learns("Your email address");
    else from.learns(delivery?.from, { reason: askedBy(delivery?.identity), surprising: Boolean(delivery?.from) });
    const warning = delivery?.notice || (delivery?.audience === "public" && "Anyone can read this report.") ||
      (delivery?.email && !standalone && emailNotice);
    if (warning) {
      const notice = document.createElement("p");
      notice.id = "notice";
      notice.textContent = warning;
      form.insertBefore(notice, $("#scroll"));
    }
    showSecurity();
    if (tool || dialog.open) lockDraft();
    renderContext();
  }
  async function showSecurity() {
    const current = ++panels;
    if (!secure) return;
    const { securityPanel } = await import("./security.js");
    if (current === panels) $("form").insertBefore(securityPanel(root, secure.route, {
      undo: () => markSecurity(false),
      message: () => [heading.value, editor.text].filter(Boolean).join("\n\n"),
    }), $("#scroll"));
  }
  /** Say that this is a security problem, or that it isn't. This changes only where the report would go. */
  async function markSecurity(on) {
    if (busy || frozen || proposal) return;
    prepared = undefined;
    showActions(false);
    if (tool) await tool.markSecurity(on);
    else if (on) {
      usual = delivery;
      const [{ securityContact }, { securityRoute }] = await Promise.all([import("./sink.js"), import("./security.js")]);
      const route = securityRoute({ contact: securityContact(usual.security), audience: usual.audience });
      secure = { route };
      delivery = route.kind === "email" ? { email: route.contact.email } : route.kind === "usual" ? usual : undefined;
      showDestination();
    } else {
      secure = undefined;
      delivery = usual;
      showDestination();
    }
    editor.focus();
  }
  $("#mark-security").onclick = () => markSecurity(true);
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
    const { app, version, ...others } = about;
    const target = [[app, version].filter(Boolean).join(" "), ...Object.values(others)].filter(Boolean).join(" / ");
    if (target) context("app-details", "Include app details", target,
      includeApp, checked => { includeApp = checked; });
    if (via && !delivery?.email) context("made-with", "Include reporting app", via,
      includeVia, checked => { includeVia = checked; });
    // The person sees everything in their email, including our one line.
    if (delivery?.email) context("mention", "Mention UFB", "One last line with a link",
      mention, checked => { mention = checked; });
    section.hidden = !section.childElementCount;
  }

  const add = (item) => {
    if (dialog.open && !busy && !frozen && !proposal) {
      const added = { ...item };
      media.add(added);
      media.render();
    }
  };
  // Late collector results must never change the draft after a review boundary.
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
      return { file: item.file, data: item.data };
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
  const suggested = mountSuggestions({
    section: $("#suggestions"),
    form: $("#form"),
    menu: $("#extra"),
    trigger: $("#add-tool"),
    media,
    gather,
    attach,
    changed: edited,
    report(text) { status.textContent = text; },
  });
  if (selectedText.length <= 16384 && selectedText.trim()) suggested.offer({
    label: "Selected text", quote: selectedText,
    file: new File([selectedText], "selection.txt", { type: "text/plain" }),
  });
  for (const { label, why, name, file, data, collect, important } of suggestions)
    if (label || name) suggested.offer({ label, why, name, file, data, collect, important });

  let formReady = form?.length ? suggested.ask(form, about).catch(() => {
    status.textContent = "Couldn’t load the extra questions. You can still send feedback.";
  }) : undefined;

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
      for (const [name, value] of Object.entries(result.answers)) suggested.details.set(name, value);
      title.fill(result.subject, result.subjectSource);
      includeApp = includeVia = false;
      // Keep only reviewed files. Never offer the original again after a scrub.
      media.set([result.message], result.files);
      suggested.clear();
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
        { ...textFields(), files: media.items },
        identifier.value,
      );
      result.answers = {};
      for (const [name, value] of Object.entries(suggested.details?.values() ?? {})) {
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
      for (const [name, value] of Object.entries(result.answers)) show(suggested.details.label(name), value);
      result.files.forEach(({ file }, i) => {
        const change = result.changes[i];
        show(
          [
            file.name,
            file.size + " B",
            file.type,
            change.nameCount + " in name",
            change.bodyCount + " in contents",
            change.typeChanged && "becomes plain text",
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
    $("#send").disabled ||= !delivery;
    from.disabled = $("#say-from").disabled = $("fieldset").disabled;
    for (const mark of root.querySelectorAll("#security, #mark-security")) mark.disabled = $("fieldset").disabled;
    if (tool) {
      if (destination) destination.input.disabled = $("fieldset").disabled;
    }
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
  if (tool?.capture) {
    $("#capture").textContent = tool.captureLabel;
    $("#capture").hidden = false;
    $("#record").hidden = true;
  }
  $("#capture").onclick = async () => {
    const pending = generation;
    if (tool?.capture) {
      try {
        // A screenshot that is already on offer beats taking a second one.
        if (await suggested.take("screenshot")) return;
        const item = await tool.capture();
        if (pending === generation) add(item);
      } catch {
        status.textContent = "Couldn’t capture this tab. Attach a screenshot instead.";
      }
      return;
    }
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
      subjectSource: title.source,
    };
  }
  async function draft() {
    if (prepared) return prepared;
    await formReady;
    prepared = await prepareReport({
      message: editor.blocks(),
      fields: {
        subject: textFields().subject,
        from: from.value,
        ...(includeApp && about),
        ...(includeVia && { via }),
        ...suggested.details?.values(),
        ...(secure && { security: "yes" }),
      },
      items: media.items,
      // Leave out the editor's own markers and references to page nodes.
      annotations: annotations.map(({ comment, page }) => ({ comment, page })),
    });
    return prepared;
  }
  /** Who gets the report, as a site or a mailbox. */
  function recipient(full = false) {
    if (!delivery) return "";
    if (delivery.email) return delivery.email;
    const { origin, pathname } = new URL(delivery.url, location.origin);
    return full && pathname !== "/" ? origin + pathname : origin;
  }
  const checkEvidence = async (sending = false) => {
    await formReady;
    const notices = [];
    const types = media.items.map(({ file }) => file.type);
    const comments = files.flatMap(item => item.notes || []);
    if (annotations.length || comments.length) types.push("application/json");
    const answers = Object.values(suggested.details?.values() ?? {});
    const message = [editor.text, ...answers, ...[...annotations, ...comments].map(entry => entry.comment)].join("\n");
    if (sending) {
      if (![location.origin, "http://127.0.0.1:57704"].includes(recipient()))
        notices.push(...recipientNotices({
          recipient: recipient(), ...textFields(), message,
          // A standalone draft always shows where it goes and what it holds.
          files: standalone ? 0 : types.length,
          metadata: !standalone && (includeApp && Object.keys(about).length > 0 || includeVia && Boolean(via) || answers.length > 0),
        }));
      const size = files.reduce((sum, { file }) => sum + file.size, 0);
      if (delivery.email && size > 14e6)
        notices.push("These files may be too large to email. Many mail services stop at about 20 MB.");
      if (delivery.audience === "public") notices.push("Anyone will be able to read this report.");
    }
    // Ordinary suggestions are easy to ignore. Important ones ask for a choice
    // once, and leaving them out never prevents sending.
    const open = suggested.choices(
      missingEvidence(message, types).includes("a screenshot") ? "screenshot" : undefined);
    if (open.length) notices.unshift(open.length === 1
      ? "Your call: this could help, but it won’t be included unless you say so."
      : "Your call: these could help, but they won’t be included unless you say so.");
    const offerPrivate = sending && delivery.audience === "public" && canMark() && !secure &&
      (await import("./security.js")).offerPrivate;
    const verb = !sending ? "Save" : delivery.email ? "Write email" : "Send";
    return confirmDraft({
      message, types, root, notices, proceed: verb + " anyway",
      customize(panel) {
        if (open.length) suggested.showChoices(panel, open, verb);
        if (offerPrivate) offerPrivate(root, panel, () => { markNext = true; });
      },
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
      link.href = URL.createObjectURL(await packReport(report));
      link.download = reportFilename(report);
      link.click();
      setTimeout(() => URL.revokeObjectURL(link.href), 30000);
      tool?.exported?.(report);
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
    tool?.header?.remove();
    done.hidden = true;
    done.textContent = "Done";
    done.className = "send";
    const details = document.createElement("button");
    details.id = "details";
    details.textContent = "#" + nextFeedbackNumber(tool?.counter?.());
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
      const received = typeof receipt?.ref === "string" && receipt.ref.trim() && receipt.ref.length <= 128;
      const id = received ? receipt.ref : report.fields.id;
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
      if (receipt?.page) {
        const link = document.createElement("a");
        link.textContent = "Track this";
        link.href = receipt.page;
        link.target = "_blank";
        link.rel = "noopener noreferrer";
        reference.append(" · ", link);
      }
      const submitted = document.createElement("div");
      submitted.id = "submitted";
      submitted.dir = "auto";
      const text = plainText(report.message, [...report.files.keys()]);
      submitted.textContent = [report.fields.subject, text,
        ...[...report.files.keys()].map(path => path.split("/").at(-1)).filter(name => !text.includes(`[${name}]`))]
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
    let receipt, handedOver;
    try {
      if (!frozen && from.problem) {
        status.textContent = from.problem;
        return;
      }
      if (!frozen && !(await checkEvidence(true))) return;
      frozen ??= await draft();
      if (delivery.email) {
        const { openEmail } = await import("./mail.js");
        handedOver = await openEmail({ to: delivery.email, report: frozen, mention });
        tool?.emailed?.(frozen, delivery.email);
      } else {
        status.textContent = "Sending feedback…";
        if (delivery.send) receipt = await delivery.send(frozen);
        else {
          const { sendReport } = await import("./sink.js");
          receipt = await sendReport({ send: { ...delivery, url: new URL(delivery.url, location.origin).href } }, frozen, {
            transport: delivery.transport,
            stored({ missing }) {
              if (missing.length) status.textContent = "Message sent. Sending files…";
            },
          });
        }
      }
    } catch (err) {
      status.textContent = sendProblem(err);
      if (frozen) {
        $("#send").hidden = true;
        retry.hidden = $("#edit").hidden = false;
      }
      return;
    } finally {
      busy = false;
      lockDraft();
      retry.disabled = false;
      $("#close").disabled = false;
      if (markNext) markSecurity(true);
      markNext = false;
    }
    if (handedOver) {
      // The person still has to send it, so the draft stays open.
      reopen();
      status.textContent = handedOver;
      return;
    }
    generation++;
    media.clear();
    $("form").hidden = retry.hidden = true;

    if (dialog.open) confirmDelivery(receipt, frozen);
    onSent?.(receipt);
  }
  // Editing makes a new report. The unsent one keeps its ID only for a retry.
  function reopen() {
    frozen = prepared = undefined;
    retry.hidden = $("#edit").hidden = true;
    $("#send").hidden = false;
    lockDraft();
  }
  retry.onclick = send;
  $("#edit").onclick = () => {
    if (busy) return;
    reopen();
    status.textContent = "";
    editor.focus();
  };
  $("form").onsubmit = (e) => {
    e.preventDefault();
    send();
  };
  function dismiss() {
    if (busy || !dialog.open) return;
    if (proposal) return finishPreview(false);
    const hasDraft = heading.value || editor.text || files.length || from.value ||
      annotations.length || suggested.details?.edited || frozen;
    if (!hasDraft || dialog.classList.contains("sent")) return dialog.close();

    const warning = document.createElement("dialog");
    warning.setAttribute("aria-labelledby", "discard-title");
    warning.setAttribute("aria-describedby", "discard-details");
    warning.innerHTML = `
      <h2 id="discard-title">Discard feedback?</h2>
      <p id="discard-details">Closing will discard this draft. To keep a copy, return to the draft and choose Save a copy.</p>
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
    media.clear();
    host.remove();
  };
  document.body.append(host);
  if (tool) {
    dialog.classList.add("tool");
    if (tool.header) {
      $("#close").before(tool.header);
      $("#close").hidden = true;
    }
    if (tool.menu) actions.append(...tool.menu.childNodes);
    let asked;
    tool.draft = {
      root,
      status(text) { status.textContent = text; },
      focus: () => editor.focus(),
      suggest: added => suggested.offer(...added),
      get contents() {
        return {
          text: Boolean(editor.text.trim() || heading.value.trim()),
          files: files.length > 0,
        };
      },
      get empty() {
        return !(heading.value || editor.text || files.length || from.value || suggested.given().length);
      },
      /**
       * Send somewhere else, and ask what that place wants to know. Pass no
       * delivery to say why there isn't one, or that a lookup is under way.
       * Pass text to replace what “To” says. Leave it out while someone types.
       * Pass security, with the route once it is known, while the report is about
       * a security problem.
       */
      setDestination(next, { form, missing, checking, text, security } = {}) {
        delivery = next;
        if (Boolean(secure) !== Boolean(security)) prepared = undefined;
        secure = security;
        if (text !== undefined) destination.set(text);
        showDestination({ missing, checking });
        if (form === asked) return;
        asked = form;
        prepared = undefined;
        formReady = suggested.ask(form).catch(() => {
          status.textContent = "Couldn’t load the site’s questions. You can still send feedback.";
        });
      },
      /** The draft as plain data. A number in blocks is a position in files. */
      snapshot() {
        return {
          subject: heading.value, subjectSource: title.source,
          blocks: editor.blocks().map(block => typeof block === "string" ? block
            : files.findIndex(item => item.file === block.file)),
          files: files.map(({ file, field, data, notes }) => ({ file, field, data, notes })),
          answers: suggested.given(),
          from: from.value,
          security: Boolean(secure),
        };
      },
      restore({ subject, subjectSource, from: name, blocks, files: saved, answers = [] }) {
        if (frozen) reopen();
        generation++;
        const items = saved.map(item => ({ ...item }));
        suggested.clear();
        title.fill(subject || undefined, subjectSource);
        from.value = name;
        media.set(blocks.map(block => typeof block === "string" ? block : items[block]), items);
        asked = undefined;
        formReady = suggested.ask(undefined, {}, answers);
      },
    };
    showDestination({ missing: "", checking: true });
  }
  media.set(opening.filter(block => typeof block === "string" || isMedia(block)),
    opening.filter(block => typeof block !== "string"));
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
          add({ file });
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
