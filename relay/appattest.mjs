/** Check that a key belongs to a genuine copy of an app, as Apple's App Attest describes:
 * https://developer.apple.com/documentation/devicecheck/validating-apps-that-connect-to-your-server */
import { createHash, createPublicKey, verify, X509Certificate } from "node:crypto";

// https://www.apple.com/certificateauthority/Apple_App_Attestation_Root_CA.pem
const root = `-----BEGIN CERTIFICATE-----
MIICITCCAaegAwIBAgIQC/O+DvHN0uD7jG5yH2IXmDAKBggqhkjOPQQDAzBSMSYwJAYDVQQDDB1B
cHBsZSBBcHAgQXR0ZXN0YXRpb24gUm9vdCBDQTETMBEGA1UECgwKQXBwbGUgSW5jLjETMBEGA1UE
CAwKQ2FsaWZvcm5pYTAeFw0yMDAzMTgxODMyNTNaFw00NTAzMTUwMDAwMDBaMFIxJjAkBgNVBAMM
HUFwcGxlIEFwcCBBdHRlc3RhdGlvbiBSb290IENBMRMwEQYDVQQKDApBcHBsZSBJbmMuMRMwEQYD
VQQIDApDYWxpZm9ybmlhMHYwEAYHKoZIzj0CAQYFK4EEACIDYgAERTHhmLW07ATaFQIEVwTtT4dy
ctdhNbJhFs/Ii2FdCgAHGbpphY3+d8qjuDngIN3WVhQUBHAoMeQ/cLiP1sOUtgjqK9auYen1mMEv
Rq9Sk3Jm5X8U62H+xTD3FE9TgS41o0IwQDAPBgNVHRMBAf8EBTADAQH/MB0GA1UdDgQWBBSskRBT
M72+aEH/pwyp5frq5eWKoTAOBgNVHQ8BAf8EBAMCAQYwCgYIKoZIzj0EAwMDaAAwZQIwQgFGnByv
siVbpTKwSga0kP0e8EeDS4+sQmTvb7vn53O5+FRXgeLhpJ06ysC5PrOyAjEAp5U4xDgEgllF7En3
VcE3iexZZtKeYnpqtijVoyFraWVIyd/dganmrduC1bmTBGwD
-----END CERTIFICATE-----`;

// The certificate extension 1.2.840.113635.100.8.2, up to the 32 bytes that it holds.
const nonceField = Buffer.from("06092a864886f76364080204263024a1220420", "hex");
const production = Buffer.from("appattest\0\0\0\0\0\0\0", "latin1");
const development = Buffer.from("appattestdevelop", "latin1");
/** How an app was installed, as Apple counts. */
export const testFlight = 2, developer = 3;
// What a Mac's certificate says about who can use the key if the Mac's own protections are on. Apple names this exact value.
const protectedMac = Buffer.from(
  "MEAMAjExMDowCQwCb2uhAwEB/zAJDAJvYaEDAQH/MAsMBG9kZWyhAwEB/zAVDARvc2duoAYMBHJzZWMwBaYDAgEB", "base64");

const sha256 = (...parts) => parts.reduce((hash, part) => hash.update(part), createHash("sha256")).digest();

function require(condition, reason) {
  if (!condition) throw new Error("App Attest: " + reason);
}

/** Read the part of CBOR that App Attest uses. */
export function decode(bytes) {
  let at = 0;
  const take = length => {
    require(length <= bytes.length - at, "the data is cut short");
    return bytes.subarray(at, at += length);
  };
  const read = depth => {
    require(depth < 8, "the data is nested too deeply");
    const [head] = take(1);
    const kind = head >> 5, small = head & 31;
    require(small < 27, "the data has an unexpected form");
    const size = small < 24 ? small : take(1 << small - 24).reduce((n, byte) => n * 256 + byte, 0);
    if (kind === 0) return size;
    if (kind === 1) return -1 - size;
    if (kind === 2) return take(size);
    if (kind === 3) return take(size).toString("utf8");
    require((kind === 4 || kind === 5) && size <= bytes.length, "the data has an unexpected form");
    if (kind === 4) return Array.from({ length: size }, () => read(depth + 1));
    const map = new Map();
    for (let i = 0; i < size; i++) map.set(read(depth + 1), read(depth + 1));
    return map;
  };
  const values = [];
  while (at < bytes.length) values.push(read(0));
  return values;
}

function decodeMap(bytes) {
  const [map, ...rest] = decode(bytes);
  require(map instanceof Map && !rest.length, "the data has an unexpected form");
  return map;
}

/** Which of our apps made a proof, by its team and bundle ID. */
function which(data, apps) {
  require(Buffer.isBuffer(data) && data.length >= 37, "the app's details are missing");
  const app = apps.find(app => data.subarray(0, 32).equals(sha256(app.id)));
  require(app, "this is a different app");
  return app;
}

/** What both kinds of proof say about the app. `rest` holds the key and the extensions. */
function inspect(data, app, rest) {
  // Older systems don't say how the app was installed. The App Store is another way.
  const category = decode(rest).at(-1)?.get?.("apple_validation_category_01");
  require(category === undefined || Buffer.isBuffer(category) && category.length === 4 &&
    app.installed.includes(category.readUInt32LE()), "the app wasn't installed in an accepted way");
  return data.readUInt32BE(33);
}

/**
 * Accept a new key from one of our apps, and return its public key.
 * Each app has its team and bundle ID as `id`, the ways to have `installed` it, and whether it runs on a
 * `mac` or may be a `development` build. `hash` is what the app passed to Apple along with the key.
 */
export function attest(proof, { key, hash, apps, now = new Date() }) {
  const object = decodeMap(proof);
  const statement = object.get("attStmt");
  const data = object.get("authData");
  const chain = statement?.get?.("x5c");
  require(object.get("fmt") === "apple-appattest" && Array.isArray(chain) && chain.length === 2 &&
    chain.every(Buffer.isBuffer) && Buffer.isBuffer(data) && data.length > 87, "the proof has an unexpected form");

  const [leaf, issuer] = chain.map(bytes => new X509Certificate(bytes));
  for (const certificate of [leaf, issuer])
    require(new Date(certificate.validFrom) <= now && now <= new Date(certificate.validTo), "a certificate has expired");
  require(issuer.verify(new X509Certificate(root).publicKey) && leaf.verify(issuer.publicKey), "Apple didn't sign this");

  const [leafBytes] = chain;
  const found = leafBytes.indexOf(nonceField) + nonceField.length;
  require(found >= nonceField.length && leafBytes.subarray(found, found + 32).equals(sha256(data, hash)),
    "the proof is for something else");

  const publicKey = leaf.publicKey.export({ type: "spki", format: "der" });
  // The last 65 bytes are the point itself, for this kind of key.
  require(leaf.publicKey.asymmetricKeyDetails?.namedCurve === "prime256v1" && key.length === 32 &&
    sha256(publicKey.subarray(-65)).equals(key), "the proof is for a different key");
  const app = which(data, apps);
  const environment = data.subarray(37, 53);
  require(environment.equals(production) || app.development && environment.equals(development), "the app is a development build");
  // The certificate names the system, which is iphoneos on an iPad too.
  require(!app.mac || leafBytes.includes("iphoneos") || leafBytes.includes(protectedMac), "this Mac's protections are off");
  require(data.readUInt16BE(53) === 32 && data.subarray(55, 87).equals(key), "the proof is for a different key");
  require(inspect(data, app, data.subarray(87)) === 0, "the key was used before");
  return publicKey;
}

/** Check a signature by an accepted key. Returns its count, which must grow every time. */
export function assertion(proof, { publicKey, hash, apps }) {
  const object = decodeMap(proof);
  const data = object.get("authenticatorData");
  const signature = object.get("signature");
  require(Buffer.isBuffer(data) && Buffer.isBuffer(signature), "the proof has an unexpected form");
  const app = which(data, apps);
  const signer = createPublicKey({ key: publicKey, type: "spki", format: "der" });
  require(verify("sha256", sha256(data, hash), signer, signature), "the signature is wrong");
  return inspect(data, app, data.subarray(37));
}
