/** @module secrets */

/** What takes the place of removed text. Whoever gets the report reads this. */
export const mark = "[removed]";

// The first group is the value alone, so the words around it stay.
const labeled = [
  /\b(?:bearer|basic)[ \t]+([\w.+/=~-]{6,})/gid,
  /\b(?:password|passwd|passcode|token|secret|api[_-]?key)\b["' \t]*[:=][ \t]*["']?([^\s,"'}]+)/gid,
];
const known = [
  /\b((?:gh[pousr]_|github_pat_|sk-)[a-zA-Z0-9_-]{10,})/gd,
  /\b(AKIA[0-9A-Z]{16})\b/gd,
  /\b(xox[abprs]-[a-zA-Z0-9-]{10,})/gd,
  /\b(eyJ[\w-]{8,}\.[\w-]{8,}\.[\w-]+)/gd,
  /:\/\/[^\s/:@]+:([^\s/@]{3,})@/gd,
  /(-----BEGIN [A-Z ]*PRIVATE KEY-----[^]*?(?:-----END [A-Z ]*PRIVATE KEY-----|$))/gd,
];

/** “Password: field is empty” is about a password. A lone word, or one with digits and signs, may be one. */
function likely(text, start, end) {
  if (end - start < 4) return false;
  if (/\P{L}/u.test(text.slice(start, end))) return true;
  return !/\p{L}/u.test(text.slice(end).split("\n", 1)[0]);
}

/**
 * Find text that looks like a password or key. It misses some, and it is
 * sometimes wrong.
 * @param {string} text
 * @returns {object[]} start and end of each value, in order.
 */
export function findSecrets(text) {
  const found = [];
  function add(start, end) {
    const value = text.slice(start, end);
    if (!value || mark.includes(value) || value.startsWith(mark)) return;
    const same = found.find(other => other.start < end && start < other.end);
    if (!same) found.push({ start, end });
    else Object.assign(same, { start: Math.min(same.start, start), end: Math.max(same.end, end) });
  }
  for (const rule of known) for (const { indices } of text.matchAll(rule)) add(...indices[1]);
  for (const rule of labeled) for (const { indices } of text.matchAll(rule)) {
    const [start] = indices[1];
    const end = start + text.slice(...indices[1]).replace(/[.,;:!?)]+$/, "").length;
    if (likely(text, start, end)) add(start, end);
  }
  return found.sort((a, b) => a.start - b.start);
}

/** Every likely password or key in these texts, once each. */
export const secretValues = texts => [...new Set(texts.flatMap(text =>
  findSecrets(text).map(({ start, end }) => text.slice(start, end))))];

/** Where something was removed. */
export function findMarks(text) {
  const found = [];
  for (let start = text.indexOf(mark); start >= 0; start = text.indexOf(mark, start + mark.length))
    found.push({ start, end: start + mark.length });
  return found;
}

/**
 * Follow what the marks in a text stand for during one edit. Keep the result in
 * memory only, so closing the draft forgets it.
 * @param {string} before
 * @param {string} after
 * @param {Array} originals What each mark in the earlier text replaced, or undefined where nobody knows.
 * @returns {Array} The same for the later text.
 */
export function followMarks(before, after, originals) {
  const marks = findMarks(after), count = findMarks(before).length;
  if (originals.length !== count) originals = Array(count).fill();
  let start = 0, end = 0;
  const shorter = Math.min(before.length, after.length);
  while (start < shorter && before[start] === after[start]) start++;
  while (end < shorter - start && before.at(-1 - end) === after.at(-1 - end)) end++;
  const head = marks.filter(mark => mark.end <= start).length;
  const tail = marks.filter(mark => mark.start >= after.length - end && mark.end > start).length;
  const changed = originals.slice(head, count - tail), size = Math.max(0, marks.length - head - tail);
  // Marks inside a larger edit are the same ones if none came or went.
  return [...originals.slice(0, head), ...(changed.length === size ? changed : Array(size).fill()),
    ...originals.slice(count - tail)];
}

/** The same when whole paragraphs changed places. Their lines stay as they were. */
export function moveMarks(before, after, originals) {
  const lines = new Map();
  let next = 0;
  for (const line of before.split("\n")) {
    const count = findMarks(line).length;
    // Nobody can tell two equal lines apart.
    if (count) lines.set(line, lines.has(line) ? [] : originals.slice(next, next + count));
    next += count;
  }
  return after.split("\n").flatMap(line => findMarks(line).map((_, index) => lines.get(line)?.[index]));
}
