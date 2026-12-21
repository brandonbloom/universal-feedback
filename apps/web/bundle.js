import { parseManifest } from "../web/archive.js";
import { validateReportMetadata } from "../web/client.js";
import { manifestSchema } from "../web/routes.js";

const limit = 128 * 1024 ** 2;
const uuid = /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i;
const utf8 = new TextDecoder("utf-8", { fatal: true, ignoreBOM: true });

function check(ok) {
  if (!ok)
    throw Error(
      "Invalid or unsupported bundle. Choose a complete stored ZIP with feedback.yaml.",
    );
}

function fields(record, names) {
  check(record && Object.keys(record).every((key) => names.includes(key)));
}

function label(value, max = 128) {
  check(typeof value === "string" && value.trim() && [...value].length <= max);
}

export function validate(m) {
  fields(m, [
    "$schema",
    "id",
    "app",
    "reportingApp",
    "reportingAppVersion",
    "component",
    "traceId",
    "message",
    "subject",
    "subjectSource",
    "artifacts",
  ]);
  check(m.$schema === manifestSchema && uuid.test(m.id) && typeof m.id === "string");
  for (const key of ["app", "component"]) if (m[key] != null) label(m[key]);
  if (m.traceId != null)
    check(typeof m.traceId === "string" && /^[a-f0-9]{32}$/.test(m.traceId));
  validateReportMetadata(m);
  if (m.message != null) label(m.message, 16384);
  if (m.artifacts === undefined) m.artifacts = [];
  check(
    Array.isArray(m.artifacts) &&
      m.artifacts.length <= 16 &&
      (m.message || m.artifacts.length),
  );
  const ids = new Set();
  let total = 0;
  for (const a of m.artifacts) {
    fields(a, [
      "id",
      "name",
      "mediaType",
      "profile",
      "source",
      "size",
      "sha256",
    ]);
    check(typeof a.id === "string" && uuid.test(a.id) && !ids.has(a.id));
    ids.add(a.id);
    label(a.name);
    label(a.mediaType);
    if (a.profile !== undefined) label(a.profile);
    if (a.source != null) label(a.source);
    check(/^[a-z0-9.+-]+\/[a-z0-9.+-]+$/.test(a.mediaType));
    check(
      Number.isSafeInteger(a.size) && a.size > 0 && (total += a.size) <= limit,
    );
    check(typeof a.sha256 === "string" && /^[a-f0-9]{64}$/.test(a.sha256));
  }
}

const table = Uint32Array.from({ length: 256 }, (_, n) => {
  for (let i = 0; i < 8; i++) n = (n >>> 1) ^ (n & 1 ? 0xedb88320 : 0);
  return n;
});

// Read only contiguous stored ZIP32 members. Go writers use signed data descriptors.
function members(buffer) {
  const view = new DataView(buffer);
  const u16 = (i) => view.getUint16(i, true);
  const u32 = (i) => view.getUint32(i, true);
  const name = (i, n) => utf8.decode(new Uint8Array(buffer, i, n));
  const end = buffer.byteLength - 22;
  check(end >= 0 && u32(end) === 0x06054b50 && !u32(end + 4) && !u16(end + 20));
  const count = u16(end + 10);
  let pos = u32(end + 16);
  check(count <= 17 && count === u16(end + 8) && pos + u32(end + 12) === end);
  const entries = new Map();
  let local = 0;
  for (let i = 0; i < count; i++) {
    check(
      u32(pos) === 0x02014b50 &&
        u32(pos + 42) === local &&
        u32(local) === 0x04034b50,
    );
    const flags = u16(pos + 8),
      size = u32(pos + 24),
      crc = u32(pos + 16);
    check(
      !(flags & ~0x808) &&
        flags === u16(local + 6) &&
        !u16(pos + 10) &&
        !u16(local + 8),
    );
    check(size === u32(pos + 20) && !u16(pos + 34));
    const length = u16(pos + 28),
      key = name(pos + 46, length);
    check(
      !entries.has(key) &&
        length === u16(local + 26) &&
        key === name(local + 30, length),
    );
    const start = local + 30 + length + u16(local + 28);
    const bytes = new Uint8Array(buffer, start, size);
    let sum = -1;
    for (const b of bytes) sum = (sum >>> 8) ^ table[(sum ^ b) & 255];
    check(~sum >>> 0 === crc);
    const metadata = flags & 8 ? start + size + 4 : local + 14;
    if (flags & 8) check(u32(metadata - 4) === 0x08074b50);
    check(
      u32(metadata) === crc &&
        u32(metadata + 4) === size &&
        u32(metadata + 8) === size,
    );
    entries.set(key, bytes);
    local = start + size + (flags & 8 ? 16 : 0);
    pos += 46 + length + u16(pos + 30) + u16(pos + 32);
  }
  check(pos === end && local === u32(end + 16));
  return entries;
}

export async function inspect(file) {
  check(file.size <= limit + 256 * 1024);
  const entries = members(await file.arrayBuffer());
  const raw = entries.get("feedback.yaml");
  check(raw?.length <= 128 * 1024);
  const manifest = parseManifest(utf8.decode(raw));
  validate(manifest);
  check(entries.size === manifest.artifacts.length + 1);
  const parts = new Map();
  for (const a of manifest.artifacts) {
    const bytes = entries.get("artifacts/" + a.id);
    parts.set(a.id, await verifiedFile(a, bytes));
  }
  return { manifest, parts };
}

export async function verifiedFile(artifact, bytes) {
  if (!bytes || bytes.byteLength !== artifact.size || artifact.size > limit)
    throw Error("Attachment size mismatch.");
  const hash = new Uint8Array(await crypto.subtle.digest("SHA-256", bytes));
  if (Array.from(hash, (b) => b.toString(16).padStart(2, "0")).join("") !== artifact.sha256)
    throw Error("Attachment digest mismatch. The draft was left intact.");
  return new File([bytes], artifact.name, { type: artifact.mediaType });
}
