/** @module collect */
/**
 * Collect up to 100 explicitly marked leaves, omitting private subtrees and inputs.
 * @param {Document|Element} [root] Container to inspect.
 * @returns {object} Page outline attachment with up to 120 characters per leaf.
 */
export function outline(root = document) {
  const items = [...root.querySelectorAll("[data-ufb-share]")]
    .filter(
      (el) =>
        !el.closest(
          "[data-ufb-private],input,textarea,select,[contenteditable],script,style,template,[hidden]",
        ) && !el.childElementCount,
    )
    .slice(0, 100)
    .map((el) => ({ tag: el.localName, text: el.textContent.slice(0, 120) }));
  return jsonEvidence("page-outline", items);
}
/**
 * Encode structured evidence as a JSON attachment.
 * @param {string} profile Collector profile.
 * @param {*} value JSON-compatible data approved for review.
 * @returns {object} Profile and File.
 */
export function jsonEvidence(profile, value) {
  return {
    profile,
    file: new File(
      [JSON.stringify(value, null, 2)],
      profile.replace(/[\\/]/g, "-") + ".json",
      {
        type: "application/json",
      },
    ),
  };
}
/**
 * Collect viewport dimensions without page content, URL or user agent.
 * @returns {object} JSON attachment with dimensions in CSS pixels.
 */
export function viewport() {
  return jsonEvidence("viewport", {
    width: window.innerWidth,
    height: window.innerHeight,
    capturedAt: new Date().toISOString(),
  });
}

/**
 * Return a bounded recorder of caller-supplied event names.
 * @param {number} [capacity=25] Maximum retained events, from 1 to 100.
 * @returns {object} Use record(name) for short fixed labels, collect() for
 * live evidence or snapshot() for a collector frozen at invocation.
 */
export function breadcrumbs(capacity = 25) {
  if (!Number.isInteger(capacity) || capacity < 1 || capacity > 100)
    throw RangeError("Choose a capacity from 1 to 100.");
  const buffer = [];
  return {
    record(event) {
      buffer.push({
        time: new Date().toISOString(),
        event: String(event).slice(0, 96),
      });
      if (buffer.length > capacity) buffer.shift();
    },
    snapshot() {
      const events = buffer.slice();
      return () => jsonEvidence("breadcrumbs", events);
    },
    collect: () => jsonEvidence("breadcrumbs", buffer),
  };
}
/**
 * Request screen access, capture one frame and stop the stream.
 * @returns {Promise<object>} PNG screenshot attachment.
 */
export async function screenshot() {
  if (!navigator.mediaDevices?.getDisplayMedia)
    throw Error("Attach a screenshot from your device instead.");
  const stream = await navigator.mediaDevices.getDisplayMedia({
    video: true,
    audio: false,
  });
  try {
    const video = document.createElement("video");
    video.srcObject = stream;
    video.muted = true;
    await video.play();
    const canvas = document.createElement("canvas");
    canvas.width = video.videoWidth;
    canvas.height = video.videoHeight;
    canvas.getContext("2d").drawImage(video, 0, 0);
    const blob = await new Promise((resolve) => canvas.toBlob(resolve));
    if (!blob) throw Error("Unable to capture.");
    return {
      profile: "screenshot",
      file: new File([blob], "screenshot.png", { type: "image/png" }),
    };
  } finally {
    stream.getTracks().forEach((t) => t.stop());
  }
}
