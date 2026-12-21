import { copyFileSync, mkdirSync, readFileSync, readdirSync, writeFileSync } from "node:fs";
import { resolve } from "node:path";

// Serve the real modules without exposing the checkout or bundling them with Storybook.
export function prepare() {
  const source = resolve("..");
  const output = resolve(".fixtures");
  for (const dir of ["web", "app"]) mkdirSync(resolve(output, dir), { recursive: true });
  for (const name of readdirSync(resolve(source, "web"))) {
    if (name.endsWith(".js")) copyFileSync(resolve(source, "web", name), resolve(output, "web", name));
  }
  for (const name of ["studio.css", "studio.js", "bundle.js"]) {
    copyFileSync(resolve(source, "apps/web", name), resolve(output, "app", name));
  }
  copyFileSync(resolve(source, "extension/popup.js"), resolve(output, "popup.js"));
  copyFileSync(resolve("sandbox.js"), resolve(output, "sandbox.js"));
  const sample = (file) => readFileSync(resolve(source, file), "utf8");
  const pages = {
    "app/index.html": sample("apps/web/index.html"),
    "popup.html": sample("extension/popup.html"),
    "composer.html": '<!doctype html><html><head><title>Composer</title></head><body><button>Open composer</button></body></html>',
  };
  for (const [file, html] of Object.entries(pages)) {
    const script = file.startsWith("app/") ? "../sandbox.js" : "sandbox.js";
    const guard = `<meta http-equiv="Content-Security-Policy" content="connect-src 'none'; form-action 'none'">
      <script src="${script}"></script>`;
    writeFileSync(resolve(output, file), html.replace("<title>", guard + "<title>"));
  }
}
