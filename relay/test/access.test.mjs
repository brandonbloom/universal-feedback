import assert from "node:assert/strict";
import test from "node:test";
import { generateKeyPair, SignJWT } from "jose";
import { authenticate, authenticateAgent } from "../access.mjs";

const { privateKey, publicKey } = await generateKeyPair("RS256");
const env = { ACCESS_TEAM: "example", ACCESS_AUD: "family", SYNC_AUD: "sync",
  SERVICE_ID: "collector", HOUSEHOLD_EMAILS: "member@example.org, other@example.org" };
const human = { sub: "person", email: "Member@example.org" };
const service = { aud: "sync", common_name: "collector" };
async function check(path, claims, settings = env, method = "GET", verify = authenticate) {
  const jwt = await new SignJWT({ iss: "https://example.cloudflareaccess.com",
    aud: "family", exp: Math.floor(Date.now() / 1000) + 60, ...claims })
    .setProtectedHeader({ alg: "RS256" }).sign(privateKey);
  const request = new Request(new URL(path, "https://feedback.fulbloom.com"), {
    method, headers: { "Cf-Access-Jwt-Assertion": jwt, "Cf-Access-Authenticated-User-Email": human.email }
  });
  return verify(request, settings, publicKey);
}

test("reporter key survives renewal without exposing an address", async () => {
  const user = await check("/ufb", human);
  assert.equal(user.kind, "user");
  assert.match(user.subject, /^[a-f0-9]{64}$/);
  assert.deepEqual(await check("/ufb", { ...human, email: "member@example.org" }), user);
  assert.notDeepEqual(await check("/ufb", { sub: "second", email: "other@example.org" }), user);
});

test("neither role can impersonate the other", async () => {
  assert.deepEqual(await check("/sync/pending", service), {kind:"sync"});
  await assert.rejects(check("/sync/pending", human));
  await assert.rejects(check("/ufb", service));
  assert.equal(await check("/sync/pending", {...human, aud:"sync"}), undefined);
  assert.equal(await check("/sync/pending", {...service, common_name:"other"}), undefined);
  assert.equal(await check("/ufb", {...service, aud:"family", ...human}), undefined);
  assert.equal(await check("/ufb", {...human, email:"nonmember@example.org"}), undefined);
});

test("rejects invalid trust context", async () => {
  await assert.rejects(check("/ufb", {...human, iss:"https://invalid.example"}));
  await assert.rejects(check("/ufb", {...human, exp:1}));
  assert.equal(await check("/ufb", human, {...env, SYNC_AUD:"family"}), undefined);
  assert.equal(await check("https://other.example/ufb", human), undefined);
  assert.equal(await authenticate(new Request("https://feedback.fulbloom.com/ufb"), env), undefined);
});

test("another app's sign-in only sends", async () => {
  const apps = {...env, APP_AUDS: "slides, board"};
  const own = await check("/tracker", human);
  for (const aud of ["slides", "board"]) {
    assert.deepEqual(await check("/feedback", {...human, aud}, apps, "POST"), own);
    assert.deepEqual(await check("/.well-known/ufb.json", {...human, aud}, apps), own);
  }
  const slides = {...human, aud: "slides"};
  for (const [method, path] of [["GET", "/tracker"], ["GET", "/reports"], ["GET", "/feedback"], ["DELETE", "/reports/1"],
    ["PUT", "/reports/1/files/a"], ["POST", "/reports/1"], ["POST", "/link"], ["GET", "/sync/reports"], ["POST", "/sync/reports/1/status"]])
    await assert.rejects(check(path, slides, apps, method), path);
  await assert.rejects(check("/feedback", slides, env, "POST"));
  await assert.rejects(check("/feedback", {...human, aud: "other"}, apps, "POST"));
  assert.equal(await check("/feedback", {...slides, email: "nonmember@example.org"}, apps, "POST"), undefined);
  assert.equal(await check("/feedback", {...service, aud: "slides"}, apps, "POST"), undefined);
  assert.equal(await check("/feedback", slides, {...env, APP_AUDS: "slides,sync"}, "POST"), undefined);
});

test("an app's server only sends, as itself", async () => {
  const servers = {...env, APP_SERVICES: "tv, collector"};
  const tv = {common_name: "tv", sub: ""};
  const own = await check("/feedback", tv, servers, "POST");
  assert.equal(own.kind, "user");
  assert.match(own.subject, /^[a-f0-9]{64}$/);
  assert.notDeepEqual(own, await check("/tracker", human));
  assert.deepEqual(await check("/.well-known/ufb.json", tv, servers), own);
  for (const [method, path] of [["GET", "/tracker"], ["GET", "/reports"], ["GET", "/feedback"], ["DELETE", "/reports/1"],
    ["PUT", "/reports/1/files/a"], ["POST", "/reports/1"], ["POST", "/link"]])
    assert.equal(await check(path, tv, servers, method), undefined, path);
  await assert.rejects(check("/sync/reports", tv, servers));
  assert.equal(await check("/sync/reports", {...tv, aud: "sync"}, servers), undefined);
  assert.equal(await check("/feedback", tv, env, "POST"), undefined);
  assert.equal(await check("/feedback", {...tv, common_name: "other"}, servers, "POST"), undefined);
  assert.equal(await check("/feedback", {...tv, common_name: "collector"}, servers, "POST"), undefined);
  assert.equal(await check("/feedback", {...tv, aud: "slides"}, {...servers, APP_AUDS: "slides"}, "POST"), undefined);
});

test("an agent acts for the person who signed in, and its sign-in opens nothing else", async () => {
  const agents = {...env, MCP_AUD: "mcp", APP_AUDS: "slides", TEAM_EMAILS: "Member@example.org"};
  const agent = (claims, settings = agents) => check("https://feedback-mcp.fulbloom.com/mcp", {...human, aud: "mcp", ...claims}, settings, "POST", authenticateAgent);
  const { subject } = await check("/tracker", human);
  assert.deepEqual(await agent({}), { subject, team: true });
  assert.deepEqual(await agent({}, {...agents, TEAM_EMAILS: undefined}), { subject, team: false });
  assert.equal((await agent({ sub: "second", email: "other@example.org" })).team, false);
  // Being on the team is not enough without the family.
  assert.equal(await agent({}, {...agents, HOUSEHOLD_EMAILS: "other@example.org"}), undefined);
  assert.equal(await agent({ email: "" }, {...agents, TEAM_EMAILS: ",", HOUSEHOLD_EMAILS: "," }), undefined);
  assert.equal(await agent({ common_name: "collector" }), undefined);
  for (const aud of ["family", "sync", "slides"]) {
    await assert.rejects(agent({ aud }));
    assert.equal(await agent({ aud }, {...agents, MCP_AUD: aud}), undefined);
  }
  assert.equal((await check("/tracker", human, agents)).team, true);
  assert.equal("team" in await check("/tracker", { sub: "second", email: "other@example.org" }, agents), false);
  assert.equal(await agent({}, env), undefined);
  for (const path of ["/tracker", "/feedback", "/sync/reports"]) await assert.rejects(check(path, {...human, aud: "mcp"}, agents));
});
