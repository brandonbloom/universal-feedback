/** @module client */
import { version, routes, chunkBytes } from "./routes.js";

/**
 * Build a local draft and hash its files without sending anything.
 * @param {object} options Report fields and optional files.
 * @param {string} [options.message] Note, required without attachments.
 * @param {string} [options.app] Application name.
 * @param {string} [options.component] Component name.
 * @param {string} [options.traceId] Correlation hint.
 * @param {object[]} [options.files] Up to 16 attachments totaling 128 MiB.
 * @param {File} options.files[].file Reviewed bytes and display name.
 * @param {string} [options.files[].profile] Collector profile.
 * @param {string} [options.files[].source] Origin label.
 * @returns {Promise<object>} Manifest and a map of artifact IDs to files.
 */
export async function compose({
  message,
  app,
  component,
  traceId,
  files = [],
}) {
  if (!message?.trim() && !files.length)
    throw Error("Add a note or attachment.");
  if (
    files.length > 16 ||
    files.reduce((sum, item) => sum + item.file.size, 0) > 128 * 1024 ** 2
  )
    throw Error("Choose up to 16 files totaling 128 MiB or less.");
  const parts = new Map(),
    artifacts = [];
  for (const { file, profile = "file", source } of files) {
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
  const manifest = {
    ufb: version,
    id: crypto.randomUUID(),
    app,
    component,
    traceId,
    message: message?.trim() || undefined,
    artifacts,
  };
  return { manifest, parts };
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
  }
  /**
   * @private
   */
  url(op, id, part) {
    return (
      this.base +
      routes[op]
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
  read(id) {
    return this.request(this.url("read", id));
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
    const receipt = await this.request(this.url("submit"), "POST", manifest);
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
