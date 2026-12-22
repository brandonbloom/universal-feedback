import { emailDraft } from "./web/mail.js";
import { bindFileDrop, bindImagePaste, showSuccessfulSend } from "./web/draft-fields.js";
import { version, chunkBytes } from "./web/routes.js";
import { Client, confirmEvidence } from "./web/client.js";
import { recipientNotices } from "./web/send-checks.js";
import { bundleFilename } from "./web/archive.js";
import { discover, discoverDogfood } from "./web/discovery.js";
import { captureVisibleTab, maskScreenshot, selectedPageText, prepareTabReport } from "./web/extension.js";

const $ = (selector) => document.querySelector(selector);
const { tabs, scripting, extension } = globalThis.browser ?? globalThis.chrome;
const send = $("#send");
const site = $("#site");
let discovered, prepared, delivered, openingTab;
let draftRoute, attemptedRoute;
let lookupId = 0, lookingUp = false;
const docsForm = {
  url: "http://127.0.0.1:57704/ufb/form", method: "form", auth: "none",
  accepts: ["text", "files"], maxBodyBytes: 8 * 1024 ** 2, docs: true,
};

async function currentTab(tab) {
  const current = await activeTab().catch(() => null);
  return current?.id === tab.id && current.url === tab.url && !current.incognito;
}

async function lookup(initialTab) {
  const id = ++lookupId;
  discovered = undefined;
  lookingUp = true;
  site.textContent = "Checking this site…";
  update();
  try {
    const tab = initialTab ?? await activeTab();
    if (!tab?.id || tab.incognito || extension?.inIncognitoContext) throw Error();
    const page = new URL(tab.url);
    if (page.username || page.password) throw Error();
    let description;
    if (page.origin === "https://www.brandonbloom.name" &&
        page.pathname.startsWith("/universal-feedback/")) {
      description = { ...await discoverDogfood(page.href), delivery: [docsForm] };
    } else if (["http://localhost:8787", "http://127.0.0.1:8787"].includes(page.origin) &&
               page.pathname !== "/demo.html") {
      description = { delivery: [docsForm], sendChecks: [] };
    } else {
      if (page.protocol !== "https:" || !page.hostname.includes(".") ||
          /(?:^|\.)(?:localhost|local|internal|lan|home\.arpa)\.?$|^[\d.]+$/i.test(page.hostname))
        throw Error();
      description = await discover(page.origin);
    }
    if (!(await currentTab(tab))) throw Error();
    if (id !== lookupId) return;
    const delivery = description.delivery.filter(item => item.auth === "none");
    if (!delivery.length) {
      site.textContent = "Sign-in required. Save a bundle instead.";
      return;
    }
    discovered = { tab, delivery, sendChecks: description.sendChecks, organization: description.organization, name: description.name };
  } catch {
    if (id === lookupId) site.textContent = "No supported destination found. You can still save a bundle.";
  } finally {
    if (id === lookupId) {
      lookingUp = false;
      update();
    }
  }
}
$("#discover").onclick = () => lookup();

function compatible() {
  const options = discovered?.delivery.filter(({ accepts }) =>
    (accepts.includes("text") || !(message.value.trim() || subject.value.trim())) &&
    (accepts.includes("files") || !(included() || textIncluded() || clip || attachments.length)));
  if (!options) return;
  if (attemptedRoute) return options.find(item => sameRoute(item, attemptedRoute));
  return options.find(item => sameRoute(item, draftRoute)) ?? options[0];
}

function sameRoute(a, b) {
  return b?.url === a.url && b.method === a.method;
}

function invalidateDestination() {
  ++lookupId;
  lookingUp = false;
  discovered = undefined;
  site.textContent = "The page changed. Find the destination again.";
}

const subject = $("#report-subject");
const message = $("textarea");
const capture = $("#capture");
const save = $("#save");
const status = $("output");
const review = $("#review");
const canvas = $("canvas");
const selection = $("#selection");
const video = $("video");
const picker = $("#pick-video");
let clip;
let suggesting = false;
const snippet = $("#snippet-row");
const decisions = { image: null, text: null };
let selectedText;
let busy = false;
// A fresh screenshot participates in routing and Send checks, but only an
// explicit Include or manual capture can authorize local storage or page sharing.
const included = () => !review.hidden && decisions.image !== false;
const suggested = () => !review.hidden && decisions.image === null;
const confirmedImage = () => !review.hidden && decisions.image === true;
const textIncluded = () => !snippet.hidden && decisions.text === true;
function pendingSuggestions() {
  const pending = [];
  if (!snippet.hidden && decisions.text === null) pending.push("Selected text");
  return pending;
}
let start;
let request;
const confirmShare = $("#confirm-share");
let confirming = false;
const share = $("#share");
const cancelShare = $("#cancel-share");
const activeTab = async () => (await tabs.query({ active: true, currentWindow: true }))[0];

async function findRequest(tab) {
  try {
    const token = await tabs.sendMessage(tab.id, { type: "ufb:pending" }, { frameId: 0 });
    if (token && !tab.incognito && !extension?.inIncognitoContext) {
      request = { tab, token };
      $("#recipient").textContent = "Scripts on " + new URL(tab.url).origin +
        " can read and save this image, including any visible private details.";
      update();
    }
  } catch {
    // Other sites and browsers without messaging still support offline export.
  }
}

async function deliver(approved) {
  if (!request || busy || start || !confirmedImage()) return;
  busy = true;
  update();
  try {
    const { tab, token } = request;
    const current = await activeTab();
    if (current?.id !== tab.id || current.url !== tab.url) throw Error();
    const png = approved && canvas.toDataURL("image/png");
    const ok = await tabs.sendMessage(tab.id, { type: "ufb:share", token, png }, { frameId: 0 });
    if (ok !== true) throw Error();
    status.textContent = approved ? "Screenshot shared with page." : "Sharing canceled.";
  } catch {
    status.textContent = "Could not confirm sharing. Check the page or save a bundle.";
  } finally {
    request = undefined;
    busy = false;
    update();
    capture.focus();
  }
}

share.onclick = () => {
  if (!request || !confirmedImage()) return;
  confirming = true;
  update();
  cancelShare.focus();
};
confirmShare.onclick = () => confirming && deliver(true);
cancelShare.onclick = () => deliver(false);

function decide(items, choice) {
  if (busy || start || suggesting) return;
  for (const key of items) decisions[key] = choice;
  confirming = false;
  changed();
  status.textContent = "";
  update();
}

for (const action of ["include", "exclude"]) {
  for (const item of ["text", "image", "all"]) {
    $(`#${action}-${item}`).onclick = () =>
      decide(item === "all" ? ["text", "image"] : [item], action === "include");
  }
}

function renderRecipient(destination) {
  const details = $("#address");
  const names = $("#names");
  send.textContent = destination?.email ? "Save email draft" : "Send";
  details.hidden = !destination;
  if (!destination) {
    details.open = false;
    names.replaceChildren();
    $("#origin").textContent = $("#endpoint").textContent = $("#method").textContent = "";
    if (discovered) site.textContent = attemptedRoute
      ? "The original destination is unavailable. Save a bundle or retry discovery."
      : "This site cannot accept everything in the draft.";
    return;
  }
  site.textContent = "";
  $("#route-label").textContent = destination.docs ? "Local collector" : "To";
  $("#origin").textContent = destination.email ?? new URL(destination.url).origin;
  $("#endpoint").textContent = destination.url;
  $("#method").textContent = destination.email ? "Open the .eml file in your mail app to send." : destination.method === "form"
    ? (included() ? "Form · Screenshot sent as a file" : "Form")
    : "Resumable upload";
  names.replaceChildren();
  // The site supplies these labels. They never determine the delivery origin.
  const labels = [discovered.organization, discovered.name].filter(Boolean);
  if (labels.length) names.append("Site labels · ");
  for (const [index, label] of labels.entries()) {
    if (index) names.append(" · ");
    const text = document.createElement("bdi");
    text.textContent = label;
    names.append(text);
  }
}

function update() {
  $("#sharing").hidden = !request || !confirmedImage();
  if (!included() || start) confirming = false;
  share.hidden = confirming;
  confirmShare.hidden = !confirming;
  share.disabled = confirmShare.disabled = cancelShare.disabled = busy || !!start;
  const items = [];
  if (message.value.trim()) items.push("Note");
  if (textIncluded()) items.push("Selected text");
  if (included()) items.push("Screenshot");
  if (clip) items.push("Video");
  if (attachments.length) items.push(attachments.length === 1 ? "1 file" : attachments.length + " files");
  $("#attach").disabled = !canAttach();
  for (const button of fileList.querySelectorAll("button")) button.disabled = !canAttach();
  $("#contents").textContent = items.join(" + ") || "Add a note or attachment";
  capture.setAttribute("aria-expanded", String(!review.hidden));
  capture.disabled = busy || !!start || suggesting;
  $("#suggestions").hidden = review.hidden && snippet.hidden;
  for (const button of document.querySelectorAll(".choices button")) {
    button.disabled = busy || !!start || suggesting;
  }
  for (const [item, choice] of Object.entries(decisions)) {
    $("#include-" + item).setAttribute("aria-pressed", String(choice === true || (item === "image" && suggested())));
    $("#exclude-" + item).setAttribute("aria-pressed", String(choice === false));
  }
  review.classList.toggle("suggestion", !confirmedImage());
  $("#instructions").textContent = suggested()
    ? "Selected by default. Choose ＋ to mask or keep in drafts."
    : included()
    ? "Drag to black out private details. Remove and recapture to undo."
    : "Excluded. Choose ＋ to add and mask.";
  $("#video").textContent = clip ? "Remove video" : "Add video";
  $("#video").disabled = busy || !!start;
  $("#capture span").textContent = review.hidden ? "Capture visible tab" : "Remove screenshot";
  $("#open").disabled = busy || !!start || suggesting || writing;
  $("#more").disabled = busy || !!start || suggesting;
  $("#restore-draft").disabled = $("#delete-draft").disabled = writing || busy;
  $("#back").disabled = busy || writing;
  $("#save-draft").disabled = busy || !database || writing || (!message.value.trim() && !subject.value.trim() && !confirmedImage() && !textIncluded() && !clip && !attachments.length);
  $("#autosave").disabled = busy || !database || writing;
  save.disabled = busy || suggesting || !!start || !items.length;
  const destination = compatible();
  if (items.length && destination) draftRoute ??= destination;
  renderRecipient(destination);
  send.disabled = save.disabled || !destination || delivered === destination.url;
  $("#discover").disabled = busy || lookingUp;

  remember.disabled = !canRemember || busy;
  subject.readOnly = message.readOnly = busy;
}

subject.oninput = message.oninput = () => {
  changed();
  status.textContent = "";
  update();
};

$("#video").onclick = () => {
  if (!clip) return picker.click();
  setClip();
  changed();
  status.textContent = "";
  update();
};

let attachments = [];
const fileList = $("#file-list");
const canAttach = () => !busy && !start && !suggesting && !confirming && recent.hidden;
const filePicker = $("#files");
$("#attach").onclick = () => filePicker.click();
filePicker.onchange = () => {
  const chosen = [...filePicker.files];
  filePicker.value = "";
  addFiles(chosen);
};
bindImagePaste(message, canAttach, addFiles);
bindFileDrop(document, {
  enabled: canAttach,
  highlight: $(".editor"),
  onFiles: addFiles,
  onError: message => { status.textContent = message; },
});

async function addFiles(chosen) {
  if (!chosen.length || !canAttach()) return;
  const all = [...attachments, ...chosen];
  if (all.length + Number(included()) + Number(textIncluded()) + Number(!!clip) > 16 ||
      all.reduce((sum, file) => sum + file.size, clip?.size || 0) > 128 * 1024 ** 2) {
    status.textContent = "Choose up to 16 files totaling 128 MiB or less.";
    return;
  }
  if (chosen.some(file => !file.size || !file.name.trim() || [...file.name].length > 128 ||
      /[\\/\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]/u.test(file.name))) {
    status.textContent = "Choose nonempty files with plain names up to 128 characters.";
    return;
  }
  busy = true;
  update();
  try {
    // Snapshot before preview or persistence. Never reread a modified disk file.
    const copies = [];
    for (const file of chosen)
      copies.push(new File([await file.arrayBuffer()], file.name, { type: file.type }));
    attachments.push(...copies);
    filesChanged();
  } catch {
    status.textContent = "Could not read the selected files. Choose them again.";
  } finally {
    busy = false;
    update();
  }
}

function filesChanged() {
  renderFiles();
  changed();
  status.textContent = "";
  update();
}

function fileSize(bytes) {
  if (bytes < 1000) return bytes + " B";
  return new Intl.NumberFormat(undefined, { maximumFractionDigits: 1 }).format(
    bytes / (bytes < 1e6 ? 1000 : 1e6)
  ) + (bytes < 1e6 ? " KB" : " MB");
}

function fileShelf(label, list) {
  if (!list.childElementCount) return;
  const group = document.createElement("details");
  group.open = true;
  const summary = document.createElement("summary");
  summary.textContent = label + " · " + list.childElementCount;
  group.append(summary, list);
  fileList.append(group);
}

function imagePreview(file) {
  const zoom = document.createElement("button");
  zoom.className = "zoom";
  zoom.setAttribute("aria-label", "Preview " + file.name);
  const image = document.createElement("img");
  image.alt = file.name;
  // The popup permits data: images and blob: video. Keep its policy intact.
  const reader = new FileReader();
  image.onerror = reader.onerror = () => zoom.replaceWith("Preview unavailable.");
  reader.onload = () => {
    if (image.isConnected) image.src = reader.result;
  };
  reader.readAsDataURL(file);
  zoom.append(image);
  zoom.onclick = () => {
    const viewer = document.createElement("dialog");
    viewer.className = "viewer";
    viewer.setAttribute("aria-label", file.name);
    viewer.append(image.cloneNode());
    viewer.onclick = () => viewer.close();
    viewer.onclose = () => viewer.remove();
    document.body.append(viewer);
    viewer.showModal();
  };
  return zoom;
}

function renderFiles() {
  for (const item of fileList.querySelectorAll("video")) URL.revokeObjectURL(item.src);
  fileList.replaceChildren();
  $("#attachments").hidden = !attachments.length;
  const media = document.createElement("div");
  media.className = "media";
  const files = document.createElement("div");
  files.className = "files";
  attachments.forEach((file, index) => {
    const row = document.createElement("article");
    const heading = document.createElement("header");
    const name = document.createElement("bdi");
    name.textContent = file.name;
    const size = document.createElement("small");
    size.textContent = fileSize(file.size);
    const remove = document.createElement("button");
    remove.className = "remove-file";
    remove.textContent = "×";
    remove.setAttribute("aria-label", "Remove " + file.name);
    remove.onclick = () => {
      const position = Array.from(fileList.querySelectorAll(".remove-file")).indexOf(remove);
      attachments.splice(index, 1);
      filesChanged();
      (fileList.querySelectorAll(".remove-file")[position] ?? $("#attach")).focus();
    };
    heading.append(name, size, remove);
    row.append(heading);
    if (/^image\/(png|jpeg|gif|webp)$/.test(file.type)) {
      row.prepend(imagePreview(file));
      media.append(row);
      return;
    }
    if (/^video\/(mp4|webm|quicktime)$/.test(file.type)) {
      const player = document.createElement("video");
      player.controls = player.playsInline = true;
      player.setAttribute("aria-label", file.name);
      player.preload = "metadata";
      player.src = URL.createObjectURL(file);
      row.prepend(player);
      media.append(row);
      return;
    }
    if (["text/plain", "application/json"].includes(file.type)) {
      const preview = document.createElement("pre");
      preview.tabIndex = 0;
      file.slice(0, 2048).text().then(text => {
        preview.textContent = text + (file.size > 2048 ? "…" : "");
      }).catch(() => { preview.textContent = "Preview unavailable"; });
      row.append(preview);
    }
    files.append(row);
  });
  fileShelf("Media", media);
  fileShelf("Files", files);
}

function setClip(file) {
  URL.revokeObjectURL(video.src);
  video.removeAttribute("src");
  video.load();
  $("#clip").hidden = true;
  videoCopy = undefined;
  clip = file;
  if (!file) return;
  $("#filename").textContent = file.name + " · " + fileSize(file.size);
  video.onerror = () => {
    if (clip) status.textContent = "Preview unavailable. Check the video before saving.";
  };
  video.src = URL.createObjectURL(file);
  $("#clip").hidden = false;
}
picker.onchange = () => {
  const file = picker.files[0];
  picker.value = "";
  if (!file || busy || start) return;
  if (!/^video\/(mp4|webm|quicktime)$/.test(file.type) || !file.size || file.size > 128 * 1024 ** 2) {
    status.textContent = "Choose a nonempty MP4, WebM or MOV up to 128 MiB.";
    return;
  }
  setClip(file);
  changed();
  status.textContent = "";
  update();
};

// The toolbar gesture grants activeTab on supported pages. Never suggest
// browser UI, file URLs, private windows, or a different tab after navigation.
async function suggestEvidence() {
  suggesting = true;
  update();
  try {
    const tab = await activeTab();
    if (tab?.incognito) {
      canRemember = false;
      remember.checked = false;
    }
    if (!tab?.id || tab.incognito || extension?.inIncognitoContext || !/^https?:\/\//i.test(tab.url)) return;
    openingTab = tab;
    lookup(tab);
    const [image, text] = await Promise.allSettled([
      captureVisibleTab(tabs, canvas),
      scripting?.executeScript?.({ target: { tabId: tab.id, frameIds: [0] }, func: selectedPageText }),
    ]);
    const current = await activeTab();
    if (current?.id !== tab.id || current.url !== tab.url) return;
    const result = text.status === "fulfilled" && text.value?.[0]?.result;
    if (typeof result === "string" && result.length <= 16384 && result.trim()) {
      selectedText = result;
      $("#snippet").textContent = result;
      snippet.hidden = false;
    }
    if (image.status === "fulfilled") {
      review.hidden = false;
      await findRequest(tab);
    }
  } catch {
    // Missing access never blocks a text-only report or an explicit retry.
  } finally {
    if (review.hidden) canvas.width = canvas.height = 0;
    suggesting = false;
    update();
  }
}

capture.onclick = async () => {
  if (suggesting || busy || start) return;
  status.textContent = "";
  if (!review.hidden) {
    canvas.width = canvas.height = 0;
    image = undefined;
    decisions.image = null;
    review.hidden = true;
    changed();
    update();
    return;
  }
  busy = true;
  update();
  try {
    request = undefined;
    const tab = await activeTab();
    await captureVisibleTab(tabs, canvas);
    const current = await activeTab();
    if (!tab?.id || current?.id !== tab.id || current.url !== tab.url) throw Error();
    await findRequest(tab);
    image = undefined;
    decisions.image = true;
    review.hidden = false;
    changed();
  } catch {
    status.textContent = "Capture failed. Try again or save just your note.";
  } finally {
    busy = false;
    update();
  }
};

// Normalize preview coordinates before mapping them to bitmap pixels.
function point(event) {
  const rect = canvas.getBoundingClientRect();
  return {
    id: event.pointerId,
    x: Math.max(0, Math.min(1, (event.clientX - rect.left) / rect.width)),
    y: Math.max(0, Math.min(1, (event.clientY - rect.top) / rect.height)),
  };
}

canvas.onpointerdown = (event) => {
  if (!confirmedImage() || busy || start || event.button !== 0) return;
  canvas.setPointerCapture(event.pointerId);
  start = point(event);
  status.textContent = "";
  update();
};

canvas.onpointermove = canvas.onpointerup = (event) => {
  if (event.pointerId !== start?.id) return;
  const end = point(event);
  const left = Math.min(start.x, end.x);
  const top = Math.min(start.y, end.y);
  const right = Math.max(start.x, end.x);
  const bottom = Math.max(start.y, end.y);
  if (event.type === "pointermove") {
    selection.style.inset = `${top * 100}% ${(1 - right) * 100}% ${(1 - bottom) * 100}% ${left * 100}%`;
    selection.hidden = false;
    return;
  }
  if (right > left && bottom > top) {
    maskScreenshot(canvas, { left, top, right, bottom });
    image = undefined;
    changed();
    status.textContent = "Area masked.";
  }
  finishDrag(event);
};

function finishDrag(event) {
  if (event.pointerId !== start?.id) return;
  selection.hidden = true;
  start = undefined;
  update();
}
canvas.onpointercancel = canvas.onlostpointercapture = finishDrag;

// Serialized by scripting.executeScript into the top frame's isolated world.
// Only this fixed endpoint accepts the docs Origin. Never expose a response body.
async function postDocs(expected, key, contentType, encoded) {
  if (location.href !== expected) return false;
  const host = location.origin;
  if (!(host === "https://www.brandonbloom.name" && location.pathname.startsWith("/universal-feedback/")) &&
      !(["http://localhost:8787", "http://127.0.0.1:8787"].includes(host) && location.pathname !== "/demo.html"))
    return false;
  const body = Uint8Array.from(atob(encoded), c => c.charCodeAt(0));
  const response = await fetch("http://127.0.0.1:57704/ufb/form", {
    method: "POST", credentials: "omit", redirect: "error", referrerPolicy: "no-referrer",
    headers: { "Idempotency-Key": key, "Content-Type": contentType },
    body, signal: AbortSignal.timeout(30000),
  });
  return response.ok;
}

async function checkTab(tab) {
  if (!(await currentTab(tab))) {
    invalidateDestination();
    throw Error(site.textContent);
  }
}

// A successful form write is final even when its optional receipt is unusable.
// Bound untrusted replies and never follow receipt URLs or render their markup.
async function formReference(response) {
  if (!response.body || !response.headers.get("content-type")?.startsWith("application/json")) return;
  const reader = response.body.getReader();
  const timeout = setTimeout(() => reader.cancel().catch(() => {}), 3000);
  try {
    const bytes = new Uint8Array(8192);
    let size = 0;
    while (true) {
      const { value, done } = await reader.read();
      if (done) break;
      if (size + value.length > bytes.length) return;
      bytes.set(value, size);
      size += value.length;
    }
    const id = JSON.parse(new TextDecoder().decode(bytes.subarray(0, size)))?.id;
    if (typeof id === "string" && /^[A-Za-z0-9._-]{1,128}$/.test(id)) return id;
  } catch {
    return;
  } finally {
    clearTimeout(timeout);
    reader.cancel().catch(() => {});
  }
}

async function submitReport(report, destination, tab) {
  const { files, id } = report;
  const size = files.reduce((total, { file }) => total + file.size, 0);
  const tooLarge = Error("This destination cannot accept the full report. Save a bundle instead.");
  await checkTab(tab);
  if (destination.method === "resumable") {
    const client = Client.forDestination(destination);
    const limits = await client.capabilities();
    if (limits.ufb !== version || (size && (!limits.features?.includes("offset-upload") ||
        !Number.isSafeInteger(limits.maxBytes) || size > limits.maxBytes ||
        (limits.chunkBytes && limits.chunkBytes < Math.min(size, chunkBytes))))) throw tooLarge;
    await checkTab(tab);
    return (await report.send(client)).id;
  }
  const body = new FormData();
  for (const key of ["message", "subject"]) if (report[key]) body.append(key, report[key]);
  for (const { file } of files) body.append("file", file);
  const request = new Request(destination.url, {
    method: "POST", body, headers: { "Idempotency-Key": id },
    credentials: "omit", redirect: "error", referrerPolicy: "no-referrer",
    signal: AbortSignal.timeout(30000),
  });
  const max = destination.maxBodyBytes;
  if (size > max) throw tooLarge;
  const payload = max && await request.clone().blob();
  if (payload?.size > max) throw tooLarge;
  if (destination.docs) {
    const encoded = await new Promise((resolve, reject) => {
      const reader = new FileReader();
      reader.onload = () => resolve(reader.result.split(",")[1]);
      reader.onerror = () => reject(reader.error);
      reader.readAsDataURL(payload);
    });
    await checkTab(tab);
    const [result] = await scripting.executeScript({
      target: { tabId: tab.id, frameIds: [0] }, func: postDocs,
      args: [tab.url, id, request.headers.get("Content-Type"), encoded],
    });
    if (result?.result !== true) throw Error("Local delivery not confirmed. Check the collector and browser permissions.");
  } else {
    await checkTab(tab);
    const response = await fetch(request);
    if (!response.ok) throw Error("Delivery returned " + response.status + ".");
    return formReference(response);
  }
}

send.onclick = () => finish(true);
save.onclick = () => finish(false);
async function finish(sending) {
  const destination = compatible();
  if (busy || (sending && !destination)) return;
  const target = discovered;
  const email = sending && destination.email;
  let revision;
  function suggestionActions(dialog) {
    if (!pendingSuggestions().length && !suggested()) return;
    const actions = document.createElement("div");
    actions.className = "choices";
    function offer(label, keys, include) {
      const button = document.createElement("button");
      button.textContent = label;
      button.onclick = () => {
        revision = () => decide(keys, include);
        dialog.close();
      };
      actions.append(button);
    }
    if (pendingSuggestions().length) offer("Add selection", ["text"], true);
    if (suggested()) offer("Exclude screenshot", ["image"], false);
    if (suggested() && pendingSuggestions().length) offer("Add all", ["image", "text"], true);
    dialog.append(actions);
  }
  busy = true;
  update();
  try {
    const types = attachments.map(file => file.type);
    if (included()) types.push("image/png");
    if (textIncluded()) types.push("text/plain");
    if (clip) types.push(clip.type);
    if (target && !(await currentTab(target.tab))) {
      invalidateDestination();
      if (sending) throw Error(site.textContent);
    }
    const notices = [];
    const action = email ? "Save email draft" : suggested() ? (sending ? "Send with screenshot" : "Save with screenshot") : undefined;
    if (suggested())
      notices.push("Screenshot selected by default. It may show private details. Return to the draft to mask or exclude it.");
    if (sending && attachments.length) {
      notices.push(...recipientNotices({
        recipient: destination.email ?? new URL(destination.url).origin, files: attachments.length,
      }));
    }
    if (sending && !destination.docs) {
      const recipient = destination.email ?? new URL(destination.url).origin;
      if (!openingTab || target.tab.id !== openingTab.id || target.tab.url !== openingTab.url)
        notices.push("This draft came from a different page or a saved copy. Check the recipient before sending to " + recipient + ".");
      else if (draftRoute && !sameRoute(destination, draftRoute))
        notices.push("The destination changed. Check the new address before sending to " + destination.url + ".");
      notices.push(...recipientNotices({ recipient, message: message.value, subject: subject.value }));
      if (textIncluded() || included() || clip) {
        const evidence = [textIncluded() && "selected text", included() && "screenshot", clip && "video"].filter(Boolean);
        notices.push("Check these items for private details before sharing with " + recipient + " · " + evidence.join(", ") + ".");
      }
    }
    if (!(await confirmEvidence(message.value, types, document.body, pendingSuggestions(), [], discovered?.sendChecks, notices, action, suggestionActions))) return;
    status.textContent = sending && !email ? "Sending feedback…" : "Preparing download…";
    prepared ??= await prepareTabReport({
      message: message.value,
      subject: subject.value.trim() || undefined,
      canvas: included() ? canvas : undefined,
      selectedText: textIncluded() ? selectedText : undefined,
      video: clip,
      attachments,
    });
    if (sending && !email) {
      attemptedRoute = draftRoute = destination;
      const reference = await submitReport(prepared, destination, target.tab);
      delivered = destination.url;
      let counter = null;
      try {
        if (canRemember && remember.checked) counter = localStorage;
      } catch {
        // A disabled history store must never turn a successful send into a retry.
      }
      showSuccessfulSend(status, reference || prepared.id, !reference, counter);
      rememberFeedback(new URL(destination.url).origin);
      return;
    }
    const bundle = await prepared.export();
    const link = document.createElement("a");
    link.href = URL.createObjectURL(email ? await emailDraft({
      email, subject: prepared.subject, message: prepared.message, bundle,
    }) : bundle);
    link.download = email ? "feedback.eml" : bundleFilename(subject.value);
    link.click();
    setTimeout(() => URL.revokeObjectURL(link.href), 30000);
    if (email) {
      status.textContent = "Email draft requested. Nothing sent.";
      return;
    }
    status.textContent = "Download requested. Check your downloads before closing.";
    rememberFeedback();
  } catch (err) {
    status.textContent = err.message + (sending && !email ? " Draft kept. Retry without editing or save a bundle." : "");
  } finally {
    busy = false;
    update();
    // Recompute routing, sensitivity checks and draft bytes before another send.
    revision?.();
  }
}

const historyKey = "ufb.exports";
// An export-only opt-in does not grant permission to retain recipients.
const preferenceKey = "ufb.rememberFeedback";
const remember = $("#remember");
const recent = $("#recent");
const clear = $("#clear");
const list = $("#exports");

let canRemember = false;
try {
  if (!extension?.inIncognitoContext) {
    remember.checked = localStorage.getItem(preferenceKey) === "yes";
    canRemember = true;
  }
} catch {
  // Storage restrictions must never block saving a bundle.
}

remember.onchange = () => {
  try {
    localStorage.setItem(preferenceKey, remember.checked ? "yes" : "no");
  } catch {
    status.textContent = "Could not save the history preference.";
  }
};

function rememberFeedback(recipient) {
  if (!canRemember || !remember.checked) return;
  try {
    const entry = {
      subject: subject.value.trim(),
      message: message.value.trim(),
      screenshot: included(),
      selection: textIncluded(),
      video: !!clip,
      recipient,
      date: Date.now(),
    };
    localStorage.setItem(historyKey, JSON.stringify([entry, ...readHistory()].slice(0, 10)));
  } catch {
    status.append(" Could not update local history.");
  }
}

function readHistory() {
  const entries = JSON.parse(localStorage.getItem(historyKey) ?? "[]");
  return entries.slice(0, 10);
}

function renderHistory() {
  list.replaceChildren();
  clear.hidden = true;
  if (!canRemember) {
    list.textContent = "Local history is unavailable in this window.";
    return;
  }
  try {
    const entries = readHistory();
    if (!entries.length) {
      list.textContent = "No exports or sent feedback recorded. Enable history in the draft to remember future entries.";
      return;
    }
    for (const entry of entries) {
      const row = document.createElement("details");
      const summary = document.createElement("summary");
      summary.textContent = (entry.subject ?? entry.title) || entry.message.split("\n")[0].slice(0, 80) || (entry.screenshot ? "Screenshot" : entry.video ? "Video" : "Feedback");
      const time = document.createElement("time");
      time.textContent = (entry.recipient ? "Sent to " + entry.recipient : "Download requested") +
        " · " + new Date(entry.date).toLocaleString();
      summary.append(time);
      const body = document.createElement("article");
      body.textContent = entry.message;
      row.append(summary, body);
      const files = [entry.screenshot && "screenshot.png", entry.selection && "selection.txt", entry.video && "Video"].filter(Boolean);
      if (files.length) {
        const attachment = document.createElement("p");
        attachment.textContent = files.join(" · ") + (entry.recipient ? " · Sent" : " · Available in the bundle");
        row.append(attachment);
      }
      list.append(row);
    }
  } catch {
    list.textContent = "Could not read feedback history.";
  }
  clear.hidden = false;
}

$("#open").onclick = () => {
  renderHistory();
  $("main").hidden = $("footer").hidden = true;
  video.pause();
  recent.hidden = false;
  $("#back").focus();
};

$("#back").onclick = () => {
  recent.hidden = true;
  $("main").hidden = $("footer").hidden = false;
  update();
  message.focus();
};

clear.onclick = () => {
  try {
    localStorage.removeItem(historyKey);
    localStorage.removeItem("ufb.sentCount");
    renderHistory();
    $("#back").focus();
  } catch {
    list.textContent = "Could not clear feedback history.";
  }
};

$("#studio").onclick = async () => {
  try {
    await tabs.create({ url: "http://127.0.0.1:57704/app/#recent" });
  } catch {
    $("#studio-note").textContent = "Could not open local Studio. Your draft is still here.";
  }
};

// Keep the editable copy separate from feedback history. A fresh popup never
// mixes a saved report with a new tab's suggestions or sharing request.
const more = $("#more");
const actions = $("#draft-actions");
const autosave = $("#autosave");
const storage = $("#draft-status");
let database;
let savedDraft;
let editingSaved = false;
let writing = false;
let revision = 0;
let image;
let videoCopy;

function showActions(open) {
  actions.hidden = !open;
  more.setAttribute("aria-expanded", String(open));
  if (!open) more.focus();
}

more.onclick = () => showActions(actions.hidden);
document.addEventListener("keydown", (event) => {
  if (event.key === "Escape" && !actions.hidden) showActions(false);
});
document.addEventListener("click", (event) => {
  if (!actions.hidden && !event.target.closest(".split")) {
    actions.hidden = true;
    more.setAttribute("aria-expanded", "false");
  }
});

function draftLabel() {
  $("#saved-draft").hidden = !savedDraft;
  $("#draft-label").textContent = savedDraft
    ? (savedDraft.subject.trim() || savedDraft.message.trim() || "Attachments").slice(0, 100) : "";
}

function openDraftStore() {
  const unavailable = () => {
    database = undefined;
    $("#retention").textContent = "Draft storage unavailable. Save a bundle before closing.";
    update();
  };
  if (!canRemember) return unavailable();
  try {
    const request = indexedDB.open("ufb-popup", 1);
    request.onupgradeneeded = () => request.result.createObjectStore("drafts");
    request.onerror = unavailable;
    request.onsuccess = () => {
      const read = request.result.transaction("drafts").objectStore("drafts").get("current");
      read.onerror = unavailable;
      read.onsuccess = () => {
        database = request.result;
        savedDraft = read.result;
        if (savedDraft) savedDraft.subject ??= savedDraft.title ?? "";
        draftLabel();
        if (savedDraft) storage.textContent = "Saved draft available in Open… New edits are temporary.";
        update();
      };
    };
  } catch {
    unavailable();
  }
}

function changed() {
  attemptedRoute = prepared = delivered = undefined;
  if (autosave.checked) persist();
  else if (editingSaved) storage.textContent = "Unsaved changes. Save Draft again to keep them.";
}

function persist(remove = false, dismiss = false) {
  if (dismiss) busy = true;
  // Cache only included evidence. Reuse immutable blobs across text edits.
  const ticket = ++revision;
  const snapshot = {
    message: message.value, subject: subject.value, automatic: autosave.checked,
    text: textIncluded() ? selectedText : undefined,
    attachments: [...attachments],
  };
  const withImage = confirmedImage();
  writing = true;
  storage.textContent = remove ? "Deleting draft…" : "Saving draft…";
  $("#restore-error").textContent = "";
  update();
  const failed = () => {
    if (ticket !== revision) return;
    writing = false;
    if (dismiss) busy = false;
    image = videoCopy = undefined;
    if (remove) $("#restore-error").textContent = "Could not delete the draft.";
    storage.textContent = "Could not update the draft. An older copy may remain. Save a bundle.";
    update();
  };
  try {
    if (!withImage || remove) image = undefined;
    if (!clip || remove) videoCopy = undefined;
    if (!remove && withImage && !image) {
      image = new Promise(resolve => canvas.toBlob(resolve, "image/png"));
    }
    if (!remove && clip && !videoCopy) {
      const file = clip;
      videoCopy = file.arrayBuffer().then(bytes => new File([bytes], file.name, { type: file.type }));
    }
    Promise.all(remove ? [] : [image, videoCopy]).then(([png, file]) => {
      if (ticket !== revision) return;
      if (!remove && withImage && !png) throw Error();
      const draft = remove ? undefined : { ...snapshot, png, file };
      const tx = database.transaction("drafts", "readwrite");
      const drafts = tx.objectStore("drafts");
      if (draft) drafts.put(draft, "current");
      else drafts.delete("current");
      tx.onabort = failed;
      tx.oncomplete = () => {
        if (ticket !== revision) return;
        savedDraft = draft;
        editingSaved = !!draft;
        draftLabel();
        writing = false;
        if (dismiss) busy = false;
        storage.textContent = !draft ? "Draft deleted. Edits are temporary." :
          draft.automatic ? "Draft autosaved on this device." : "Draft saved once. Further edits are temporary.";
        update();
        if (dismiss) window.close();
      };
    }).catch(failed);
  } catch {
    failed();
  }
}

function canReplace() {
  return !savedDraft || editingSaved || confirm("Replace the saved draft on this device?");
}

$("#save-draft").onclick = () => {
  if (!canReplace()) return;
  showActions(false);
  persist(false, true);
};

autosave.onchange = () => {
  if (!autosave.checked) {
    if (editingSaved) persist();
    return;
  }
  if (!canReplace()) {
    autosave.checked = false;
    return;
  }
  persist();
};

$("#delete-draft").onclick = () => {
  if (busy || writing || !confirm("Delete the saved draft and its local attachments?")) return;
  autosave.checked = false;
  persist(true);
};

$("#restore-draft").onclick = async () => {
  if (!savedDraft || busy || writing) return;
  if ((message.value || subject.value || confirmedImage() || textIncluded() || clip || attachments.length) &&
      !confirm("Replace this open draft with the saved copy?")) return;
  busy = true;
  update();
  try {
    const draft = savedDraft;
    const bitmap = draft.png && await createImageBitmap(draft.png);
    invalidateDestination();
    draftRoute = attemptedRoute = openingTab = undefined;
    request = prepared = delivered = undefined;
    $("#site").textContent = "Choose Find destination for this restored draft.";
    confirming = false;
    subject.value = draft.subject;
    message.value = draft.message;
    selectedText = draft.text;
    snippet.hidden = !selectedText;
    $("#snippet").textContent = selectedText || "";
    decisions.text = selectedText ? true : null;
    canvas.width = bitmap?.width ?? 0;
    canvas.height = bitmap?.height ?? 0;
    if (bitmap) {
      canvas.getContext("2d").drawImage(bitmap, 0, 0);
      bitmap.close();
    }
    decisions.image = bitmap ? true : null;
    review.hidden = !bitmap;
    image = draft.png;
    attachments = draft.attachments ?? [];
    renderFiles();
    setClip(draft.file);
    videoCopy = draft.file;
    editingSaved = true;
    autosave.checked = draft.automatic;
    status.textContent = "";
    storage.textContent = draft.automatic ? "Draft restored with autosave." : "Draft restored. Further edits are temporary.";
    recent.hidden = true;
    $("main").hidden = $("footer").hidden = false;
  } catch {
    $("#restore-error").textContent = "Could not restore the saved draft.";
  } finally {
    busy = false;
    update();
    message.focus();
  }
};

suggestEvidence().then(openDraftStore);
