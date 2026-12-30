import { createHash, createHmac, timingSafeEqual } from "node:crypto";
import { assertion, attest, developer, testFlight } from "./appattest.mjs";
import { readJSON, site } from "./storage.mjs";
import { linking } from "./tracker.mjs";

/** Phones and Macs send without a sign-in, by proving that they run a genuine copy of an app that this tracker accepts.
 * This is `apple-app-attest` in spec/identity.md.
 * Cloudflare Access lets anyone reach /device/, so everything here needs its own proof. */
const prefix = "/device/";
/** The apps that may send, all signed by one team. `setting` adds more to UFB's own: bundle IDs, with commas
 * between them. One that ends in ":developer" may also be a build that the team signed for its own devices.
 * Only that team can make one. */
export function accepted(team, setting = "") {
  const apps = [{ id: `${team}.com.fulbloom.ufb`, installed: [testFlight] }];
  for (const entry of setting.split(",").map(s => s.trim()).filter(Boolean)) {
    const [, bundle, own] = /^([A-Za-z0-9.-]+)(:developer)?$/.exec(entry) ?? [];
    if (bundle) apps.push({ id: `${team}.${bundle}`, mac: true, development: !!own,
      installed: own ? [testFlight, developer] : [testFlight] });
    else console.warn("APP_BUNDLES has an entry that isn't a bundle ID, so it is left out:", entry);
  }
  return apps;
}

const minutes = 60;
// App versions up to 0.2 ask for a "session". It is a token too, but for the tracker's
// ordinary addresses, because those apps add /device themselves.
const lifetimes = { challenge: 5 * minutes, token: 15 * minutes, session: 15 * minutes, link: 10 * minutes };

const now = () => Math.floor(Date.now() / 1000);
const sha256 = text => createHash("sha256").update(text).digest();
const headers = { "Cache-Control": "no-store", "X-Content-Type-Options": "nosniff" };
const problem = (status, detail) => Response.json({ status, detail }, { status, headers: { ...headers,
  "Content-Type": "application/problem+json", ...status === 401 && { "WWW-Authenticate": "Bearer" } } });

const sign = (secret, words) => createHmac("sha256", Buffer.from(secret, "hex")).update(words).digest("base64url");

async function secret(db) {
  return (await db.prepare("SELECT value FROM device_secret").first()).value;
}

/** Make a token that says what it is for, whose it is and when it ends. */
async function issue(db, purpose, subject = "") {
  const words = [purpose, subject, now() + lifetimes[purpose]].join(".");
  return words + "." + sign(await secret(db), words);
}

/** Return whose token it is, or undefined if it isn't good for this purpose now. */
async function redeem(db, purpose, token) {
  const [, words, kind, subject, expires, signature] =
    /^(([a-z]+)\.([0-9a-f]*)\.([0-9]+))\.([\w-]{43})$/.exec(token ?? "") ?? [];
  if (kind !== purpose || Number(expires) <= now()) return;
  const expected = sign(await secret(db), words);
  return timingSafeEqual(Buffer.from(expected), Buffer.from(signature)) ? subject : undefined;
}

const find = (db, subject) => db.prepare("SELECT * FROM devices WHERE subject=?").bind(subject).first();

/** Read what a phone sent to prove itself, or undefined if it isn't good. */
async function prove(request, db) {
  const sent = await readJSON(request).catch(() => undefined);
  const { key, challenge, proof } = sent ?? {};
  if (![key, challenge, proof].every(value => typeof value === "string")) return;
  if (await redeem(db, "challenge", challenge) === undefined) return;
  // The key's ID is a hash already. Hash it again, with a name, to tell phones from people.
  return { key: Buffer.from(key, "base64"), proof: Buffer.from(proof, "base64"),
    hash: sha256(challenge), subject: sha256("device:" + key).toString("hex") };
}

/** Run a check, and say why it failed only in the log. A guesser gains more from the reason than we do. */
function passes(check) {
  try {
    return check();
  } catch (error) {
    console.warn(error.message);
  }
}

const unconfirmed = () => problem(403, "This copy of the app couldn't be confirmed.");

async function register(db, apps, sent) {
  const publicKey = passes(() => attest(sent.proof, { ...sent, apps }));
  if (!publicKey) return unconfirmed();
  // A key is accepted once. Sending its proof again changes nothing.
  await db.prepare(`INSERT INTO devices (subject,public_key,counter,created) VALUES(?,?,0,?)
    ON CONFLICT(subject) DO NOTHING`).bind(sent.subject, publicKey.toString("base64"), now()).run();
  return new Response(null, { status: 204, headers });
}

async function start(db, apps, sent, purpose) {
  const device = await find(db, sent.subject);
  if (!device) return problem(404, "This phone isn't known here.");
  const counter = passes(() => assertion(sent.proof, { ...sent, apps, publicKey: Buffer.from(device.public_key, "base64") }));
  if (!counter) return unconfirmed();
  // A repeated proof has a count that was used already.
  const { meta } = await db.prepare("UPDATE devices SET counter=? WHERE subject=? AND counter<?")
    .bind(counter, sent.subject, counter).run();
  if (!meta.changes) return unconfirmed();
  const token = await issue(db, purpose, sent.subject);
  const names = { reporter: device.subject, person: device.person ?? undefined };
  return Response.json(purpose === "session" ? { token, seconds: lifetimes.session, ...names } :
    { access_token: token, token_type: "Bearer", expires_in: lifetimes.token, ...names }, { headers });
}

/** What any app may read before it proves itself. */
const description = origin => ({
  ...site(origin, origin + "/device"),
  identity: {
    required: true, resource: origin + prefix,
    device: { "apple-app-attest": { url: origin + prefix } },
  },
});

/** Answer a request under /device/. `next` serves the tracker to an identity. */
export async function deviceRoute(request, env, next) {
  const { DB: db, APP_TEAM: team, APP_BUNDLES: others } = env;
  if (!/^[A-Z0-9]{10}$/.test(team ?? "")) return problem(403, "Phones have to sign in here.");
  const apps = accepted(team, others);
  const url = new URL(request.url);
  const route = request.method + " " + url.pathname.slice(prefix.length);

  if (route === "GET challenge") return Response.json({ challenge: await issue(db, "challenge") }, { headers });
  if (["POST keys", "POST token", "POST session"].includes(route)) {
    const sent = await prove(request, db);
    if (!sent) return problem(400, "Ask for a new challenge.");
    return route === "POST keys" ? register(db, apps, sent) : start(db, apps, sent, route.slice("POST ".length));
  }

  const [, token] = /^Bearer (\S+)$/.exec(request.headers.get("Authorization") ?? "") ?? [];
  if (!token && route === "GET .well-known/ufb.json") return Response.json(description(url.origin), { headers });
  const older = await redeem(db, "session", token);
  const subject = older ?? await redeem(db, "token", token);
  const device = subject && await find(db, subject);
  if (!device) return problem(401, "Confirm this phone first.");
  if (route === "POST link") {
    const link = new URL("/link", url);
    link.searchParams.set("code", await issue(db, "link", subject));
    return Response.json({ url: link }, { headers });
  }
  // The rest is what a person's own app may do, at the same addresses after the prefix.
  const [, path] = /^\/device(\/(?:\.well-known\/ufb\.json|feedback|reports(?:\/.*)?))$/.exec(url.pathname) ?? [];
  if (!path) return problem(404, "There is nothing at this address.");
  url.pathname = path;
  return next(new Request(url, request), { kind: "user", subject: device.person ?? device.subject,
    prefix: older ? "" : "/device" });
}

/** Let someone who signed in say that a phone is theirs. Its reports become theirs too. */
export async function linkRoute(request, env, person) {
  const { DB: db } = env;
  const url = new URL(request.url);
  const subject = await redeem(db, "link", url.searchParams.get("code"));
  const device = subject && await find(db, subject);
  if (!device) return linking("expired");
  if (device.person) return linking(device.person === person ? "done" : "taken");
  if (request.method === "GET") return linking("ask");
  if (request.method !== "POST") return problem(405, "Open this page in a browser.");
  if (request.headers.get("Origin") !== url.origin) return problem(403, "Link the phone from this page.");
  const { meta } = await db.prepare("UPDATE devices SET person=? WHERE subject=? AND person IS NULL").bind(person, subject).run();
  if (!meta.changes) return linking("taken");
  // Both could hold the same report if it was sent twice. Then each keeps its own.
  // The phone counted its reports from 1 too, so they continue after the person's own.
  await db.prepare(`UPDATE OR IGNORE reports SET subject=?1, own_number=moved.own_number FROM (
      SELECT storage_id, row_number() OVER (ORDER BY received, storage_id) +
        (SELECT coalesce(max(own_number),0) FROM reports WHERE subject=?1) AS own_number
      FROM reports WHERE subject=?2 AND own_number IS NOT NULL) AS moved
    WHERE reports.storage_id=moved.storage_id`).bind(person, subject).run();
  return linking("done");
}
