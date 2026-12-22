import { test } from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { ReportBuilder, compose } from "../client.js";
import { splitMessage } from "../message.js";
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
  const builder = new ReportBuilder({
    message: ["First.\n", { file: before }, "", { file: clip }, "\nThen this."],
    files: [log, clip, before].map(file => ({ file })),
  });
  const report = await builder.prepare();
  builder.message.length = 0;
  let manifest;
  await report.send({ async submit(sent) { manifest = sent; return sent; }, async resume() {} });
  const id = name => manifest.artifacts.find(artifact => artifact.name === name).id;
  assert.equal(manifest.message, `First.\n\n![Before \\[1\\].png](artifacts/${id(before.name)})\n\n` +
    `[Sort.mp4](artifacts/${id(clip.name)})\n\nThen this.`);
  assert.equal(report.text, "First.\n\nBefore [1].png\n\nSort.mp4\n\nThen this.");
  const paths = manifest.artifacts.map(artifact => "artifacts/" + artifact.id);
  assert.deepEqual(splitMessage(manifest.message, paths), [
    { text: "First." },
    { file: "artifacts/" + id(before.name), label: before.name },
    { file: "artifacts/" + id(clip.name), label: clip.name },
    { text: "Then this." },
  ]);
});

test("pictures alone need no message, and a message can't place a missing or repeated file", async () => {
  const files = [{ file: before }];
  const { manifest } = await compose({ message: ["", { file: before }, " "], files });
  assert.equal(manifest.message, undefined);
  await assert.rejects(compose({ message: ["Hi", { file: clip }], files }), /once/);
  await assert.rejects(compose({ message: ["Hi", { file: before }, { file: before }], files }), /once/);
  await assert.rejects(compose({ message: ["x".repeat(16384), { file: before }], files }), /Shorten/);
});

test("answers travel as one flat file, and blank ones stay out", async () => {
  const builder = new ReportBuilder({ message: "Hi" });
  builder.details = { platform: "web", browser: "" };
  const [{ file, profile }] = (await builder.prepare()).files;
  assert.equal(profile, "details");
  assert.equal(file.name, "details.json");
  assert.deepEqual(JSON.parse(await file.text()), { platform: "web" });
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
