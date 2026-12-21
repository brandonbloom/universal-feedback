import { test } from "node:test";
import assert from "node:assert/strict";
import { evaluateSendChecks, validateSendChecks } from "../send-checks.js";

const rule = { id: "proof", ifMissing: "file", message: "Attach evidence?" };

test("local and destination findings retain order, attribution and independent IDs", () => {
  const remote = { ...rule, message: "<b>File?</b>" };
  assert.deepEqual(evaluateSendChecks("", [], [
    { ...rule, message: "" }, rule, remote,
  ], [remote, rule]), [
    { id: "proof", message: rule.message, source: "local" },
    { id: "proof", message: remote.message, source: "destination" },
  ]);
});

test("conditions are literal substrings with ASCII-only folding", () => {
  const checks = [{ ...rule, whenContains: "Ä.[a]*" }];
  for (const [text, count] of [["xÄ.[A]*y", 1], ["ä.[a]*", 0], ["Äaaa", 0]])
    assert.equal(evaluateSendChecks(text, [], checks).length, count);
});

test("trim draft text and count any attachment, including unknown MIME types", () => {
  const rules = ["message", "file", "image", "video"].map(id => ({ ...rule, id, ifMissing: id }));
  const missing = (message, types) => evaluateSendChecks(message, types, rules).map(x => x.id);
  assert.deepEqual(missing(" \n\t", []), ["message", "file", "image", "video"]);
  assert.deepEqual(missing("ok", ["", "application/image"]), ["image", "video"]);
  assert.deepEqual(missing("", ["image/png"]), ["message", "video"]);
  assert.deepEqual(missing("ok", ["IMAGE/jpeg", "video/mp4"]), []);
});

test("ignore malformed rules and oversized lists independently", () => {
  for (const invalid of [null, {}, "rule", Array(17).fill(rule)])
    assert.equal(evaluateSendChecks("", [], invalid, [rule]).length, 1);
  const rules = Array.from({ length: 16 }, (_, i) => ({ ...rule, id: "a-" + i }));
  assert.deepEqual(validateSendChecks(rules), rules);
  for (const patch of [
    { extra: true }, { id: 3 }, { id: "Bad" }, { id: "-a" }, { id: "a_b" },
    { id: "a".repeat(49) }, { ifMissing: "audio" }, { whenContains: undefined },
    { message: "😀".repeat(201) }, { whenContains: "😀".repeat(65) },
  ]) assert.deepEqual(validateSendChecks([{ ...rule, ...patch }]), []);
  for (const value of [null, 0, "", "  ", "a\nb", "b\x00", "a\x7f", "a\u2028", "a\ud800"])
    for (const key of ["message", "whenContains"])
      assert.deepEqual(validateSendChecks([{ ...rule, [key]: value }]), []);
  const max = { ...rule, id: "a".repeat(48), message: "😀".repeat(200), whenContains: "😀".repeat(64) };
  assert.deepEqual(validateSendChecks([null, 3, [], {}, max]), [max]);
});
