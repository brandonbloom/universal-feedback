/** @module client */
import { version, manifestSchema, routes, chunkBytes } from "./routes.js";
import { evaluateSendChecks } from "./send-checks.js";
import { joinMessage, placeFile } from "./message.js";

/**
 * Determine whether a media type is eligible for local text review.
 * @param {string} type File media type.
 * @returns {boolean} True for text and JSON, pending UTF-8 and size checks.
 */
export function isText(type) {
  return /^(text\/[^;]+|application\/(?:json|[^;]+\+json))(;|$)/i.test(type);
}

/**
 * Format a reference for people. Keep the full ID for storage and requests.
 * @param {string} id Report UUID or a destination's own reference.
 * @returns {string} A short UUID prefix or the original reference.
 */
export function feedbackReference(id) {
  return /^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/i.test(id)
    ? id.slice(0, 8).toLowerCase()
    : id;
}

/** Accept a legacy report version only when the schema field is absent. */
export function canonicalManifest(manifest) {
  if (Object.hasOwn(manifest, "ufb")) {
    if (Object.hasOwn(manifest, "$schema") || manifest.ufb !== version)
      throw Error("Invalid or conflicting manifest version.");
    const { ufb, ...fields } = manifest;
    return { $schema: manifestSchema, ...fields };
  }
  if (!Object.hasOwn(manifest, "$schema") || manifest.$schema !== manifestSchema)
    throw Error("Unsupported manifest schema.");
  return manifest;
}

let lastNumber = 0;

/**
 * Number successful sends for display. Only the count is stored.
 * @param {Storage|null} [storage] Defaults to tab storage. Pass null for memory only.
 * @returns {number} A local sequence number, never a delivery or retry key.
 */
export function nextFeedbackNumber(storage) {
  const key = "ufb.sentCount";
  try {
    if (storage === undefined) storage = globalThis.sessionStorage;
    const count = Number(storage?.getItem(key));
    if (Number.isSafeInteger(count) && count >= 0 && count < Number.MAX_SAFE_INTEGER)
      lastNumber = Math.max(lastNumber, count);
  } catch {
    storage = null;
  }
  lastNumber = lastNumber >= Number.MAX_SAFE_INTEGER ? 1 : lastNumber + 1;
  try {
    storage?.setItem(key, String(lastNumber));
  } catch {
    // A successful send stays successful even when storage is full.
  }
  return lastNumber;
}

function singleLine(value) {
  return typeof value === "string" && value.trim() &&
    !/[\r\n\p{Surrogate}]/u.test(value) && [...value].length <= 120;
}

/** Check the optional subject and its origin on creation or import. */
export function validateSubject({ subject, subjectSource }) {
  if (subject !== undefined && !singleLine(subject))
    throw Error("Use a single line of 1–120 characters for the subject.");
  if (subjectSource !== undefined && (subjectSource !== "generated" || !subject))
    throw Error("Invalid subject source.");
}

/** Check subject provenance and the optional reporting app pair. */
export function validateReportMetadata(report) {
  validateSubject(report);
  const { reportingApp, reportingAppVersion } = report;
  if (reportingApp === undefined && reportingAppVersion === undefined) return;
  if (!singleLine(reportingApp) || !singleLine(reportingAppVersion))
    throw Error("Provide both reporting app and version, each on one line of 1–120 characters.");
}

/**
 * Build a local draft and hash its files without sending anything.
 * @param {object} options Report fields and optional files.
 * @param {string} [options.subject] Editable subject, up to 120 characters.
 * @param {"generated"} [options.subjectSource] Only for unedited generated subjects.
 * @param {string|Array} [options.message] Note, required without attachments. Pass an
 * array of text and {file} blocks to place attached files between paragraphs.
 * @param {string} [options.app] Application name.
 * @param {string} [options.reportingApp] Reporting client name, paired with its version.
 * @param {string} [options.reportingAppVersion] Reporting client version.
 * @param {string} [options.component] Component name.
 * @param {string} [options.traceId] Correlation hint.
 * @param {object[]} [options.files] Up to 16 attachments totaling 128 MiB.
 * @param {File} options.files[].file Reviewed bytes and display name.
 * @param {string} [options.files[].profile] Collector profile.
 * @param {string} [options.files[].source] Origin label.
 * @param {object[]} [options.annotations] Comments targeting selected files or pages.
 * @param {object} [options.details] Answers to the fields an app or site asked for, by name.
 * @returns {Promise<object>} Manifest and a map of artifact IDs to files.
 */
export async function compose({
  message,
  subject,
  subjectSource,
  app,
  reportingApp,
  reportingAppVersion,
  component,
  traceId,
  files = [],
  annotations = [],
  details = {},
}) {
  validateReportMetadata({ subject, subjectSource, reportingApp, reportingAppVersion });
  const blocks = Array.isArray(message) ? message : [message ?? ""];
  const placed = blocks.filter(block => typeof block !== "string").map(block => block.file);
  if (new Set(placed).size !== placed.length ||
      placed.some(file => files.filter(item => item.file === file).length !== 1))
    throw Error("Attach each file in the message once.");
  const answers = Object.entries(details).filter(([, value]) => value);
  if (!blocks.some(block => typeof block === "string" && block.trim()) &&
      !files.length && !annotations.length && !answers.length)
    throw Error("Add a note or attachment.");
  if (
    files.length > 16 ||
    files.reduce((sum, item) => sum + item.file.size, 0) > 128 * 1024 ** 2
  )
    throw Error("Choose up to 16 files totaling 128 MiB or less.");
  const parts = new Map(),
    artifacts = [];
  async function add({ file, profile = "file", source }) {
    if (!file.size) throw Error("Remove empty files.");
    const digest = await crypto.subtle.digest(
      "SHA-256",
      await file.arrayBuffer(),
    );
    const sha256 = Array.from(new Uint8Array(digest), (n) =>
      n.toString(16).padStart(2, "0"),
    ).join("");
    const id = crypto.randomUUID();
    artifacts.push({
      id,
      sha256,
      size: file.size,
      name: file.name,
      mediaType: file.type.split(";")[0].trim() || "application/octet-stream",
      profile,
      source,
    });
    parts.set(id, file);
  }
  for (const item of files) await add(item);
  if (annotations.length) {
    const { annotationFile } = await import("./annotations.js");
    const file = annotationFile(annotations, files, artifacts);
    if (
      files.length >= 16 ||
      artifacts.reduce((n, a) => n + a.size, file.size) > 128 * 1024 ** 2
    )
      throw Error("Annotations exceed the report limit.");
    await add({ file, profile: "annotations" });
  }
  if (answers.length) {
    const file = new File([JSON.stringify(Object.fromEntries(answers), null, 2)], "details.json",
      { type: "application/json" });
    if (artifacts.length >= 16 ||
        artifacts.reduce((n, a) => n + a.size, file.size) > 128 * 1024 ** 2)
      throw Error("Remove a file to make room for the details.");
    await add({ file, profile: "details" });
  }
  const text = joinMessage(blocks, file =>
    placeFile(artifacts[files.findIndex(item => item.file === file)]));
  if ([...text].length > 16384) throw Error("Shorten the message.");
  const manifest = {
    $schema: manifestSchema,
    id: crypto.randomUUID(),
    app,
    reportingApp,
    reportingAppVersion,
    component,
    traceId,
    message: text || undefined,
    subject,
    subjectSource,
    artifacts,
  };
  return { manifest, parts };
}

/**
 * Assemble feedback locally for an interactive UI. Edit fields and attachments
 * in the draft, then keep the prepared report for export and delivery retries.
 */
export class ReportBuilder {
  #subject;

  get subject() {
    return this.#subject;
  }

  set subject(value) {
    this.#subject = value;
    this.subjectSource = undefined;
  }

  /**
   * @param {object} [fields] Message, optional context and initial files. Set
   * message to an array of text and {file} blocks to place attached files.
   */
  constructor({
    message, subject, subjectSource, app, reportingApp, reportingAppVersion,
    component, traceId, files = [],
  } = {}) {
    this.message = message;
    this.subject = subject;
    this.subjectSource = subjectSource;
    this.app = app;
    this.reportingApp = reportingApp;
    this.reportingAppVersion = reportingAppVersion;
    this.component = component;
    this.traceId = traceId;
    this.files = [...files];
    this.annotations = [];
    this.details = {};
  }

  /**
   * Add a file without reading or sending it.
   * @param {File} file Selected evidence.
   * @param {object} [metadata] Optional collector profile and source.
   * @returns {ReportBuilder} This editable builder.
   */
  attach(file, { profile, source } = {}) {
    this.files.push({ file, profile, source });
    return this;
  }

  /**
   * Add a comment on an attached File or a reviewed browser target.
   * @param {object} entry Comment text, optional file, region, time and page.
   * @returns {ReportBuilder} This editable builder.
   */
  annotate(entry) {
    this.annotations.push(entry);
    return this;
  }

  /**
   * Snapshot the selection and hash the files locally. Preparing again creates
   * a new report. Show the returned fields and files before authorizing send.
   * Use the prepared id as the Idempotency-Key for form retries.
   * @returns {Promise<object>} Read-only preview, send and export operations.
   */
  async prepare() {
    const blocks = Array.isArray(this.message) ? [...this.message] : [this.message ?? ""];
    const draft = await compose({
      ...this,
      message: blocks,
      details: { ...this.details },
      subject: this.subject,
      annotations: this.annotations.map(({ file, ...rest }) => ({
        file,
        ...structuredClone(rest),
      })),
      files: this.files.map(({ file, profile, source }) => ({
        file,
        profile,
        source,
      })),
    });
    const {
      id, message, subject, subjectSource, app, reportingApp, reportingAppVersion,
      component, traceId, artifacts,
    } = draft.manifest;
    const files = artifacts.map(({ id, profile, source }) =>
      Object.freeze({ file: draft.parts.get(id), profile, source }),
    );
    return Object.freeze({
      id,
      message,
      // For a channel that can't carry references, such as a form or email.
      text: joinMessage(blocks, file => file.name) || undefined,
      subject,
      subjectSource,
      app,
      reportingApp,
      reportingAppVersion,
      component,
      traceId,
      files: Object.freeze(files),
      async send(client, { accepted, progress } = {}) {
        const receipt = await client.submit(draft.manifest);
        accepted?.(receipt);
        await client.resume(draft, progress);
        return receipt;
      },
      async export() {
        const { archive } = await import("./archive.js");
        return archive(draft);
      },
    });
  }
}

/**
 * A UFB client for one receiver origin.
 */
export class Client {
  /**
   * Use the page origin and fetch by default.
   * @param {string} [base] Receiver origin.
   * @param {Function} [transport] Fetch-compatible transport.
   */
  constructor(base = location.origin, transport = (...args) => fetch(...args)) {
    this.base = new URL(base).origin;
    this.transport = transport;
    this.api = this.base + routes.capabilities;
  }
  /**
   * Deliver to the signed-in host site's own UFB routes. The site must verify
   * its session and CSRF token and associate the sender on the server.
   * @param {Function} csrfToken Read the host's current CSRF token on each write.
   * @returns {Client} Client pinned to the HTTPS page origin.
   */
  static forPageSession(csrfToken) {
    const origin = location.origin;
    if (location.protocol !== "https:" || typeof csrfToken !== "function")
      throw Error("A secure page and a CSRF token provider are required.");
    return new Client(origin, async (url, options) => {
      if (new URL(url).origin !== origin)
        throw Error("Page sessions cannot be sent to another origin.");
      const headers = new Headers(options.headers);
      if (options.method !== "GET") {
        const token = await csrfToken();
        if (typeof token !== "string" || !token.trim())
          throw Error("The page session needs a CSRF token.");
        headers.set("X-CSRF-Token", token);
      }
      return fetch(url, {
        ...options, headers, credentials: "same-origin", mode: "same-origin",
        redirect: "error", referrerPolicy: "no-referrer",
      });
    });
  }
  /** Create a credential-free client for a discovered resumable endpoint. */
  static forDestination({ method, auth, url }) {
    if (method !== "resumable" || auth !== "none")
      throw Error("Expected a public resumable endpoint.");
    const client = new Client(url, (path, options) =>
      fetch(path, {
        ...options,
        credentials: "omit",
        referrerPolicy: "no-referrer",
      }),
    );
    client.api = url.replace(/\/$/, "");
    return client;
  }
  /**
   * @private
   */
  url(op, id, part) {
    return (
      this.api +
      routes[op]
        .slice(routes.capabilities.length)
        .replace("{id}", encodeURIComponent(id))
        .replace("{part}", encodeURIComponent(part))
    );
  }
  /**
   * @private
   */
  async request(url, method = "GET", body, binary = false) {
    const response = await this.transport(url, {
      method,
      redirect: "error",
      body: binary ? body : JSON.stringify(body),
      headers: body
        ? {
            "Content-Type": binary
              ? "application/octet-stream"
              : "application/json",
          }
        : {},
    });
    if (!response.ok) throw Error("Receiver returned " + response.status + ".");
    if (response.status !== 204) return response.json();
  }
  /**
   * Read receiver limits and features.
   */
  capabilities() {
    return this.request(this.url("capabilities"));
  }
  /**
   * List recent submissions visible to this client.
   */
  history() {
    return this.request(this.url("history"));
  }
  /** Read category-only privacy findings from a supporting receiver. */
  privacy(id) {
    return this.request(this.url("privacy", id));
  }
  /** Remove the entire local submission after explicit confirmation. */
  excise(id) {
    return this.request(this.url("excise", id), "DELETE");
  }
  /**
   * Read a submission and its transfer offsets.
   * @param {string} id Submission UUID.
   */
  async read(id) {
    const result = await this.request(this.url("read", id));
    if (result?.manifest) result.manifest = canonicalManifest(result.manifest);
    return result;
  }
  /**
   * Append a follow-up. Pass the same noteId when retrying.
   */
  note(id, message, noteId = crypto.randomUUID()) {
    return this.request(this.url("addNote", id), "POST", {
      id: noteId,
      message,
    });
  }
  /**
   * Send a reviewed manifest and check the receipt ID.
   * @param {object} manifest Declaration returned by compose.
   */
  async submit(manifest) {
    validateReportMetadata(manifest);
    const receipt = await this.request(this.url("submit"), "POST", canonicalManifest(manifest));
    if (receipt.id !== manifest.id) throw Error("Unexpected receipt.");
    return receipt;
  }
  /**
   * Resume pending uploads from receiver offsets.
   * @param {object} draft Draft returned by compose.
   * @param {Function} [progress] Called after each acknowledgment.
   */
  async resume({ manifest, parts }, progress = () => {}) {
    if (!manifest.artifacts.length) return;
    const { transfers } = await this.read(manifest.id);
    for (const a of manifest.artifacts) {
      let { offset } = transfers.find((t) => t.id === a.id);
      if (!Number.isSafeInteger(offset) || offset < 0 || offset > a.size)
        throw Error("Invalid offset.");
      const start = performance.now(),
        initial = offset;
      while (offset < a.size) {
        const end = Math.min(offset + chunkBytes, a.size);
        const url = this.url("upload", manifest.id, a.id) + "?offset=" + offset;
        const p = await this.request(
          url,
          "PUT",
          parts.get(a.id).slice(offset, end),
          true,
        );
        if (p.offset !== end || p.id !== a.id)
          throw Error("Invalid upload acknowledgment.");
        offset = end;
        const eta = Math.ceil(
          ((performance.now() - start) * (a.size - offset)) /
            (offset - initial) /
            1000,
        );
        progress({ artifact: a, offset, eta });
      }
    }
  }
}

/**
 * Identify attachments mentioned in the message but absent from the draft.
 * @param {string} message Reporter text, excluding any suggested subject.
 * @param {string[]} types Selected attachment media types.
 * @returns {string[]} Missing kinds in display order.
 */
export function missingEvidence(message, types) {
  const missing = [];
  if (/\bscreen\s?shots?\b/i.test(message) && !types.some((t) => /^image\//i.test(t)))
    missing.push("a screenshot");
  const video = /\b(?:(?:see|attached|included)\s+(?:(?:the|a|this|my|attached|included)\s+)?videos?|videos?\s+(?:attached|included)|screen\s?recordings?)\b/i;
  if (video.test(message) && !types.some((t) => /^video\//i.test(t)))
    missing.push("a video");
  if (!missing.length && !types.length && /\b(?:attached|attachments?)\b/i.test(message))
    missing.push("an attachment");
  return missing;
}

/**
 * Ask before sending or exporting a browser draft with unresolved checks.
 * Dismissing the dialog keeps the user in the draft.
 * @param {string} message Reporter text.
 * @param {string[]} types Selected attachment media types.
 * @param {HTMLElement|ShadowRoot} [root] Parent for the temporary dialog.
 * @param {string[]} [pending] Labels of suggestions awaiting a decision.
 * @param {object[]} [localChecks] Rules provided by the app.
 * @param {object[]} [discoveredChecks] Rules from the selected destination.
 * @param {string[]} [notices] App-provided plain text warnings about this action.
 * @param {string} [proceedLabel] Label for the confirmation button.
 * @param {Function} [customize] Add suggestion controls before the dialog opens.
 * @returns {Promise<boolean>} Whether the requested action should proceed.
 */
export async function confirmEvidence(
  message, types, root = document.body, pending = [], localChecks = [], discoveredChecks = [], notices = [], proceedLabel = "Continue", customize,
) {
  const warnings = [...notices];
  const missing = missingEvidence(message, types);
  if (missing.length)
    warnings.push("Your message mentions " + missing.join(" and ") + " missing from this draft.");
  if (pending.length)
    warnings.push("Undecided suggestions will be left out: " + pending.join(", ") + ".");
  const findings = evaluateSendChecks(message, types, localChecks, discoveredChecks);
  if (!warnings.length && !findings.length) return true;
  const dialog = document.createElement("dialog");
  dialog.className = "evidence-warning";
  dialog.setAttribute("aria-label", "Send checks");
  const title = document.createElement("strong");
  title.textContent = "Send checks";
  dialog.append(title);
  for (const warning of warnings) {
    const note = document.createElement("p");
    note.textContent = warning;
    dialog.append(note);
  }
  for (const finding of findings) {
    const note = document.createElement("p");
    const text = document.createElement("bdi");
    text.textContent = finding.message;
    note.append(finding.source === "local" ? "App · " : "Destination · ", text);
    dialog.append(note);
  }
  dialog.append("Cancel to edit or continue with the draft as shown.", document.createElement("br"));
  const cancel = document.createElement("button");
  const proceed = document.createElement("button");
  cancel.textContent = "Cancel";
  proceed.textContent = proceedLabel;
  cancel.type = proceed.type = "button";
  cancel.onclick = () => dialog.close();
  proceed.onclick = () => dialog.close("continue");
  dialog.append(cancel, " ", proceed);
  customize?.(dialog);
  root.append(dialog);
  try {
    const closed = new Promise((resolve) => { dialog.onclose = resolve; });
    dialog.showModal();
    await closed;
    return dialog.returnValue === "continue";
  } finally {
    dialog.remove();
  }
}
