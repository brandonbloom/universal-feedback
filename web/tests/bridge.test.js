import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import vm from "node:vm";
import { extensionAvailable, requestScreenshot } from "../bridge.js";

const content = readFileSync(new URL("../../extension/content.js", import.meta.url), "utf8");

function setup(url, privateWindow = false) {
  const listeners = new Set();
  let receive;
  const runtime = { id: "ufb", onMessage: { addListener(fn) { receive = fn; } } };
  globalThis.location = new URL(url);
  globalThis.window = {
    addEventListener(type, fn) { if (type === "message") listeners.add(fn); },
    removeEventListener(type, fn) { listeners.delete(fn); },
    postMessage(data, origin) {
      for (const fn of listeners) fn({ source: window, origin, data });
    },
  };
  window.top = window;
  vm.runInNewContext(content, {
    window, location, crypto, browser: { runtime, extension: { inIncognitoContext: privateWindow } },
  });
  return (message = { type: "ufb:pending" }, id = "ufb") => {
    let result;
    receive?.(message, { id }, value => { result = value; });
    return result;
  };
}

test("manifest restricts injection to the docs path and development port", () => {
  const manifest = JSON.parse(readFileSync(new URL("../../extension/manifest.json", import.meta.url)));
  assert.deepEqual(manifest.content_scripts.map(script => script.include_globs), [[
    "https://www.brandonbloom.name/universal-feedback/*",
    "https://ufb.brandonbloom.name/*",
    "http://localhost:8787/*",
    "http://127.0.0.1:8787/*",
  ]]);
});

test("only approved docs pages respond", async () => {
  for (const [url, incognito] of [
    ["https://www.brandonbloom.name/other/"],
    ["http://ufb.brandonbloom.name/"],
    ["http://localhost:9000/"],
    ["http://127.0.0.1:57704/"],
    ["http://127.0.0.1:8787/", true],
  ]) {
    setup(url, incognito);
    assert.equal(await extensionAvailable(), false);
  }
});

test("the documentation answers at both of its addresses", async () => {
  for (const url of ["https://www.brandonbloom.name/universal-feedback/", "https://ufb.brandonbloom.name/start.html"]) {
    setup(url);
    assert.equal(await extensionAvailable(), true);
  }
});

test("one request, one popup reply, reviewed PNG only", async () => {
  const popup = setup("https://www.brandonbloom.name/universal-feedback/");
  assert.equal(await extensionAvailable(), true);
  assert.equal(popup(), undefined);
  const file = requestScreenshot();
  const token = popup();
  assert.ok(token);
  await assert.rejects(requestScreenshot());
  const png = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=";
  const share = { type: "ufb:share", token, png };
  assert.equal(popup(share, "other"), undefined);
  assert.equal(popup({ ...share, token: "stale" }), undefined);
  assert.equal(popup(share), true);
  assert.equal(popup(share), undefined);
  const image = await file;
  assert.equal(image.type, "image/png");
  assert.equal(image.name, "screenshot.png");
  assert.deepEqual(Buffer.from(await image.arrayBuffer()), Buffer.from(png.split(",")[1], "base64"));
});

test("navigation blocks delivery and cancellation releases the request", async () => {
  const popup = setup("http://localhost:8787/");
  const first = requestScreenshot();
  const cancel = { type: "ufb:share", token: popup(), png: false };
  location.pathname = "/other";
  assert.equal(popup(cancel), undefined);
  location.pathname = "/";
  assert.equal(popup(cancel), true);
  await assert.rejects(first);
  const second = requestScreenshot();
  assert.equal(popup(cancel), undefined);
  popup({ ...cancel, token: popup(), png: "data:text/plain,not-a-png" });
  await assert.rejects(second, /Invalid screenshot/);
});
