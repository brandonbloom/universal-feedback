import { test } from "node:test";
import assert from "node:assert/strict";
import { writeReport } from "@fulbloom/ufb/report";
import { draftIssue } from "@fulbloom/ufb/issue";
import { deliveryFor } from "../plugins.js";
import { keyPlace, placeKey } from "../choices.js";

const shot = new File(["pixels"], "Screenshot 12.png", { type: "image/png" });

test("an issue has the words, and names the files to add", async () => {
  const report = await writeReport({
    message: ["The **captions** freeze & stop.", { file: shot }], fields: { app: "Corkboard" }, files: [shot],
  });
  const { href, files, paste } = await draftIssue({ repository: "Example/Board", report });
  const url = new URL(href);
  assert.equal(url.origin + url.pathname, "https://github.com/example/board/issues/new");
  assert.equal(url.searchParams.get("body"), "The **captions** freeze & stop.\n\n[Screenshot 12.png]\n\nApp: Corkboard\n");
  assert.equal(url.searchParams.get("title"), "The **captions** freeze & stop.");
  assert.deepEqual(files.map(({ name }) => name), ["Screenshot 12.png"]);
  assert.equal(paste, false);
});

test("a long report is pasted, never cut", async () => {
  const message = "Long words. ".repeat(900).trim();
  const { href, text, paste } = await draftIssue({ repository: "example/board", report: await writeReport({ message }) });
  assert.ok(paste && href.length < 8000 && text.startsWith(message));
  assert.equal(new URL(href).searchParams.get("body"), null);
});

test("only a repository can take an issue", async () => {
  const report = await writeReport({ message: "Hi" });
  for (const repository of ["example.org", "settings/profile", "a/b/../c", "https://evil.test/a/b"])
    await assert.rejects(draftIssue({ repository, report }));
});

test("a repository is remembered", () => {
  const key = placeKey({ address: deliveryFor({ github: "Example/Board" }).address({ github: "Example/Board" }) });
  assert.equal(key, "ufb+github://github.com/example/board");
  assert.deepEqual(keyPlace(key), { address: "ufb+github://github.com/example/board" });
});
