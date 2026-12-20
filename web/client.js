import { version, routes, chunkBytes } from "./routes.js";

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
      mediaType: file.type || "application/octet-stream",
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

export class Client {
  constructor(base = location.origin, transport = (...args) => fetch(...args)) {
    this.base = new URL(base).origin;
    this.transport = transport;
  }
  url(op, id, part) {
    return (
      this.base +
      routes[op]
        .replace("{id}", encodeURIComponent(id))
        .replace("{part}", encodeURIComponent(part))
    );
  }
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
  capabilities() {
    return this.request(this.url("capabilities"));
  }
  history() {
    return this.request(this.url("history"));
  }
  read(id) {
    return this.request(this.url("read", id));
  }
  note(id, message, noteId = crypto.randomUUID()) {
    return this.request(this.url("addNote", id), "POST", {
      id: noteId,
      message,
    });
  }
  async submit(manifest) {
    const receipt = await this.request(this.url("submit"), "POST", manifest);
    if (receipt.id !== manifest.id) throw Error("Unexpected receipt.");
    return receipt;
  }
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
