import { present, selectedPageText } from "./web/embed.js";

const trigger = document.querySelector("#site-feedback");
const local = "http://127.0.0.1:57704/ufb/form";
const trusted =
  location.origin === "https://ufb.brandonbloom.name" ||
  (location.origin === "https://www.brandonbloom.name" &&
    location.pathname.startsWith("/universal-feedback/")) ||
  (["http://127.0.0.1:8787", "http://localhost:8787", "http://127.0.0.1:57704"].includes(location.origin) &&
    location.pathname !== "/demo.html");

// The local collector accepts one write. Never probe it, read back reports,
// follow redirects or attach credentials. Only explicit annotations include page targets.
async function send(report) {
  const fields = ["message", "subject", "subjectSource", "app", "component", "reportingApp", "reportingAppVersion"];
  const data = new FormData();
  for (const field of fields) {
    // A form gives files new IDs, so send filenames in place of references.
    const value = field === "message" ? report.text : report[field];
    if (value !== undefined) data.append(field, value);
  }
  for (const { file } of report.files) data.append("file", file);
  const request = new Request(local, {
    method: "POST",
    credentials: "omit",
    redirect: "error",
    referrerPolicy: "no-referrer",
    headers: { "Idempotency-Key": report.id },
    body: data,
    signal: AbortSignal.timeout(30000),
  });
  const max = 8 * 1024 ** 2;
  if (report.files.reduce((n, { file }) => n + file.size, 0) > max ||
      (await request.clone().blob()).size > max)
    throw Error("The local form accepts up to 8 MiB. Save a bundle for larger reports.");
  try {
    const response = await fetch(request);
    if (response.ok) {
      // A send-only endpoint can acknowledge delivery without a receipt.
      if (response.headers.get("content-type")?.startsWith("application/json"))
        return response.json().catch(() => undefined);
      return;
    }
  } catch {
    // The user can keep the report even if local network access is denied.
  }
  throw Error("Delivery was not confirmed. Check the local collector and browser permissions, then retry or save a bundle.");
}

async function extensionBridge() {
  const bridge = await import("./web/bridge.js");
  return await bridge.extensionAvailable() ? bridge : null;
}

// Pointer focus may clear the selection before click. Keyboard activation
// always uses the selection at click time.
let selection;
trigger.onpointerdown = (event) => {
  if (event.isPrimary && event.button === 0)
    selection = selectedPageText() ?? "";
};
trigger.onpointercancel = trigger.onpointerleave = () => { selection = undefined; };
trigger.hidden = false;

// Keep the same button and its keyboard position as the page scrolls.
const slot = trigger.closest(".feedback-slot");
if (slot && "IntersectionObserver" in window) {
  new IntersectionObserver(([entry]) => {
    const floating = !entry.isIntersecting && entry.boundingClientRect.bottom <= 0;
    if (floating) {
      slot.style.width = `min(${entry.boundingClientRect.width}px, 12vw)`;
      slot.style.height = entry.boundingClientRect.height + "px";
    } else {
      slot.style.width = slot.style.height = "";
    }
    trigger.classList.toggle("floating", floating);
  }).observe(slot);
}
trigger.onclick = async (event) => {
  const selectedText = event.detail ? selection : undefined;
  selection = undefined;
  trigger.disabled = true;
  try {
    const dialog = await present({
      selectedText,
      visualFeedback: { design: true },
      app: "Universal Feedback Bus",
      component: trigger.dataset.page,
      reportingApp: "UFB Docs",
      reportingAppVersion: trigger.dataset.version,
      extensionBridge: trigger.hasAttribute("data-bridge") ? extensionBridge : undefined,
      exportOnly: !trusted,
      delivery: trusted ? { url: local, send } : undefined,
    });
    dialog.addEventListener("close", () => {
      trigger.disabled = false;
      trigger.focus();
    }, { once: true });
  } catch {
    trigger.disabled = false;
    trigger.querySelector("span").textContent = "Retry feedback";
    trigger.title = "Unable to open feedback. Try again.";
  }
};
