import { authenticate } from "./access.mjs";
import { cleanup, handle } from "./storage.mjs";

export default {
  async fetch(request, env) {
    const identity = await authenticate(request, env).catch(() => undefined);
    if (!identity) return new Response("Forbidden", { status: 403, headers: { "Cache-Control": "no-store" } });
    try {
      const result = await handle(request, env, identity);
      const response = new Response(result.body, result);
      if (identity.kind === "user" && request.method === "GET" &&
          new URL(request.url).pathname === "/.well-known/ufb.json" && response.ok) {
        response.headers.set("X-UFB-Reporter", identity.subject);
      }
      response.headers.set("Cache-Control", "private, no-store");
      response.headers.set("X-Content-Type-Options", "nosniff");
      return response;
    } catch {
      return new Response("Relay unavailable", { status: 503, headers: { "Cache-Control": "no-store" } });
    }
  },
  async scheduled(_event, env) {
    await cleanup(env);
  },
};
