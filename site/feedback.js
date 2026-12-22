import { present, selectedPageText } from "./web/embed.js";

const trigger = document.querySelector("#site-feedback");
const local = "http://127.0.0.1:57704/feedback";
const trusted =
  (location.origin === "https://www.brandonbloom.name" &&
    location.pathname.startsWith("/universal-feedback/")) ||
  (["http://127.0.0.1:8787", "http://localhost:8787", "http://127.0.0.1:57704"].includes(location.origin) &&
    location.pathname !== "/demo.html");

// Send only to the collector on this computer. Never probe it or attach credentials.
async function send(report) {
  const { sendReport, RefusedReport } = await import("./web/sink.js");
  try {
    return await sendReport({ send: { url: local, later: true } }, report, {
      transport: (url, options) => fetch(url, { ...options, signal: AbortSignal.timeout(120000) }),
    });
  } catch (error) {
    if (error instanceof RefusedReport) throw error;
    // The person can keep the report even if local network access is denied.
    throw Error("Couldn’t reach the collector on this computer. Check that it’s running and your browser’s permissions, then retry or save a copy.");
  }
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
      fields: { app: "UFB Docs", version: trigger.dataset.version, page: trigger.dataset.page },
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
