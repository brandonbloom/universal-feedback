/** @module send-checks */

function validLine(value, limit) {
  return typeof value === "string" && value.length <= limit * 2 &&
    value.trim() !== "" && !/[\x00-\x1f\x7f\u0085\u2028\u2029\ud800-\udfff]/u.test(value) &&
    [...value].length <= limit;
}

/** Keep the first valid rule per ID within a single source. */
export function validateSendChecks(rules) {
  if (!Array.isArray(rules) || rules.length > 16) return [];
  const checks = new Map();
  for (const rule of rules) {
    if (!rule || typeof rule !== "object" || Array.isArray(rule)) continue;
    const { id, ifMissing, message, whenContains } = rule;
    const conditional = Object.hasOwn(rule, "whenContains");
    if (
      !["id", "ifMissing", "message"].every(key => Object.hasOwn(rule, key)) ||
      Object.keys(rule).length !== (conditional ? 4 : 3) ||
      typeof id !== "string" || !/^[a-z][a-z0-9-]{0,47}$/.test(id) ||
      checks.has(id) ||
      !["message", "file", "image", "video"].includes(ifMissing) ||
      !validLine(message, 200) ||
      (conditional && !validLine(whenContains, 64))
    ) continue;
    const check = { id, ifMissing, message };
    if (conditional) check.whenContains = whenContains;
    checks.set(id, check);
  }
  return [...checks.values()];
}

function foldASCII(text) {
  return text.replace(/[A-Z]/g, letter => letter.toLowerCase());
}

/**
 * Evaluate advisory rules offline against draft text and attachment MIME types.
 * Pass site.sendChecks as discoveredChecks after explicit discovery. Show each
 * finding as plain text with its source and retain built-in send safeguards.
 * @param {string} message Draft text.
 * @param {string[]} types One MIME type per attachment, even if empty.
 * @param {object[]} [localChecks] SDK caller rules.
 * @param {object[]} [discoveredChecks] Destination rules.
 * @returns {object[]} Findings with id, message and source (local or destination).
 */
export function evaluateSendChecks(message, types, localChecks = [], discoveredChecks = []) {
  const text = foldASCII(message);
  const present = {
    message: message.trim() !== "",
    file: types.length > 0,
    image: types.some(type => /^image\//i.test(type)),
    video: types.some(type => /^video\//i.test(type)),
  };
  const findings = [];
  for (const [source, rules] of [["local", localChecks], ["destination", discoveredChecks]]) {
    for (const rule of validateSendChecks(rules)) {
      if (present[rule.ifMissing]) continue;
      if (rule.whenContains && !text.includes(foldASCII(rule.whenContains))) continue;
      findings.push({ id: rule.id, message: rule.message, source });
    }
  }
  return findings;
}

/** Flag possible private details locally without repeating matched text in the dialog. */
export function recipientNotices({ recipient, message = "", subject = "", files = 0, metadata = false }) {
  const items = [];
  if (files) items.push(files === 1 ? "one whole file" : files + " whole files");
  if (metadata) items.push("app or trace details");
  const privateText = /[\w.+-]@[\w.-]+\.[a-z]{2,}|\b(?:password|passcode|secret|token|api[_ -]?key|authorization|cookie)\s*[:=]|\bbearer\s+\S+|-----BEGIN [\w ]*PRIVATE KEY-----|(?:\d[ -]?){13,19}/i;
  if (privateText.test(message) || privateText.test(subject))
    items.push("potentially sensitive text");
  return items.length
    ? ["Check for private details before sharing with " + recipient + " · " + items.join(", ") + "."]
    : [];
}
