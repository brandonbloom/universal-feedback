import assert from "node:assert/strict";
import test from "node:test";
import { generateKeyPair, SignJWT } from "jose";
import { authenticate } from "../access.mjs";

const { privateKey, publicKey } = await generateKeyPair("RS256");
const env = { ACCESS_TEAM: "example", ACCESS_AUD: "family", SYNC_AUD: "sync",
  SERVICE_ID: "collector", HOUSEHOLD_EMAILS: "member@example.org, other@example.org" };
const human = { sub: "person", email: "Member@example.org" };
const service = { aud: "sync", common_name: "collector" };
async function check(path, claims, settings = env) {
  const jwt = await new SignJWT({ iss: "https://example.cloudflareaccess.com",
    aud: "family", exp: Math.floor(Date.now() / 1000) + 60, ...claims })
    .setProtectedHeader({ alg: "RS256" }).sign(privateKey);
  const request = new Request(new URL(path, "https://feedback.fulbloom.com"), {
    headers: { "Cf-Access-Jwt-Assertion": jwt, "Cf-Access-Authenticated-User-Email": human.email }
  });
  return authenticate(request, settings, publicKey);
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
