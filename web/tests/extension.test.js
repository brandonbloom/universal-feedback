import { test } from "node:test";
import assert from "node:assert/strict";
import { captureVisibleTab, maskScreenshot, tabBundle } from "@fulbloom/ufb/extension";

test("capture uses the host tabs API and preserves original pixel dimensions", async (t) => {
  const Original = globalThis.Image;
  t.after(() => { globalThis.Image = Original; });
  globalThis.Image = class {
    naturalWidth = 101;
    naturalHeight = 57;
    async decode() { assert.equal(this.src, "data:image/png;base64,AAAA"); }
  };
  const tabs = {
    async captureVisibleTab(id, options) {
      assert.equal(id, undefined);
      assert.deepEqual(options, { format: "png" });
      return "data:image/png;base64,AAAA";
    },
  };
  let drawn = false;
  const canvas = {
    getContext: () => ({ drawImage: () => { drawn = true; } }),
  };
  await captureVisibleTab(tabs, canvas);
  assert.equal(canvas.width, 101);
  assert.equal(canvas.height, 57);
  assert.ok(drawn);
  tabs.captureVisibleTab = async () => { throw Error("denied"); };
  await assert.rejects(captureVisibleTab(tabs, canvas), /denied/);
});

test("mask rounds outwards and rejects invalid normalized edges", () => {
  const ctx = {
    save() {}, restore() {}, resetTransform() {},
    fillRect(...args) { assert.deepEqual(args, [25, 14, 51, 29]); },
  };
  const canvas = { width: 101, height: 57, getContext: () => ctx };
  const bounds = { left: 0.25, top: 0.25, right: 0.75, bottom: 0.75 };
  maskScreenshot(canvas, bounds);
  assert.equal(ctx.fillStyle, "#000");
  for (const right of [0, NaN, 1.5])
    assert.throws(() => maskScreenshot(canvas, { ...bounds, right }), RangeError);
});

test("local export includes only reviewed input and refuses failed PNG encoding", async () => {
  const canvas = { toBlob: (done, type) => done(new Blob(["reviewed pixels"], { type })) };
  const bundle = await tabBundle({ message: "Example", canvas });
  assert.equal(bundle.type, "application/zip");
  assert.match(await bundle.text(), /reviewed pixels/);
  assert.doesNotMatch(await (await tabBundle({ message: "Example" })).text(), /screenshot/);
  canvas.toBlob = (done) => done(null);
  await assert.rejects(tabBundle({ message: "Example", canvas }), /encode screenshot/);
});

test("tab reports include ordinary attachments within the shared file limits", async () => {
  const note = new File(["chosen evidence"], "note.txt", { type: "text/plain" });
  const bundle = await tabBundle({ attachments: [note] });
  assert.match(await bundle.text(), /chosen evidence/);
  await assert.rejects(tabBundle({ attachments: Array(16).fill(note), selectedText: "quote" }), /16 files/);
});
