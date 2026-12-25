import assert from "node:assert/strict";
import test from "node:test";
import { keyPlace, openChoices, placeKey } from "../choices.js";

function memory(text) {
  const values = new Map(text ? [["ufb.choices", text]] : []);
  return { getItem: key => values.get(key) ?? null, setItem: (key, value) => { values.set(key, value); } };
}

test("a place that changes who can read reports is a new place", () => {
  const board = { origin: "https://board.example", send: "https://board.example/feedback", visibility: "private" };
  assert.equal(placeKey(board), "https://board.example#private");
  assert.notEqual(placeKey(board), placeKey({ ...board, visibility: "public" }));
  const sent = placeKey({ ...board, send: "https://desk.example/in", visibility: undefined });
  assert.equal(sent, "https://board.example?to=desk.example");
  assert.deepEqual(keyPlace(sent), { origin: "https://board.example", forwards: "desk.example", visibility: undefined });
  assert.equal(placeKey({ email: "Sam@Example.org" }), "mailto:sam@example.org");
  assert.deepEqual(keyPlace("mailto:sam@example.org"), { email: "sam@example.org" });
});

test("remembers places and rules", () => {
  const storage = memory(), choices = openChoices(storage), key = "https://board.example#public";
  assert.equal(choices.isNew, true);
  assert.equal(choices.location(key), "never");
  choices.record(key, "board.example", 5);
  choices.record("mailto:sam@example.org", "sam@example.org", 9);
  choices.setTrust(key, "board.example", true);
  choices.setLocation("ask");
  choices.setLocation("always", key, "board.example");
  const again = openChoices(storage);
  assert.equal(again.isNew, false);
  assert.deepEqual(again.destinations.map(({ name, count }) => [name, count]), [["sam@example.org", 1], ["board.example", 1]]);
  assert.equal(again.trusts(key), true);
  assert.equal(again.location(key), "always");
  assert.equal(again.location("mailto:sam@example.org"), "ask");
  again.setLocation(undefined, key);
  assert.equal(choices.location(key), "ask", "Another tab's change counts");
  again.forget(key);
  assert.equal(choices.trusts(key), false);
});

test("works without storage, or with a broken one", () => {
  for (const storage of [undefined, memory("{"), memory("[]"), memory('{"destinations":5,"location":"loud"}'),
    { getItem() { throw Error(); }, setItem() { throw Error(); } }]) {
    const choices = openChoices(storage);
    assert.equal(choices.location("mailto:a@b.example"), "never");
    choices.record("mailto:a@b.example", "a@b.example");
    assert.equal(choices.destinations.length, 1);
  }
});
