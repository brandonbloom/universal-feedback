/** @module discovery */
import { validateMailbox } from "./mail.js";
import { destinationSchema } from "./routes.js";
import { validateSendChecks } from "./send-checks.js";
export { evaluateSendChecks } from "./send-checks.js";

const maxDescriptionBytes = 32768;

function siteOrigin(input) {
  const value = input.trim();
  if (!value || /[\s\\]/.test(value))
    throw Error("Enter a domain or HTTPS URL.");
  const url = new URL(value.includes("://") ? value : "https://" + value);
  const local = ["localhost", "127.0.0.1", "[::1]"].includes(url.hostname);
  if (
    url.username ||
    url.password ||
    (url.protocol !== "https:" && !(local && url.protocol === "http:"))
  )
    throw Error("Use HTTPS or a local test server.");
  return url.origin;
}

/**
 * Resolve a domain or page URL without sending page details or credentials.
 * The result can include the site's form, who can read reports (audience) and
 * a link to its privacy policy. These are the site's claims. Pass the form to
 * a composer, which skips the parts it can't use.
 */
export async function discover(input, transport = fetch) {
  const origin = siteOrigin(input);
  return resolve(origin, await description(origin + "/.well-known/ufb.json", transport));
}

/** Temporary project-scoped lookup for the UFB documentation popup only. */
export async function discoverDogfood(input, transport = fetch) {
  const page = new URL(input);
  // Keep the legacy project URL scoped to its path on the shared host.
  const project = ["https://www.brandonbloom.name/universal-feedback/", "https://ufb.brandonbloom.name/"]
    .find(address => page.href.startsWith(address));
  if (page.username || page.password || !project)
    throw Error("Outside the UFB documentation.");
  const doc = await description(project + ".well-known/ufb.json", transport);
  const item = doc.delivery?.[0];
  if (doc.delivery?.length !== 1 || doc.tracker !== undefined ||
      item?.url !== "http://127.0.0.1:57704/ufb" ||
      item.method !== "resumable" || item.auth !== "none" ||
      !Array.isArray(item.accepts) || !item.accepts.includes("text") ||
      !item.accepts.includes("files"))
    throw Error("Unsupported local UFB destination.");
  return resolve("http://127.0.0.1:57704", doc);
}

async function description(url, transport) {
  const response = await transport(url, {
    method: "GET",
    credentials: "omit",
    redirect: "error",
    referrerPolicy: "no-referrer",
    signal: AbortSignal.timeout(8000),
  });
  if (
    !response.ok ||
    response.redirected ||
    (response.url && new URL(response.url).origin !== new URL(url).origin) ||
    response.headers.get("content-type")?.split(";")[0].trim() !==
      "application/json"
  )
    throw Error("No UFB site description found.");
  const reader = response.body.getReader();
  const decoder = new TextDecoder("utf-8", { fatal: true });
  let text = "",
    size = 0;
  for (;;) {
    const { value, done } = await reader.read();
    if (done) break;
    if ((size += value.length) > maxDescriptionBytes) {
      await reader.cancel();
      throw Error("Site description too large.");
    }
    text += decoder.decode(value, { stream: true });
  }
  return parseDescription(text + decoder.decode());
}

/** Resolve a JSON string offline against the configured site, including sendChecks. */
export function parseDestination(input, text) {
  if (typeof text !== "string" || text.length > maxDescriptionBytes ||
      new TextEncoder().encode(text).length > maxDescriptionBytes)
    throw Error("Invalid or oversized site description.");
  return resolve(siteOrigin(input), parseDescription(text));
}

function parseDescription(text) {
  const doc = JSON.parse(text);
  if (
    doc?.$schema !== destinationSchema ||
    (Object.hasOwn(doc, "delivery") && (
      !Array.isArray(doc.delivery) || !doc.delivery.length || doc.delivery.length > 8
    ))
  )
    throw Error("Unsupported UFB site description.");
  return doc;
}

// A site supplies these display labels. Only validated URLs determine routing.
function displayLabel(value) {
  if (typeof value !== "string" ||
      /[\u0000-\u001f\u007f-\u009f\u061c\u200e\u200f\u2028-\u202e\u2066-\u2069\ud800-\udfff]/u.test(value))
    return undefined;
  const label = value.trim();
  return label && [...label].length <= 80 ? label : undefined;
}

function resolve(origin, doc) {
  function address(path) {
    if (
      typeof path !== "string" ||
      !/^(?:\/(?!\/)|https?:\/\/)/.test(path) ||
      /[\\\s?#]/.test(path)
    )
      throw Error("Invalid destination address.");
    const url = new URL(path, origin);
    if (url.origin !== origin || url.username || url.password)
      throw Error("Choose a destination on the same site.");
    return url.href;
  }
  function endpoint(item) {
    const url = address(item.url);
    if (item.auth === "none") return { url, auth: "none" };
    if (item.auth === "oauth2")
      return {
        url,
        auth: "oauth2",
        resourceMetadata: address(item.resourceMetadata),
      };
    throw Error("Unsupported authorization method.");
  }
  const delivery = [];
  // Email is a local draft option only when no delivery key was advertised.
  if (!Object.hasOwn(doc, "delivery")) {
    const email = validateMailbox(doc.email);
    delivery.push({ method: "email", auth: "none", email, url: "mailto:" + email, accepts: ["text", "files"] });
  }
  for (const item of doc.delivery ?? []) {
    const { method, accepts, maxBodyBytes } = item;
    if (!["form", "resumable"].includes(method)) continue;
    if (
      !Array.isArray(accepts) ||
      !accepts.length ||
      accepts.some((x) => !["text", "files"].includes(x)) ||
      new Set(accepts).size !== accepts.length ||
      (maxBodyBytes !== undefined &&
        (!Number.isSafeInteger(maxBodyBytes) || maxBodyBytes < 1))
    )
      throw Error("Invalid delivery capabilities.");
    delivery.push({ ...endpoint(item), method, accepts, maxBodyBytes });
  }
  if (!delivery.length) throw Error("No supported delivery method.");
  // A bad link hides the policy. It must not hide the destination.
  let privacy;
  try {
    const link = typeof doc.privacy === "string" && new URL(doc.privacy, origin);
    if (link && !link.username && !link.password && (link.protocol === "https:" || link.origin === origin))
      privacy = link.href;
  } catch { /* Not a link. */ }
  const tracker = doc.tracker === undefined ? undefined : endpoint(doc.tracker);
  return {
    origin,
    name: displayLabel(doc.name),
    organization: displayLabel(doc.organization),
    audience: ["public", "private"].includes(doc.audience) ? doc.audience : undefined,
    privacy,
    form: Array.isArray(doc.form) ? doc.form : undefined,
    delivery,
    tracker,
    sendChecks: validateSendChecks(doc.sendChecks),
  };
}
