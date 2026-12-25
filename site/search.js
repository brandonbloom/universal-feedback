const trigger = document.querySelector("#search-open");
const dialog = document.querySelector("#search-dialog");
const input = dialog.querySelector("input");
const status = dialog.querySelector("#search-status");
const results = dialog.querySelector("#search-results");
const root = new URL(".", import.meta.url);

async function loadSearch() {
  if (document.body.hasAttribute("data-static")) {
    const pagefind = await import("./pagefind/pagefind.js");
    await pagefind.options({baseUrl: root.pathname});
    return async term => {
      const {results} = await pagefind.search(term);
      const pages = await Promise.all(results.slice(0, 10).map(hit => hit.data()));
      return pages.map(page => [page.url, page.meta.title, page.meta.group, page.excerpt.split(/<\/?mark>/)]);
    };
  }

  const response = await fetch("./search-local.json");
  const pages = await response.json();
  return term => {
    const words = term.toLowerCase().split(/\s+/);
    return pages.filter(([, , , text]) => words.every(w => text.toLowerCase().includes(w)))
      .sort((a, b) => Number(b[1].toLowerCase().includes(words[0])) - Number(a[1].toLowerCase().includes(words[0])))
      .slice(0, 10).map(([url, title, group, text]) => {
        const start = Math.max(0, text.toLowerCase().indexOf(words[0]) - 50);
        const found = new RegExp(`(${words.map(w => w.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")).join("|")})`, "gi");
        return [url, title, group, text.slice(start, start + 165).split(found)];
      });
  };
}

let engine, timer, revision = 0;
function update() {
  clearTimeout(timer);
  const current = ++revision;
  const term = input.value.trim();
  results.replaceChildren();
  status.textContent = term ? "Searching…" : "Search stays in this browser.";
  if (!term) return;
  timer = setTimeout(async () => {
    try {
      engine ??= loadSearch();
      const hits = await (await engine)(term);
      if (current !== revision) return;
      for (const [path, title, group, excerpt] of hits) {
        const url = new URL(path, root);
        if (url.origin !== root.origin || !url.pathname.startsWith(root.pathname)) continue;
        const link = document.createElement("a");
        link.href = url.href;
        const label = document.createElement("strong");
        label.textContent = title;
        const section = document.createElement("small");
        section.textContent = group ?? "";
        link.append(label, section);
        // Every other part is a match.
        for (const [i, part] of excerpt.entries()) {
          const text = document.createElement(i % 2 ? "mark" : "span");
          text.textContent = part;
          link.append(text);
        }
        results.append(link);
      }
      status.textContent = results.childElementCount ? "Top matches" : "No matches. Try another word.";
    } catch {
      engine = undefined;
      if (current === revision) status.textContent = "Search unavailable. Browse the Docs menu instead.";
    }
  }, 120);
}

trigger.querySelector("kbd").textContent = /Mac|iPhone|iPad/.test(navigator.platform) ? "⌘K" : "Ctrl K";
trigger.hidden = false;
trigger.onclick = () => {
  dialog.showModal();
  update();
};
dialog.querySelector("button").onclick = () => dialog.close();
dialog.onclose = () => {
  input.value = "";
  update();
};
input.oninput = update;
dialog.onkeydown = event => {
  if (event.isComposing) return;
  // A browser would only clear the field the first time.
  if (event.key === "Escape") {
    event.preventDefault();
    dialog.close();
  }
  const active = document.activeElement;
  if (event.key === "Enter" && active === input) results.firstElementChild?.click();
  if (event.key === "ArrowDown" || event.key === "ArrowUp") {
    event.preventDefault();
    const links = [input, ...results.children];
    const delta = event.key === "ArrowDown" ? 1 : -1;
    links[(links.indexOf(active) + delta + links.length) % links.length].focus();
  }
};
document.addEventListener("keydown", event => {
  if (event.defaultPrevented || event.isComposing || event.altKey || event.shiftKey ||
      !(event.metaKey || event.ctrlKey) || event.key.toLowerCase() !== "k" ||
      document.querySelector(":modal") || event.composedPath().some(node =>
        node.isContentEditable || node.matches?.("input, textarea, select, dialog, ufb-visual-feedback"))) return;
  event.preventDefault();
  trigger.click();
});
