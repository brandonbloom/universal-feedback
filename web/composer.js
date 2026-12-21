import { recipientNotices } from "./send-checks.js";
import { Client, ReportBuilder, validateTitle, confirmEvidence } from "./client.js";
import { isText } from "./privacy.js";
import { screenshot, screenRecording } from "./collect.js";

export function openComposer({
  app,
  component,
  reportingApp,
  reportingAppVersion,
  delivery,
  extensionBridge,
  client = new Client(),
  exportOnly = false,
  collectors = [],
  message = "",
  selectedText = "",
  sendChecks = [],
  title,
  titleSource,
  onSent,
} = {}) {
  validateTitle({ title, titleSource });
  const host = document.createElement("div");
  const root = host.attachShadow({ mode: "open" });
  root.innerHTML = `<style>
  *{box-sizing:border-box}dialog{font:15px/1.45 system-ui;color:#20203b;width:min(490px,96vw);border:1px solid #dad8eb;border-radius:22px;padding:26px;box-shadow:0 20px 90px #18183035}
  dialog::backdrop{background:#1b18385c;backdrop-filter:blur(3px)}
  h2{margin:0 0 18px;font-size:23px;letter-spacing:-.7px}textarea,#title{font:inherit;width:100%;padding:14px;border:1px solid #cbc9db;border-radius:12px;resize:vertical}
  button,.file{font:600 14px system-ui;cursor:pointer;padding:10px 14px;color:#42397d;background:#f0effa;border:0;border-radius:9px;display:inline-block}
  button:hover,.file:hover{filter:brightness(.95)}button:disabled{opacity:.65} .send{background:#5742d1;color:white}
  [hidden]{display:none}input{max-width:100%}dialog{overflow-wrap:anywhere} .line{display:flex;align-items:center;gap:8px;flex-wrap:wrap;margin-top:14px}small{display:block;margin-top:8px;color:#595673}#title{padding:9px 14px;margin-top:5px}
  #app-details,#reporting-app{margin:2px 0 0 24px}
  #suggestions{margin-top:14px;border:1px solid #dad8eb;border-radius:12px;padding:12px}
  #suggestions .line{margin-top:0}#suggestions .plain{font-size:13px;padding:6px 0}
  #suggestions pre{background:#f7f6fc;padding:8px;margin:6px 0 10px}
  [aria-pressed=true]{color:white;background:#5742d1}
  img,video{display:block;max-width:100%;max-height:190px}pre{white-space:pre-wrap;max-height:115px;overflow:auto;font-size:12px}
  .end{justify-content:space-between}.plain{background:none;color:#514c68;padding-left:0}
  fieldset{margin:0;border:none;padding:0;min-width:0}output{display:block;color:#494070;overflow-wrap:anywhere;margin-top:10px}
  .sent{width:min(344px,94vw);text-align:center;padding:30px 26px 26px}
  .sent h2{margin:12px 0 22px}
  .sent .line{justify-content:center;margin:0}
  .sent #close{min-height:44px;min-width:130px;padding:10px 24px}
  .sent #close:focus-visible{outline:2px solid #5742d1;outline-offset:3px}
  .sent output{position:absolute;width:1px;height:1px;overflow:hidden;clip-path:inset(50%)}
  #success-icon{display:none}
  .sent #success-icon{display:block;margin:auto;background:#f0edff;color:#5742d1;border-radius:50%;padding:11px}
  </style><dialog aria-label="Send feedback">
  <svg id="success-icon" aria-hidden="true" width="50" height="50" viewBox="0 0 24 24" fill="none">
    <path d="m5 12 4.5 4.5L19 7" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round"/>
  </svg>
  <h2>Send feedback</h2>
  <p id="where"></p><form><fieldset><textarea autofocus rows="4" maxlength="16384" aria-label="Message" placeholder="What did you notice?"></textarea>
  <label class="line" for="title">Title (optional) <span id="generated">· Generated</span></label>
  <input id="title" autocomplete="off" placeholder="Summarize the issue">
  <div class="line"><button type="button" id="pick">+ Attach</button><input type="file" multiple hidden>
  <button type="button" id="capture">Screenshot</button>
  <button type="button" id="record">Record screen</button>
  <button type="button" id="tab" hidden>Add tab screenshot</button></div>
  <section id="suggestions" hidden aria-label="Suggestions">
    <div class="line end"><strong>Suggestions</strong><div class="line">
      <button type="button" class="plain" id="include-all">Include all</button>
      <button type="button" class="plain" id="exclude-all">Exclude all</button>
    </div></div>
    <small>Selected text · selection.txt</small>
    <pre dir="auto" tabindex="0"></pre>
    <div class="line"><button type="button" id="include" aria-pressed="false">Include</button>
    <button type="button" id="exclude" aria-pressed="false">Exclude</button>
    <span aria-live="polite">Undecided</span></div>
  </section>
  <div id="items" class="line"></div><div id="extra" class="line"></div>
  <div class="line"><input id="identifier" maxlength="128" aria-label="Identifier to remove" placeholder="Identifier to remove" autocomplete="off" spellcheck="false">
  <button type="button" id="scrub">Preview scrub</button></div>
  <small>Preview whole, case-sensitive matches in the title, note, filenames and text files. Applying clears app details and file sources. Text and JSON only, up to 4 MiB each.</small>
  </fieldset><div class="line end"><button type="button" id="export" class="plain">Save bundle</button>
  <button class="send" id="send">Send</button></div></form>
  <section hidden id="proposal"><h3 tabindex="-1">Preview changes</h3>
  <p>Applying drops app details and file sources. Edited files become plain text. Excerpts show the first match in each file.</p>
  <div id="results"></div>
  <div class="line"><button id="discard">Keep original</button><button id="apply" class="send">Apply changes</button></div></section>
  <output role="status"></output><div class="line end"><button class="plain" id="close">Cancel</button><button id="retry" hidden>Retry delivery</button></div>
  </dialog>`;
  const $ = (s) => root.querySelector(s),
    dialog = $("dialog"),
    status = $("output");
  const files = [],
    previews = new Set();
  const suggestions = $("#suggestions");
  let selection, included;
  if (selectedText.length <= 16384 && selectedText.trim()) {
    selection = { file: new File([selectedText], "selection.txt", { type: "text/plain" }) };
    suggestions.hidden = false;
    $("#suggestions pre").textContent = selectedText;
    function choose(value) {
      included = value;
      prepared = undefined;
      $("#include").setAttribute("aria-pressed", String(value));
      $("#exclude").setAttribute("aria-pressed", String(!value));
      $("#suggestions span").textContent = value ? "Included" : "Excluded";
    }
    $("#include").onclick = $("#include-all").onclick = () => choose(true);
    $("#exclude").onclick = $("#exclude-all").onclick = () => choose(false);
  }
  const attachments = () => selection && included ? [...files, selection] : files;
  let includeApp = Boolean(app || component),
    includeReporter = Boolean(reportingApp),
    frozen,
    prepared,
    busy = false;
  const heading = $("#title");
  function fillTitle(text, source) {
    heading.value = text ?? "";
    titleSource = source;
    $("#generated").hidden = !source;
  }
  fillTitle(title, titleSource);
  heading.onkeydown = (event) => {
    if (event.key === "Enter" && !event.isComposing) event.preventDefault();
  };
  heading.oninput = () => {
    titleSource = undefined;
    $("#generated").hidden = true;
    prepared = undefined;
  };
  $("textarea").oninput = () => {
    prepared = undefined;
  };
  const retry = $("#retry");
  retry.style.display = "none";
  $("textarea").value = message;
  $("#where").textContent =
    "Destination: " + (delivery?.url || client.base) + " · Saving a bundle does not send it.";
  if (delivery?.notice) $("#where").append(" " + delivery.notice);
  if (exportOnly) {
    $("h2").textContent = "Create feedback";
    dialog.setAttribute("aria-label", "Create feedback");
    $(".send").hidden = true;
    $("#where").textContent = "Save a bundle to your device. Nothing is sent.";
  }
  function clear() {
    for (const url of previews) URL.revokeObjectURL(url);
    previews.clear();
  }
  function render() {
    prepared = undefined;
    clear();
    const items = $("#items");
    items.replaceChildren();
    if (files.length) items.append("Check files and media metadata for private details. No automatic redaction.");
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
      label.append(check, " " + caption);
      group.append(label, details);
      items.append(group);
    }
    if (app || component)
      context("app-details", "Include app details", [app, component].filter(Boolean).join(" / "),
        includeApp, (checked) => { includeApp = checked; });
    if (reportingApp)
      context("reporting-app", "Include reporting app", [reportingApp, reportingAppVersion].filter(Boolean).join(" "),
        includeReporter, (checked) => { includeReporter = checked; });
    files.forEach(({ file, profile = "file", source }, index) => {
      const row = document.createElement("div"),
        remove = document.createElement("button");
      row.className = "line";
      remove.type = "button";
      remove.textContent = "Remove";
      remove.onclick = () => {
        files.splice(index, 1);
        render();
      };
      remove.setAttribute("aria-label", "Remove " + file.name);
      row.append(
        [
          file.name,
          file.size.toLocaleString() + " B",
          file.type || "unknown type",
          profile,
          source,
        ]
          .filter(Boolean)
          .join(" · "),
        remove,
      );
      items.append(row);
      if (/^(image\/(png|jpeg|webp|gif)|video\/(mp4|webm|quicktime))$/.test(file.type)) {
        const el = document.createElement(
          file.type.startsWith("image") ? "img" : "video",
        );
        el.controls = true;
        el.alt = "Attachment preview";
        el.src = URL.createObjectURL(file);
        previews.add(el.src);
        items.append(el);
      } else if (isText(file.type)) {
        const pre = document.createElement("pre");
        file
          .slice(0, 4096)
          .text()
          .then(
            (t) =>
              (pre.textContent =
                t + (file.size > 4096 ? "… (preview truncated)" : "")),
            () => (pre.textContent = "Preview unavailable."),
          );
        items.append(pre);
      } else items.append("No preview available. Review this file separately.");
    });
  }
  const add = (item) => {
    if (dialog.open && !busy && !frozen && !proposal) {
      files.push(item);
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
      fillTitle(result.title, result.titleSource);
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
      if (result.title) show("Title · " + result.titleCount + " matches", result.title);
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
    $("#send").disabled = $("fieldset").disabled;
    $("#export").disabled = busy || Boolean(proposal);
  }
  function ready() {
    if (busy || proposal) return false;
    if (identifier.value) {
      identifier.focus();
      status.textContent = "Preview the scrub or clear the identifier first.";
      return false;
    }
    generation++;
    return true;
  }
  $("#pick").onclick = () => $("input[type=file]").click();
  $("input[type=file]").onchange = (e) => {
    for (const file of e.target.files) add({ file });
    e.target.value = "";
  };
  $("#capture").onclick = async () => {
    dialog.style.visibility = "hidden";
    try {
      add(await screenshot());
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
      item = await screenRecording(root);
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
      title: heading.value.trim() ? heading.value : undefined,
      titleSource,
    };
  }
  const draft = async () =>
    (prepared ??= await new ReportBuilder({
      ...textFields(),
      app: includeApp ? app : undefined,
      component: includeApp ? component : undefined,
      reportingApp: includeReporter ? reportingApp : undefined,
      reportingAppVersion: includeReporter ? reportingAppVersion : undefined,
      files: attachments(),
    }).prepare());
  const checkEvidence = (sending = false) => {
    let notices = [];
    if (sending) {
      const url = new URL(delivery?.url || client.base, location.origin);
      const docsCollector = url.href === "http://127.0.0.1:57704/ufb/form";
      if (url.origin !== location.origin && !docsCollector)
        notices = recipientNotices({
          recipient: url.origin, ...textFields(), files: attachments().length,
          metadata: includeApp || includeReporter,
        });
    }
    return confirmEvidence($("textarea").value, attachments().map(({ file }) => file.type),
      root, selection && included === undefined ? ["Selected text"] : [], sendChecks, [], notices);
  };
  $("#export").onclick = async () => {
    if (!ready()) return;
    busy = true;
    lockDraft();
    try {
      if (!(await checkEvidence())) return;
      const link = document.createElement("a");
      const report = frozen || await draft();
      const { bundleFilename } = await import("./archive.js");
      link.href = URL.createObjectURL(await report.export());
      link.download = bundleFilename(report.title);
      link.click();
      setTimeout(() => URL.revokeObjectURL(link.href), 30000);
    } catch (err) {
      status.textContent = err.message;
    } finally {
      busy = false;
      lockDraft();
    }
  };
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
        retry.hidden = false;
        retry.style.display = "inline-block";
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
    $("form").hidden = $("#where").hidden = retry.hidden = true;
    retry.style.display = "none";
    dialog.classList.add("sent");
    $("h2").textContent = "Feedback sent";
    dialog.setAttribute("aria-label", "Feedback sent");
    status.textContent = "Your feedback was received.";
    const done = $("#close");
    done.textContent = "Done";
    done.className = "send";
    done.focus();
    onSent?.(receipt);
  }
  retry.onclick = send;
  $("form").onsubmit = (e) => {
    e.preventDefault();
    send();
  };
  dialog.oncancel = (e) => {
    if (busy || proposal) e.preventDefault();
    if (proposal) finishPreview(false);
  };
  $("#close").onclick = () => dialog.close();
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
