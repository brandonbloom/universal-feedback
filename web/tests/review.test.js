import { test } from "node:test";
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { Client, compose, missingEvidence } from "../client.js";
import { archive, bundleFilename, parseManifest } from "../archive.js";
import { manifestSchema, version } from "../routes.js";
import { scrub } from "../privacy.js";
import { breadcrumbs, jsonEvidence } from "../collect.js";

test("bundle names use short portable subjects and preserve untitled defaults", () => {
  const id = crypto.randomUUID();
  for (const subject of [undefined, "", "📷", "cOm1", "LPT9", "NUL"]) {
    assert.equal(bundleFilename(subject), "feedback.ufb");
    assert.equal(bundleFilename(subject, id), id + ".ufb");
  }
  assert.equal(bundleFilename("../../Sort / Reset: 42!", id), "sort-reset-42.ufb");
  assert.equal(bundleFilename(undefined, "../../private"), "feedback.ufb");
  const prefix = "x".repeat(47);
  assert.equal(bundleFilename(prefix + " remaining"), prefix + ".ufb");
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

test("review copy strips context, replaces late matches and rehashes only reviewed bytes", async () => {
  const original = {
    app: "canary",
    reportingApp: "canary",
    reportingAppVersion: "canary",
    component: "canary",
    traceId: "canary",
    files: [
      {
        ...jsonEvidence("canary", [".".repeat(6000), "canary"]),
        source: "canary",
      },
      { ...jsonEvidence("events", []), source: "canary" },
    ],
  };
  const result = await scrub(original, "canary");
  assert.equal(result.count, 2);
  assert.equal(result.changes[0].nameCount, 1);
  assert.equal(result.changes[0].bodyCount, 1);
  assert.match(result.changes[0].excerpt, /\[removed\]/);
  assert.equal(result.files[1].file, original.files[1].file);
  assert.match(await original.files[0].file.text(), /canary/);
  const draft = await compose(result);
  const [a] = draft.manifest.artifacts;
  assert.equal(a.profile, "file");
  assert.equal(a.mediaType, "text/plain");
  const bytes = await draft.parts.get(a.id).bytes();
  assert.equal(a.size, bytes.length);
  assert.equal(a.sha256, createHash("sha256").update(bytes).digest("hex"));
  assert.doesNotMatch(await (await archive(draft)).text(), /canary/);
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

test("media parameters are omitted and matching profile metadata is cleared", async () => {
  const file = new File(["ok"], "log.txt", {
    type: "text/plain; charset=utf-8",
  });
  const input = { files: [{ file, profile: "example.org/canary/v1" }] };
  assert.equal(
    (await compose(input)).manifest.artifacts[0].mediaType,
    "text/plain",
  );
  const result = await scrub(input, "canary");
  assert.equal(result.files[0].profile, "file");
  assert.equal(result.changes[0].metadataRemoved, true);
  assert.equal(result.count, 0);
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

test("interactive report retries the same selection without an archive", async () => {
  const { ReportBuilder } = await import("../client.js");
  const file = new File(["sample"], "sample.txt");
  const builder = new ReportBuilder({
    message: "Playback paused", reportingApp: "Example", reportingAppVersion: "1.0",
  }).attach(file);
  const report = await builder.prepare();
  builder.reportingApp = "Edited";
  builder.reportingAppVersion = "2";
  assert.equal(report.reportingApp, "Example");
  assert.equal(report.reportingAppVersion, "1.0");
  builder.files.length = 0;
  builder.message = "Another issue";
  assert.equal(report.files[0].file, file);
  assert.equal(report.message, "Playback paused");
  const ids = [];
  const client = {
    async submit({ id, message, reportingApp, reportingAppVersion }) {
      assert.equal(reportingApp, report.reportingApp);
      assert.equal(reportingAppVersion, report.reportingAppVersion);
      assert.equal(message, report.message);
      ids.push(id);
      return { id };
    },
    async resume({ parts }) {
      assert.deepEqual([...parts.values()], [file]);
      if (ids.length === 1) throw Error("interrupted");
    },
  };
  await assert.rejects(report.send(client), /interrupted/);
  const receipt = await report.send(client);
  assert.equal(report.id, receipt.id);
  assert.deepEqual(ids, [report.id, report.id]);
  assert.match(await (await report.export()).text(), new RegExp(receipt.id));
});

test("read old subjects without accepting mixed metadata", () => {
  const old = 'ufb: "2026.12.20"\ntitle: "Example"\ntitleSource: "generated"';
  assert.deepEqual({ ...parseManifest(old) }, { $schema: manifestSchema, subject: "Example", subjectSource: "generated" });
  assert.throws(() => parseManifest(old + '\nsubject: "Other"'));
  assert.throws(() => parseManifest('subjectSource: "generated"\ntitle: "Example"'));
});

test("subject provenance survives only unchanged subjects", async () => {
  const { ReportBuilder } = await import("../client.js");
  const fields = { message: "Example", subject: "📷".repeat(120), subjectSource: "generated" };
  const builder = new ReportBuilder(fields);
  const prepared = await builder.prepare();
  assert.equal(prepared.subjectSource, "generated");
  builder.subject = "Edited";
  assert.equal((await builder.prepare()).subjectSource, undefined);
  assert.equal(prepared.subject, fields.subject);
  assert.equal((await scrub(fields, "Example")).subjectSource, "generated");
  for (const subject of ["", " ", "a\nb", "a\rb", "\ud800", fields.subject + "x", undefined])
    await assert.rejects(compose({ ...fields, subject }));
  await assert.rejects(compose({ ...fields, subjectSource: "other" }));
  await assert.rejects(compose({ subject: "Subject only" }));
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

test("reporting app and version require two valid single lines", async () => {
  const value = "📷".repeat(120);
  const draft = await compose({ message: "Example", reportingApp: value, reportingAppVersion: value });
  const client = new Client("https://example.invalid", () => assert.fail("unexpected request"));
  for (const key of ["reportingApp", "reportingAppVersion"]) {
    for (const invalid of [undefined, null, 1, "", " ", "a\nb", "a\rb", "\ud800", value + "x"]) {
      const manifest = { ...draft.manifest, [key]: invalid };
      await assert.rejects(compose(manifest), /reporting app/);
      await assert.rejects(client.submit(manifest), /reporting app/);
      await assert.rejects(archive({ ...draft, manifest }), /reporting app/);
    }
    assert.throws(() => parseManifest(key + ': "Example"'), /reporting app/);
  }
});

test("manifest schema is canonical in archives and retries, without changing capability versions", async () => {
  const { manifest, parts } = await compose({ message: "Example" });
  assert.equal(manifest.$schema, manifestSchema);
  assert.ok(!Object.hasOwn(manifest, "ufb"));
  const { $schema, ...rest } = manifest;
  const legacy = { ufb: version, ...rest };
  const legacyYAML = `ufb: "${version}"\nmessage: "Example"`;
  assert.equal(parseManifest(legacyYAML).$schema, manifestSchema);
  const schemaLine = `$schema: "${manifestSchema}"`;
  assert.equal(parseManifest(schemaLine).$schema, manifestSchema);
  assert.ok((await (await archive({ manifest: legacy, parts })).text()).includes(schemaLine));
  const client = new Client("https://example.invalid", (url, init) => {
    if (url.endsWith("/ufb")) return Response.json({ ufb: version });
    if (init.method === "GET") return Response.json({ manifest: legacy });
    assert.deepEqual(JSON.parse(init.body), JSON.parse(JSON.stringify(manifest)));
    return Response.json({ id: manifest.id });
  });
  assert.deepEqual(await client.capabilities(), { ufb: version });
  await client.submit(legacy);
  assert.equal((await client.read(manifest.id)).manifest.$schema, manifestSchema);
  assert.equal(legacy.ufb, version);
  for (const bad of [rest, { ...manifest, ufb: version }, { ...manifest, $schema: "unknown" }]) {
    await assert.rejects(client.submit(bad), /manifest/);
    await assert.rejects(archive({ manifest: bad, parts }), /manifest/);
  }
  for (const bad of [schemaLine + "\n" + legacyYAML, schemaLine + "\n" + schemaLine,
    '$schema: "unknown"', 'ufb: "old"', schemaLine + "\nartifacts:\n  - " + schemaLine])
    assert.throws(() => parseManifest(bad));
});
