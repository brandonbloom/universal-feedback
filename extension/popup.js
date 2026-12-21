import { confirmEvidence } from "./web/client.js";
import { discover, discoverDogfood } from "./web/discovery.js";
import { captureVisibleTab, maskScreenshot, selectedPageText, tabBundle } from "./web/extension.js";

const $ = (selector) => document.querySelector(selector);
const { tabs, scripting, extension } = globalThis.browser ?? globalThis.chrome;
const handoff = $("#handoff");
const sender = $("#sender");
let saved = false;
let discovered;

sender.onclick = async () => {
  if (handoff.hidden || !saved || busy || start) return;
  try {
    await tabs.create({ url: "http://127.0.0.1:57704/app/" });
  } catch {
    status.textContent = "Could not open the local sender. Your bundle can still be imported manually.";
  }
};

$("#discover").onclick = async () => {
  const site = $("#site");
  discovered = undefined;
  handoff.hidden = true;
  $("#discover").disabled = true;
  site.textContent = "Checking this site…";
  try {
    const [tab] = await tabs.query({ active: true, currentWindow: true });
    const page = new URL(tab.url);
    if (!["http:", "https:"].includes(page.protocol)) throw Error();
    if (page.origin === "https://www.brandonbloom.name" &&
        page.pathname.startsWith("/universal-feedback/")) {
      const { delivery, sendChecks } = await discoverDogfood(page.href);
      if (delivery[0].url !== "http://127.0.0.1:57704/ufb") throw Error();
      discovered = { tab, sendChecks };
      site.textContent = "UFB test receiver on this device · " + delivery[0].url;
      handoff.hidden = false;
      return;
    }
    const { delivery, tracker, sendChecks } = await discover(page.origin);
    discovered = { tab, sendChecks };
    site.textContent =
      delivery
        .map(
          ({ url, accepts, auth }) =>
            url +
            " · " +
            accepts.join(", ") +
            (auth === "oauth2" ? " · Sign-in required" : ""),
        )
        .join(" · ") + (tracker ? " · Tracking available" : "");
  } catch {
    site.textContent =
      "No supported destination found. You can still save a bundle.";
  } finally {
    $("#discover").disabled = false;
  }
};
const title = $("#report-title");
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
const included = () => !review.hidden && decisions.image === true;
const textIncluded = () => !snippet.hidden && decisions.text === true;
function pendingSuggestions() {
  const pending = [];
  if (!snippet.hidden && decisions.text === null) pending.push("Selected text");
  if (!review.hidden && decisions.image === null) pending.push("Screenshot");
  return pending;
}
let start;
let request;
const confirmShare = $("#confirm-share");
let confirming = false;
const share = $("#share");
const cancelShare = $("#cancel-share");
const activeTab = async () => (await tabs.query({ active: true, currentWindow: true }))[0];

async function destinationChecks() {
  if (!discovered?.sendChecks.length) return [];
  const { tab, sendChecks } = discovered;
  const current = await activeTab().catch(() => null);
  if (current?.id === tab.id && current?.url === tab.url) return sendChecks;
  discovered = undefined;
  handoff.hidden = true;
  $("#site").textContent = "The page changed. Find the destination again to use its checks.";
  return [];
}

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
  if (!request || busy || start || !included()) return;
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
  if (!request || !included()) return;
  confirming = true;
  update();
  cancelShare.focus();
};
confirmShare.onclick = () => confirming && deliver(true);
cancelShare.onclick = () => deliver(false);

function decide(items, choice) {
  if (busy || start || suggesting) return;
  for (const key of items) decisions[key] = choice;
  saved = confirming = false;
  status.textContent = "";
  update();
}

for (const action of ["include", "exclude"]) {
  for (const item of ["text", "image", "all"]) {
    $(`#${action}-${item}`).onclick = () =>
      decide(item === "all" ? ["text", "image"] : [item], action === "include");
  }
}

function update() {
  $("#sharing").hidden = !request || !included();
  if (!included() || start) confirming = false;
  share.hidden = confirming;
  confirmShare.hidden = !confirming;
  share.disabled = confirmShare.disabled = cancelShare.disabled = busy || !!start;
  const items = [];
  if (message.value.trim()) items.push("Note");
  if (textIncluded()) items.push("Selected text");
  if (included()) items.push("Screenshot");
  if (clip) items.push("Video");
  $("#contents").textContent = items.join(" + ") || "Add a note, screenshot or video";
  capture.setAttribute("aria-expanded", String(!review.hidden));
  capture.disabled = busy || !!start || suggesting;
  $("#suggestions").hidden = review.hidden || snippet.hidden;
  for (const button of document.querySelectorAll(".choices button")) {
    button.disabled = busy || !!start || suggesting;
  }
  for (const [item, choice] of Object.entries(decisions)) {
    $("#include-" + item).setAttribute("aria-pressed", String(choice === true));
    $("#exclude-" + item).setAttribute("aria-pressed", String(choice === false));
  }
  review.classList.toggle("suggestion", !included());
  $("#instructions").textContent = included()
    ? "Drag to black out private details. Remove and recapture to undo."
    : "Not attached. Include to mask private details.";
  $("#video").textContent = clip ? "Remove video" : "Add video";
  $("#video").disabled = busy || !!start;
  $("#capture span").textContent = review.hidden ? "Capture visible tab" : "Remove screenshot";
  $("#open").disabled = busy || !!start;
  save.disabled = busy || suggesting || !!start || !items.length;
  sender.disabled = busy || !!start || !saved;
  remember.disabled = !canRemember || busy;
  title.readOnly = message.readOnly = busy;
}

title.oninput = message.oninput = () => {
  saved = false;
  status.textContent = "";
  update();
};

$("#video").onclick = () => {
  if (!clip) return picker.click();
  URL.revokeObjectURL(video.src);
  video.removeAttribute("src");
  video.load();
  $("#clip").hidden = true;
  clip = undefined;
  saved = false;
  status.textContent = "";
  update();
};
picker.onchange = () => {
  const file = picker.files[0];
  picker.value = "";
  if (!file || busy || start) return;
  if (!/^video\/(mp4|webm|quicktime)$/.test(file.type) || !file.size || file.size > 128 * 1024 ** 2) {
    status.textContent = "Choose a nonempty MP4, WebM or MOV up to 128 MiB.";
    return;
  }
  clip = file;
  saved = false;
  status.textContent = "";
  $("#filename").textContent = file.name + " · " + file.size.toLocaleString() + " bytes";
  video.onerror = () => {
    if (clip) status.textContent = "Preview unavailable. Check the video before saving.";
  };
  video.src = URL.createObjectURL(file);
  $("#clip").hidden = false;
  update();
};

// The toolbar gesture grants activeTab on supported pages. Never suggest
// browser UI, file URLs, private windows, or a different tab after navigation.
async function suggestEvidence() {
  suggesting = true;
  update();
  try {
    const tab = await activeTab();
    if (!tab?.id || tab.incognito || extension?.inIncognitoContext || !/^https?:\/\//i.test(tab.url)) return;
    const [image, text] = await Promise.allSettled([
      captureVisibleTab(tabs, canvas),
      scripting?.executeScript({ target: { tabId: tab.id, frameIds: [0] }, func: selectedPageText }),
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
    saved = false;
    canvas.width = canvas.height = 0;
    decisions.image = null;
    review.hidden = true;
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
    saved = false;
    decisions.image = true;
    review.hidden = false;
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
  if (!included() || busy || start || event.button !== 0) return;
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
    saved = false;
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

save.onclick = async () => {
  busy = true;
  update();
  try {
    const types = [];
    if (included()) types.push("image/png");
    if (textIncluded()) types.push("text/plain");
    if (clip) types.push(clip.type);
    const checks = await destinationChecks();
    if (!(await confirmEvidence(message.value, types, document.body, pendingSuggestions(), [], checks))) return;
    status.textContent = "Preparing download…";
    const bundle = await tabBundle({
      message: message.value,
      title: title.value.trim() || undefined,
      canvas: included() ? canvas : undefined,
      selectedText: textIncluded() ? selectedText : undefined,
      video: clip,
    });
    const link = document.createElement("a");
    link.href = URL.createObjectURL(bundle);
    link.download = "feedback.ufb";
    link.click();
    setTimeout(() => URL.revokeObjectURL(link.href), 30000);
    saved = true;
    status.textContent = "Download requested. Check your downloads before closing.";
    if (remember.checked) {
      try {
        const entry = {
          title: title.value.trim(),
          message: message.value.trim(),
          screenshot: included(),
          video: !!clip,
          date: Date.now(),
        };
        localStorage.setItem(historyKey, JSON.stringify([entry, ...readExports()].slice(0, 10)));
      } catch {
        status.textContent += " Could not update local history.";
      }
    }
  } catch (err) {
    status.textContent = err.message;
  } finally {
    busy = false;
    update();
  }
};

const historyKey = "ufb.exports";
const preferenceKey = "ufb.remember";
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

function readExports() {
  const entries = JSON.parse(localStorage.getItem(historyKey) ?? "[]");
  return entries.slice(0, 10);
}

function renderExports() {
  list.replaceChildren();
  clear.hidden = true;
  if (!canRemember) {
    list.textContent = "Local history is unavailable in this window.";
    return;
  }
  try {
    const entries = readExports();
    if (!entries.length) {
      list.textContent = "No exports recorded. Enable history in the draft to remember future exports.";
      return;
    }
    for (const entry of entries) {
      const row = document.createElement("details");
      const summary = document.createElement("summary");
      summary.textContent = entry.title || entry.message.split("\n")[0].slice(0, 80) || (entry.screenshot ? "Screenshot" : entry.video ? "Video" : "Feedback");
      const time = document.createElement("time");
      time.textContent = new Date(entry.date).toLocaleString();
      summary.append(time);
      const body = document.createElement("article");
      body.textContent = entry.message;
      row.append(summary, body);
      if (entry.screenshot) {
        const attachment = document.createElement("p");
        attachment.textContent = "screenshot.png · Available in the bundle";
        row.append(attachment);
      }
      if (entry.video) {
        const attachment = document.createElement("p");
        attachment.textContent = "Video · Available in the bundle";
        row.append(attachment);
      }
      list.append(row);
    }
  } catch {
    list.textContent = "Could not read export history.";
  }
  clear.hidden = false;
}

$("#open").onclick = () => {
  renderExports();
  $("main").hidden = $("footer").hidden = true;
  video.pause();
  recent.hidden = false;
  $("#back").focus();
};

$("#back").onclick = () => {
  recent.hidden = true;
  $("main").hidden = $("footer").hidden = false;
  message.focus();
};

clear.onclick = () => {
  try {
    localStorage.removeItem(historyKey);
    renderExports();
    $("#back").focus();
  } catch {
    list.textContent = "Could not clear export history.";
  }
};

$("#studio").onclick = async () => {
  try {
    await tabs.create({ url: "http://127.0.0.1:57704/app/#recent" });
  } catch {
    $("#studio-note").textContent = "Could not open local Studio. Your draft is still here.";
  }
};

suggestEvidence();
