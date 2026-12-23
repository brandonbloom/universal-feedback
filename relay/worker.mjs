import { authenticate } from "./access.mjs";
import { deviceRoute, linkRoute } from "./device.mjs";
import { cleanup, handle } from "./storage.mjs";

const origin = "https://feedback.fulbloom.com";

/** Serve the tracker to someone whose identity was checked. */
async function serve(request, env, identity) {
  const { pathname } = new URL(request.url);
  if (identity.kind === "user" && pathname === "/link") return linkRoute(request, env, identity.subject);
  const result = await handle(request, env, identity);
  const response = new Response(result.body, result);
  if (identity.kind === "user" && request.method === "GET" && pathname === "/.well-known/ufb.json" && response.ok)
    response.headers.set("X-UFB-Reporter", identity.subject);
  return response;
}

async function route(request, env) {
  const url = new URL(request.url);
  if (url.origin === origin && url.pathname.startsWith("/device/"))
    return deviceRoute(request, env, (inner, identity) => serve(inner, env, identity));
  const identity = await authenticate(request, env).catch(() => undefined);
  if (!identity) return new Response("Forbidden", { status: 403, headers: { "Cache-Control": "no-store" } });
  return serve(request, env, identity);
}

export default {
  async fetch(request, env) {
    try {
      const result = await route(request, env);
      const response = new Response(result.body, result);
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
