import { test } from "node:test";
import assert from "node:assert/strict";
import { writeReport } from "@fulbloom/ufb/report";
import { emailDraft, emailText } from "@fulbloom/ufb/mail";
import { prepareReport } from "../draft.js";

const to = "team+feedback@example.org";
const shot = new File(["pixels"], "Screenshot 12.png", { type: "image/png" });

test("an email reads like any other, with one optional line about UFB", async () => {
  const report = await writeReport({
    message: ["The captions freeze after I skip ahead.", { file: shot }, "It happens every time."],
    fields: { app: "Corkboard", version: "2.4", via: "Some tool 1.0" }, files: [shot],
  });
  const plain = "The captions freeze after I skip ahead.\n\n[Screenshot 12.png]\n\nIt happens every time.\n\n" +
    "App: Corkboard\nVersion: 2.4\n";
  assert.deepEqual(await emailText(report), {
    subject: "The captions freeze after I skip ahead.",
    text: plain + "\nSent with UFB: https://www.brandonbloom.name/universal-feedback/\n",
  });
  assert.equal((await emailText(report, { mention: false })).text, plain);
  const titled = await writeReport({ message: "x", fields: { subject: "Captions" } });
  assert.equal((await emailText(titled)).subject, "Captions");
  const long = await emailText(await writeReport({ message: "one two three ".repeat(10) }));
  assert.ok(long.subject.length <= 71 && long.subject.endsWith("…"));
});

test("comments on files become text", async () => {
  const report = await prepareReport({ message: "Look", items: [
    { file: shot, notes: [{ comment: "Hidden", region: { x: .1, y: .1 } }] },
    { file: new File(["v"], "clip.mov", { type: "video/quicktime" }), notes: [{ comment: "Freezes", time: { start: "12.5s" } }] },
  ] });
  assert.match((await emailText(report)).text,
    /^Look\n\nScreenshot 12.png, near the top left: Hidden\nclip.mov, at 12.5s: Freezes\n\nSent/);
  const draft = await (await emailDraft({ to, report })).text();
  assert.equal(draft.match(/Content-Disposition/g).length, 2);
  assert.doesNotMatch(draft, /annotations|\.ufb/);
});

test("one mailbox and no header injection", async () => {
  const report = await writeReport({ message: "Hi", fields: { subject: "Hi\r\nBcc: bad@example.org" } });
  for (const address of [to + "\n", to + "\r\nBcc: " + to, to + "," + to, "mailto:" + to, "é@example.org",
    "a..b@example.org", "a".repeat(65) + "@example.org"])
    await assert.rejects(emailDraft({ to: address, report }));
  assert.doesNotMatch(await (await emailDraft({ to, report })).text(), /Bcc:/);
});

test("UTF-8 subjects are folded, and files keep their names and bytes", async () => {
  const subject = "Hello 🌐".repeat(10);
  const file = new File(["example bytes"], 'Écran "1".txt', { type: "text/plain" });
  const report = await writeReport({ message: "Line 1\nBcc: innocent@example.org", fields: { subject }, files: [file] });
  const text = await (await emailDraft({ to, report })).text();
  assert.equal([...text.matchAll(/=\?UTF-8\?B\?(.+?)\?=/g)].map(m => Buffer.from(m[1], "base64").toString()).join(""), subject);
  assert.ok(text.split("\r\n").every(line => line.length <= 998));
  assert.ok(text.includes(Buffer.from("example bytes").toString("base64")));
  assert.ok(text.includes("filename*=UTF-8''%C3%89cran%20-1-.txt"));
  assert.ok(!text.includes("Bcc:"));
});
