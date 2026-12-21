"""Exercise optional annotation tools in a disposable page with no external requests."""

import os
from pathlib import Path

from playwright.sync_api import expect, sync_playwright

web = Path(__file__).resolve().parents[1]
origin = "https://example.invalid/"
modules = []


def serve(route):
    name = route.request.url.removeprefix(origin)
    if name == "private-path?secret":
        route.fulfill(content_type="text/html", body="""
            <style>body {margin:0;height:100vh}button, input {display:block;height:80px;width:240px}</style>
            <button id="private-id" onclick="window.clicked=true">Private text</button>
            <input value="Private value">
            <div data-ufb-private><button>Private target</button></div>
        """)
    elif name in {"visual-feedback.js", "design-feedback.js", "annotations.js", "routes.js"}:
        modules.append(name)
        route.fulfill(path=web / name, content_type="text/javascript")
    else:
        route.abort()


with sync_playwright() as playwright:
    browser = playwright.chromium.launch(executable_path=os.getenv("CHROMIUM"))
    page = browser.new_page(viewport={"width": 900, "height": 700})
    page.set_default_timeout(4000)
    page.route("**/*", serve)
    errors = []
    page.on("pageerror", lambda error: errors.append(str(error)))
    page.goto(origin + "private-path?secret")
    overlay = page.locator("ufb-visual-feedback")

    def start(design=False):
        page.evaluate("""async design => {
          const {editAnnotations} = await import("./visual-feedback.js");
          window.result = editAnnotations(window.previous, {design});
        }""", design)
        expect(overlay.locator("#surface")).to_be_focused()

    def finish():
        overlay.locator("#done").click()
        expect(overlay).to_have_count(0)
        return page.evaluate("async () => window.previous = await window.result")

    start()
    assert "design-feedback.js" not in modules
    for y in (110, 200):
        page.mouse.click(80, y)
        expect(overlay.locator("#error")).to_contain_text("private")
    page.mouse.click(80, 40)
    expect(overlay.locator("#note")).to_be_focused()
    overlay.locator("#note").fill("Make this clearer")
    overlay.locator("#save").click()
    page.mouse.move(430, 300)
    page.mouse.down()
    page.mouse.move(300, 250)
    page.mouse.up()
    overlay.locator("#note").fill("Align these")
    overlay.locator("#save").click()
    expect(overlay.locator(".pin")).to_have_count(2)
    entries = finish()
    assert entries[1]["page"]["viewport"] == {"width": 900, "height": 700, "x": 365, "y": 275}
    assert "130 × 50 px at (300, 250)" in entries[1]["comment"]
    assert page.evaluate("selector => document.querySelector(selector).id", entries[0]["page"]["selector"]) == "private-id"
    assert "private" not in str(entries).lower()
    assert not page.evaluate("window.clicked")
    start(True)
    overlay.locator(".pin").first.click()
    overlay.locator("#note").fill("Edited")
    overlay.locator("#replacement").fill("<b>Next</b>")
    overlay.locator("#padding").fill("8")
    overlay.locator("#color").evaluate("""el => {
        el.value = '#183761';
        el.dispatchEvent(new Event('input', {bubbles: true}));
    }""")
    expect(overlay.locator(".sample")).to_have_text("<b>Next</b>")
    expect(overlay.locator(".sample b")).to_have_count(0)
    expect(page.locator("#private-id")).to_have_text("Private text")
    overlay.locator("#save").click()
    overlay.locator("#list button").last.click()
    overlay.locator("#remove").click()
    entries = finish()
    assert len(entries) == 1
    assert entries[0]["comment"] == "Edited\nSuggested text: <b>Next</b>\nText color: #183761\nPadding: 8px"
    raw = page.evaluate("""async () => {
      const {annotationFile} = await import("./annotations.js");
      return annotationFile(previous.map(({comment, page}) => ({comment, page})), [], []).text();
    }""")
    assert "private" not in raw.lower() and '"local"' not in raw
    page.set_viewport_size({"width": 320, "height": 690})
    start(True)
    page.keyboard.press("ArrowRight")
    page.keyboard.press("Enter")
    expect(overlay.locator("#note")).to_be_focused()
    assert overlay.locator("aside").evaluate("el => el.scrollWidth <= el.clientWidth")
    page.keyboard.press("Escape")
    overlay.locator("#list button").first.click()
    expect(overlay.locator("#replacement")).to_have_value("<b>Next</b>")
    overlay.locator("#remove").click()
    page.keyboard.press("Escape")
    expect(overlay).to_have_count(0)
    assert page.evaluate("window.result") is None
    assert page.evaluate("window.previous.length") == 1
    page.evaluate("window.previous = []")
    start(True)
    page.mouse.click(80, 40)
    track = overlay.locator("#track")
    track.click()
    expect(overlay.locator("#replacement")).to_have_value("Private text")
    overlay.locator("#replacement").fill("Better text")
    expect(overlay.locator("#changes del")).to_have_text("Private")
    expect(overlay.locator("#changes ins")).to_have_text("Better")
    expect(page.locator("#private-id")).to_have_text("Private text")
    overlay.locator("#save").click()
    entries = finish()
    assert entries[0]["page"]["quote"] == "Private text"
    assert entries[0]["comment"] == "Suggested text: {~~Private text~>Better text~~}"

    start(True)
    overlay.locator(".pin").first.click()
    overlay.locator("#note").fill("Clarify")
    overlay.locator("#replacement").fill("<b>~></b>")
    expect(overlay.locator("#changes b")).to_have_count(0)
    overlay.locator("#save").click()
    entries = finish()
    assert entries[0]["comment"] == "Clarify\nOriginal text: Private text\nSuggested text: <b>~></b>"

    start(True)
    overlay.locator(".pin").first.click()
    overlay.locator("#reset-design").click()
    expect(overlay.locator("#changes")).to_be_hidden()
    overlay.locator("#save").click()
    entries = finish()
    assert entries[0]["comment"] == "Clarify"
    assert "Private text" not in str(entries) and "quote" not in entries[0]["page"]

    start(True)
    page.mouse.click(80, 40)
    page.locator("#private-id").evaluate("el => el.setAttribute('data-ufb-private', '')")
    track.click()
    expect(overlay.locator("#replacement")).to_have_value("")
    expect(overlay.locator("#copy-status")).to_contain_text("visible")
    page.keyboard.press("Escape")
    page.keyboard.press("Escape")
    assert not errors, errors
    browser.close()
