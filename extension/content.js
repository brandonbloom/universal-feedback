// Top frame only. The page can register interest but cannot invoke any tabs API.
(() => {
  const { runtime, extension } = globalThis.browser ?? globalThis.chrome;
  const allowed = () => location.origin === "https://ufb.brandonbloom.name" ||
    (location.origin === "https://www.brandonbloom.name"
      ? location.pathname.startsWith("/universal-feedback/")
      : ["localhost", "127.0.0.1"].includes(location.hostname) &&
        location.protocol === "http:" && location.port === "8787");
  if (extension?.inIncognitoContext || window !== window.top || !allowed()) return;

  let pending;
  const clear = () => { pending = undefined; };
  window.addEventListener("pagehide", clear);
  window.addEventListener("message", ({ source, origin, data }) => {
    if (source !== window || origin !== location.origin || !allowed() ||
        typeof data?.id !== "string" || data.id.length !== 36) return;
    const reply = value => window.postMessage({ ufb: data.ufb + ":reply", id: data.id, value }, origin);
    if (data.ufb === "ufb:probe") reply(true);
    if (data.ufb !== "ufb:screenshot") return;
    if (pending && pending.until > Date.now()) return reply(false);
    // Never expose this document-specific token to the page.
    pending = { token: crypto.randomUUID(), href: location.href, until: Date.now() + 60000, reply };
  });

  runtime.onMessage.addListener((message, sender, respond) => {
    if (sender.id !== runtime.id || !pending || pending.href !== location.href ||
        pending.until <= Date.now() || !allowed()) return;
    if (message?.type === "ufb:pending") {
      respond(pending.token);
    } else if (message?.type === "ufb:share" && message.token === pending.token) {
      const { reply } = pending;
      clear();
      reply(message.png);
      respond(true);
    }
  });
})();
