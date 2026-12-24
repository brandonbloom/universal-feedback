/** @module sink */
import { packReport, ReportTooLarge, withoutFiles } from "./report.js";

const descriptionLimit = 32 * 1024;

/** An answer other than success. The detail comes from the receiver, so show it as plain text. */
export class RefusedReport extends Error {
  constructor(status, detail) {
    super(`The receiver answered ${status}.`);
    this.status = status;
    this.detail = detail;
  }
}

/**
 * Find out where a site takes feedback. Only the site's origin is contacted, with
 * no cookies or page address. Call this when the reporter opens feedback.
 * @param {string} page A domain or a page on the site.
 * @param {Function} [transport] Fetch-compatible function.
 * @returns {Promise<object>} The site's name, visibility, privacy, send, form, email,
 * identity, security and tracker. These are its own claims. A missing visibility is undefined.
 */
export async function findSite(page, transport = fetch) {
  const base = new URL("/.well-known/ufb.json", webAddress(page));
  const response = await transport(base.href, {
    credentials: "omit", redirect: "error", referrerPolicy: "no-referrer",
    headers: { Accept: "application/json" }, signal: AbortSignal.timeout(8000),
  });
  if (!response.ok) throw Error("This site has no feedback description.");
  let doc;
  try {
    doc = JSON.parse(await readText(response, descriptionLimit));
  } catch {
    throw Error("This site's feedback description can't be read.");
  }
  const text = value => typeof value === "string" && value.trim() ? value.trim() : undefined;
  const address = value => text(value) && resolve(base, value);
  const optional = value => { try { return address(value); } catch { return undefined; } };
  const url = address(doc?.send?.url), email = text(doc?.email);
  if (!url && !email) throw Error("This site doesn't say where to send feedback.");
  const line = value => text(value)?.replace(/[\u0000-\u001f\u007f-\u009f\u061c\u200e\u200f\u2028-\u202e\u2066-\u2069]/g, " ");
  const identity = doc.identity && typeof doc.identity === "object" && !Array.isArray(doc.identity) ? doc.identity : undefined;
  return {
    origin: base.origin,
    name: line(doc.name),
    visibility: ["public", "private"].includes(doc.visibility) ? doc.visibility : undefined,
    privacy: optional(doc.privacy),
    form: doc.form,
    send: url && {
      url,
      accepts: Array.isArray(doc.send.accepts) ? doc.send.accepts : ["text/markdown", "application/zip"],
      maxBytes: doc.send.maxBytes > 0 ? doc.send.maxBytes : undefined,
      later: doc.send.later === true,
    },
    email: url ? undefined : email,
    identity: url && identity && { required: identity.required === true, why: line(identity.why)?.slice(0, 300) },
    security: securityContact(doc.security),
    tracker: { page: optional(doc.tracker?.page), reports: optional(doc.tracker?.reports) },
  };
}

const mailbox = /^[^\s@<>,;:/]+@[^\s@<>,;:/]+$/;

/** Whether a web page is safe to offer: HTTPS, no password, and not on a private network. */
function publicPage(value) {
  let url;
  try {
    url = new URL(value);
  } catch {
    return undefined;
  }
  const host = url.hostname;
  // A number for a host is always an address here. Nobody publishes a public one.
  const named = host.includes(".") && !/^[\d.]+$|^\[/.test(host) && !/\.(local|localhost)$/.test(host);
  return url.protocol === "https:" && !url.username && !url.password && named ? url.href : undefined;
}

/**
 * Read one security contact, as `security` in ufb.json or an app's settings gives it.
 * @param {string} value An email address or an https page.
 * @returns {object|undefined} {email} or {page}.
 */
export function securityContact(value) {
  if (value?.email || value?.page) return value; // What findSite returned.
  if (typeof value !== "string") return undefined;
  const email = value.trim().replace(/^mailto:/i, "").split("?")[0];
  if (mailbox.test(email)) return { email };
  const page = publicPage(value.trim());
  return page && { page };
}

/**
 * Read a site's security.txt (RFC 9116). Mistakes elsewhere in the file don't matter.
 * @param {string} text The file.
 * @param {Date} [now]
 * @returns {object|null} One of email, page or phone, with policy, encryption and expired if known.
 */
export function readSecurityText(text, now = new Date()) {
  const contacts = [], links = {};
  for (const line of text.split(/\r\n?|\n/)) {
    const colon = line.indexOf(":");
    if (colon < 0) continue;
    const name = line.slice(0, colon).toLowerCase(), value = line.slice(colon + 1).trim();
    if (name === "contact") contacts.push(value);
    else if (name === "policy" || name === "encryption") {
      const page = publicPage(value);
      if (page) links[name] ??= page;
    } else if (name === "expires" && new Date(value) < now) links.expired = true;
  }
  for (const value of contacts) {
    const contact = securityContact(value);
    if (contact) return { ...contact, ...links };
  }
  const phone = contacts.find(value => /^tel:/i.test(value));
  return phone ? { phone: phone.slice(4), ...links } : null;
}

const notRepositories = /^(about|apps|collections|enterprise|explore|features|login|marketplace|notifications|orgs|search|settings|sponsors|topics|users)$/;

/** A public repository's own page for security reports. GitHub offers the form there if the project uses it. */
export function repositoryContact(page) {
  const url = webAddress(page), [owner, name] = url.pathname.split("/").filter(Boolean);
  if (url.hostname !== "github.com" || !name || notRepositories.test(owner)) return undefined;
  return { page: `https://github.com/${owner}/${name.replace(/\.git$/, "")}/security`, from: "GitHub" };
}

/** Where a site's security.txt would be, to link to when this page can't read it. */
export function securityFile(page) {
  return new URL("/.well-known/security.txt", webAddress(page)).href;
}

/**
 * Find where a site wants security problems reported. Call this only once the
 * person says that the report is about one.
 * @param {string} page A domain or a page on the site.
 * @param {object} [site] What findSite returned, if the site has a description.
 * @param {Function} [transport] Fetch-compatible function.
 * @returns {Promise<object|undefined>} One of email, page or phone, and from, the
 * place that gave it. Policy, encryption and expired come from security.txt.
 */
export async function findSecurityContact(page, site, transport = fetch) {
  const repository = repositoryContact(page);
  if (repository) return repository;
  let listed;
  try {
    const response = await transport(securityFile(page), {
      credentials: "omit", redirect: "error", referrerPolicy: "no-referrer", signal: AbortSignal.timeout(8000),
    });
    if (response.ok) listed = readSecurityText(await readText(response, descriptionLimit));
  } catch { /* Most sites have no file, and many don't let another page read it. */ }
  if (site?.security && (!listed || listed.phone)) return { ...site.security, from: "ufb.json" };
  return listed ? { ...listed, from: "security.txt" } : undefined;
}

function webAddress(input) {
  const text = input.trim();
  const url = new URL(/^[a-z][a-z0-9+.-]*:\/\//i.test(text) ? text : "https://" + text);
  if (url.username || url.password || url.protocol !== "https:" && !(url.protocol === "http:" && isLoopback(url.hostname)))
    throw Error("Use an HTTPS address.");
  return url;
}

function isLoopback(host) {
  return host === "localhost" || host.endsWith(".localhost") || host === "[::1]" || /^127\./.test(host);
}

function isPrivate(host) {
  return isLoopback(host) || /^(0|10|169\.254|192\.168|172\.(1[6-9]|2\d|3[01]))\./.test(host) ||
    /^\[(::|f[cd]|fe[89ab]|::ffff:)/.test(host) || host.endsWith(".local");
}

/** Read an address from a receiver. A public one can't point into the reporter's network. */
function resolve(base, address) {
  const url = webAddress(new URL(address, base).href);
  if (url.origin !== new URL(base).origin && isPrivate(url.hostname) && !isLoopback(new URL(base).hostname))
    throw Error("This site points to a private address.");
  return url.href;
}

async function readText(response, limit) {
  const reader = response.body?.getReader(), decoder = new TextDecoder();
  let text = "", size = 0;
  for (let part; reader && !(part = await reader.read()).done;) {
    if ((size += part.value.length) > limit) {
      reader.cancel().catch(() => {});
      throw Error("The answer is too long.");
    }
    text += decoder.decode(part.value, { stream: true });
  }
  return text + decoder.decode();
}

/**
 * Send a report the reporter has approved. If it is larger than the site accepts
 * and the site allows it, the files follow the message. Sending the same report
 * again is safe.
 * @param {object} site From findSite, or {send: {url}} for an address you control.
 * @param {object} report From writeReport or readReport.
 * @param {object} [options] Delivery options.
 * @param {Function} [options.transport] Fetch-compatible function, such as one that
 * adds your own site's session. By default no cookies are sent.
 * @param {Function} [options.stored] Called once the message itself is safe.
 * @returns {Promise<object>} ref, page and report, each optional, and missing, the
 * paths that still have to arrive.
 */
export async function sendReport(site, report, { transport, stored } = {}) {
  const { url, accepts = ["text/markdown", "application/zip"], maxBytes = Infinity, later = false } = site.send;
  if (report.later.length && !later) throw Error("This site can't wait for missing files.");
  let sending = report, body = await packReport(report);
  if (!accepts.includes(body.type)) {
    if (body.type !== "text/markdown" || !accepts.includes("application/zip"))
      throw Error("This site doesn't accept this kind of report.");
    body = await packReport(report, true);
  }
  if (body.size > maxBytes && report.files.size && later) {
    sending = await withoutFiles(report);
    body = await packReport(sending);
  }
  if (body.size > maxBytes) throw new ReportTooLarge("This report is larger than the site accepts.");

  const response = await request(url, "POST", body, transport);
  let answer;
  try {
    answer = JSON.parse(await readText(response, 1 << 20));
  } catch { /* The report is stored, whatever the answer says. */ }
  const link = value => {
    try {
      return typeof value === "string" ? resolve(url, value) : undefined;
    } catch {
      return undefined;
    }
  };
  const uploads = Object.entries(answer?.uploads ?? {});
  const result = {
    ref: typeof answer?.ref === "string" ? answer.ref : undefined,
    page: link(answer?.page),
    report: link(answer?.report),
    missing: uploads.map(([path]) => path),
  };
  stored?.(result);
  for (const [path, address] of uploads) {
    const file = report.files.get(path);
    if (!file || !sending.later.some(entry => entry.path === path)) continue;
    await request(resolve(url, address), "PUT", new Blob([file], { type: "application/octet-stream" }), transport);
    result.missing = result.missing.filter(other => other !== path);
  }
  return result;
}

async function request(url, method, body, transport = fetch) {
  const response = await transport(url, {
    method, body, credentials: "omit", redirect: "error", referrerPolicy: "no-referrer",
    headers: body ? { "Content-Type": body.type } : {},
  });
  if (response.ok) return response;
  let detail;
  try {
    const text = JSON.parse(await readText(response, descriptionLimit)).detail;
    if (typeof text === "string") detail = text;
  } catch { /* The status is enough. */ }
  throw new RefusedReport(response.status, detail);
}

/** Read a tracked report from the address in sendReport's answer. */
export async function readTracked(address, transport) {
  return JSON.parse(await readText(await request(address, "GET", undefined, transport), 4 << 20));
}

/**
 * List the reporter's own reports, newest first.
 * @param {string} address The site's tracker.reports, or next from an earlier page.
 * @param {Function} [transport] Fetch-compatible function.
 * @returns {Promise<object>} reports, and next if there are more.
 */
export async function listTracked(address, transport) {
  const { reports, next } = await readTracked(address, transport);
  return { reports, next: next && resolve(address, next) };
}

/** Answer on a tracked report. The answer is a report too. */
export function replyTracked(address, report, transport) {
  return sendReport({ send: { url: address, later: true } }, report, { transport });
}

/** Remove a tracked report after the reporter confirms. */
export async function removeTracked(address, transport) {
  await request(address, "DELETE", undefined, transport);
}
