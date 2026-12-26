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

/** Another app's sign-in is good for sending a report, and never for reading one. */
function appMay(method, pathname) {
  return method === "POST" && pathname === "/feedback" || method === "GET" && pathname === "/.well-known/ufb.json";
}

const listed = (setting, value) => (setting ?? "").split(",").map(s => s.trim().toLowerCase()).filter(Boolean).includes(value);

/** Someone in the family who signed in, by their address and their stable key. */
async function member(payload, issuer, env) {
  if (payload.common_name != null || typeof payload.sub !== "string" || !payload.sub.trim() ||
      typeof payload.email !== "string") return;
  const email = payload.email.trim().toLowerCase();
  if (listed(env.HOUSEHOLD_EMAILS, email)) return { email, subject: await reporter(issuer, payload.sub) };
}

/** Check an agent that acts for someone who signed in. Its audience opens nothing else. */
export async function authenticateAgent(request, env, keys) {
  const token = request.headers.get("Cf-Access-Jwt-Assertion");
  const { ACCESS_TEAM: team, MCP_AUD: audience } = env;
  const others = [env.ACCESS_AUD, env.SYNC_AUD, ...(env.APP_AUDS ?? "").split(",").map(s => s.trim())];
  if (!token || !team || !/^[a-z0-9-]+$/.test(team) || !audience || others.includes(audience)) return;
  const issuer = "https://" + team + ".cloudflareaccess.com";
  const { payload } = await jwtVerify(token, keys ?? signingKeys(issuer), {
    issuer, audience, algorithms: ["RS256"], requiredClaims: ["exp"],
  });
  const person = await member(payload, issuer, env);
  return person && { subject: person.subject, team: listed(env.TEAM_EMAILS, person.email) };
}

export async function authenticate(request, env, keys) {
  const url = new URL(request.url);
  if (url.origin !== "https://feedback.fulbloom.com") return;
  const sync = url.pathname.startsWith("/sync/");
  const token = request.headers.get("Cf-Access-Jwt-Assertion");
  const { ACCESS_TEAM: team, ACCESS_AUD, SYNC_AUD } = env;
  if (!token || !team || !/^[a-z0-9-]+$/.test(team) ||
      !ACCESS_AUD || !SYNC_AUD || ACCESS_AUD === SYNC_AUD) return;
  const audience = [sync ? SYNC_AUD : ACCESS_AUD];
  if (appMay(request.method, url.pathname)) {
    const apps = (env.APP_AUDS ?? "").split(",").map(s => s.trim()).filter(Boolean);
    if (apps.includes(SYNC_AUD)) return;
    audience.push(...apps);
  }
  const issuer = "https://" + team + ".cloudflareaccess.com";
  const { payload } = await jwtVerify(token, keys ?? signingKeys(issuer), {
    issuer, audience,
    algorithms: ["RS256"], requiredClaims: ["exp"],
  });
  if (sync) {
    if (env.SERVICE_ID && payload.common_name === env.SERVICE_ID && !payload.email) {
      return { kind: "sync" };
    }
    return;
  }
  // An app's server signs in as itself, for people it knows but Access doesn't, such as on a TV.
  if (typeof payload.common_name === "string" && !payload.email && [payload.aud].flat().includes(ACCESS_AUD)) {
    const services = (env.APP_SERVICES ?? "").split(",").map(s => s.trim()).filter(Boolean);
    if (!appMay(request.method, url.pathname) || payload.common_name === env.SERVICE_ID ||
        !services.includes(payload.common_name)) return;
    return { kind: "user", subject: await reporter(issuer, "service:" + payload.common_name) };
  }
  const person = await member(payload, issuer, env);
  return person && { kind: "user", subject: person.subject, ...listed(env.TEAM_EMAILS, person.email) && { team: true } };
}
