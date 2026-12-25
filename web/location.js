/** @module location */

const edge = 1 << 19;

// Text that names a place: XMP in photos, and the metadata of videos.
const xmp = /(?:exif:)?GPS(?:Latitude|Longitude|DestLatitude|DestLongitude|Altitude)\s*(?:=\s*(?:"[^"]*"|'[^']*')|>[^<]*<)/g;
const quicktime = /com\.apple\.quicktime\.location\.ISO6709/g;
const atom = /\xA9xyz[^]{4}(?=[+-]\d)/g;
const coordinates = /[+-]\d{1,6}(?:\.\d+)?[+-]\d{1,7}(?:\.\d+)?(?:[+-]\d+(?:\.\d+)?)?(?:CRS[\w:-]*)?\//g;
const exif = /(?:^|exif[^]{0,8}?)(?:II\*\0|MM\0\*)/gi;

/** Where an Exif block keeps its GPS directory. Offsets count from the block's own start. */
function directory(view) {
  const little = view.getUint16(0) === 0x4949;
  const entries = at => Array.from({ length: view.getUint16(at, little) }, (_, i) => at + 2 + i * 12);
  const pointer = entries(view.getUint32(4, little)).find(at => view.getUint16(at, little) === 0x8825);
  if (pointer === undefined) return;
  const at = view.getUint32(pointer + 8, little);
  return { at, little, entries: entries(at) };
}

const places = (view, { little, entries }) => entries.some(at => [2, 4].includes(view.getUint16(at, little)));

function find(bytes) {
  const text = new TextDecoder("latin1").decode(bytes);
  const blocks = [];
  for (const { index, 0: found } of text.matchAll(exif)) {
    try {
      const view = new DataView(bytes.buffer, bytes.byteOffset + index + found.length - 4);
      const gps = directory(view);
      if (gps && places(view, gps)) blocks.push({ view, gps });
    } catch { /* The block is damaged or runs past this part of the file. */ }
  }
  const words = [xmp, quicktime, atom].flatMap(rule => [...text.matchAll(rule)]);
  return { text, blocks, words };
}

/** Photos are read whole. Cameras and phones write a video's place near its start or end. */
function* parts(file) {
  if (!file.type.startsWith("video/") || file.size <= 2 * edge) return yield [0, file.size];
  yield [0, edge];
  yield [file.size - edge, file.size];
}

/**
 * Whether a photo or video says where it was taken. It looks only where cameras
 * and phones usually write that, so false isn't a promise.
 * @param {Blob} file
 * @returns {Promise<boolean>}
 */
export async function hasLocation(file) {
  for (const [start, end] of parts(file)) {
    const { blocks, words } = find(new Uint8Array(await file.slice(start, end).arrayBuffer()));
    if (blocks.length || words.length) return true;
  }
  return false;
}

/**
 * Copy a photo or video without the place it was taken. Everything else stays
 * byte for byte, and the same file always gives the same copy.
 * @param {File} file
 * @returns {Promise<File>}
 * @throws {Error} If the place is still there afterwards.
 */
export async function withoutLocation(file) {
  const pieces = [];
  let done = 0;
  for (const [start, end] of parts(file)) {
    const bytes = new Uint8Array(await file.slice(start, end).arrayBuffer());
    clear(bytes);
    if (!start) fixChecksums(bytes);
    pieces.push(file.slice(done, start), bytes);
    done = end;
  }
  const copy = new File(pieces, file.name, { type: file.type, lastModified: file.lastModified });
  if (await hasLocation(copy)) throw Error("Couldn’t remove the location from " + file.name + ". Remove the file, or keep its location.");
  return copy;
}

function clear(bytes) {
  const { text, blocks, words } = find(bytes);
  for (const { view, gps: { at, little, entries } } of blocks) {
    const sizes = [0, 1, 1, 2, 4, 8, 1, 1, 2, 4, 8, 4, 8];
    for (const entry of entries) {
      const size = (sizes[view.getUint16(entry + 2, little)] ?? 0) * view.getUint32(entry + 4, little);
      const from = view.getUint32(entry + 8, little);
      if (size > 4 && from + size <= view.byteLength)
        new Uint8Array(view.buffer, view.byteOffset + from, size).fill(0);
    }
    // The directory stays, with nothing in it.
    new Uint8Array(view.buffer, view.byteOffset + at, 2 + entries.length * 12).fill(0);
  }
  const blank = ({ index, 0: found }, letter = " ") => bytes.fill(letter.charCodeAt(0), index, index + found.length);
  for (const word of words) {
    const start = word.index;
    if (word[0].startsWith("\xA9")) bytes.set([0x66, 0x72, 0x65, 0x65], start); // An atom named "free" is empty space.
    else if (word[0].startsWith("com.")) bytes.fill(0x78, start + "com.apple.quicktime.".length, start + word[0].length);
    else if (/[>]/.test(word[0])) {
      // Keep the tags, so that the XML still matches up.
      const value = word[0].indexOf(">") + 1;
      bytes.fill(0x20, start + value, start + word[0].length - 1);
      rename(bytes, text, start, word[0].indexOf(">"));
    } else blank(word);
  }
  if (words.some(([found]) => /^(?:\xA9|com)/.test(found)))
    for (const place of text.matchAll(coordinates)) blank(place);
}

/** Give an emptied XMP element a name that says nothing, at both of its ends. */
function rename(bytes, text, start, length) {
  const name = text.slice(start, start + length).trimEnd(), end = text.indexOf("</" + name, start);
  for (const at of [start, end < 0 ? start : end + 2]) bytes.fill(0x78, at + name.lastIndexOf("GPS"), at + name.length);
}

let table;
function crc(bytes) {
  table ??= Uint32Array.from({ length: 256 }, (_, n) => {
    for (let k = 0; k < 8; k++) n = n & 1 ? 0xedb88320 ^ n >>> 1 : n >>> 1;
    return n;
  });
  let sum = ~0;
  for (const byte of bytes) sum = table[(sum ^ byte) & 255] ^ sum >>> 8;
  return ~sum >>> 0;
}

/** Each part of a PNG ends with a checksum of its bytes. */
function fixChecksums(bytes) {
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.length);
  if (bytes.length < 8 || view.getUint32(0) !== 0x89504e47) return;
  for (let at = 8; at + 12 <= bytes.length;) {
    const size = view.getUint32(at);
    if (at + 12 + size > bytes.length) return;
    if (/^(?:eXIf|iTXt|tEXt)$/.test(String.fromCharCode(...bytes.subarray(at + 4, at + 8))))
      view.setUint32(at + 8 + size, crc(bytes.subarray(at + 4, at + 8 + size)));
    at += 12 + size;
  }
}
