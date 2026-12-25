import assert from "node:assert/strict";
import test from "node:test";
import { openChoices } from "../choices.js";
import { matchScreenshot, rememberedPlace, sendQuestions } from "../send-check.js";

const asks = async (draft, place) => (await sendQuestions({ texts: [], files: [], ...draft }, place)).map(({ kind }) => kind);
const key = "https://a.test#public";

test("a place asks until it is trusted", async () => {
  const choices = openChoices();
  const draft = { texts: ["Write to sam@example.org"] };
  const place = () => rememberedPlace({ name: "a.test", key, visibility: "public" }, choices);
  assert.deepEqual(await asks(draft, place()), ["site", "address"]);
  choices.setTrust(key, "a.test", true);
  assert.deepEqual(await asks(draft, place()), []);
  assert.deepEqual(await asks(draft, rememberedPlace({ name: "a.test", key: "https://a.test" }, choices)), ["site", "address"],
    "who can read it is part of what was trusted");
  assert.deepEqual(await asks(draft, rememberedPlace({ name: "b.test", key: "https://b.test#private", visibility: "private" }, choices)), []);
  assert.deepEqual(await asks(draft, rememberedPlace({ name: "sam", key: "mailto:sam@example.org", email: "sam@example.org" }, choices)), []);
});

test("another host gets named", async () => {
  const [question] = await sendQuestions({ texts: [], files: [] },
    rememberedPlace({ name: "a.test", key: "k", visibility: "private", forwards: "inbox.test" }, openChoices()));
  assert.equal(question.text, "It goes to inbox.test.");
});

test("only what the person hasn't settled is asked", async () => {
  const texts = ["My password: hunter2-maple"];
  const [question] = await sendQuestions({ texts, files: [] });
  assert.deepEqual([question.kind, question.value], ["secret", "hunter2-maple"]);
  assert.deepEqual(await asks({ texts, kept: value => value === "hunter2-maple" }), []);
  assert.deepEqual(await asks({ texts, fixed: true }), ["secret-file"]);
  assert.deepEqual(await asks({ files: [new File(["password: hunter2-maple"], "log.txt", { type: "text/plain" })] }), ["secret-file"]);
  assert.deepEqual(await asks({ locations: ["a.jpg"] }), ["locations"]);
});

test("a card number is told from an order number", async () => {
  const open = { name: "a.test", open: true, quiet: true };
  assert.deepEqual(await asks({ texts: ["I paid with 4242 4242 4242 4242"] }, open), ["address"]);
  assert.deepEqual(await asks({ texts: ["Order 4242 4242 4242 4241"] }, open), []);
});

test("the screenshot at hand answers for a missing one", async () => {
  const questions = await sendQuestions({ texts: ["See the screenshot"], files: [] });
  const offer = { name: "screenshot" };
  assert.deepEqual(matchScreenshot(questions, [offer]), []);
  assert.equal(offer.mention, "You mention a screenshot, but no image is attached.");
  assert.equal(matchScreenshot(questions, []).length, 1);
});
