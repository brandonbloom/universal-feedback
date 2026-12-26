import assert from "node:assert/strict";
import test from "node:test";
import { configure, review, risks } from "../deploy.mjs";

const live = [
  { type: "plain_text", name: "ACCESS_TEAM", text: "team" },
  { type: "plain_text", name: "ACCESS_AUD", text: "people" },
  { type: "plain_text", name: "SYNC_AUD", text: "agents" },
  { type: "secret_text", name: "SERVICE_ID" },
  { type: "secret_text", name: "HOUSEHOLD_EMAILS" },
  { type: "d1", name: "DB", id: "database" },
  { type: "r2_bucket", name: "FILES", bucket_name: "files" },
];

test("a deploy keeps the live settings and leaves the domain alone", () => {
  const config = configure("tracker", "account", live);
  assert.deepEqual(config.vars, { ACCESS_TEAM: "team", ACCESS_AUD: "people", SYNC_AUD: "agents" });
  assert.equal(config.d1_databases[0].database_id, "database");
  assert.equal(config.r2_buckets[0].bucket_name, "files");
  assert.equal(config.workers_dev, false);
  assert.equal(config.preview_urls, false);
  assert.ok(!("routes" in config));
});

test("a deploy keeps the app's team if there is one", () => {
  const team = { type: "plain_text", name: "APP_TEAM", text: "1234567890" };
  assert.equal(configure("tracker", "account", [...live, team]).vars.APP_TEAM, "1234567890");
});

test("a deploy keeps the agents' settings, and an address list stays secret", () => {
  const audience = { type: "plain_text", name: "MCP_AUD", text: "agents" };
  assert.deepEqual(Object.keys(configure("tracker", "account", [...live, audience, { type: "secret_text", name: "TEAM_EMAILS" }]).vars),
    ["ACCESS_TEAM", "ACCESS_AUD", "SYNC_AUD", "MCP_AUD"]);
  assert.throws(() => configure("tracker", "account", [...live, { type: "plain_text", name: "TEAM_EMAILS", text: "a" }]), /secret/);
});

test("a deploy stops when a setting is missing or would be dropped", () => {
  for (const { name } of live) {
    assert.throws(() => configure("tracker", "account", live.filter((b) => b.name !== name)), new RegExp(name));
  }
  assert.throws(() => configure("tracker", "account", [...live, { type: "queue", name: "MAIL" }]), /MAIL/);
});

test("a migration that could lose reports waits for a person", () => {
  const safe = { name: "0005.sql", sql: "-- DROP nothing\nALTER TABLE reports ADD COLUMN color TEXT;" };
  const risky = { name: "0006.sql", sql: "alter table reports drop column color;" };
  assert.deepEqual(risks(safe.sql), []);
  review([safe]);
  assert.throws(() => review([safe, risky]), /0006\.sql uses DROP/);
  assert.throws(() => review([risky], "0005.sql"), /0006/);
  review([safe, risky], "0006.sql");
});
