import { bindFileDrop, bindImagePaste, mountDraftFields, mountSubject } from "./draft-fields.js";
import { action, bindMenu, isMedia, mountMedia } from "./draft-media.js";
import { mountSuggestions } from "./suggestions.js";
import { recipientNotices } from "./send-checks.js";
import { Client, feedbackReference, missingEvidence, nextFeedbackNumber, ReportBuilder, validateReportMetadata, confirmEvidence } from "./client.js";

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
  // For our own standalone tools, such as the extension popup. Holds nodes and
  // handlers from the tool, and gets a "draft" object to steer the composer.
  tool,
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
  #where small{margin:0;font-size:12px}
  #where button{align-self:center}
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
  #actions button{width:100%;color:var(--ink);background:transparent}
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
  .sent #close{min-height:44px;min-width:120px;margin-bottom:6px}
  .sent>output{position:absolute;width:1px;height:1px;padding:0;overflow:hidden;clip-path:inset(50%)}
  #success-icon{display:none}
  .sent #success-icon{display:block;margin:auto;background:var(--tint);color:var(--brand);border-radius:50%;padding:11px}

  .composer.tool{width:100%;height:100%;max-width:none;max-height:none;border:0;border-radius:0;box-shadow:none;overscroll-behavior:none}
  .tool #message-box #message:last-child{min-height:120px}
  .tool.sent[open]{display:flex;align-items:center;justify-content:center}
  .tool.sent #success-icon{margin:0}
  .tool>form,.tool>form>#scroll{flex:1}
  .tool #actions{width:280px;max-width:92vw}
  .tool #actions button{justify-content:start}
  .tool #actions label{display:flex;align-items:center;gap:8px;padding:7px 12px;font-size:14px;cursor:pointer}
  .tool #actions small{padding:2px 12px 8px;font-size:12px}
  .destination,.sharing{width:min(460px,96vw)}
  .destination .choice{padding:4px 0 12px}
  .destination label{display:block;margin-top:8px;font-size:14px;font-weight:600}
  .destination .line{margin-top:6px}
  .destination .line input{flex:1}
  .destination a{color:var(--brand);font-size:13px}
  .sharing p{margin:10px 0}
  .sharing .stage img{display:block;max-width:100%;max-height:46dvh;border-radius:9px;border:1px solid var(--edge)}
  .sharing .send{margin-left:auto}
  @media(max-width:520px){
    dialog{padding:16px;border-radius:16px}
    .composer>header,.composer>output:not(:empty),#proposal,form>footer{padding-inline:14px}
    #scroll{padding-inline:14px}
    #where,#notice{margin-inline:14px}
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
  <small>Preview whole, case-sensitive matches in the subject, note, filenames and text files. Applying clears page and reporting details and file sources. Text and JSON only, up to 4 MiB each.</small>
  </details></fieldset></div>
  <footer><button type="button" id="add-tool" class="plain">＋ Add</button>
  <button type="button" id="add-subject" class="plain">＋ Subject</button><div id="split">
  <button class="send" id="send">Send</button>
  <button type="button" id="edit" class="plain" hidden>Edit</button>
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
  let generation = 0,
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
  let includeApp = Boolean(app || component),
    includeReporter = Boolean(reportingApp);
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
    typeof block === "string" ? block : { file: block.file, profile: block.profile, source: block.source });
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
    const focused = root.activeElement?.id === "change-destination";
    for (const old of root.querySelectorAll("#where, #notice")) old.remove();
    const endpoint = new URL(delivery?.url || client.base, location.origin);
    const form = $("form");
    const nowhere = tool && !delivery;
    if (tool) {
      // Without a destination, saving is the main thing left to do.
      const save = nowhere && !checking;
      $("#send").hidden = save || Boolean(frozen);
      if (save) $("#send").before($("#export"));
      else actions.prepend($("#export"));
      $("#export").className = save ? "send" : "";
      $("#send").textContent = delivery?.email ? "Save email draft" : "Send";
    }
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
      address.textContent = delivery?.email ?? endpoint.origin + (endpoint.pathname === "/" ? "" : endpoint.pathname);
      if (nowhere) caption.textContent = missing;
      else if (audience) to.append(...(names.length ? ["· " + audience + " ", address] : [address, " · " + audience]));
      else {
        const unstated = document.createElement("small");
        unstated.textContent = "It hasn’t said who can read reports.";
        to.append(address, unstated);
      }
      row.append(to);
      if (tool) {
        const change = action(nowhere ? "Choose destination" : "Change destination",
          nowhere ? "Choose…" : "Change", () => tool.chooseDestination());
        change.id = "change-destination";
        row.append(change);
        if (focused) queueMicrotask(() => change.focus());
      } else row.append($("#add-subject"));
      form.insertBefore(row, $("#scroll"));
    }
    const warning = delivery?.notice || (delivery?.audience === "public" && "Anyone can read this report.");
    if (warning) {
      const notice = document.createElement("p");
      notice.id = "notice";
      notice.textContent = warning;
      form.insertBefore(notice, $("#scroll"));
    }
    if (tool) lockDraft();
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
  for (const { label, why, name, file, collect, important, profile, source } of suggestions)
    if (label || name) suggested.offer({ label, why, name, file, collect, important, profile, source });

  let formReady = form?.length ? suggested.ask(form, app ? { app } : {}).catch(() => {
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
      includeApp = includeReporter = false;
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
    if (tool) {
      $("#send").disabled ||= !delivery;
      const change = $("#change-destination");
      if (change) change.disabled = $("fieldset").disabled;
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
    const builder = new ReportBuilder({
      ...textFields(),
      message: editor.blocks(),
      app: includeApp ? app : undefined,
      component: includeApp ? component : undefined,
      reportingApp: includeReporter ? reportingApp : undefined,
      reportingAppVersion: includeReporter ? reportingAppVersion : undefined,
      files: media.items,
    });
    builder.details = suggested.details?.values() ?? {};
    // Only the reviewed protocol fields leave the editor. Never include
    // local marker state or references to page nodes.
    for (const { comment, page } of annotations) builder.annotate({ comment, page });
    for (const { file, notes = [] } of files)
      for (const note of notes) builder.annotate({ ...note, file });
    prepared = await builder.prepare();
    return prepared;
  }
  let siteChecks = [];
  const checkEvidence = async (sending = false) => {
    await formReady;
    const notices = [];
    const types = media.items.map(({ file }) => file.type);
    const comments = files.flatMap(item => item.notes || []);
    if (annotations.length || comments.length) types.push("application/json");
    const answers = Object.values(suggested.details?.values() ?? {});
    const message = [editor.text, ...answers, ...[...annotations, ...comments].map(entry => entry.comment)].join("\n");
    if (sending) {
      const url = new URL(delivery?.url || client.base, location.origin);
      const docsCollector = url.href === "http://127.0.0.1:57704/ufb/form";
      if (url.origin !== location.origin && !docsCollector)
        notices.push(...recipientNotices({
          recipient: delivery?.email ?? url.origin, ...textFields(), message,
          // A standalone draft always shows where it goes and what it holds.
          files: standalone ? 0 : types.length,
          metadata: !standalone && (includeApp || includeReporter || answers.length > 0),
        }));
      if (delivery?.audience === "public") notices.push("Anyone will be able to read this report.");
    }
    // Ordinary suggestions are easy to ignore. Important ones ask for a choice
    // once, and leaving them out never prevents sending.
    const open = suggested.choices(
      missingEvidence(message, types).includes("a screenshot") ? "screenshot" : undefined);
    if (open.length) notices.unshift(open.length === 1
      ? "Your call: this could help, but it won’t be included unless you say so."
      : "Your call: these could help, but they won’t be included unless you say so.");
    return confirmEvidence(message, types, root, [], sendChecks, siteChecks, notices,
      sending ? "Send anyway" : "Save anyway", panel => {
        if (open.length) suggested.showChoices(panel, open, sending ? "Send" : "Save");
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
        retry.hidden = $("#edit").hidden = false;
      }
      return;
    } finally {
      busy = false;
      lockDraft();
      retry.disabled = false;
      $("#close").disabled = false;
    }
    if (delivery?.handoff) {
      // The person still has to send it, so the draft stays open.
      reopen();
      status.textContent = delivery.handoff;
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
    const hasDraft = heading.value || editor.text || files.length ||
      annotations.length || suggested.details?.edited || frozen;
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
          files: files.length > 0 || Object.keys(suggested.details?.values() ?? {}).length > 0,
        };
      },
      get empty() {
        return !(heading.value || editor.text || files.length || suggested.given().length);
      },
      /**
       * Send somewhere else, and ask what that place wants to know. Pass no
       * delivery to say why there isn't one, or that a lookup is under way.
       */
      setDestination(next, { form, sendChecks = [], missing, checking } = {}) {
        delivery = next;
        siteChecks = sendChecks;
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
          files: files.map(({ file, profile, source, notes }) => ({ file, profile, source, notes })),
          answers: suggested.given(),
        };
      },
      restore({ subject, subjectSource, blocks, files: saved, answers = [] }) {
        if (frozen) reopen();
        generation++;
        const items = saved.map(item => ({ ...item }));
        suggested.clear();
        title.fill(subject || undefined, subjectSource);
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
