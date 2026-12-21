/** @module collect */
// Only explicitly marked leaf text is copied. Never serialize the complete document.
/**
 * Collect marked leaf text only, omitting private subtrees and inputs.
 */
export function outline(root = document) {
  const items = [...root.querySelectorAll("[data-ufb-share]")]
    .filter(
      (el) =>
        !el.closest(
          "[data-ufb-private],input,textarea,select,[contenteditable]",
        ) && !el.childElementCount,
    )
    .slice(0, 100)
    .map((el) => ({ tag: el.localName, text: el.textContent.slice(0, 120) }));
  return jsonEvidence("page-outline", items);
}
/**
 * Encode structured evidence as a JSON attachment.
 */
export function jsonEvidence(profile, value) {
  return {
    profile,
    file: new File([JSON.stringify(value, null, 2)], profile + ".json", {
      type: "application/json",
    }),
  };
}
/**
 * Return a bounded recorder of caller-supplied event names.
 */
export function breadcrumbs(capacity = 25) {
  const buffer = [];
  return {
    record(event) {
      buffer.push({
        time: new Date().toISOString(),
        event: String(event).slice(0, 96),
      });
      if (buffer.length > capacity) buffer.shift();
    },
    collect: () => jsonEvidence("breadcrumbs", buffer),
  };
}
/**
 * Request screen access, capture one frame and stop the stream.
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
