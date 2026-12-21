/** @module archive */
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
/**
 * Build a portable ZIP Blob from a reviewed draft without making a request.
 */
export async function archive({ manifest, parts }) {
  const utf8 = new TextEncoder(),
    bodies = [],
    index = [];
  const files = [["manifest.json", new Blob([JSON.stringify(manifest)])]];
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
