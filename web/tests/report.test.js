import { test } from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { deflateRawSync } from "node:zlib";
import { attachmentPaths, InvalidReport, packReport, readReport, ReportTooLarge, withoutFiles, writeReport } from "../report.js";
import { findSecurityContact, findSite, listTracked, readSecurityText, RefusedReport, replyTracked, sendReport } from "../sink.js";
import { splitMessage } from "../message.js";

const cases = JSON.parse(await readFile(new URL("../../spec/examples/cases.json", import.meta.url)));

// Pack any entries, however broken, since packReport refuses to.
function archive(entries, deflate) {
  const bodies = [], index = [];
  let offset = 0;
  for (const [path, text] of entries) {
    const name = Buffer.from(path), data = Buffer.from(text), packed = deflate ? deflateRawSync(data) : data;
    let crc = -1;
    for (const byte of data) {
      crc ^= byte;
      for (let i = 0; i < 8; i++) crc = (crc >>> 1) ^ (crc & 1 ? 0xedb88320 : 0);
    }
    const common = Buffer.alloc(26);
    common.writeUInt16LE(20, 0);
    common.writeUInt16LE(deflate ? 8 : 0, 4);
    common.writeInt32LE(~crc, 10);
    common.writeUInt32LE(packed.length, 14);
    common.writeUInt32LE(1, 18); // The claimed size is never trusted.
    common.writeUInt16LE(name.length, 22);
    const tail = Buffer.alloc(14);
    tail.writeUInt32LE(offset, 10);
    index.push(Buffer.from("PK\x01\x02\x14\0"), common, tail, name);
    bodies.push(Buffer.from("PK\x03\x04"), common, name, packed);
    offset += 30 + name.length + packed.length;
  }
  const end = Buffer.alloc(22);
  end.write("PK\x05\x06");
  end.writeUInt16LE(entries.length, 10);
  end.writeUInt32LE(Buffer.concat(index).length, 12);
  end.writeUInt32LE(offset, 16);
  return new Blob([...bodies, ...index, end]);
}

for (const { name, markdown, entries, deflate, accept, fields = {}, waiting = [] } of cases)
  test("read a report: " + name, async () => {
    const source = entries ? archive(entries, deflate) : new Blob([markdown]);
    if (!accept) return assert.rejects(readReport(source), InvalidReport);
    const report = await readReport(source);
    for (const [key, value] of Object.entries(fields)) assert.deepEqual(report.fields[key], value);
    assert.deepEqual(report.later.map(({ path }) => path), waiting);
  });

const shot = new File(["pixels"], "Bild & Ton [1] 100%.png", { type: "image/png" });
const log = new File(["abc"], "a.log", { type: "text/plain" });

test("a written report reads back the same", async () => {
  const fields = {
    subject: "Say \"no\": 2.50 \\ #1\n---\nid: x", app: "yes", empty: "", "needs quoting": "\u2028\u0007é📷",
    list: ["a", { path: "x", b: "y" }],
  };
  const report = await writeReport({
    message: ["Before\n", { file: shot }, "After"], fields, files: [log, shot],
    data: { "system.json": new Blob(["{}"]) },
  });
  assert.deepEqual([...report.files.keys()], ["attachments/a.log", "attachments/Bild & Ton [1] 100%.png", "data/system.json"]);
  assert.deepEqual(splitMessage(report.message, [...report.files.keys()]), [
    { text: "Before" }, { file: "attachments/" + shot.name, label: shot.name }, { text: "After" },
  ]);
  const packed = await packReport(report);
  const copy = await readReport(packed);
  assert.equal(copy.markdown, report.markdown);
  assert.deepEqual(copy.fields, report.fields);
  assert.equal(copy.message, report.message);
  assert.equal(await copy.files.get("attachments/a.log").text(), "abc");
  const { empty: _, ...kept } = fields;
  for (const [name, value] of Object.entries(kept)) assert.deepEqual(copy.fields[name], value);
  assert.equal("empty" in copy.fields, false);
  await assert.rejects(readReport(packed, 100), ReportTooLarge);
  await assert.rejects(writeReport({ message: " " }), InvalidReport);
  await assert.rejects(writeReport({ message: ["Hi", { file: log }] }), /once/);
  await assert.rejects(writeReport({ message: "Hi", data: { "../x": log } }), /data file name/);
});

test("pictures alone keep their order", async () => {
  const report = await writeReport({ message: [{ file: shot }, { file: log }], files: [log, shot] });
  assert.deepEqual(splitMessage(report.message, [...report.files.keys()]).map(({ file }) => file),
    ["attachments/" + shot.name, "attachments/a.log"]);
});

test("file names change only where they have to", () => {
  const names = ["image.JPG", "Image.jpg", "../../etc/passwd", "CON.txt", "...", "a?.log", "end. .", "é".repeat(300) + ".log"];
  const paths = [...attachmentPaths(names.map(name => new File([], name))).values()].map(path => path.slice(12));
  assert.deepEqual(paths.slice(0, -1),
    ["image.JPG", "Image (2).jpg", "-..-etc-passwd", "_CON.txt", "file", "a-.log", "end"]);
  assert.ok(Buffer.byteLength(paths.at(-1)) <= 255 && paths.at(-1).endsWith("é.log"));
});

test("a bomb stops at the limit", async () => {
  const bomb = archive([["feedback.md", "Hi"], ["attachments/a", "0".repeat(1 << 20)]], true);
  await assert.rejects(readReport(bomb, 1 << 16), ReportTooLarge);
});

const json = (value, status = 200) => new Response(JSON.stringify(value), { status });

test("a site's description is checked before use", async () => {
  const find = (doc, page = "example.org/a?b") => findSite(page, async (url, options) => {
    assert.equal(url, new URL("/.well-known/ufb.json", page.includes("://") ? page : "https://" + page).href);
    assert.equal(options.credentials, "omit");
    return json(doc);
  });
  const site = await find({ name: "Board\u202e", visibility: "all", send: { url: "/in" }, tracker: { reports: "https://10.0.0.1/" } });
  assert.deepEqual(site, {
    origin: "https://example.org", name: "Board ", visibility: undefined, privacy: undefined, form: undefined, email: undefined,
    identity: undefined, security: undefined,
    send: { url: "https://example.org/in", accepts: ["text/markdown", "application/zip"], maxBytes: undefined, later: false },
    tracker: { page: undefined, reports: undefined },
  });
  assert.equal((await find({ email: "a@example.org" })).email, "a@example.org");
  const identity = async value => (await find({ send: { url: "/in" }, identity: value })).identity;
  assert.deepEqual(await identity({ required: true, why: "Members\nonly", resource: "https://example.org/" }), { required: true, why: "Members only" });
  assert.deepEqual(await identity({ required: "yes", why: 4 }), { required: false, why: undefined });
  assert.equal(await identity("yes"), undefined);
  assert.equal((await find({ send: { url: "https://other.example/in" } })).send.url, "https://other.example/in");
  for (const url of ["http://other.example/in", "http://127.0.0.1:8788/", "https://localhost/", "https://2130706433/",
    "https://192.168.1.1/", "https://[::1]/", "https://[fd00::1]/", "https://a:b@example.org/", "javascript:alert(1)"])
    await assert.rejects(find({ send: { url } }), url);
  await assert.rejects(find({ name: "x".repeat(40000), send: { url: "/in" } }));
  await assert.rejects(find({}));
  await assert.rejects(find({ send: { url: "/in" } }, "http://example.org"));
  assert.equal((await find({ send: { url: "/in" } }, "http://localhost:8788")).send.url, "http://localhost:8788/in");
});

const securityCases = JSON.parse(await readFile(new URL("../../spec/examples/security.json", import.meta.url)));
for (const { name, text, contact } of securityCases)
  test("security.txt: " + name, () => assert.deepEqual(readSecurityText(text), contact));

test("a security contact comes from security.txt, then ufb.json", async () => {
  const find = async (page, file, site) => {
    const asked = [];
    const found = await findSecurityContact(page, site, async (url, options) => {
      asked.push(url);
      assert.equal(options.credentials, "omit");
      assert.equal(options.redirect, "error");
      if (file === undefined) throw new TypeError("blocked");
      return new Response(file, { status: file ? 200 : 404 });
    });
    return [found, asked];
  };
  const listed = "Contact: mailto:security@example.org\n", site = { security: { page: "https://example.org/report" } };
  assert.deepEqual(await find("example.org/a?b", listed, site),
    [{ email: "security@example.org", from: "security.txt" }, ["https://example.org/.well-known/security.txt"]]);
  assert.deepEqual((await find("example.org", undefined, site))[0], { page: "https://example.org/report", from: "ufb.json" });
  assert.deepEqual((await find("example.org", "Contact: tel:+1-201-555-0123", site))[0].from, "ufb.json");
  assert.equal((await find("example.org", ""))[0], undefined);
  assert.equal((await find("example.org", "#".repeat(40000) + "\n" + listed))[0], undefined);
  assert.deepEqual(await find("https://github.com/sam/board/issues", listed),
    [{ page: "https://github.com/sam/board/security", from: "GitHub" }, []]);
  assert.equal((await find("https://github.com/settings/profile", listed))[0].from, "security.txt");
});

test("files follow when a site has a size limit", async () => {
  const report = await writeReport({ message: "Hi", files: [new File(["x".repeat(5000)], "big.mov")] });
  const calls = [];
  const transport = async (url, { method, body }) => {
    calls.push([method, url, body?.type, body?.size]);
    if (method === "PUT") return new Response(null, { status: 204 });
    const sent = await readReport(body);
    return json({ ref: "#1", page: "javascript:x", report: "/r/1", uploads: { [sent.later[0].path]: "/up/1", "attachments/other": "/up/2" } });
  };
  const site = { send: { url: "https://example.org/in", accepts: ["application/zip"], maxBytes: 2000, later: true } };
  assert.equal((await withoutFiles(report)).markdown, (await withoutFiles(report)).markdown);
  site.send.accepts.push("text/markdown");
  assert.deepEqual(await sendReport(site, report, { transport }),
    { ref: "#1", page: undefined, report: "https://example.org/r/1", missing: ["attachments/other"] });
  assert.deepEqual(calls.map(call => call.slice(0, 3)), [
    ["POST", "https://example.org/in", "text/markdown"], ["PUT", "https://example.org/up/1", "application/octet-stream"],
  ]);
  site.send.later = false;
  await assert.rejects(sendReport(site, report, { transport }), ReportTooLarge);
  site.send.accepts = ["text/markdown"];
  await assert.rejects(sendReport(site, report, { transport }), /kind/);
});

test("answers and refusals", async () => {
  const note = await writeReport({ message: "Hi" });
  const site = { send: { url: "https://example.org/in" } };
  assert.deepEqual((await sendReport(site, note, { transport: async () => new Response(null, { status: 204 }) })).missing, []);
  assert.deepEqual((await sendReport(site, note, { transport: async () => new Response("<p>Thanks") })).missing, []);
  await assert.rejects(sendReport(site, note, { transport: async () => json({ detail: "Too long" }, 413) }),
    error => error instanceof RefusedReport && error.status === 413 && error.detail === "Too long");
  site.send.accepts = ["application/zip"];
  await sendReport(site, note, { transport: async (_, { body }) => {
    assert.equal(body.type, "application/zip");
    assert.equal((await readReport(body)).message, "Hi");
    return new Response(null, { status: 204 });
  } });
  await replyTracked("https://example.org/r/1", note, async url => {
    assert.equal(url, "https://example.org/r/1");
    return new Response(null, { status: 204 });
  });
  assert.equal((await listTracked("https://example.org/r", async () => json({ reports: [], next: "/r?after=1" }))).next,
    "https://example.org/r?after=1");
});
