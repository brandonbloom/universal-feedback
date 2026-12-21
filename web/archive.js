/** @module archive */
import { canonicalManifest, validateReportMetadata } from "./client.js";

/** Suggest a portable download name using only the visible subject and optional report ID. */
export function bundleFilename(subject, id) {
  const slug = (subject ?? "").replace(/[^A-Za-z0-9]+/g, "-").toLowerCase()
    .replace(/^-/, "").slice(0, 48).replace(/-$/, "");
  if (slug && !/^(con|prn|aux|nul|com[0-9]|lpt[0-9])$/.test(slug)) return slug + ".ufb";
  return /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(id) ? id + ".ufb" : "feedback.ufb";
}

// Stored ZIP32 writer for the bounded UFB profile. All member paths are derived from UUIDs.
function record(size, values) {
  const view = new DataView(new ArrayBuffer(size));
  for (const [at, value, width = 2] of values) {
    if (width === 4) view.setUint32(at, value, true);
    else view.setUint16(at, value, true);
  }
  return view.buffer;
}
const table = Uint32Array.from({ length: 256 }, (_, n) => {
  for (let i = 0; i < 8; i++) n = (n >>> 1) ^ (n & 1 ? 0xedb88320 : 0);
  return n;
});
// The archive profile permits only one nested list of flat records.
function yamlManifest(manifest) {
  const quote = (value) => JSON.stringify(value).replace(
    /[\u0085\u2028\u2029]/g,
    (c) => "\\u" + c.charCodeAt(0).toString(16).padStart(4, "0"),
  );
  const lines = [];
  function fields(record, nested) {
    let prefix = nested ? "  - " : "";
    for (const [key, value] of Object.entries(record)) {
      if (value == null) continue;
      if (((nested || key !== "$schema") && !/^[A-Za-z][A-Za-z0-9]*$/.test(key)) ||
          !(typeof value === "string" || (key === "size" && Number.isSafeInteger(value))))
        throw Error("Expected a flat manifest field.");
      lines.push(prefix + key + ": " + quote(value));
      if (nested) prefix = "    ";
    }
  }
  const { artifacts = [], ...metadata } = manifest;
  fields(metadata, false);
  lines.push(artifacts.length ? "artifacts:" : "artifacts: []");
  for (const artifact of artifacts) fields(artifact, true);
  const data = new Blob([lines.join("\n") + "\n"]);
  if (data.size > 128 * 1024) throw Error("Oversized manifest.");
  return data;
}

/** Read the restricted YAML mapping used by offline UFB archives. */
export function parseManifest(text) {
  const report = Object.create(null);
  let item;
  const fail = () => { throw Error("Invalid feedback.yaml"); };
  for (const line of text.split(/\r?\n/)) {
    if (!line) continue;
    if (line === "artifacts:" || line === "artifacts: []") {
      if (Object.hasOwn(report, "artifacts")) fail();
      report.artifacts = [];
      item = line === "artifacts:" ? null : undefined;
      continue;
    }
    const match = /^(  - |    )?(\$schema|[A-Za-z][A-Za-z0-9]*): (.+)$/.exec(line);
    if (!match) fail();
    const [, indent, key, raw] = match;
    if (indent && key === "$schema") fail();
    if (!indent) item = undefined;
    if (indent === "  - ") {
      if (item === undefined || report.artifacts.length >= 16) fail();
      item = Object.create(null);
      report.artifacts.push(item);
    }
    const target = indent ? item : report;
    if (!target || Object.hasOwn(target, key)) fail();
    if (key === "size" ? !/^[1-9][0-9]*$/.test(raw) : !raw.startsWith('"')) fail();
    target[key] = JSON.parse(raw);
  }
  // Older bundles used title and titleSource. Never guess between both spellings.
  if ("title" in report || "titleSource" in report) {
    if ("subject" in report || "subjectSource" in report) fail();
    if ("title" in report) report.subject = report.title;
    if ("titleSource" in report) report.subjectSource = report.titleSource;
    delete report.title;
    delete report.titleSource;
  }
  validateReportMetadata(report);
  return canonicalManifest(report);
}

/**
 * Build a portable ZIP Blob from a reviewed draft without making a request.
 */
export async function archive({ manifest, parts }) {
  validateReportMetadata(manifest);
  const utf8 = new TextEncoder(),
    bodies = [],
    index = [];
  const files = [["feedback.yaml", yamlManifest(canonicalManifest(manifest))]];
  for (const a of manifest.artifacts) {
    if (!/^[a-f0-9-]{36}$/.test(a.id)) throw Error("Invalid artifact ID.");
    files.push(["artifacts/" + a.id, parts.get(a.id)]);
  }
  let offset = 0,
    length = 0;
  for (const [path, blob] of files) {
    const name = utf8.encode(path);
    let crc = -1;
    for (const b of new Uint8Array(await blob.arrayBuffer()))
      crc = (crc >>> 8) ^ table[(crc ^ b) & 255];
    const common = [
      [4, 20],
      [12, 33],
      [14, ~crc, 4],
      [18, blob.size, 4],
      [22, blob.size, 4],
      [26, name.length],
    ];
    bodies.push(record(30, [[0, 0x04034b50, 4], ...common]), name, blob);
    index.push(
      record(46, [
        [0, 0x02014b50, 4],
        [4, 20],
        ...common.map(([n, ...rest]) => [n + 2, ...rest]),
        [42, offset, 4],
      ]),
      name,
    );
    offset += 30 + name.length + blob.size;
    length += 46 + name.length;
  }
  return new Blob(
    [
      ...bodies,
      ...index,
      record(22, [
        [0, 0x06054b50, 4],
        [8, files.length],
        [10, files.length],
        [12, length, 4],
        [16, offset, 4],
      ]),
    ],
    { type: "application/zip" },
  );
}
