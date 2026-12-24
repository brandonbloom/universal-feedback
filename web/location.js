/** @module location */

const edge = 1 << 19;

/** Whether an Exif block names a latitude. Offsets count from its own start. */
function placed(view) {
  const little = view.getUint16(0) === 0x4949;
  const entry = (directory, wanted) => {
    for (let i = 0, count = view.getUint16(directory, little); i < count; i++) {
      const at = directory + 2 + i * 12;
      if (view.getUint16(at, little) === wanted) return at;
    }
  };
  const gps = entry(view.getUint32(4, little), 0x8825);
  return gps !== undefined && entry(view.getUint32(gps + 8, little), 2) !== undefined;
}

/**
 * Whether a photo or video says where it was taken. Looks only at the start and
 * end of the file, where cameras and phones write it, so false isn't a promise.
 * @param {Blob} file
 * @returns {Promise<boolean>}
 */
export async function hasLocation(file) {
  const parts = [file.slice(0, edge)];
  if (file.size > edge) parts.push(file.slice(Math.max(edge, file.size - edge)));
  for (const part of parts) {
    const bytes = await part.arrayBuffer();
    const text = new TextDecoder("latin1").decode(bytes);
    if (/GPSLatitude|com\.apple\.quicktime\.location\.ISO6709|\xA9xyz[^]{4}[+-]\d/.test(text)) return true;
    for (const { index, 0: found } of text.matchAll(/exif[^]{0,8}?(?:II\*\0|MM\0\*)/gi)) {
      try {
        if (placed(new DataView(bytes, index + found.length - 4))) return true;
      } catch { /* The block is damaged or runs past this part of the file. */ }
    }
  }
  return false;
}
