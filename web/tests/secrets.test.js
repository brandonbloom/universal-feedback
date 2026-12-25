import assert from "node:assert/strict";
import test from "node:test";
import { findMarks, findSecrets, followMarks, moveMarks, secretValues } from "../secrets.js";

test("finds likely passwords and keys", () => {
  for (const [text, ...values] of [
    ["My password: plum-42-sky fails.", "plum-42-sky"],
    ["Password: hunter", "hunter"],
    ["Password: field is empty"],
    ["The token is missing"],
    ["Authorization: Bearer abc.def-123, twice", "abc.def-123"],
    ["ghp_examplefaketoken000 and AKIAABCDEFGHIJKLMNOP", "ghp_examplefaketoken000", "AKIAABCDEFGHIJKLMNOP"],
    ["https://sam:plum42@example.org/", "plum42"],
    ["-----BEGIN PRIVATE KEY-----\nabc", "-----BEGIN PRIVATE KEY-----\nabc"],
    ["password: [removed]"],
    ["password: [removed]."],
  ]) assert.deepEqual(findSecrets(text).map(({ start, end }) => text.slice(start, end)), values, text);
  assert.deepEqual(secretValues(["token=abc1", "again token=abc1"]), ["abc1"]);
});

test("follows what each mark stands for", () => {
  assert.deepEqual(findMarks("a [removed] [removed]"), [{ start: 2, end: 11 }, { start: 12, end: 21 }]);
  const two = "a [removed] b [removed] c";
  assert.deepEqual(followMarks(two, "Now " + two, ["x", "y"]), ["x", "y"]);
  assert.deepEqual(followMarks(two, "a [removed] and b [removed] c", ["x", "y"]), ["x", "y"]);
  assert.deepEqual(followMarks(two, "a  b [removed] c", ["x", "y"]), ["y"]);
  assert.deepEqual(followMarks(two, "a [removed] b  c", ["x", "y"]), ["x"]);
  assert.deepEqual(followMarks(two, "a [removed] b [removed] [removed] c", ["x", "y"]).slice(0, 1), ["x"]);
  assert.deepEqual(followMarks("a [removed]", "[removed] a", ["x"]), ["x"]);
});

test("follows marks in paragraphs that change places", () => {
  assert.deepEqual(moveMarks("one [removed]\n\ntwo [removed]", "two [removed]\n\none [removed]", ["x", "y"]), ["y", "x"]);
  assert.deepEqual(moveMarks("[removed]\n[removed]", "[removed]\n\n[removed]", ["x", "y"]), [undefined, undefined]);
  assert.deepEqual(moveMarks("one", "one [removed]", []), [undefined]);
});
