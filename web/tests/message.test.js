import { test } from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { prepareReport } from "../draft.js";
import { plainText, splitMessage } from "../message.js";
import { detectDetails, fitsField, shownFields, validateForm } from "../form.js";

// The draft spec's shared cases keep composers and readers in agreement.
const cases = JSON.parse(await readFile(new URL("../../spec/examples/composer.json", import.meta.url)));

for (const { name, message, files, blocks } of cases.blocks)
  test("split a message: " + name, () => assert.deepEqual(splitMessage(message, files), blocks));

for (const { name, form, answers, shown } of cases.forms)
  test("show fields: " + name, () => {
    assert.equal(validateForm(form).length, form.length);
    assert.deepEqual(shownFields(form, answers).map(field => field.name), shown);
  });

const before = new File(["a"], "Before [1].png", { type: "image/png" });
const clip = new File(["b"], "Sort.mp4", { type: "video/mp4" });
const log = new File(["c"], "log.txt", { type: "text/plain" });

test("placed files keep their order in the saved message", async () => {
  const report = await prepareReport({
    message: ["First.\n", { file: before }, "", { file: clip }, "\nThen this."],
    items: [log, clip, before].map(file => ({ file })),
  });
  assert.equal(report.message, "First.\n\n![Before \\[1\\].png](<attachments/Before [1].png>)\n\n" +
    "[Sort.mp4](<attachments/Sort.mp4>)\n\nThen this.");
  const paths = [...report.files.keys()];
  assert.equal(plainText(report.message, paths), "First.\n\n[Before [1].png]\n\n[Sort.mp4]\n\nThen this.");
  assert.deepEqual(splitMessage(report.message, paths), [
    { text: "First." },
    { file: "attachments/Before [1].png", label: before.name },
    { file: "attachments/Sort.mp4", label: clip.name },
    { text: "Then this." },
  ]);
});

test("a message can't place a missing or repeated file", async () => {
  const items = [{ file: before }];
  await assert.rejects(prepareReport({ message: ["Hi", { file: clip }], items }), /once/);
  await assert.rejects(prepareReport({ message: ["Hi", { file: before }, { file: before }], items }), /once/);
  await assert.rejects(prepareReport({ message: "" }), /Add a message/);
});

test("answers are fields, and requested files take the field's name", async () => {
  const report = await prepareReport({
    message: "Hi", fields: { platform: "web", browser: "" },
    items: [{ file: log, field: "player-log" }, { file: clip, data: "viewport.json" }, { file: before, data: "viewport.json" }],
  });
  assert.equal(report.fields.platform, "web");
  assert.ok(!("browser" in report.fields));
  assert.deepEqual([...report.files.keys()], ["data/player-log.txt", "data/viewport.json", "data/viewport-2.json"]);
});

test("skip unusable parts of a form without losing the rest", () => {
  const good = { name: "steps", label: "Steps" };
  const form = validateForm([
    null, { fields: "steps" }, { when: {}, fields: [good] },
    { label: "Two\nlines", fields: [
      good, good, { name: "id", label: "ID" }, { name: "1", label: "One" }, { name: "x" },
      { name: "y", label: "Y", when: { steps: "a" } }, { name: "z", label: "Z", file: ["text/plain"], value: "a" },
    ] },
  ]);
  assert.deepEqual(form, [{ label: undefined, fields: [good] }]);
  assert.deepEqual(validateForm({}), []);
  assert.ok(fitsField({ file: ["image/*"] }, "image/png"));
  assert.ok(fitsField({ file: ["text/plain"] }, "text/plain;charset=utf-8"));
  assert.ok(!fitsField({ file: ["image/*"] }, "imagery/png"));
});

test("name the browser from its user agent", () => {
  const agent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) ";
  assert.equal(detectDetails(agent + "Version/26.1 Safari/605.1.15").browser, "Safari 26.1");
  assert.equal(detectDetails(agent + "Chrome/143.0.0.0 Safari/537.36").browser, "Chrome 143");
  assert.equal(detectDetails(agent + "Chrome/143.0.0.0 Safari/537.36 Edg/143.0.0.0").browser, "Edge 143");
  assert.deepEqual(detectDetails("Unknown"), { platform: "web" });
});
