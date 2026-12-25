import assert from "node:assert/strict";
import test from "node:test";
import { hasLocation, withoutLocation } from "../location.js";

// One GPS directory holding one entry, in either byte order.
function exif(tag, little = false) {
  const bytes = new Uint8Array(64), view = new DataView(bytes.buffer);
  bytes.set(little ? [0x49, 0x49, 0x2a, 0] : [0x4d, 0x4d, 0, 0x2a]);
  view.setUint32(4, 8, little);
  view.setUint16(8, 1, little);
  view.setUint16(10, 0x8825, little);
  view.setUint32(18, 32, little);
  view.setUint16(32, 1, little);
  view.setUint16(34, tag, little);
  return bytes;
}

test("finds where a photo was taken", async () => {
  assert.equal(await hasLocation(new Blob(["\xff\xd8", "Exif\0\0", exif(2)])), true);
  assert.equal(await hasLocation(new Blob(["RIFF", "EXIF\x40\0\0\0", exif(2, true)])), true);
  assert.equal(await hasLocation(new Blob([new Uint8Array(2 << 20), "eXIf", exif(2)])), true, "at the end");
});

test("finds where a video was taken", async () => {
  assert.equal(await hasLocation(new Blob([new Uint8Array(100), new Uint8Array([0xa9]), "xyz", new Uint8Array(4), "+47.6-122.3/"])), true);
  assert.equal(await hasLocation(new Blob(["com.apple.quicktime.location.ISO6709"])), true);
});

test("ignores files that don't say", async () => {
  assert.equal(await hasLocation(new Blob([])), false);
  assert.equal(await hasLocation(new Blob(["Exif\0\0", exif(29)])), false, "a date but no place");
  assert.equal(await hasLocation(new Blob(["Exif\0\0", exif(2).slice(0, 20)])), false, "cut short");
  assert.equal(await hasLocation(new Blob(["An exif II* walk through nothing"])), false);
});

const read = async file => new Uint8Array(await file.arrayBuffer());

test("a copy leaves out only the place", async () => {
  const photo = new File(["\xff\xd8", "Exif\0\0", exif(2), "pixels"], "park.jpg", { type: "image/jpeg", lastModified: 5 });
  const copy = await withoutLocation(photo);
  assert.equal(await hasLocation(copy), false);
  assert.deepEqual([copy.name, copy.type, copy.lastModified, copy.size], ["park.jpg", "image/jpeg", 5, photo.size]);
  const [before, after] = [await read(photo), await read(copy)];
  const directory = before.length - 6 - 64 + 32;
  assert.deepEqual([...before.keys()].filter(i => before[i] !== after[i] && (i < directory || i > directory + 14)), []);
  assert.deepEqual(await read(await withoutLocation(photo)), after, "the same copy every time");
  assert.equal(await hasLocation(photo), true, "the original stays as it was");
});

test("a copy leaves out a place in words", async () => {
  const xmp = '<a exif:GPSLatitude="47,36N"/><exif:GPSLongitude>122,19W</exif:GPSLongitude><b>Kept</b>';
  const photo = await (await withoutLocation(new File([xmp], "a.jpg", { type: "image/jpeg" }))).text();
  assert.doesNotMatch(photo, /47,36|122,19|GPS/);
  assert.match(photo, /<b>Kept<\/b>/);
  const video = new File([new Uint8Array([0, 0, 0, 30, 0xa9]), "xyz", new Uint8Array(4), "+47.6-122.3/", new Uint8Array(1 << 21), "end"],
    "a.mov", { type: "video/quicktime" });
  const copy = await withoutLocation(video);
  assert.equal(copy.size, video.size);
  assert.equal(await hasLocation(copy), false);
  assert.doesNotMatch(await copy.text(), /47\.6/);
});
