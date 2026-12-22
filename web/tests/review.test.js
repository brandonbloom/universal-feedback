import { test } from "node:test";
import assert from "node:assert/strict";
import { missingEvidence, prepareReport, recipientNotices, reportFilename, validateSubject } from "../draft.js";
import { packReport, writeReport } from "../report.js";
import { scrub } from "../privacy.js";
import { breadcrumbs, jsonEvidence } from "../collect.js";

test("saved reports are named after a short portable subject", async () => {
  const id = "192e61c0-5fc0-482a-a038-e660781455f2";
  const name = (subject, files = []) => writeReport({ message: "x", fields: { id, subject }, files }).then(reportFilename);
  for (const subject of [undefined, "", "📷", "cOm1", "LPT9", "NUL"]) assert.equal(await name(subject), id + ".md");
  assert.equal(await name("../../Sort / Reset: 42!", [new File(["a"], "a")]), "sort-reset-42.ufb");
  const prefix = "x".repeat(47);
  assert.equal(await name(prefix + " remaining"), prefix + ".md");
});

test("whole literal identifiers, Unicode boundaries and case", async () => {
  const { message, count } = await scrub(
    { message: "a.b A.B a.b_ a.b́ αa.b a.b2 [a.b] axb" },
    "a.b",
  );
  assert.equal(message, "[removed] A.B a.b_ a.b́ αa.b a.b2 [[removed]] axb");
  assert.equal(count, 2);
  await assert.rejects(scrub({}, "  "));
  await assert.rejects(scrub({}, "x".repeat(129)));
});

test("a scrubbed copy leaves out details, replaces late matches and keeps the original", async () => {
  const files = [jsonEvidence("canary", [".".repeat(6000), "canary"]), jsonEvidence("events", [])];
  const result = await scrub({ files }, "canary");
  assert.equal(result.count, 2);
  assert.equal(result.changes[0].nameCount, 1);
  assert.equal(result.changes[0].bodyCount, 1);
  assert.equal(result.changes[0].typeChanged, true);
  assert.match(result.changes[0].excerpt, /\[removed\]/);
  assert.equal(result.files[1].file, files[1].file);
  assert.match(await files[0].file.text(), /canary/);
  const report = await prepareReport({ message: result.message, items: result.files });
  assert.deepEqual([...report.files.keys()], ["attachments/[removed].json", "data/events.json"]);
  assert.doesNotMatch(await (await packReport(report)).text(), /canary/);
});

test("unsupported evidence fails the entire review without mutating the input", async () => {
  for (const [type, content] of [
    ["image/png", "x"],
    ["text/plain", new Uint8Array([255])],
    ["application/json", "a\0b"],
    ["text/plain", "x".repeat(4194305)],
  ]) {
    const draft = {
      message: "x",
      files: [
        jsonEvidence("events", ["x"]),
        { file: new File([content], "sample", { type }) },
      ],
    };
    await assert.rejects(scrub(draft, "x"), /Remove/);
    assert.equal(draft.message, "x");
    assert.match(await draft.files[0].file.text(), /x/);
  }
});

test("snapshot retains only pre-invocation events", async () => {
  assert.throws(() => breadcrumbs(Infinity));
  const log = breadcrumbs(2);
  for (const name of ["old", "first", "second"]) log.record(name);
  const collect = log.snapshot();
  log.record("late");
  assert.deepEqual(
    JSON.parse(await collect().file.text()).map((row) => row.event),
    ["first", "second"],
  );
});

test("expansion past draft limits rejects the proposed copy", async () => {
  await assert.rejects(
    scrub({ message: "x ".repeat(8192) }, "x"),
    /size limit/,
  );
  await assert.rejects(
    scrub({ files: [jsonEvidence("x-" + "a".repeat(120), [])] }, "x"),
    /size limit/,
  );
});

test("a suggested subject stays marked only while unchanged", async () => {
  const fields = { message: "Example", subject: "📷".repeat(120), subjectSource: "generated" };
  assert.equal((await scrub(fields, "Example")).subjectSource, "generated");
  assert.equal((await scrub({ ...fields, subject: "Example" }, "Example")).subjectSource, undefined);
  for (const subject of ["", " ", "a\nb", "a\rb", "\ud800", fields.subject + "x"])
    assert.throws(() => validateSubject(subject));
});

test("only attached evidence satisfies a note's specific references", () => {
  assert.deepEqual(missingEvidence("The video freezes", []), []);
  assert.deepEqual(missingEvidence("unattached photos", []), []);
  assert.deepEqual(missingEvidence("See attached", []), ["an attachment"]);
  assert.deepEqual(missingEvidence("See attachments", ["text/plain"]), []);
  assert.deepEqual(missingEvidence("SCREEN SHOTS attached", ["text/plain"]), ["a screenshot"]);
  assert.deepEqual(missingEvidence("Screenshot and screen recording", []), ["a screenshot", "a video"]);
  assert.deepEqual(missingEvidence("Screen recording", ["video/mp4"]), []);
  for (const note of ["See this video", "Video attached", "Included videos", "screen recording"])
    assert.deepEqual(missingEvidence(note, ["image/png"]), ["a video"]);
});
