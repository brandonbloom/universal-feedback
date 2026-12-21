import { createRemoteJWKSet, jwtVerify } from "jose";

const keySets = new Map();

function signingKeys(issuer) {
  if (!keySets.has(issuer)) {
    keySets.set(issuer, createRemoteJWKSet(new URL("/cdn-cgi/access/certs", issuer)));
  }
  return keySets.get(issuer);
}

// Only the private queue sees this stable, issuer-scoped key. Never take identity
// from a manifest, a client-supplied email header or an unsigned service ID.
async function reporter(issuer, subject) {
  const bytes = new TextEncoder().encode(JSON.stringify([issuer, subject]));
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  return Array.from(new Uint8Array(digest), n => n.toString(16).padStart(2, "0")).join("");
}

export async function authenticate(request, env, keys) {
  const url = new URL(request.url);
  if (url.origin !== "https://feedback.fulbloom.com") return;
  const sync = url.pathname.startsWith("/sync/");
  const token = request.headers.get("Cf-Access-Jwt-Assertion");
  const { ACCESS_TEAM: team, ACCESS_AUD, SYNC_AUD } = env;
  if (!token || !team || !/^[a-z0-9-]+$/.test(team) ||
      !ACCESS_AUD || !SYNC_AUD || ACCESS_AUD === SYNC_AUD) return;
  const issuer = "https://" + team + ".cloudflareaccess.com";
  const { payload } = await jwtVerify(token, keys ?? signingKeys(issuer), {
    issuer, audience: sync ? SYNC_AUD : ACCESS_AUD,
    algorithms: ["RS256"], requiredClaims: ["exp"],
  });
  if (sync) {
    if (env.SERVICE_ID && payload.common_name === env.SERVICE_ID && !payload.email) {
      return { kind: "sync" };
    }
    return;
  }
  if (payload.common_name != null || typeof payload.sub !== "string" || !payload.sub.trim() ||
      typeof payload.email !== "string" || !payload.email.trim()) return;
  const members = (env.HOUSEHOLD_EMAILS ?? "").split(",").map(s => s.trim().toLowerCase());
  if (!members.includes(payload.email.trim().toLowerCase())) return;
  return { kind: "user", subject: await reporter(issuer, payload.sub) };
}
