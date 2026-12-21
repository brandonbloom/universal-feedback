export { selectedPageText } from "./selection.js";

/** @module extension */
import { ReportBuilder } from "./client.js";

/**
 * Capture the visible tab into a review canvas after a user gesture.
 * @param {object} tabs The host's browser.tabs or chrome.tabs API.
 * @param {HTMLCanvasElement} canvas A canvas dedicated to this capture.
 * @returns {Promise<void>} Resolves after the screenshot has been drawn.
 */
export async function captureVisibleTab(tabs, canvas) {
  const image = new Image();
  image.src = await tabs.captureVisibleTab(undefined, { format: "png" });
  await image.decode();
  canvas.width = image.naturalWidth;
  canvas.height = image.naturalHeight;
  canvas.getContext("2d").drawImage(image, 0, 0);
}

/**
 * Black out a rectangle in the bitmap, including partially covered pixels.
 * @param {HTMLCanvasElement} canvas The screenshot being reviewed.
 * @param {object} bounds Left, top, right and bottom edges as fractions of the image.
 */
export function maskScreenshot(canvas, { left, top, right, bottom }) {
  if (![left, top, right, bottom].every((n) => Number.isFinite(n) && n >= 0 && n <= 1)
      || left >= right || top >= bottom)
    throw RangeError("Choose a nonempty rectangle inside the screenshot.");
  const x = Math.floor(left * canvas.width);
  const y = Math.floor(top * canvas.height);
  const context = canvas.getContext("2d");
  context.save();
  try {
    context.resetTransform();
    context.globalAlpha = 1;
    context.globalCompositeOperation = "source-over";
    context.filter = "none";
    context.fillStyle = "#000";
    context.fillRect(
      x,
      y,
      Math.ceil(right * canvas.width) - x,
      Math.ceil(bottom * canvas.height) - y,
    );
  } finally {
    context.restore();
  }
}

/**
 * Create a portable feedback bundle without looking up a tab or destination.
 * @param {object} options Reviewed inputs.
 * @param {string} [options.subject] Editable subject, up to 120 characters.
 * @param {"generated"} [options.subjectSource] Only for unedited generated subjects.
 * @param {string} [options.message] Reporter's note.
 * @param {HTMLCanvasElement} [options.canvas] Reviewed pixels, including masks.
 * @param {string} [options.selectedText] Explicitly included plain text.
 * @param {File} [options.video] Video explicitly selected for export.
 * @param {File[]} [options.attachments] Ordinary files chosen by the reporter.
 * @param {object[]} [options.annotations] Comments with explicit page targets.
 * @returns {Promise<Blob>} A local .ufb archive ready to save.
 */
export async function tabBundle({ message, subject, subjectSource, canvas, selectedText, video, attachments, annotations }) {
  return (await prepareTabReport({ message, subject, subjectSource, canvas, selectedText, video, attachments, annotations })).export();
}

/** Prepare the reviewed inputs for retryable delivery or local export. */
export async function prepareTabReport({ message, subject, subjectSource, canvas, selectedText, video, attachments = [], annotations = [] }) {
  const files = [];
  if (canvas) {
    const png = await new Promise((resolve) => canvas.toBlob(resolve, "image/png"));
    if (!png) throw Error("Could not encode screenshot. Remove it or retry.");
    files.push({
      profile: "screenshot",
      file: new File([png], "screenshot.png", { type: "image/png" }),
    });
  }
  if (selectedText) {
    files.push({ file: new File([selectedText], "selection.txt", { type: "text/plain" }) });
  }
  if (video) {
    if (!/^video\/(mp4|webm|quicktime)$/.test(video.type))
      throw Error("Select an MP4, WebM or MOV video.");
    files.push({ file: video });
  }
  for (const file of attachments) files.push({ file });
  const builder = new ReportBuilder({ message, subject, subjectSource, files });
  for (const entry of annotations) builder.annotate(entry);
  return builder.prepare();
}
