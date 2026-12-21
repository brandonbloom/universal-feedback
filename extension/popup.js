import { discover } from "./web/discovery.js";
import { compose } from "./web/client.js";
import { archive } from "./web/archive.js";

const $ = (selector) => document.querySelector(selector);
const tabs = (globalThis.browser ?? globalThis.chrome).tabs;
$("#discover").onclick = async () => {
  const site = $("#site");
  $("#discover").disabled = true;
  site.textContent = "Checking this site…";
  try {
    const [tab] = await tabs.query({ active: true, currentWindow: true });
    const page = new URL(tab.url);
    if (!["http:", "https:"].includes(page.protocol)) throw Error();
    const { delivery, tracker } = await discover(page.origin);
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
const message = $("textarea");
const capture = $("#capture");
const save = $("#save");
const status = $("output");
const review = $("section");
const canvas = $("canvas");
const selection = $("#selection");
let busy = false;
let start;

function update() {
  const items = [];
  if (message.value.trim()) items.push("Note");
  if (!review.hidden) items.push("Screenshot");
  $("#contents").textContent = items.join(" + ") || "Add a note or screenshot";
  capture.setAttribute("aria-expanded", String(!review.hidden));
  $("#capture span").textContent = review.hidden
    ? "Capture visible tab"
    : "Remove screenshot";
  capture.disabled = busy || !!start;
  save.disabled = busy || !!start || !items.length;
  message.readOnly = busy;
}

message.oninput = () => {
  status.textContent = "";
  update();
};

capture.onclick = async () => {
  status.textContent = "";
  if (!review.hidden) {
    canvas.width = canvas.height = 0;
    review.hidden = true;
    update();
    return;
  }
  busy = true;
  update();
  try {
    const image = new Image();
    image.src = await tabs.captureVisibleTab(undefined, {
      format: "png",
    });
    await image.decode();
    canvas.width = image.naturalWidth;
    canvas.height = image.naturalHeight;
    canvas.getContext("2d").drawImage(image, 0, 0);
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
  if (busy || start || event.button !== 0) return;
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
    // Round outwards so boundary pixels cannot retain partial coverage.
    const x = Math.floor(left * canvas.width);
    const y = Math.floor(top * canvas.height);
    const context = canvas.getContext("2d");
    context.fillStyle = "#000";
    context.fillRect(
      x,
      y,
      Math.ceil(right * canvas.width) - x,
      Math.ceil(bottom * canvas.height) - y,
    );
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
  status.textContent = "Preparing download…";
  try {
    const files = [];
    if (!review.hidden) {
      // Encode only the reviewed pixels. Never attach the capture data URL.
      const png = await new Promise((resolve) =>
        canvas.toBlob(resolve, "image/png"),
      );
      if (!png) throw Error("Could not encode screenshot. Remove it or retry.");
      files.push({
        profile: "screenshot",
        file: new File([png], "screenshot.png", { type: "image/png" }),
      });
    }
    const bundle = await compose({ message: message.value, files });
    const link = document.createElement("a");
    link.href = URL.createObjectURL(await archive(bundle));
    link.download = "feedback.ufb";
    link.click();
    setTimeout(() => URL.revokeObjectURL(link.href), 30000);
    status.textContent = "Download requested.";
  } catch (err) {
    status.textContent = err.message;
  } finally {
    busy = false;
    update();
  }
};

update();
