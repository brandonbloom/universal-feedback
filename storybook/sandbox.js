// Installed before any production module in the disposable preview frame.
(() => {
  const dark = location.hash === "#dark";
  const note = "Changing the sort order clears my search.";
  const canvas = document.createElement("canvas");
  canvas.width = 840;
  canvas.height = 336;
  const context = canvas.getContext("2d");
  context.fillStyle = dark ? "#353054" : "#f1efff";
  context.fillRect(0, 0, canvas.width, canvas.height);
  context.fillStyle = dark ? "#efeaff" : "#302661";
  context.font = "bold 38px system-ui";
  context.fillText("Reading list", 44, 78);
  context.font = "30px system-ui";
  context.fillText("Search  ·  field notes", 44, 156);
  context.fillText("Sort by title ↓", 530, 156);
  context.fillText("No matching books", 44, 258);

  // A sandboxed frame has no storage, so the popup's drafts stay in memory.
  if (location.pathname.endsWith("/popup.html")) {
    const stores = { drafts: new Map(), files: new Map() };
    const later = (target, event, result) => {
      target.result = result;
      setTimeout(() => target[event]?.());
      return target;
    };
    const objectStore = name => ({
      get: key => later({}, "onsuccess", stores[name].get(key)),
      getAll: () => later({}, "onsuccess", [...stores[name].values()]),
      put: (value, key) => { stores[name].set(key, value); },
      delete: key => { stores[name].delete(key); },
    });
    const transaction = () => {
      const tx = { objectStore };
      setTimeout(() => tx.oncomplete?.(), 20);
      return tx;
    };
    Object.defineProperty(window, "indexedDB", { value: { open: () => later({}, "onsuccess", { transaction }) } });
  } else Object.defineProperty(window, "indexedDB", { value: undefined });
  Object.defineProperty(navigator, "mediaDevices", {
    value: { getDisplayMedia: async () => canvas.captureStream(2) },
  });
  window.browser = {
    scripting: { executeScript: async () => [{ result: "Sort by title" }] },
    tabs: {
      query: async () => [{ id: 1, url: "https://example.invalid/catalog" }],
      captureVisibleTab: async () => canvas.toDataURL(),
      create: async () => { throw Error("Tab creation disabled"); },
    },
  };
  const reports = new Map();
  window.fetch = async (url, options = {}) => {
    const path = new URL(url instanceof Request ? url.url : url, location.href).pathname;
    if (path === "/.well-known/ufb.json") {
      return Response.json({
        name: "Reading list", visibility: "private", send: { url: "/feedback" },
        form: [{ label: "Where it happened", fields: [
          { name: "platform", label: "Platform", options: ["web", "ios"] },
          { name: "browser", label: "Browser", when: { platform: ["web"] } },
          { name: "steps", label: "Steps", multiline: true },
        ] }],
      });
    }
    if (path === "/feedback" && options.method === "POST") {
      const report = "/reports/" + (reports.size + 1);
      reports.set(report, options.body);
      return Response.json({ ref: "#" + reports.size, report }, { status: 201 });
    }
    if (reports.has(path)) return Response.json({ report: path, received: "2026-01-01T12:00:00Z", bundle: path + "/bundle", messages: [] });
    const saved = reports.get(path.replace(/\/bundle$/, ""));
    return saved ? new Response(saved) : new Response(null, { status: 404 });
  };

  // Preview the production dark media query even on a light desktop, and
  // vice versa. The web composer keeps its styles inside its shadow root.
  function previewScheme(root) {
    for (const sheet of root.styleSheets) {
      for (const rule of sheet.cssRules) {
        if (rule.media?.mediaText === "(prefers-color-scheme: dark)")
          rule.media.mediaText = dark ? "all" : "not all";
      }
    }
  }

  window.addEventListener("load", async () => {
    if (location.pathname.endsWith("/composer.html")) {
      const { openComposer } = await import("./web/composer.js");
      const open = () => previewScheme(openComposer({
        fields: { app: "Reading list", version: "1.2.0", component: "Search" },
        message: note, selectedText: "Sort by title", visualFeedback: true,
        ...(location.search === "?suggestion" && { subject: "Sorting clears search", subjectSource: "generated" }),
      }).getRootNode());
      document.querySelector("button").onclick = open;
      open();
      return;
    }
    if (location.pathname.endsWith("/popup.html")) {
      // The popup opens the web composer in its own shadow root.
      const root = [...document.querySelectorAll("div")].find(el => el.shadowRoot).shadowRoot;
      previewScheme(document);
      previewScheme(root);
      const field = root.querySelector("#message");
      field.value = note;
      field.dispatchEvent(new Event("input", { bubbles: true }));
      if (location.search === "?capture") {
        const suggested = () => root.querySelector('[aria-label^="Include Screenshot"]');
        while (!suggested()) await new Promise(requestAnimationFrame);
        suggested().click();
        while (!root.querySelector(".placed")) await new Promise(requestAnimationFrame);
        requestAnimationFrame(() => root.activeElement?.blur());
      }
      return;
    }
    previewScheme(document);
    const field = document.querySelector("textarea");
    field.value = note;
    field.dispatchEvent(new Event("input", { bubbles: true }));
    if (location.pathname.includes("/app/")) {
      const picture = await new Promise(resolve => canvas.toBlob(resolve));
      const transfer = new DataTransfer();
      transfer.items.add(new File([picture], "No matches.png", { type: "image/png" }));
      const input = document.querySelector("#files");
      input.files = transfer.files;
      input.onchange();
      while (!document.querySelector(".continuation")) await new Promise(requestAnimationFrame);
      const rest = document.querySelector(".continuation");
      rest.value = "I expected my three matches in a new order.";
      rest.dispatchEvent(new Event("input", { bubbles: true }));
    }
    if (location.search === "?details") {
      document.querySelector("#subject").value = "Sorting clears search";
      const to = document.querySelector("#to");
      to.value = "books.example";
      to.dispatchEvent(new Event("input"));
      to.dispatchEvent(new KeyboardEvent("keydown", { key: "Enter", cancelable: true }));
    }
  });
})();
