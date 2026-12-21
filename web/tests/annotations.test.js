import { test } from "node:test";
import assert from "node:assert/strict";
import { ReportBuilder } from "../client.js";
import { readFile } from "node:fs/promises";

const media = (type) => new File(["synthetic"], "same", { type });
const image = media("image/png"),
  audio = media("audio/wav"),
  video = media("video/mp4");

test("resolve media by identity and keep anchors stable on export and send", async () => {
  const report = await new ReportBuilder()
    .attach(image)
    .attach(video)
    .attach(audio)
    .annotate({
      file: image,
      comment: "Move it",
      region: { x: 0.25, y: 0.3 },
      page: { selector: "#play" },
    })
    .annotate({
      file: video,
      comment: "Wrong image",
      region: { x: 0, y: 0, width: 1, height: 1 },
      time: { start: "00:00" },
    })
    .annotate({
      file: audio,
      comment: "Echo",
      time: { start: "2.5s", end: "2501ms" },
    })
    .prepare();
  const attachment = report.files.at(-1);
  assert.equal(attachment.profile, "annotations");
  const raw = await attachment.file.text();
  const schema = JSON.parse(
    await readFile(
      new URL("../../spec/2026.12.20/annotations.schema.json", import.meta.url),
    ),
  );
  const doc = JSON.parse(raw);
  assert.equal(doc.$schema, schema.$id);
  assert.deepEqual(doc.comments[1].time, { start: "00:00" });
  assert.deepEqual(doc.comments[2].time, { start: "2.5s", end: "2501ms" });
  const archive = await (await report.export()).text();
  assert.ok(archive.includes(raw));
  await report.send({
    async submit({ artifacts }) {
      assert.deepEqual(
        doc.comments.map((c) => c.artifactId),
        artifacts.slice(0, 3).map((a) => a.id),
      );
      for (const c of doc.comments) assert.ok(archive.includes(c.artifactId));
    },
    async resume({ parts }) {
      assert.equal([...parts.values()].at(-1), attachment.file);
    },
  });
});

test("a page selection alone can carry a report", async () => {
  const report = await new ReportBuilder()
    .annotate({ comment: "Rename", page: { quote: "Next" } })
    .prepare();
  assert.equal(report.files.length, 1);
  assert.equal(
    JSON.parse(await report.files[0].file.text()).comments[0].artifactId,
    undefined,
  );
});

test("reject dangling, ambiguous, malformed and incompatible targets", async () => {
  for (const entry of [
    { file: video },
    { file: image, time: { start: "00:00" } },
    { file: audio, region: { x: 0, y: 0 } },
    { file: audio, time: { start: "5", end: "5" } },
    { file: image, region: { x: 0.4, y: 0, width: 0.7, height: 1 } },
    { file: image, region: { x: 0, y: 0, height: 1 } },
    { page: { selector: "a", url: "https://a.test/?secret" } },
    { page: { viewport: { x: 4, y: 1, width: 4, height: 2 } } },
    { page: { quote: "x" }, comment: " " },
    {},
  ])
    await assert.rejects(
      new ReportBuilder()
        .attach(image)
        .attach(audio)
        .annotate({ comment: "Test", ...entry })
        .prepare(),
      /Invalid annotation/,
    );
  await assert.rejects(
    new ReportBuilder()
      .attach(image)
      .attach(image)
      .annotate({ comment: "test", file: image })
      .prepare(),
    /file reference/,
  );
});

function timedReport(time) {
  return new ReportBuilder()
    .attach(video)
    .annotate({ file: video, comment: "Timing", time })
    .prepare();
}

test("compare mixed time formats to the millisecond", async () => {
  for (const [start, end] of [
    ["0", "0.001"],
    ["2.5", "2501ms"],
    ["00:02.50", "2.501s"],
    ["59:59.999", "01:00:00"],
    ["100:00:00.1", "360000101ms"],
    ["9007199254740.990s", "9007199254740991ms"],
    ["9007199254740990ms", "9007199254740.991"],
  ]) await timedReport({ start, end });
});

test("reject malformed, ambiguous, out-of-bounds or unordered times", async () => {
  for (const start of [
    0, null, "", "-1", "+2", ".5", "1.", "2.0001", "1e3", " 2", "2\n",
    "1.5ms", "1:02", "00:60", "60:00", "1:02:03", "02:60:00", "00:00s",
    "9007199254740992ms", "9007199254740.992", "99999999999:00:00",
  ]) await assert.rejects(timedReport({ start }), /Invalid annotation time/);
  for (const time of [
    { startMs: 0 },
    { start: "0", endMs: 1 },
    { end: "1" },
    { start: "0", end: 1 },
    { start: "00:02.500", end: "2500ms" },
    { start: "02:00:00", end: "7199.999s" },
  ]) await assert.rejects(timedReport(time), /Invalid annotation/);
});
