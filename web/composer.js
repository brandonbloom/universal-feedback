import { Client, compose } from "./client.js";
import { screenshot } from "./collect.js";

export function openComposer({
  app,
  component,
  client = new Client(),
  collectors = [],
  message = "",
  onSent,
} = {}) {
  const host = document.createElement("div");
  const root = host.attachShadow({ mode: "open" });
  root.innerHTML = `<style>
  *{box-sizing:border-box}dialog{font:15px/1.45 system-ui;color:#20203b;width:min(490px,96vw);border:1px solid #dad8eb;border-radius:22px;padding:26px;box-shadow:0 20px 90px #18183035}
  dialog::backdrop{background:#1b18385c;backdrop-filter:blur(3px)}
  h2{margin:0 0 18px;font-size:23px;letter-spacing:-.7px}textarea{font:inherit;width:100%;padding:14px;border:1px solid #cbc9db;border-radius:12px;resize:vertical}
  button,.file{font:600 14px system-ui;cursor:pointer;padding:10px 14px;color:#42397d;background:#f0effa;border:0;border-radius:9px;display:inline-block}
  button:hover,.file:hover{filter:brightness(.95)}button:disabled{opacity:.65} .send{background:#5742d1;color:white}
  .line{display:flex;align-items:center;gap:8px;flex-wrap:wrap;margin-top:14px}details{margin:18px 0;color:#595673;font-size:14px;overflow-wrap:anywhere}summary{cursor:pointer}
  img,video{display:block;max-width:100%;max-height:190px}pre{white-space:pre-wrap;max-height:115px;overflow:auto;font-size:12px}
  .end{justify-content:space-between}.plain{background:none;color:#514c68;padding-left:0}
  fieldset{margin:0;border:none;padding:0;min-width:0}output{display:block;color:#494070;overflow-wrap:anywhere;margin-top:10px}
  </style><dialog aria-label="Send feedback"><h2>Send feedback</h2>
  <form><fieldset><textarea autofocus rows="4" maxlength="16384" aria-label="Message" placeholder="What did you notice?"></textarea>
  <div class="line"><button type="button" id="pick">+ Attach</button><input type="file" multiple hidden>
  <button type="button" id="capture">Screenshot</button></div>
  <details><summary></summary><p id="where"></p><div id="items"></div><div id="extra" class="line"></div>
  <div class="line"><input id="identifier" maxlength="128" aria-label="Identifier to remove" placeholder="Identifier to remove" autocomplete="off" spellcheck="false">
  <button type="button" id="scrub">Scrub locally</button></div>
  <small>Replaces whole, case-sensitive matches in the note, filenames and text files. Clears app context. Check the result before sharing.</small></details>
  <div class="line end"><button type="button" id="export" class="plain">Save bundle</button>
  <button class="send">Send</button></div></fieldset></form>
  <output role="status"></output><div class="line end"><button class="plain" id="close">Cancel</button><button id="retry" hidden>Retry delivery</button></div>
  </dialog>`;
  const $ = (s) => root.querySelector(s),
    dialog = $("dialog"),
    status = $("output");
  const files = [],
    previews = new Set();
  let includeApp = Boolean(app || component),
    frozen,
    prepared,
    busy = false;
  $("textarea").oninput = () => {
    prepared = undefined;
  };
  const retry = $("#retry");
  retry.style.display = "none";
  $("textarea").value = message;
  $("#where").textContent =
    "Destination: " +
    client.base +
    ". Check each file for private details. No automatic redaction.";
  function clear() {
    for (const url of previews) URL.revokeObjectURL(url);
    previews.clear();
  }
  function render() {
    prepared = undefined;
    clear();
    const items = $("#items");
    items.replaceChildren();
    $("summary").textContent =
      "Sharing your note" +
      (includeApp ? " and app context" : "") +
      (files.length ? " · " + files.length + " attachment(s)" : "") +
      " · Review";
    if (app || component) {
      const label = document.createElement("label"),
        check = document.createElement("input");
      check.type = "checkbox";
      check.checked = includeApp;
      check.onchange = () => {
        includeApp = check.checked;
        render();
      };
      label.append(check, " " + [app, component].filter(Boolean).join(" / "));
      items.append(label);
    }
    files.forEach(({ file }, index) => {
      const row = document.createElement("div"),
        remove = document.createElement("button");
      row.className = "line";
      remove.type = "button";
      remove.textContent = "Remove";
      remove.onclick = () => {
        files.splice(index, 1);
        render();
      };
      row.append(file.name + " · " + file.size.toLocaleString() + " B", remove);
      items.append(row);
      if (/^(image\/(png|jpeg|webp|gif)|video\/(mp4|webm))$/.test(file.type)) {
        const el = document.createElement(
          file.type.startsWith("image") ? "img" : "video",
        );
        el.controls = true;
        el.alt = "Attachment preview";
        el.src = URL.createObjectURL(file);
        previews.add(el.src);
        items.append(el);
      } else if (/^(application\/json|text\/plain)$/.test(file.type)) {
        const pre = document.createElement("pre");
        file
          .slice(0, 4096)
          .text()
          .then(
            (t) =>
              (pre.textContent =
                t + (file.size > 4096 ? "… (preview truncated)" : "")),
          );
        items.append(pre);
      }
    });
  }
  const add = (item) => {
    if (!busy && !frozen) {
      files.push(item);
      render();
      $("details").open = true;
    }
  };
  for (const { label, collect } of collectors) {
    const button = document.createElement("button");
    button.type = "button";
    button.textContent = "+ " + label;
    button.onclick = async () => {
      try {
        add(await collect());
      } catch {
        status.textContent = "Collection failed.";
      }
    };
    $("#extra").append(button);
  }
  $("#scrub").onclick = async () => {
    if (busy || frozen) return;
    busy = true;
    $("fieldset").disabled = true;
    try {
      const { scrub } = await import("./privacy.js");
      const result = await scrub(
        { message: $("textarea").value, files },
        $("#identifier").value,
      );
      $("textarea").value = result.message;
      $("#identifier").value = "";
      files.splice(0, files.length, ...result.files);
      includeApp = false;
      render();
      status.textContent = result.count + " matches replaced locally. App context removed.";
    } catch (err) {
      status.textContent = err.message;
    } finally {
      busy = false;
      $("fieldset").disabled = false;
    }
  };
  $("#pick").onclick = () => $("input").click();
  $("input").onchange = (e) => {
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
  const draft = async () =>
    (prepared ??= await compose({
      message: $("textarea").value,
      app: includeApp ? app : undefined,
      component: includeApp ? component : undefined,
      files: [...files],
    }));
  $("#export").onclick = async () => {
    busy = true;
    $("fieldset").disabled = true;
    try {
      const { archive } = await import("./archive.js");
      const link = document.createElement("a");
      link.href = URL.createObjectURL(await archive(frozen || (await draft())));
      link.download = "feedback.ufb";
      link.click();
      setTimeout(() => URL.revokeObjectURL(link.href), 30000);
    } catch (err) {
      status.textContent = err.message;
    } finally {
      busy = false;
      $("fieldset").disabled = Boolean(frozen);
    }
  };
  async function send() {
    if (busy) return;
    busy = true;
    $("fieldset").disabled = true;
    $("#close").disabled = true;
    retry.disabled = true;
    try {
      frozen ??= await draft();
      const receipt = await client.submit(frozen.manifest);
      status.textContent = "Received. Uploading evidence…";
      await client.resume(frozen, ({ artifact, offset, eta }) => {
        status.textContent =
          "Received · " +
          artifact.name +
          " · " +
          Math.floor((offset * 100) / artifact.size) +
          "% · " +
          eta +
          "s left";
      });
      $("h2").textContent = "Feedback sent";
      $("form").hidden = true;
      retry.style.display = "none";
      status.textContent =
        "Your submission was received. You can add a note in Sent.";
      $("#close").textContent = "Done";
      onSent?.(receipt);
    } catch (err) {
      status.textContent = err.message;
      if (frozen) {
        retry.hidden = false;
        retry.style.display = "inline-block";
      } else $("fieldset").disabled = false;
    } finally {
      busy = false;
      retry.disabled = false;
      $("#close").disabled = false;
    }
  }
  retry.onclick = send;
  $("form").onsubmit = (e) => {
    e.preventDefault();
    send();
  };
  dialog.oncancel = (e) => {
    if (busy) e.preventDefault();
  };
  $("#close").onclick = () => dialog.close();
  dialog.onclose = () => {
    clear();
    host.remove();
  };
  render();
  document.body.append(host);
  dialog.showModal();
  return dialog;
}
