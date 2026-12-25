/** @module draft */
import { attachmentPaths, writeReport } from "./report.js";

/**
 * Determine whether a media type is eligible for local text review.
 * @param {string} type File media type.
 * @returns {boolean} True for text and JSON, pending UTF-8 and size checks.
 */
export function isText(type) {
  return /^(text\/[^;]+|application\/(?:json|[^;]+\+json))(;|$)/i.test(type);
}

/**
 * Format a reference for people. Keep the full ID for storage and requests.
 * @param {string} id Report UUID or a destination's own reference.
 * @returns {string} A short UUID prefix or the original reference.
 */
export function feedbackReference(id) {
  return /^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/i.test(id)
    ? id.slice(0, 8).toLowerCase()
    : id;
}

let lastNumber = 0;

/**
 * Number successful sends for display. Only the count is stored.
 * @param {Storage|null} [storage] Defaults to tab storage. Pass null for memory only.
 * @returns {number} A local sequence number, never a delivery or retry key.
 */
export function nextFeedbackNumber(storage) {
  const key = "ufb.sentCount";
  try {
    if (storage === undefined) storage = globalThis.sessionStorage;
    const count = Number(storage?.getItem(key));
    if (Number.isSafeInteger(count) && count >= 0 && count < Number.MAX_SAFE_INTEGER)
      lastNumber = Math.max(lastNumber, count);
  } catch {
    storage = null;
  }
  lastNumber = lastNumber >= Number.MAX_SAFE_INTEGER ? 1 : lastNumber + 1;
  try {
    storage?.setItem(key, String(lastNumber));
  } catch {
    // A successful send stays successful even when storage is full.
  }
  return lastNumber;
}

/** Check an optional subject. It is one line of up to 120 characters. */
export function validateSubject(subject) {
  if (subject !== undefined && !(typeof subject === "string" && subject.trim() &&
      !/[\r\n\p{Surrogate}]/u.test(subject) && [...subject].length <= 120))
    throw Error("Use a single line of 1–120 characters for the subject.");
}

/**
 * Turn a draft into the report that will be saved or sent.
 * @param {object} draft What the person chose to include.
 * @param {string|Array} draft.message Text, or an array of text and {file} blocks.
 * @param {object} [draft.fields] Details and answers by name.
 * @param {object[]} [draft.items] Each has a file. An item with a field answers
 * that field, and one with a data name is information an app collected.
 * Either may have notes, which are comments on the file.
 * @param {object[]} [draft.annotations] Comments on the page.
 * @returns {Promise<object>} The report, as writeReport returns it.
 */
export async function prepareReport({ message, fields = {}, items = [], annotations = [] }) {
  validateSubject(fields.subject);
  const files = items.filter(item => !item.field && !item.data).map(item => item.file);
  const data = {}, paths = attachmentPaths(files);
  for (const { file, field, data: name } of items) {
    if (!field && !name) continue;
    const dot = file.name.lastIndexOf(".");
    const wanted = name ?? field + (dot > 0 ? file.name.slice(dot).toLowerCase() : "");
    const [stem, extension] = wanted.includes(".")
      ? [wanted.slice(0, wanted.lastIndexOf(".")), wanted.slice(wanted.lastIndexOf("."))] : [wanted, ""];
    let unique = wanted;
    for (let n = 2; Object.hasOwn(data, unique); n++) unique = `${stem}-${n}${extension}`;
    data[unique] = file;
    paths.set(file, "data/" + unique);
  }
  const comments = [...annotations, ...items.flatMap(({ file, notes = [] }) =>
    notes.map(note => ({ ...note, file })))];
  if (comments.length) {
    const { annotationFile } = await import("./annotations.js");
    data["annotations.json"] = annotationFile(comments, paths);
  }
  return writeReport({ message, fields, files, data });
}

/** Suggest a name for a saved report from its subject. Markdown alone needs no special app. */
export function reportFilename(report) {
  const { subject, id } = report.fields;
  const slug = (typeof subject === "string" ? subject : "").replace(/[^A-Za-z0-9]+/g, "-").toLowerCase()
    .replace(/^-/, "").slice(0, 48).replace(/-$/, "");
  const name = slug && !/^(con|prn|aux|nul|com[0-9]|lpt[0-9])$/.test(slug) ? slug : id ?? "feedback";
  return name + (report.files.size ? ".ufb" : ".md");
}

/** Describe a failed send. A receiver's own words come first. */
export function sendProblem(error) {
  if (typeof error.detail === "string" && error.detail.trim()) return error.detail.slice(0, 500);
  // Browsers report a lost connection as a TypeError, each with wording of its own.
  if (error instanceof TypeError) return "Couldn’t connect. Check your connection.";
  return error.status === 401 ? "The receiver needs to know who you are. Sign in there and try again, or save a copy." :
    error.status ? "The receiver couldn’t take this report." : error.message;
}

/**
 * Identify attachments mentioned in the message but absent from the draft.
 * @param {string} message Reporter text, excluding any suggested subject.
 * @param {string[]} types Selected attachment media types.
 * @returns {string[]} Missing kinds in display order.
 */
export function missingEvidence(message, types) {
  const missing = [];
  if (/\bscreen\s?shots?\b/i.test(message) && !types.some((t) => /^image\//i.test(t)))
    missing.push("a screenshot");
  const video = /\b(?:(?:see|attached|included)\s+(?:(?:the|a|this|my|attached|included)\s+)?videos?|videos?\s+(?:attached|included)|screen\s?recordings?)\b/i;
  if (video.test(message) && !types.some((t) => /^video\//i.test(t)))
    missing.push("a video");
  if (!missing.length && !types.length && /\b(?:attached|attachments?)\b/i.test(message))
    missing.push("an attachment");
  return missing;
}

/** Flag possible private details locally without repeating matched text in the dialog. */
export function recipientNotices({ recipient, message = "", subject = "", files = 0, metadata = false }) {
  const items = [];
  if (files) items.push(files === 1 ? "one whole file" : files + " whole files");
  if (metadata) items.push("app details");
  const privateText = /[\w.+-]@[\w.-]+\.[a-z]{2,}|\b(?:password|passcode|secret|token|api[_ -]?key|authorization|cookie)\s*[:=]|\bbearer\s+\S+|-----BEGIN [\w ]*PRIVATE KEY-----|(?:\d[ -]?){13,19}/i;
  if (privateText.test(message) || privateText.test(subject))
    items.push("potentially sensitive text");
  return items.length
    ? ["Check for private details before sharing with " + recipient + " · " + items.join(", ") + "."]
    : [];
}

/**
 * Ask before sending or saving a draft with something left to decide.
 * Dismissing the dialog keeps the person in the draft.
 * @param {object} options
 * @param {string} options.message The person's text.
 * @param {string[]} options.types Media types of the files in the draft.
 * @param {HTMLElement|ShadowRoot} [options.root] Parent for the temporary dialog.
 * @param {string[]} [options.notices] Plain text warnings about this action.
 * @param {string} [options.proceed] Label for the confirmation button.
 * @param {Function} [options.customize] Adds controls before the dialog opens.
 * @returns {Promise<boolean>} Whether to go ahead.
 */
export async function confirmDraft({
  message, types, root = document.body, notices = [], proceed: label = "Continue", customize,
}) {
  const warnings = [...notices];
  const missing = missingEvidence(message, types);
  if (missing.length)
    warnings.push("Your message mentions " + missing.join(" and ") + " missing from this draft.");
  if (!warnings.length) return true;
  const dialog = document.createElement("dialog");
  dialog.className = "evidence-warning";
  dialog.setAttribute("aria-label", "Check your draft");
  const title = document.createElement("strong");
  title.textContent = "Check your draft";
  dialog.append(title);
  for (const warning of warnings) {
    const note = document.createElement("p");
    note.textContent = warning;
    dialog.append(note);
  }
  const buttons = document.createElement("div");
  buttons.className = "line end";
  const cancel = document.createElement("button");
  const proceed = document.createElement("button");
  cancel.textContent = "Cancel";
  proceed.textContent = label;
  cancel.type = proceed.type = "button";
  cancel.onclick = () => dialog.close();
  proceed.onclick = () => dialog.close("continue");
  cancel.className = "plain";
  proceed.className = "send";
  buttons.append(cancel, proceed);
  dialog.append(buttons);
  customize?.(dialog);
  root.append(dialog);
  try {
    const closed = new Promise((resolve) => { dialog.onclose = resolve; });
    dialog.showModal();
    await closed;
    return dialog.returnValue === "continue";
  } finally {
    dialog.remove();
  }
}
