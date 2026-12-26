import { bindFileDrop, bindImagePaste, mountDraftFields, mountSubject } from "./draft-fields.js";
import { destinationDetails } from "./destination-details.js";
import { action, isMedia, mountMedia } from "./draft-media.js";
import { autosave, claimDraft, openDrafts } from "./drafts.js";
import { mountFrom } from "./from.js";
import { icon } from "./icons.js";
import { askToSend, matchScreenshot, rememberedPlace, sendQuestions, settle } from "./send-check.js";
import { mountSignature } from "./signature.js";
import { mountSuggestions } from "./suggestions.js";
import {
  feedbackReference, nextFeedbackNumber, prepareReport, reportFilename, sendProblem, validateSubject,
} from "./draft.js";
import { plainText } from "./message.js";
import { randomID } from "./id.js";
import { packReport } from "./report.js";

const dark = `color-scheme:dark;--ink:#f0f1f3;--muted:#a9b0b9;--paper:#1f2226;--soft:#2a2e33;--edge:#3b4047;
    --brand:var(--ufb-accent,#f0f1f3);--on-brand:var(--ufb-on-accent,#1b1d21);--tint:#343940`;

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
  // Lets shake.js see that a draft is open.
  host.toggleAttribute("data-ufb-composer", true);
  const root = host.attachShadow({ mode: "open" });
  // Keys typed here are not the page's shortcuts. The page only sees this host, not the field inside it.
  if (!tool) for (const type of ["keydown", "keypress", "keyup"]) host.addEventListener(type, event => event.stopPropagation());
  // A page that is always dark or always light keeps its form that way. Any other follows the system.
  const scheme = getComputedStyle(document.body).colorScheme.replace("only", "").trim();
  if (scheme === "dark" || scheme === "light") host.dataset.scheme = scheme;
  root.innerHTML = `<style>
  :host{all:initial}
  *{box-sizing:border-box}
  dialog{
    --ink:#1b2430;--muted:#5b6673;--paper:white;--soft:#f5f6f7;--edge:#e2e5e8;--brand:var(--ufb-accent,#162335);--on-brand:var(--ufb-on-accent,#fff);--tint:#eceef1;--labels:64px;
    color-scheme:light;font-size:14px;line-height:1.45;font-family:var(--ufb-font,system-ui,sans-serif);color:var(--ink);background:var(--paper);
    width:min(620px,96vw);max-width:96vw;max-height:94dvh;border:1px solid var(--edge);
    border-radius:16px;padding:20px;box-shadow:0 24px 60px #0003,0 2px 8px #0001;overflow-wrap:anywhere;overscroll-behavior:contain
  }
  dialog::backdrop{background:#10151b59}
  @media(prefers-reduced-motion:no-preference){
    dialog:not(.tool){transition:width .2s}
    dialog:not(.tool)[open]{animation:arrive .18s cubic-bezier(.2,.8,.3,1)}
    dialog:not(.tool)[open]::backdrop{animation:dim .18s}
    .tool-menu:popover-open,#actions{animation:dim .1s}
    .sent #success-icon path{stroke-dasharray:24;animation:draw .35s .1s ease-out backwards}
  }
  @keyframes arrive{from{opacity:0;transform:translateY(8px) scale(.985)}}
  @keyframes dim{from{opacity:0}}
  @keyframes draw{from{stroke-dashoffset:24}}
  .composer{padding:0;overflow:hidden}
  .composer[open]{display:flex;flex-direction:column}
  .composer.wide{width:min(800px,96vw)}
  .composer>header,#proposal{padding-inline:20px}
  dialog[data-file-drag]::after{content:"Drop to attach";position:absolute;inset:8px;display:grid;place-items:center;z-index:9;pointer-events:none;
    font-size:16px;font-weight:600;border:2px dashed var(--brand);border-radius:10px;background:color-mix(in srgb,var(--paper) 88%,transparent)}
  @media(prefers-color-scheme:dark){:host(:not([data-scheme=light])) dialog{${dark}}}
  :host([data-scheme=dark]) dialog{${dark}}
  [hidden]{display:none!important}
  :focus-visible{outline:2px solid var(--brand);outline-offset:2px}
  h2{margin:0;font-size:18px;line-height:1.25;letter-spacing:-.2px}
  h3{margin:0;font-size:16px}
  button,summary{font-weight:500;font-size:14px;font-family:inherit;cursor:pointer;color:var(--ink)}
  button{display:inline-flex;align-items:center;justify-content:center;gap:7px;padding:7px 12px;background:var(--tint);border:0;border-radius:8px;min-height:36px;transition:background-color .12s}
  button:hover:not(:disabled){background:var(--edge)}
  button:disabled{opacity:.5;cursor:default}
  .plain{background:none;color:var(--muted);padding-inline:8px}
  .plain:hover:not(:disabled){background:var(--tint);color:var(--ink)}
  .send,[aria-pressed=true]{background:var(--brand);color:var(--on-brand)}
  .send:hover:not(:disabled),[aria-pressed=true]:hover:not(:disabled){background:color-mix(in srgb,var(--brand) 86%,var(--paper))}
  .send{min-width:84px;padding-inline:16px;font-weight:600}
  .send:disabled{opacity:1;background:var(--tint);color:var(--muted)}
  .line,header,footer{display:flex;align-items:center;gap:8px;flex-wrap:wrap}
  header,footer{justify-content:space-between}
  .end{justify-content:flex-end}
  .line{margin-top:12px}
  .composer>header{gap:2px;padding-block:10px 2px;padding-right:12px;flex:none}
  .composer:not(.sent)>header h2{margin-right:auto;font-size:15px;letter-spacing:0;font-weight:600}
  form{display:flex;flex-direction:column;min-height:0;margin:0}
  #head{flex:none;margin:0 20px}
  #scroll{overflow:auto;overscroll-behavior:contain;min-height:0;padding:0 20px 8px;scrollbar-width:thin}
  #draft-fields{cursor:text}
  #message-box #message:last-child{min-height:112px}
  #where{display:flex;align-items:center;gap:8px;min-height:41px;border-bottom:1px solid var(--edge)}
  #where>div:first-child{flex:1;min-width:0}
  #where>.fixed{display:flex;align-items:center}
  #where>.fixed>span{flex:none;width:var(--labels);color:var(--muted)}
  #where>.fixed>strong{font-weight:500;min-width:0;padding:4px 12px;border-radius:15px;background:var(--tint)}
  #target{flex:none;margin-right:-8px}
  bdi{unicode-bidi:isolate}
  #notice{margin:10px 20px 2px;padding:8px 12px;font-size:13px;border-radius:10px;background:light-dark(#fff4e0,#3a2f20);flex:none}
  small{display:block;margin-top:6px;color:var(--muted);font-size:13px}
  fieldset{margin:0;border:none;padding:0;min-width:0}
  input,textarea,select{min-width:0;max-width:100%;font:inherit;color:inherit;background:var(--paper);border:1px solid var(--edge);border-radius:8px;padding:8px 10px;accent-color:var(--brand)}
  input::placeholder,textarea::placeholder{color:var(--muted);opacity:.85}
  input[type=checkbox]{width:16px;height:16px;margin:0;flex:none}
  #annotations{border-top:1px solid var(--edge);padding-top:8px}
  #annotations ol{padding-left:24px}#annotations li{margin:.8em 0}
  #annotations p{white-space:pre-wrap;margin:0}#annotations small{margin:4px 0}

  #context{border-top:1px solid var(--edge);font-size:13px;padding:7px 0}
  #context label{cursor:pointer;display:flex;align-items:start;gap:8px;padding:3px 0}
  #context input{margin-top:1px}
  #context span{flex:none}
  #context small{margin:0;min-width:0;font-size:inherit;overflow-wrap:anywhere}
  #privacy summary{padding:6px 0;font-size:13px;color:var(--muted);font-weight:400}
  #privacy .line{margin-top:4px}
  #privacy #context{border:0;padding:0 0 4px}
  #context dl{display:grid;grid-template-columns:auto 1fr;gap:2px 12px;margin:0;padding:2px 0 6px 24px;color:var(--muted)}
  #context dt::first-letter{text-transform:uppercase}
  #context dd{margin:0;min-width:0;overflow-wrap:anywhere}
  #identifier{flex:1 1 155px}

  .composer>footer{border-top:1px solid var(--edge);padding:9px 20px 12px 12px;gap:4px;justify-content:flex-start;flex-wrap:nowrap;flex:none}
  form[hidden]~footer>:not(#word),form[hidden]~footer #reason,form[hidden]~footer:has(output:is(:empty,.quiet)){display:none}
  #toolbar{display:flex;align-items:center;gap:2px;margin-right:auto}
  #split{display:flex;position:relative;flex:none}
  #split>.send:not(#more){border-radius:8px 0 0 8px}
  #split:has(>#more[hidden])>.send{border-radius:8px}
  #split>#more{min-width:36px;padding:0;border-radius:0 8px 8px 0;position:relative}
  #split>#more::before{content:"";position:absolute;left:0;top:9px;bottom:9px;border-left:1px solid;opacity:.35}
  #split:has(>.send:disabled:not(#more,[hidden]))>#more:not(:hover){background:var(--tint);color:var(--muted)}
  #actions{position:absolute;bottom:calc(100% + 6px);right:0;min-width:190px;padding:5px;z-index:3;
    background:var(--paper);border:1px solid var(--edge);border-radius:12px;box-shadow:0 8px 28px #0003}
  #actions button{width:100%;min-height:34px;padding:6px 10px;border-radius:7px;font-weight:400;justify-content:start;white-space:nowrap;color:var(--ink);background:transparent}
  #actions button:hover:enabled{background:var(--tint)}
  #results pre{white-space:pre-wrap;max-height:115px;overflow:auto;font-size:13px;margin:4px 0 10px;color:var(--muted)}
  /* What went wrong sits beside the button that fixes it. The row keeps its height, so the button stays put. */
  #word{flex:1;min-width:0;display:flex;flex-direction:column;align-items:end;padding:0 8px;font-size:13px;line-height:18px;color:var(--muted);text-wrap:pretty;overflow-wrap:anywhere}
  #word:not(:has(#reason:not([hidden]),output:not(:empty,.quiet))){flex:none;padding:0}
  #reason,output{display:block;margin:0}
  output.problem:not(:empty){position:relative;padding-left:23px;color:var(--ink)}
  output.problem:not(:empty)::before{content:"!";position:absolute;left:0;top:1px;display:grid;place-items:center;width:16px;height:16px;border-radius:50%;
    font:700 11px/1 system-ui;color:#fff;background:#c62f38}
  /* The tools are off after a failed send, so the reason gets their room. */
  footer:has(#edit:not([hidden]))>#toolbar{display:none}
  footer:has(#reason:not([hidden]),output:not(:empty,.quiet))>#toolbar>.ask{display:none}
  footer:has(#reason:not([hidden]),output:not(:empty,.quiet))>#toolbar>#extra>.ask{display:flex}
  .composer>footer:has(#edit:not([hidden])){justify-content:flex-end}
  output.quiet,.sent output{position:absolute;width:1px;height:1px;padding:0!important;overflow:hidden;clip-path:inset(50%)}
  #proposal{overflow:auto;padding-bottom:16px}

  .confirm{width:min(400px,94vw)}
  .confirm p{margin:8px 0 0;color:var(--muted)}
  .confirm .line{margin-top:18px;flex-direction:row}
  .confirm .discard{color:light-dark(#b52027,#ff9898)}
  .sent[open]{display:block;width:min(320px,94vw);text-align:center;padding:24px 16px}
  .sent>header{display:block;margin:0;padding:0}
  .composer.sent>footer,.sent #word{display:contents}
  .sent h2{margin:10px 0 0;font-size:18px;text-wrap:balance}
  .sent #details{font:inherit;letter-spacing:inherit;min-height:0;padding:0 4px;border-radius:5px;background:none;color:inherit;vertical-align:baseline;text-decoration:underline;text-decoration-thickness:1px;text-underline-offset:4px}
  .sent #details:hover{background:var(--tint)}
  .sent #submitted{margin:16px 0;padding:12px;background:var(--soft);border-radius:10px;white-space:pre-wrap;text-align:start;max-height:30dvh;overflow:auto}
  .sent #reference{overflow-wrap:anywhere;margin:16px 0 18px;color:var(--muted)}
  .sent #reference code{font:600 14px ui-monospace,monospace;user-select:all;color:var(--ink)}
  .sent #reference span{display:block;margin-top:8px;font:12px ui-monospace,monospace;user-select:all}
  .sent #reference a{color:var(--brand)}
  .sent #delete-draft{display:none}
  .sent #close{min-height:40px;min-width:120px}
  #success-icon{display:none}
  .sent #success-icon{display:block;margin:auto;background:light-dark(#e3f3e8,#24402e);color:light-dark(#1f7a3d,#8fd6a4);border-radius:50%;padding:11px}

  .composer.tool{width:100%;height:100%;max-width:none;max-height:none;border:0;border-radius:0;box-shadow:none;overscroll-behavior:none}
  .tool.sent[open]{display:flex;align-items:center;justify-content:center;gap:12px}
  .tool.sent :is(#success-icon,h2){margin:0}
  .tool>form,.tool>form>#scroll{flex:1}
  .tool #scroll{display:flex;flex-direction:column}
  .tool #scroll>fieldset{flex:1 0 auto;display:flex;flex-direction:column}
  .tool #draft-fields{flex:1 0 auto}
  .sharing{width:min(460px,96vw)}
  .sharing p{margin:10px 0}
  .sharing .stage img{display:block;max-width:100%;max-height:46dvh;border-radius:9px;border:1px solid var(--edge)}
  .sharing .send{margin-left:auto}
  @media(max-width:520px){
    dialog{padding:16px}
    .composer>header,#proposal{padding-inline:16px}
    .composer>header{padding-right:8px}
    #scroll{padding-inline:16px}
    #head,#notice{margin-inline:16px}
    .composer>footer{padding-inline:8px 16px}
    .composer>footer:has(#reason:not([hidden]),output:not(:empty,.quiet)){flex-wrap:wrap}
    #word:has(#reason:not([hidden]),output:not(:empty,.quiet)){flex:1 0 100%;order:-1;align-items:start;padding:0 0 4px 8px}
    input,textarea,select,#subject-row input,#message-box #story textarea{font-size:16px}
  }
  @media(pointer:coarse){button{min-height:42px}#actions button,.line button{min-height:42px}}
  @media(forced-colors:active){button,#actions,.tool-menu{border:1px solid ButtonText}}
  </style><dialog class="composer" aria-label="Send feedback">
  <svg id="success-icon" aria-hidden="true" width="50" height="50" viewBox="0 0 24 24" fill="none">
    <path d="m5 12 4.5 4.5L19 7" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round"/>
  </svg>
  <header><h2>Feedback</h2><button type="button" class="plain icon-button" id="delete-draft" hidden aria-label="Delete draft" title="Delete draft">${icon("trash")}</button><button class="plain icon-button" id="close" aria-label="Close" title="Close">${icon("close")}</button></header>
  <form id="draft"><div id="head"></div><div id="scroll"><fieldset>
  <div id="draft-fields"></div>
  <div id="form" hidden></div>
  <div id="context" hidden></div>
  <section id="annotations" aria-label="Page annotations" hidden>
    <ol></ol>
  </section>
  <div id="items"></div>
  <section id="suggestions" hidden></section>
  <details id="privacy" hidden><summary>Privacy controls</summary>
  <div class="line"><input id="identifier" maxlength="128" aria-label="Identifier to remove" placeholder="Identifier to remove" autocomplete="off" spellcheck="false">
  <button type="button" id="scrub">Preview scrub</button></div>
  </details></fieldset></div></form>
  <section hidden id="proposal"><h3 tabindex="-1">Preview changes</h3>
  <p id="dropped">Applying also removes app details.</p>
  <div id="results"></div>
  <div class="line end"><button id="discard" class="plain">Keep original</button><button id="apply" class="send">Apply changes</button></div></section>
  <footer><div id="toolbar"></div>
  <div id="word"><p id="reason" hidden></p><output role="status"></output></div>
  <button type="button" id="edit" class="plain" hidden>Edit as new draft</button>
  <div id="split">
  <button class="send" id="send" form="draft">Send</button>
  <button type="button" id="retry" class="send" hidden>${icon("retry", 16)}Retry</button>
  <button type="button" class="send" id="more" aria-label="More actions" aria-expanded="false" aria-controls="actions">${icon("down", 16)}</button>
  <div id="actions" hidden><button type="button" id="export">Save a copy</button>
  <button type="button" id="mark-security" hidden>This is a security problem</button></div>
  </div></footer>
  </dialog>`;
  const $ = (s) => root.querySelector(s),
    dialog = $("dialog"),
    status = $("output");
  /** Say something beside Send. A problem stands out. Quiet news is only for screen readers. */
  function tell(text, kind = "", detail = "") {
    status.className = kind;
    status.title = detail;
    status.textContent = text;
  }
  function attach(chosen) {
    const next = [...media.files.map(item => item.file), ...chosen];
    if (next.length > 16 || next.reduce((sum, file) => sum + file.size, 0) > 128 * 1024 ** 2) {
      tell("Choose up to 16 files totaling 128 MiB or less.", "problem");
      return [];
    }
    if (chosen.some(file => !file.size || !file.name.trim() || [...file.name].length > 128)) {
      tell("Choose nonempty files with names up to 128 characters.", "problem");
      return [];
    }
    const items = chosen.map(file => ({ file }));
    for (const item of items) media.add(item, items.length === 1);
    media.render();
    tell(chosen.length === 1 ? "File attached." : chosen.length + " files attached.", "quiet");
    return items;
  }
  function edited() {
    syncPrivacy();
    prepared = undefined;
    gate();
    keep();
  }
  mountDraftFields($("#draft-fields"), {
    toolbar: $("#toolbar"), embed: true, onFiles: attach, locked: () => $("fieldset").disabled,
  });
  // The space under a short message is part of it.
  $("#draft-fields").onclick = event => {
    if (event.target.closest("textarea, button, .attachment")) return;
    $("#story > textarea:last-child").focus();
  };
  let destination,
    generation = 0,
    proposal,
    frozen,
    prepared,
    busy = false;
  // An embedded form remembers nothing. A tool can.
  const choices = tool?.choices;
  const media = mountMedia({
    surface: dialog,
    locationRule: () => choices?.location(delivery?.key) ?? "never",
    first: $("#message"),
    shelves: $("#items"),
    changed: edited,
    rendered() {
      syncPrivacy();
      prepared = undefined;
      renderContext();
      suggested.render();
      gate();
    },
    async hold(edit, failure) {
      if (busy || frozen || proposal) return;
      generation++;
      busy = true;
      lockDraft();
      try {
        await edit();
      } catch {
        tell(failure, "problem");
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
    onError: error => { tell(error, "problem"); },
  });
  const { via, from: name, ...about } = fields;
  const from = mountFrom(root, edited, $("#say-from"));
  from.value = name;
  $("#head").append(from.element);
  let includeApp = true, includeVia = true;
  // Why there is no destination, if there isn't one.
  let unsent = {};
  // The mark for a security problem, and the owner's destination to come back to.
  let secure, usual, next, panels = 0;
  const canMark = () => !exportOnly && Boolean(tool ? tool.markSecurity : delivery?.security);
  const heading = $("#subject");
  const title = mountSubject({
    field: heading,
    changed: edited,
  });
  $("#head").append($("#subject-row"));
  const signature = mountSignature(root, {
    add: $("#add-signature"), changed: edited, usual: () => choices?.signature ?? {},
  });
  $("#draft-fields").after(signature.element);
  title.fill(subject, subjectSource);
  // The owner of a site already knows what its own form sends along, so the
  // details stay out of the way there. A person's own tool shows them.
  const embedded = !standalone && !tool;
  if (embedded) $("#privacy summary").after($("#context"));
  function syncPrivacy() {
    const written = Boolean(heading.value || editor.text || files.length || $("#identifier").value);
    $("#privacy .line").hidden = !written;
    $("#privacy").hidden = !written && !(embedded && $("#context").childElementCount);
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
    dialog.setAttribute("aria-label", "Feedback");
    $("#send").hidden = true;
    $("#export").className = "send";
    $("#export").textContent = "Save";
  } else if (!tool) showDestination();
  function showDestination({ missing, checking, blocked } = {}) {
    for (const old of root.querySelectorAll("#target, #notice, .security")) old.remove();
    unsent = { missing, checking, blocked };
    $("#mark-security").hidden = standalone || Boolean(secure) || !canMark();
    showMainAction();
    if (standalone) {
      let row = $("#where");
      if (!row) {
        row = document.createElement("div");
        row.id = "where";
        $("#head").prepend(row);
        const field = document.createElement("div");
        row.append(field);
        if (tool) {
          destination = tool.mountDestination(field);
          destination.input.setAttribute("aria-describedby", "reason");
          destination.onproblem = showMainAction;
        } else field.className = "fixed";
      }
      if (!tool) {
        const caption = document.createElement("span"), place = document.createElement("strong"), name = document.createElement("bdi");
        caption.textContent = "To ";
        name.textContent = delivery ? delivery.name || delivery.github || recipient() : "Nobody yet";
        place.append(name);
        row.firstChild.replaceChildren(caption, place);
      }
      const marks = [];
      if (canMark() && !secure) {
        const mark = action("Security problem?", "Security problem?", () => markSecurity(true));
        mark.id = "security";
        marks.push(mark);
      }
      if (marks.length || delivery && !delivery.email || delivery?.privacy) {
        const to = document.createElement("div");
        to.id = "target";
        to.append(...destinationDetails(root, {
          name: delivery?.name, visibility: delivery?.visibility, privacy: delivery?.privacy, choices: marks,
          address: delivery?.email ? undefined : recipient(true),
          trusted: choices?.trusts(delivery?.key),
          trust: delivery?.key && (on => choices.setTrust(delivery.key, delivery.label, on)),
          quiet: !delivery || Boolean(delivery.email),
        }));
        row.append(to);
      }
    }
    if (delivery?.email) from.learns("Your email address");
    else if (delivery?.github) from.learns("Your GitHub account");
    else from.learns(delivery?.from, { surprising: Boolean(delivery?.from) });
    signature.email = Boolean(delivery?.email);
    // A standalone draft says who can read it beside To.
    const warning = delivery?.notice || (delivery?.visibility === "public" && !standalone && "Anyone can read this report.");
    if (warning) {
      const notice = document.createElement("p");
      notice.id = "notice";
      notice.textContent = warning;
      $("form").insertBefore(notice, $("#scroll"));
    }
    showSecurity();
    if (tool || dialog.open) lockDraft();
    renderContext();
  }
  // Saving takes over from Send where the chosen place can't take this draft.
  function showMainAction() {
    const { missing, checking, blocked } = unsent;
    const problem = !delivery && !checking && destination?.problem;
    const save = !delivery && !checking && Boolean(problem || blocked || secure);
    const send = $("#send"), reason = $("#reason");
    send.innerHTML = icon(delivery?.email ? "mail" : "send", 16) + verb();
    send.hidden = save || Boolean(frozen);
    if (save) send.before($("#export"));
    else actions.prepend($("#export"));
    $("#export").className = save ? "send" : "";
    $("#export").textContent = save ? "Save" : "Save a copy";
    more.hidden = [...actions.children].every(item => item.hidden);
    // The mark on the address already says what is wrong with it.
    reason.textContent = (!delivery && !problem && missing) || "";
    reason.hidden = !reason.textContent;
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
      const route = securityRoute({ contact: securityContact(usual.security), visibility: usual.visibility });
      secure = { route };
      delivery = route.kind === "email" ? { email: route.contact.email } : route.kind === "usual" ? usual : undefined;
      showDestination();
    } else {
      secure = undefined;
      delivery = usual;
      showDestination();
    }
    editor.focus();
    keep();
  }
  $("#mark-security").onclick = () => markSecurity(true);
  let annotations = [];
  const annotate = $("#annotate");
  annotate.hidden = !visualFeedback;
  function renderAnnotations() {
    annotate.title = annotations.length ? "Edit annotations" : "Annotate page";
    annotate.setAttribute("aria-label", annotate.title);
    gate();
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
        renderAnnotations();
        edited();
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
    tell("");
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
      const next = await editAnnotations(annotations, { design: visualFeedback.design === true });
      if (next) {
        annotations = next;
        renderAnnotations();
        edited();
      }
    } catch {
      tell("Couldn’t open the page editor. Your draft is still here.", "problem");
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
        name = document.createElement("span"),
        details = document.createElement("small");
      name.textContent = caption.replace(/^Include (.)/, (_, first) => first.toUpperCase());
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
      label.append(check, name, details);
      section.append(label);
    }
    const { app, version, ...others } = about;
    const known = Object.entries(about).filter(([, value]) => value);
    if (embedded && known.length) {
      context("app-details", "Include app details", "", includeApp, checked => { includeApp = checked; });
      const list = document.createElement("dl");
      list.id = "app-details";
      for (const [name, value] of known) {
        const term = document.createElement("dt"), detail = document.createElement("dd");
        term.textContent = name;
        detail.textContent = value;
        list.append(term, detail);
      }
      section.querySelector("#app-details").replaceWith(list);
      section.append(list);
    }
    const target = [[app, version].filter(Boolean).join(" "), ...Object.values(others)].filter(Boolean).join(" / ");
    if (target && !embedded) context("app-details", "Include app details", target,
      includeApp, checked => { includeApp = checked; });
    if (via && !delivery?.email && !delivery?.github) context("made-with", "Include reporting app", via,
      includeVia, checked => { includeVia = checked; });
    section.hidden = !section.childElementCount;
    syncPrivacy();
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
        tell("Collection failed, timed out or exceeded 4 MiB.", "problem");
    } finally {
      clearTimeout(timer);
    }
  }
  for (const { label, collect } of collectors) {
    const button = action(label, label, async () => {
      button.disabled = true;
      const item = await gather(collect);
      if (item) add(item);
      button.disabled = false;
    });
    $("#extra").append(button);
  }

  if (tool?.settings) {
    const settings = $("#extra").appendChild(action("Signature settings…", "Signature settings…", () => tool.settings("signature")));
    settings.id = "signature-settings";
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
    report(text) { tell(text, "problem"); },
  });
  if (selectedText.length <= 16384 && selectedText.trim()) suggested.offer({
    label: "Selected text", quote: selectedText,
    file: new File([selectedText], "selection.txt", { type: "text/plain" }),
  });
  for (const { label, why, name, file, data, collect, important } of suggestions)
    if (label || name) suggested.offer({ label, why, name, file, data, collect, important });

  let formReady = form?.length ? suggested.ask(form, about).catch(() => {
    tell("Couldn’t load the extra questions. You can still send feedback.", "problem");
  }) : undefined;

  const identifier = $("#identifier");
  const matches = count => count + (count === 1 ? " match" : " matches");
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
      keep();
      tell(matches(result.count) + " replaced.");
    } else tell("Original draft kept.");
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
      tell("Remove page annotations and media comments before scrubbing. Their comments and locations aren’t scrubbed.", "problem");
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
      if (result.subject) show("Subject · " + matches(result.subjectCount), result.subject);
      show(
        "Note · " + matches(result.messageCount),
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
      $("#dropped").hidden = !(includeApp && Object.keys(about).length);
      $("form").hidden = true;
      $("#proposal").hidden = false;
      $("h3").focus();
      tell(matches(result.count) + ".", "quiet");
    } catch (err) {
      tell(err.message, "problem");
    } finally {
      busy = false;
      lockDraft();
    }
  };
  /** Send stays gray until there is something to send and somewhere to send it. */
  function gate() {
    $("#delete-draft").hidden = empty();
    $("#send").disabled = $("fieldset").disabled || !delivery || !(editor.text.trim() || heading.value.trim() ||
      files.length || annotations.length || suggested.details?.edited);
  }
  function lockDraft() {
    $("fieldset").disabled = busy || Boolean(frozen) || Boolean(proposal);
    heading.disabled = $("fieldset").disabled;
    for (const button of root.querySelectorAll("#toolbar > button")) button.disabled = $("fieldset").disabled;
    signature.locked = $("fieldset").disabled;
    gate();
    from.disabled = $("fieldset").disabled;
    for (const mark of root.querySelectorAll("#security, #mark-security")) mark.disabled = $("fieldset").disabled;
    if (tool) {
      if (destination) destination.input.disabled = $("fieldset").disabled;
    }
    if ($("fieldset").disabled) {
      for (const popup of root.querySelectorAll(":popover-open")) popup.hidePopover();
    }
    more.disabled = $("#export").disabled = $("#delete-draft").disabled = busy || Boolean(proposal);
    if (busy) showActions(false);
    media.marks.draw();
  }
  function ready() {
    if (busy || proposal) return false;
    if (identifier.value) {
      $("#privacy").open = true;
      identifier.focus();
      tell("Preview the scrub or clear the identifier first.", "problem");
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
      tell("Capture unavailable. Attach a file instead.", "problem");
      return false;
    }
    if (navigator.userActivation && !navigator.userActivation.isActive) {
      tell("Ready. Choose the capture tool again.");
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
        tell("Couldn’t capture this tab. Attach a screenshot instead.", "problem");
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
      tell("Capture unavailable. Attach a screenshot instead.", "problem");
    } finally {
      dialog.style.visibility = "";
    }
  };
  $("#record").onclick = async () => {
    busy = true;
    generation++;
    lockDraft();
    $("#close").disabled = true;
    tell("");
    let item;
    try {
      if (!tools && !(await loadCaptureTools())) return;
      if (dialog.open) item = await tools.screenRecording(root);
    } catch (error) {
      tell(error.message, "problem");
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
    const { message, items } = await media.outgoing();
    prepared = await prepareReport({
      message,
      fields: {
        subject: textFields().subject,
        from: from.value,
        ...(includeApp && about),
        ...(includeVia && { via }),
        ...suggested.details?.values(),
        ...(secure && { security: "yes" }),
      },
      items,
      // Leave out the editor's own markers and references to page nodes.
      annotations: annotations.map(({ comment, page }) => ({ comment, page })),
    });
    return prepared;
  }
  /** What the main button does. */
  function verb() {
    return delivery?.email ? "Open email" : delivery?.github ? "Open issue" : "Send";
  }
  /** Who gets the report, as a site, a mailbox or a repository. */
  function recipient(full = false) {
    if (!delivery) return "";
    if (delivery.email) return delivery.email;
    if (delivery.github) return "https://github.com/" + delivery.github;
    const { origin, pathname } = new URL(delivery.url, location.origin);
    return full && pathname !== "/" ? origin + pathname : origin;
  }
  /** Ask everything that only the person can say, in one panel. Resolves to whether to go ahead. */
  async function check(sending = false) {
    await formReady;
    const types = media.items.map(({ file }) => file.type);
    const comments = [...annotations, ...files.flatMap(item => item.notes || [])];
    if (comments.length) types.push("application/json");
    const answers = Object.values(suggested.details?.values() ?? {});
    const host = sending && (delivery.email ?? new URL(recipient()).host);
    const name = sending && (delivery.label ?? delivery.name ?? delivery.github ?? host), open = delivery?.visibility === "public";
    const place = sending && (choices ? rememberedPlace({ ...delivery, name }, choices) : {
      name, email: delivery.email, visibility: delivery.visibility, quiet: !open,
      open: open || !delivery.email && !delivery.visibility &&
        ![location.origin, "http://127.0.0.1:57704"].includes(recipient()),
    });
    const located = await media.undecided();
    const questions = await sendQuestions({
      texts: [editor.text, heading.value, from.value ?? "", ...answers, ...comments.map(entry => entry.comment)],
      files: media.items.map(({ file }) => file), types,
      locations: located.map(({ file }) => file.name), kept: media.marks.kept,
    }, place || undefined);
    // Ordinary suggestions are easy to ignore. Important ones ask for a choice
    // once, and leaving them out never prevents sending.
    const undecided = suggested.choices(questions.some(({ screenshot }) => screenshot) ? "screenshot" : undefined);
    if (!questions.length && !undecided.length) return true;
    const offerPrivate = sending && open && canMark() && !secure && (await import("./security.js")).offerPrivate;
    const act = sending ? verb() : "Save";
    const said = await askToSend(root, {
      title: !sending ? "Save a copy?" : delivery.email ? `Email ${name}?` : delivery.github ? `Open an issue on ${name}?` : `Send to ${name}?`,
      questions: matchScreenshot(questions, undecided), verb: act, place: choices && delivery?.key && name,
      trusts: true,
      capture: $("#capture").hidden || $("#shoot").hidden ? undefined : () => { next = () => $("#capture").click(); },
      customize(panel, list, go) {
        if (undecided.length) suggested.showChoices(panel, list, go, undecided, act);
        if (offerPrivate) offerPrivate(root, panel, () => { next = () => markSecurity(true); });
      },
    });
    if (!said) return false;
    settle(questions, said, { media, located, replace }, { key: delivery?.key, name }, choices);
    if (said.trust) showDestination(unsent);
    return true;
  }
  /** Change everything the person typed outside the message. */
  function replace(change) {
    if (heading.value !== change(heading.value)) title.fill(change(heading.value));
    if (from.value) from.value = change(from.value);
    for (const entry of [...annotations, ...files.flatMap(item => item.notes || [])]) entry.comment = change(entry.comment);
    renderAnnotations();
    for (const field of $("#form").querySelectorAll("input, textarea")) if (field.value !== change(field.value)) {
      field.value = change(field.value);
      field.dispatchEvent(new Event("input", { bubbles: true }));
    }
  }
  /** What the panel started instead of sending. */
  function follow() {
    const run = next;
    next = undefined;
    run?.();
  }
  $("#export").onclick = async () => {
    showActions(false);
    if (!ready()) return;
    busy = true;
    lockDraft();
    try {
      if (!frozen && !(await check())) return;
      const link = document.createElement("a");
      const report = frozen || await draft();
      link.href = URL.createObjectURL(await packReport(report));
      link.download = reportFilename(report);
      link.click();
      setTimeout(() => URL.revokeObjectURL(link.href), 30000);
      tool?.exported?.(report);
      keepCopy();
    } catch (err) {
      tell(err.message, "problem");
    } finally {
      busy = false;
      lockDraft();
      follow();
    }
  };
  function confirmDelivery(receipt, report) {
    dialog.classList.add("sent");
    dialog.setAttribute("aria-label", "Feedback sent");
    tell("Feedback sent");
    const done = $("#close");
    tool?.header?.remove();
    done.hidden = true;
    done.textContent = "Done";
    done.className = "send";
    done.removeAttribute("aria-label");
    done.removeAttribute("title");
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
        tell(from.problem, "problem");
        return;
      }
      if (!frozen && !(await check(true))) return;
      frozen ??= await draft();
      if (delivery.email) {
        const { openEmail } = await import("./mail.js");
        handedOver = await openEmail({ to: delivery.email, report: frozen, signature: signature.text });
        tool?.handedOver?.(frozen, delivery);
        keepCopy();
      } else if (delivery.github) {
        const { openIssue } = await import("./issue.js");
        handedOver = await openIssue({ repository: delivery.github, report: frozen, opening() {
          tool?.handedOver?.(frozen, delivery);
          keepCopy();
        } });
      } else {
        tell("Sending feedback…");
        if (delivery.send) receipt = await delivery.send(frozen);
        else {
          const { sendReport } = await import("./sink.js");
          receipt = await sendReport({ send: { ...delivery, url: new URL(delivery.url, location.origin).href } }, frozen, {
            transport: delivery.transport,
            stored({ missing }) {
              if (missing.length) tell("Message sent. Sending files…");
            },
          });
        }
      }
    } catch (err) {
      tell(sendProblem(err), "problem", err.status ? `Status ${err.status}` : "");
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
      follow();
    }
    if (handedOver) {
      // The person still has to send it, so the draft stays open.
      reopen();
      tell(handedOver);
      return;
    }
    generation++;
    finished = true;
    if (!tool) save();
    media.clear();
    $("form").hidden = true;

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
    tell("");
    editor.focus();
  };
  dialog.addEventListener("keydown", event => {
    if (event.key !== "Enter" || !(event.metaKey || event.ctrlKey) || event.isComposing || !dialog.open) return;
    event.preventDefault();
    const main = frozen ? retry : $("#send");
    if (!main.hidden && !main.disabled && !$("form").hidden) main.click();
  });
  $("#send").title = /Mac|iP/.test(navigator.platform) ? "⌘ Return" : "Ctrl Enter";
  $("form").onsubmit = (e) => {
    e.preventDefault();
    send();
  };
  /** Whether there is nothing here that the person wrote or added. */
  function empty() {
    return !(heading.value || editor.text || files.length || from.value ||
      annotations.length || suggested.given().length || frozen);
  }
  /** The draft as plain data. A number in blocks is a position in files. */
  function snapshot() {
    return {
      subject: heading.value, subjectSource: title.source,
      blocks: editor.blocks().map(block => typeof block === "string" ? block
        : files.findIndex(item => item.file === block.file)),
      files: files.map(({ file, field, data, notes, keepsLocation }) => ({ file, field, data, notes, keepsLocation })),
      annotations: annotations.map(({ comment, page }) => ({ comment, page })),
      answers: suggested.given(),
      from: from.value,
      security: Boolean(secure),
      includeApp, includeVia,
    };
  }
  function restore(saved) {
    if (frozen) reopen();
    generation++;
    const items = saved.files.map(item => ({ ...item }));
    title.fill(saved.subject || undefined, saved.subjectSource);
    from.value = saved.from;
    includeApp = saved.includeApp ?? true;
    includeVia = saved.includeVia ?? true;
    annotations = saved.annotations ?? [];
    renderAnnotations();
    media.set(saved.blocks.map(block => typeof block === "string" ? block : items[block]), items);
  }

  // Drafts save themselves in this browser's storage for the site. A form that
  // opens with other words, such as one for an error, gets back only a draft
  // that began the same way.
  const beginning = JSON.stringify([fields.app ?? "", subject ?? "",
    opening.map(block => typeof block === "string" ? block : [block.file?.name, block.file?.size])]);
  let draftId, release, store, touched = false, copied = false, finished = false;
  async function resume() {
    store = await openDrafts("ufb-drafts");
    let saved;
    for (const old of (await store.all()).sort((a, b) => b.edited - a.edited)) {
      if (Date.now() - old.edited > 30 * 864e5) await store.remove(old.id);
      else if (!saved && !old.copied && old.beginning === beginning && (release = await claimDraft(old.id))) saved = old;
    }
    draftId = saved?.id ?? randomID();
    if (!saved) release = await claimDraft(draftId);
    if (!dialog.open) release?.();
    if (!saved || touched || busy || !dialog.open) return;
    restore(saved);
    if (form?.length || saved.answers.length) formReady = suggested.ask(form, about, saved.answers).catch(() => {});
    if (saved.security && canMark()) await markSecurity(true);
  }
  let resumed;
  const save = autosave(async () => {
    await resumed;
    if (finished || empty()) await store.remove(draftId);
    else await store.put({ ...snapshot(), id: draftId, beginning, edited: Date.now(), copied });
  }, error => {
    // Without any storage, closing asks before it drops the draft.
    if (error && store && !finished) tell("Couldn’t save this draft.", "problem");
  });
  /** Save the draft after an edit. */
  function keep() {
    touched = true;
    copied = false;
    if (tool) tool.changed?.();
    else if (!finished) save();
  }
  /** The draft has gone somewhere by itself, so the form starts empty next time. */
  function keepCopy() {
    copied = true;
    if (!tool) save();
  }
  $("#delete-draft").onclick = async () => {
    if (busy || proposal || !await askToDelete("Keep writing")) return;
    if (tool) return tool.deleted();
    finished = true;
    await save();
    dialog.close();
  };
  async function dismiss() {
    if (busy || !dialog.open) return;
    if (proposal) return finishPreview(false);
    if (empty() || !touched || dialog.classList.contains("sent")) return dialog.close();
    if (tool ? await tool.leave() : await save()) return dialog.close();
    if (await askToDelete("Keep writing")) dialog.close();
  }
  async function askToDelete(keep, question = "Delete this draft?", verb = "Delete draft") {
    const warning = document.createElement("dialog");
    warning.setAttribute("aria-labelledby", "discard-title");
    warning.className = "confirm";
    warning.innerHTML = `
      <h2 id="discard-title">${question}</h2>
      <form method="dialog" class="line end">
        <button class="plain discard" value="discard">${verb}</button>
        <button autofocus class="send" value="keep">${keep}</button>
      </form>`;
    root.append(warning);
    warning.showModal();
    await new Promise(resolve => { warning.onclose = resolve; });
    warning.remove();
    return warning.returnValue === "discard";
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
    release?.();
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
    let asked;
    tool.draft = {
      root,
      status: tell,
      focus: () => editor.focus(),
      askToDelete,
      get busy() { return busy; },
      suggest: added => suggested.offer(...added),
      get contents() {
        return {
          text: Boolean(editor.text.trim() || heading.value.trim()),
          files: files.length > 0,
        };
      },
      get empty() { return empty(); },
      /**
       * Send somewhere else, and ask what that place wants to know. Pass no
       * delivery to say why there isn't one, or that a lookup is under way.
       * Pass blocked if the chosen place can’t take this draft, so saving takes over from Send.
       * Pass text to replace what “To” says. Leave it out while someone types.
       * Pass security, with the route once it is known, while the report is about
       * a security problem.
       */
      setDestination(next, { form, missing, checking, blocked, text, security } = {}) {
        delivery = next;
        if (Boolean(secure) !== Boolean(security)) prepared = undefined;
        secure = security;
        if (text !== undefined) destination.set(text);
        showDestination({ missing, checking, blocked });
        if (form === asked) return;
        asked = form;
        prepared = undefined;
        formReady = suggested.ask(form).catch(() => {
          tell("Couldn’t load the site’s questions. You can still send feedback.", "problem");
        });
      },
      /** Draw the draft again after the person changed what this device remembers. */
      settingsChanged() {
        prepared = undefined;
        signature.render();
        media.render();
        if (!frozen) showDestination(unsent);
      },
      snapshot,
      restore(saved) {
        suggested.clear();
        restore(saved);
        asked = undefined;
        formReady = suggested.ask(undefined, {}, saved.answers ?? []);
        lockDraft();
      },
    };
    showDestination({ missing: "", checking: true });
  }
  media.set(opening.filter(block => typeof block === "string" || isMedia(block)),
    opening.filter(block => typeof block !== "string"));
  dialog.showModal();
  if (!tool) {
    resumed = resume();
    resumed.catch(() => {});
  }
  if (extensionBridge) {
    const button = $("#tab");
    extensionBridge().then((bridge) => {
      if (!bridge || !dialog.open) return;
      button.hidden = false;
      button.onclick = async () => {
        const pending = generation;
        button.disabled = true;
        tell("Open the UFB extension and share a screenshot with this draft.");
        try {
          const file = await bridge.requestScreenshot();
          if (!dialog.open || pending !== generation) return;
          if (!(file instanceof File) || file.type !== "image/png" || !file.size)
            throw Error();
          add({ file });
          tell("Screenshot added.");
        } catch {
          if (dialog.open && pending === generation)
            tell("No screenshot shared. Try again or attach a file.", "problem");
        } finally {
          button.disabled = false;
        }
      };
    }).catch(() => { /* The standard composer works without the extension. */ });
  }
  return dialog;
}
