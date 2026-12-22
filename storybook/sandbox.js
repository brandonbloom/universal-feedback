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

  Object.defineProperty(window, "indexedDB", { value: undefined });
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
  const submissions = new Map();
  window.fetch = async (url, options = {}) => {
    const path = new URL(url instanceof Request ? url.url : url, location.href).pathname;
    if (path === "/.well-known/ufb.json") {
      const { destinationSchema } = await import("./web/routes.js");
      return Response.json({
        $schema: destinationSchema,
        organization: "Example Books", name: "Reading list", audience: "private",
        form: [{ label: "Where it happened", fields: [
          { name: "platform", label: "Platform" }, { name: "browser", label: "Browser" },
          { name: "steps", label: "What did you do just before?", multiline: true },
        ] }],
        delivery: [{ url: "/feedback", method: "form", accepts: ["text", "files"], auth: "none" }],
        ...(location.search === "?details" && {
          audience: "private",
          form: [{ label: "Where it happened", fields: [
            { name: "platform", label: "Platform", options: ["web", "ios"] },
            { name: "browser", label: "Browser", when: { platform: ["web"] } },
            { name: "steps", label: "What did you do just before?", multiline: true },
          ] }],
        }),
      });
    }
    if (path === "/feedback" && url.method === "POST") return new Response(null, { status: 204 });
    if (path === "/ufb/submissions" && options.method === "POST") {
      const manifest = JSON.parse(options.body);
      const receipt = { id: manifest.id, received: "2026-01-01T12:00:00Z" };
      submissions.set(manifest.id, {
        ...receipt, manifest, notes: [],
        transfers: manifest.artifacts.map(({ id, size }) => ({ id, offset: size, complete: true })),
      });
      return Response.json(receipt);
    }
    const report = submissions.get(path.split("/").pop());
    return report ? Response.json(report) : new Response(null, { status: 404 });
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
        app: "Reading list", component: "Search", message: note, selectedText: "Sort by title",
        reportingApp: "Reading list", reportingAppVersion: "1.2.0", visualFeedback: true,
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
      document.querySelector("#add-subject").click();
      document.querySelector("#subject").value = "Sorting clears search";
      document.querySelector("#domain").value = "books.example";
      document.querySelector("#route").requestSubmit();
    }
  });
})();
