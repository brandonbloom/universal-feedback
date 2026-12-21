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
      time: { startMs: 0 },
    })
    .annotate({ file: audio, comment: "Echo", time: { startMs: 1, endMs: 2 } })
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
    { file: image, time: { startMs: 0 } },
    { file: audio, region: { x: 0, y: 0 } },
    { file: audio, time: { startMs: 5, endMs: 5 } },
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
