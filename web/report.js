/** @module report */
import { randomID } from "./id.js";
import { joinMessage } from "./message.js";

/** Edition of the spec that these reports follow. */
export const edition = "2026.12.22";

const markdownName = "feedback.md";
const utf8 = new TextEncoder();

/** A report that breaks the spec. */
export class InvalidReport extends Error {}
/** A report that is larger than its reader accepts. */
export class ReportTooLarge extends Error {}

function invalid(text) {
  return new InvalidReport(text);
}

/**
 * Write a report on this device. Nothing is sent.
 * @param {object} draft What the reporter chose to include.
 * @param {string|Array} [draft.message] Markdown, or an array of text and {file}
 * blocks to place attached files between paragraphs.
 * @param {object} [draft.fields] Details by name, such as subject, app and version.
 * @param {File[]} [draft.files] Files the reporter attached.
 * @param {object} [draft.data] Files that answer a named request, by file name,
 * such as system.json. A message block can place these too.
 * @returns {Promise<object>} The report: fields, message, markdown, files by path,
 * and later, the files that will follow. Show the paths before sending.
 */
export async function writeReport({ message = "", fields = {}, files = [], data = {} }) {
  const paths = attachmentPaths(files);
  for (const [name, file] of Object.entries(data)) {
    const path = "data/" + name;
    if (name !== safeName(name) || [...paths.values()].some(other => fold(other) === fold(path)))
      throw Error(`"${name}" can't be used as a data file name.`);
    paths.set(file, path);
  }
  const blocks = Array.isArray(message) ? message : undefined;
  const placed = blocks?.filter(block => typeof block !== "string").map(block => block.file) ?? [];
  if (new Set(placed).size !== placed.length || placed.some(file => !paths.has(file)))
    throw Error("Attach each file in the message once.");
  const text = blocks ? placeBlocks(blocks, paths) : message;
  const all = plain({ ufb: edition, id: randomID(), ...fields });
  return compose(all, text, new Map([...paths].map(([file, path]) => [path, file])));
}

// Writing never needs the YAML parser, which is larger than the rest of the SDK.
function compose(fields, message, files) {
  return check({ fields, message, markdown: frontMatter(fields) + message, files });
}

/** The same values a reader gets back: text, lists and maps, without empty fields. */
function plain(value) {
  if (Array.isArray(value)) return value.map(item => plain(item ?? ""));
  if (typeof value !== "object") return String(value).toWellFormed();
  return Object.fromEntries(Object.entries(value).filter(([, item]) => item !== "" && item != null)
    .map(([key, item]) => [key.toWellFormed(), plain(item)]));
}

function placeBlocks(blocks, paths) {
  const place = file => placeLine(paths.get(file), file.type);
  // Files alone keep their order too.
  return joinMessage(blocks, place) || blocks.filter(block => typeof block !== "string")
    .map(block => place(block.file)).join("\n\n");
}

/**
 * Choose where attached files go in the report. Names change only where some
 * system can't store them, or where two are the same.
 * @param {File[]} files Files in the reporter's order.
 * @returns {Map} Path in the report by file.
 */
export function attachmentPaths(files) {
  const taken = new Set(), paths = new Map();
  for (const file of files) {
    if (paths.has(file)) throw Error("Attach each file once.");
    let name = safeName(file.name);
    const dot = name.lastIndexOf(".");
    const [stem, extension] = dot > 0 ? [name.slice(0, dot), name.slice(dot)] : [name, ""];
    for (let n = 2; taken.has(fold(name)); n++) {
      const end = ` (${n})${extension}`;
      name = shorten(stem, 255 - utf8.encode(end).length) + end;
    }
    taken.add(fold(name));
    paths.set(file, "attachments/" + name);
  }
  return paths;
}

function safeName(input) {
  let name = input.toWellFormed().replace(/[\u0000-\u001f\u007f-\u009f/\\<>:"|?*]/g, "-")
    .replace(/^\.+/, "").replace(/[. ]+$/, "") || "file";
  if (/^(con|prn|aux|nul|(com|lpt)[0-9¹²³])(\.|$)/i.test(name)) name = "_" + name;
  const dot = name.lastIndexOf(".");
  const extension = dot > 0 && utf8.encode(name.slice(dot)).length < 32 ? name.slice(dot) : "";
  if (utf8.encode(name).length > 255)
    name = shorten(name.slice(0, name.length - extension.length), 255 - utf8.encode(extension).length) + extension;
  return name.replace(/[. ]+$/, "");
}

/** Cut text to a number of bytes without splitting a character. */
function shorten(text, limit) {
  let size = 0, end = 0;
  for (const char of text) {
    if ((size += utf8.encode(char).length) > limit) break;
    end += char.length;
  }
  return text.slice(0, end);
}

/** Two paths with the same folded form can't be stored side by side everywhere. */
function fold(path) {
  return path.normalize("NFC").toLowerCase().toUpperCase().toLowerCase();
}

function placeLine(path, type) {
  const label = path.split("/")[1].replace(/[\\[\]]/g, "\\$&");
  const target = path.replace(/[%#&]/g, encodeURIComponent);
  const picture = type.startsWith("image/") || /\.(png|jpe?g|gif|webp|heic|avif|svg)$/i.test(path);
  return `${picture ? "!" : ""}[${label}](<${target}>)`;
}

const order = ["ufb", "id", "time", "subject", "app", "version", "url", "reply", "platform", "os", "browser", "device", "via"];

function frontMatter(fields) {
  const rank = name => name === "files" ? order.length + 1 : (order.indexOf(name) + 1 || order.length + 1) - 1;
  const lines = ["---"];
  for (const name of Object.keys(fields).sort((a, b) => rank(a) - rank(b) || (a < b ? -1 : 1))) {
    const value = fields[name];
    const key = plainKey(name);
    if (!Array.isArray(value) || !value.some(isRecord)) {
      lines.push(`${key}: ${inline(value)}`);
      continue;
    }
    lines.push(key + ":");
    for (const item of value) {
      if (!isRecord(item)) {
        lines.push("  - " + inline(item));
        continue;
      }
      const keys = Object.keys(item).sort((a, b) => (b === "path") - (a === "path") || (a < b ? -1 : 1));
      keys.forEach((k, i) => lines.push((i ? "    " : "  - ") + `${plainKey(k)}: ${inline(item[k])}`));
    }
  }
  return lines.join("\n") + "\n---\n";
}

function isRecord(value) {
  return typeof value === "object" && value !== null && !Array.isArray(value) && Object.keys(value).length > 0;
}

function plainKey(name) {
  return /^[A-Za-z][\w-]*$/.test(name) ? name : quote(name);
}

function inline(value) {
  if (Array.isArray(value)) return "[" + value.map(inline).join(", ") + "]";
  if (typeof value === "object")
    return "{" + Object.keys(value).sort().map(key => `${quote(key)}: ${inline(value[key])}`).join(", ") + "}";
  return quote(value);
}

function quote(text) {
  return JSON.stringify(text).replace(/[\u007f-\u009f\u2028\u2029\ufeff\ufffe\uffff]/g,
    char => "\\u" + char.charCodeAt(0).toString(16).padStart(4, "0"));
}

/**
 * Read a report from a .ufb file, a ZIP or a single Markdown file. Everything in
 * it is untrusted: don't load links or show raw HTML from it.
 * @param {Blob} source The saved report.
 * @param {number} [limit] Largest unpacked size in bytes, 128 MiB by default.
 * @returns {Promise<object>} A report as writeReport returns it.
 */
export async function readReport(source, limit = 128 * 1024 ** 2) {
  const start = new Uint8Array(await source.slice(0, 2).arrayBuffer());
  if (start[0] === 0x50 && start[1] === 0x4b) {
    const { markdown, files } = await unzip(source, limit);
    return check({ ...await parseMarkdown(markdown), markdown, files });
  }
  if (source.size > limit) throw new ReportTooLarge("The report is too large.");
  const markdown = await decode(source);
  return check({ ...await parseMarkdown(markdown), markdown, files: new Map() });
}

async function decode(blob) {
  try {
    return new TextDecoder("utf-8", { fatal: true, ignoreBOM: true }).decode(await blob.arrayBuffer());
  } catch {
    throw invalid(markdownName + " isn't UTF-8 text.");
  }
}

/**
 * Pack a report to save or send.
 * @param {object} report From writeReport or readReport.
 * @param {boolean} [zipped] Make a ZIP even if the report has no files.
 * @returns {Promise<Blob>} Markdown if the report has no files, otherwise a ZIP.
 */
export async function packReport(report, zipped = report.files.size > 0) {
  if (!zipped) return new Blob([report.markdown], { type: "text/markdown" });
  return zip([[markdownName, new Blob([report.markdown])], ...sorted(report.files)]);
}

function sorted(files) {
  return [...files].sort(([a], [b]) => a < b ? -1 : 1);
}

/**
 * Leave every file out of a report and mark it to follow, for sites with a size
 * limit. The result is the same each time, so a retry is safe.
 * @param {object} report From writeReport or readReport.
 * @returns {Promise<object>} The report without files.
 */
export async function withoutFiles(report) {
  const known = new Map((report.fields.files ?? []).map(entry => [entry.path, entry]));
  const entries = [...known.values()].filter(({ path }) => !report.files.has(path));
  for (const [path, file] of sorted(report.files))
    entries.push({ ...known.get(path), path, size: String(file.size), sha256: await digest(file), later: "true" });
  return compose({ ...report.fields, files: entries }, report.message, new Map());
}

async function digest(blob) {
  const sum = await crypto.subtle.digest("SHA-256", await blob.arrayBuffer());
  return Array.from(new Uint8Array(sum), byte => byte.toString(16).padStart(2, "0")).join("");
}

// The rules for a whole report, shared by writing and reading.
async function check({ fields, message, markdown, files }) {
  if (fields.id !== undefined &&
      !(typeof fields.id === "string" && /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/.test(fields.id)))
    throw invalid("The id must be a lowercase UUID.");
  const listed = listFiles(fields.files);
  const later = [...listed.values()].filter(({ path }) => path !== markdownName && !files.has(path));
  const missing = later.find(entry => !entry.later);
  if (missing) throw invalid(`"${missing.path}" is listed but isn't in the report.`);
  const paths = [markdownName, ...files.keys(), ...later.map(({ path }) => path)];
  checkPaths(paths);
  if (!message.trim() && !paths.some(path => /^(attachments|data)\//.test(path)))
    throw invalid("Add a message or a file.");
  for (const { path, size, sha256 } of listed.values()) {
    const file = files.get(path);
    if (file && size !== undefined && file.size !== size) throw invalid(`"${path}" has the wrong size.`);
    if (file && sha256 && await digest(file) !== sha256) throw invalid(`"${path}" has the wrong contents.`);
  }
  return { fields, message, markdown, files, later: later.map(({ path, size, sha256 }) => ({ path, size, sha256 })) };
}

function listFiles(value) {
  const listed = new Map();
  if (value === undefined) return listed;
  if (!Array.isArray(value)) throw invalid("files must be a list.");
  const rules = {
    path: text => text,
    type: text => /^[^\s/]+\/[^\s/]+$/.test(text),
    profile: text => text.trim() && !/[\r\n]/.test(text),
    size: text => /^(0|[1-9][0-9]*)$/.test(text) && Number.isSafeInteger(Number(text)),
    sha256: text => /^[0-9a-f]{64}$/.test(text),
    later: text => text === "true",
  };
  for (const entry of value) {
    if (!isRecord(entry) || !entry.path) throw invalid("Each entry in files needs a path.");
    for (const [key, valid] of Object.entries(rules))
      if (entry[key] !== undefined && !(typeof entry[key] === "string" && valid(entry[key])))
        throw invalid(`files has an unusable ${key}.`);
    const { path, sha256, later } = entry;
    if (listed.has(path)) throw invalid(`"${path}" is listed twice.`);
    if (later && !(entry.size && sha256))
      throw invalid(`"${path}" needs a size and sha256 to arrive later.`);
    listed.set(path, { path, sha256, later: Boolean(later), size: entry.size && Number(entry.size) });
  }
  return listed;
}

function checkPaths(paths) {
  const seen = new Set();
  for (const path of paths) {
    const parts = path.split("/");
    if (/[\u0000-\u001f\u007f\\]/.test(path) || !path.isWellFormed() ||
        parts.some(part => ["", ".", ".."].includes(part) || utf8.encode(part).length > 255))
      throw invalid(`"${path}" isn't a safe path.`);
    if (["attachments", "data"].includes(parts[0]) && parts.length !== 2)
      throw invalid(`"${path}" must be directly inside its folder.`);
    if (seen.has(fold(path))) throw invalid(`"${path}" matches another name.`);
    seen.add(fold(path));
  }
  for (const path of paths) {
    const parts = fold(path).split("/");
    while (parts.pop() && parts.length)
      if (seen.has(parts.join("/"))) throw invalid(`"${path}" uses a file as a folder.`);
  }
}

/** Read the details and message from Markdown, without checking detached files. */
export async function parseMarkdown(markdown) {
  const text = markdown.replace(/^\ufeff/, "");
  if (!/^---\r?(\n|$)/.test(text)) return { fields: {}, message: text };
  const from = text.indexOf("\n");
  const end = from > 0 && /\n---\r?(\n|$)/.exec(text.slice(from));
  if (!end) throw invalid("The details have no closing ---.");
  return {
    fields: await parseFields(text.slice(from + 1, from + end.index + 1)),
    message: text.slice(from + end.index + end[0].length),
  };
}

/** Read YAML's failsafe schema: text, lists and maps, with nothing converted. */
async function parseFields(source) {
  const { parseEvents, getScalarValue, EVENT_ID } = await import("./vendor/js-yaml.js");
  let events;
  try {
    events = parseEvents(source, { maxDepth: 50 });
  } catch {
    throw invalid("The details aren't valid YAML.");
  }
  if (events.filter(event => event.type === EVENT_ID.DOCUMENT).length > 1)
    throw invalid("The details hold more than one YAML document.");
  if (events.some(event => event.type === EVENT_ID.ALIAS || event.anchorStart >= 0 || event.tagStart >= 0))
    throw invalid("The details use a YAML anchor, alias or tag.");
  let at = 0;
  function read() {
    const event = events[at++];
    if (event.type === EVENT_ID.SCALAR) return event.valueStart < 0 ? "" : getScalarValue(source, event);
    const items = [];
    while (events[at].type !== EVENT_ID.POP) items.push(read());
    at++;
    if (event.type !== EVENT_ID.MAPPING) return items;
    const names = items.filter((_, i) => i % 2 === 0);
    if (names.some(name => typeof name !== "string") || new Set(names).size !== names.length)
      throw invalid("The details repeat a field or use an unsupported name.");
    return Object.fromEntries(names.map((name, i) => [name, items[i * 2 + 1]]).filter(([, value]) => value !== ""));
  }
  const fields = events.length ? read()[0] : undefined;
  if (fields === undefined || fields === "") return {};
  if (typeof fields !== "object" || Array.isArray(fields)) throw invalid("The details aren't a list of fields.");
  return fields;
}

const crcTable = Uint32Array.from({ length: 256 }, (_, n) => {
  for (let i = 0; i < 8; i++) n = (n >>> 1) ^ (n & 1 ? 0xedb88320 : 0);
  return n;
});

async function checksum(blob) {
  let crc = -1;
  const reader = blob.stream().getReader();
  for (let part; !(part = await reader.read()).done;)
    for (const byte of part.value) crc = (crc >>> 8) ^ crcTable[(crc ^ byte) & 255];
  return ~crc >>> 0;
}

function record(size, values) {
  const view = new DataView(new ArrayBuffer(size));
  for (const [at, value, width = 2] of values)
    width === 4 ? view.setUint32(at, value, true) : view.setUint16(at, value, true);
  return view.buffer;
}

async function zip(files) {
  const bodies = [], index = [];
  let offset = 0, length = 0;
  for (const [path, blob] of files) {
    const name = utf8.encode(path);
    const common = [
      [4, 20], [6, 0x800], [12, 33], [14, await checksum(blob), 4],
      [18, blob.size, 4], [22, blob.size, 4], [26, name.length],
    ];
    bodies.push(record(30, [[0, 0x04034b50, 4], ...common]), name, blob);
    index.push(record(46, [
      [0, 0x02014b50, 4], [4, 20], ...common.map(([at, ...rest]) => [at + 2, ...rest]), [42, offset, 4],
    ]), name);
    offset += 30 + name.length + blob.size;
    length += 46 + name.length;
  }
  if (offset + length > 0xffffffff || files.length > 0xffff) throw new ReportTooLarge("The report is too large.");
  return new Blob([...bodies, ...index, record(22, [
    [0, 0x06054b50, 4], [8, files.length], [10, files.length], [12, length, 4], [16, offset, 4],
  ])], { type: "application/zip" });
}

async function unzip(source, limit) {
  const broken = () => invalid("This isn't a readable ZIP file.");
  const view = async (from, size) => {
    if (from < 0 || from + size > source.size) throw broken();
    return new DataView(await source.slice(from, from + size).arrayBuffer());
  };
  const tailAt = Math.max(0, source.size - 22 - 0xffff);
  const tail = await view(tailAt, source.size - tailAt);
  let end = tail.byteLength - 22;
  while (end >= 0 && tail.getUint32(end, true) !== 0x06054b50) end--;
  if (end < 0) throw broken();
  const count = tail.getUint16(end + 10, true);
  const size = tail.getUint32(end + 12, true), from = tail.getUint32(end + 16, true);
  if (count > 10_000) throw new ReportTooLarge("The report has too many files.");
  const index = await view(from, size);

  const entries = new Map();
  for (let i = 0, at = 0; i < count; i++) {
    if (at + 46 > size || index.getUint32(at, true) !== 0x02014b50) throw broken();
    const [nameSize, extra, comment] = [28, 30, 32].map(n => index.getUint16(at + n, true));
    if (at + 46 + nameSize > size) throw broken();
    const entry = {
      flags: index.getUint16(at + 8, true), method: index.getUint16(at + 10, true),
      crc: index.getUint32(at + 16, true), packed: index.getUint32(at + 20, true),
      at: index.getUint32(at + 42, true),
    };
    const name = await decode(new Blob([new Uint8Array(index.buffer, at + 46, nameSize)]));
    at += 46 + nameSize + extra + comment;
    // Clutter that ordinary tools add when someone zips a folder by hand.
    if (name.endsWith("/") || name.startsWith("__MACOSX/") || name.split("/").at(-1) === ".DS_Store") continue;
    if (entry.flags & 1 || ![0, 8].includes(entry.method))
      throw invalid(`"${name}" is encrypted or uses an unsupported compression method.`);
    if (entries.has(name)) throw invalid(`"${name}" appears twice.`);
    entries.set(name, entry);
  }

  const files = new Map();
  let room = limit;
  for (const [name, entry] of entries) {
    const head = await view(entry.at, 30);
    if (head.getUint32(0, true) !== 0x04034b50) throw broken();
    const start = entry.at + 30 + head.getUint16(26, true) + head.getUint16(28, true);
    if (start + entry.packed > source.size) throw broken();
    let blob = source.slice(start, start + entry.packed);
    if (entry.method === 8) blob = await inflate(blob, room, name);
    if ((room -= blob.size) < 0) throw new ReportTooLarge("The report is too large.");
    if (await checksum(blob) !== entry.crc) throw invalid(`"${name}" is damaged.`);
    files.set(name, blob);
  }

  const tops = new Set([...files.keys()].map(name => name.split("/")[0]));
  const folder = !files.has(markdownName) && tops.size === 1 ? [...tops][0] + "/" : "";
  const inner = new Map([...files].map(([name, blob]) => [name.slice(folder.length), blob]));
  const markdown = inner.get(markdownName);
  if (!markdown) throw invalid(markdownName + " is missing.");
  inner.delete(markdownName);
  return { markdown: await decode(markdown), files: inner };
}

/** Unpack one entry, stopping at the limit whatever size the ZIP claims. */
async function inflate(blob, limit, name) {
  const parts = [];
  let size = 0;
  const reader = blob.stream().pipeThrough(new DecompressionStream("deflate-raw")).getReader();
  for (;;) {
    let part;
    try {
      part = await reader.read();
    } catch {
      throw invalid(`"${name}" is damaged.`);
    }
    if (part.done) return new Blob(parts);
    if ((size += part.value.length) > limit) {
      reader.cancel().catch(() => {});
      throw new ReportTooLarge("The report is too large.");
    }
    parts.push(part.value);
  }
}
