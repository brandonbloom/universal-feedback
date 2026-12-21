import assert from "node:assert/strict";
import { test } from "node:test";
import { nextFeedbackNumber } from "@fulbloom/ufb";

test("numbering survives storage failures and saves only the count", () => {
  const values = new Map([["ufb.sentCount", "44"]]);
  const storage = {
    getItem: key => values.get(key),
    setItem: (key, value) => values.set(key, value),
  };
  assert.equal(nextFeedbackNumber(storage), 45);
  assert.deepEqual([...values], [["ufb.sentCount", "45"]]);
  const fail = () => { throw Error("Storage unavailable"); };
  assert.equal(nextFeedbackNumber({getItem: fail}), 46);
  assert.equal(nextFeedbackNumber({...storage, setItem: fail}), 47);
  values.set("ufb.sentCount", "bad data");
  assert.equal(nextFeedbackNumber(storage), 48);
  assert.equal(nextFeedbackNumber(null), 49);
  assert.equal(values.get("ufb.sentCount"), "48");
});
