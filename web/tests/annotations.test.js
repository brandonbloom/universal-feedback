import { test } from "node:test";
import assert from "node:assert/strict";
import { prepareReport } from "../draft.js";

const media = (type) => new File(["synthetic"], "same", { type });
const image = media("image/png"),
  audio = media("audio/wav"),
  video = media("video/mp4");

const comments = async report => JSON.parse(await report.files.get("data/annotations.json").text()).comments;

test("comments name files by their path in the report", async () => {
  const report = await prepareReport({
    items: [
      { file: image, notes: [{ comment: "Move it", region: { x: 0.25, y: 0.3 }, page: { selector: "#play" } }] },
      { file: video, notes: [{ comment: "Wrong image", region: { x: 0, y: 0, width: 1, height: 1 }, time: { start: "00:00" } }] },
      { file: audio, field: "echo", notes: [{ comment: "Echo", time: { start: "2.5s", end: "2501ms" } }] },
    ],
  });
  const written = await comments(report);
  assert.deepEqual(written.map(({ file }) => file), ["attachments/same", "attachments/same (2)", "data/echo"]);
  assert.ok(written.every(({ file }) => report.files.has(file)));
  assert.deepEqual(written[1].time, { start: "00:00" });
  assert.deepEqual(written[2].time, { start: "2.5s", end: "2501ms" });
});

test("a page selection alone can carry a report", async () => {
  const report = await prepareReport({ annotations: [{ comment: "Rename", page: { quote: "Next" } }] });
  assert.deepEqual(await comments(report), [{ comment: "Rename", page: { quote: "Next" } }]);
});

test("reject dangling, malformed and incompatible targets", async () => {
  for (const { file, ...entry } of [
    { file: image, time: { start: "00:00" } },
    { file: audio, region: { x: 0, y: 0 } },
    { file: audio, time: { start: "5", end: "5" } },
    { file: image, region: { x: 0.4, y: 0, width: 0.7, height: 1 } },
    { file: image, region: { x: 0, y: 0, height: 1 } },
    { page: { selector: "a", url: "https://a.test/?secret" } },
    { page: { viewport: { x: 4, y: 1, width: 4, height: 2 } } },
    { page: { quote: "x" }, comment: " " },
    {},
  ]) {
    const note = { comment: "Test", ...entry };
    await assert.rejects(prepareReport(file ? { items: [{ file, notes: [note] }] } : { annotations: [note] }),
      /Invalid annotation/);
  }
});

function timedReport(time) {
  return prepareReport({ items: [{ file: video, notes: [{ comment: "Timing", time }] }] });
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
