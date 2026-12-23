import { strict as assert } from "node:assert";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { destinationPlugins, resolveDestinations } from "../destination.js";

test("GitHub addresses resolve locally and never fall back to website lookup", () => {
  const fixtures = new URL("../../spec/examples/destinations.json", import.meta.url);
  for (const { input, github } of JSON.parse(readFileSync(fixtures))) {
    const matches = resolveDestinations(input);
    assert.equal(matches.find(item => item.plugin.id === "github")?.url ?? null, github, input);
    if (github) assert.equal(matches.length, 1, input);
  }
  for (const input of ["ufb+github://example.org/o/r", "ufb+other://github.com/o/r", "owner/.."])
    assert.deepEqual(resolveDestinations(input), []);
});

test("explicit schemes select their owner and website discovery uses only the origin", () => {
  assert.equal(resolveDestinations("mailto:Sam@example.net")[0].url, "mailto:Sam@example.net");
  assert.equal(resolveDestinations("example.net/path?private#here")[0].url, "https://example.net");
  assert.deepEqual(resolveDestinations("https://user@example.org/"), []);
});

test("ambiguous matches have a stable order and one choice per canonical URL", () => {
  const plugin = (name, url) => ({ name, match: () => ({ title: "same", url }) });
  const registry = [plugin("Beta", "b://example"), plugin("Alpha", "a://example"), plugin("Beta", "a://example")];
  assert.deepEqual(resolveDestinations("same", registry).map(item => item.url), ["a://example", "b://example"]);
  assert.deepEqual(resolveDestinations("mailto:sam@example.net", registry), []);
});

test("website fallback does not compete with a third-party path matcher", () => {
  const plugin = { id: "example", name: "Example", match: () => ({ title: "Board", url: "ufb+example://example.org/board" }) };
  const matches = resolveDestinations("example.org/board", [...destinationPlugins, plugin]);
  assert.deepEqual(matches.map(item => item.plugin.id), ["example"]);
});
