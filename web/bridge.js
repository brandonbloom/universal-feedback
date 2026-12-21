/** @module bridge */

function exchange(action, timeout) {
  return new Promise((resolve, reject) => {
    const id = crypto.randomUUID();
    const origin = location.origin;
    function finish(value) {
      clearTimeout(timer);
      window.removeEventListener("message", receive);
      if (value) resolve(value);
      else reject(Error("Screenshot unavailable. Try again or attach an image."));
    }
    function receive({ source, origin: from, data }) {
      if (source !== window || from !== origin || data?.ufb !== action + ":reply" || data.id !== id) return;
      finish(data.value);
    }
    const timer = setTimeout(() => finish(), timeout);
    window.addEventListener("message", receive);
    window.postMessage({ ufb: action, id }, origin);
  });
}

/**
 * Check for the UFB toolbar bridge. This hint cannot authenticate an extension.
 * @returns {Promise<boolean>} False after 300 ms without a response.
 */
export async function extensionAvailable() {
  try {
    return await exchange("ufb:probe", 300) === true;
  } catch {
    return false;
  }
}

/**
 * Wait up to a minute for the user to share from the toolbar popup.
 * @returns {Promise<File>} The reviewed PNG. Rejects on cancellation or timeout.
 */
export async function requestScreenshot() {
  const url = await exchange("ufb:screenshot", 60000);
  const prefix = "data:image/png;base64,";
  if (typeof url !== "string" || !url.startsWith(prefix + "iVBORw0KGgo"))
    throw Error("Invalid screenshot. Attach a PNG instead.");
  const bytes = Uint8Array.from(atob(url.slice(prefix.length)), c => c.charCodeAt(0));
  return new File([bytes], "screenshot.png", { type: "image/png" });
}
