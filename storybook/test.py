"""Exercise the static stories in a disposable browser with no external requests."""

import argparse
import json
import os
import re
from pathlib import Path
from urllib.parse import urlparse

from playwright.sync_api import expect, sync_playwright


parser = argparse.ArgumentParser()
parser.add_argument("--record", action="store_true")
parser.add_argument("--only", choices=["popup", "composer", "studio"])
options = parser.parse_args()
record = options.record
snapshots = Path(__file__).with_name("Snapshots")
if record:
    snapshots.mkdir(exist_ok=True)


def serve(route):
    url = urlparse(route.request.url)
    path = (root / url.path.lstrip("/")).resolve()
    if url.netloc != "preview.example" or not path.is_relative_to(root) or not path.is_file():
        route.abort()
    else:
        route.fulfill(path=path)


root = Path(__file__).with_name("storybook-static")
entries = json.loads((root / "index.json").read_text())["entries"]
screens = {
    f"feedback--{name}{suffix}"
    for name in ("composer", "studio", "popup", "capture")
    for suffix in ("", "-dark")
}
assert screens.issubset(entries)
with sync_playwright() as p:
    origin = "https://preview.example"
    browser = p.chromium.launch(executable_path=os.getenv("CHROMIUM"))
    page = browser.new_page(viewport={"width": 1180, "height": 1200}, locale="en-US", timezone_id="UTC")
    page.set_default_timeout(5000)
    errors = []
    page.on("pageerror", lambda exc: errors.append(str(exc)))
    page.route("**/*", serve)
    for story in entries:
        group = "composer" if "composer" in story else "studio" if "studio" in story else "popup"
        if options.only and options.only != group:
            continue
        page.set_viewport_size({"width": 1000, "height": 960} if group == "studio" else {"width": 1180, "height": 1200})
        page.goto(f"{origin}/iframe.html?viewMode=story&id={story}")
        frame = page.frame_locator("iframe[title]")
        expect(frame.locator("textarea").first).to_have_value("Changing the sort order clears my search.")
        dark = story.endswith("-dark")
        if group == "composer":
            expect(frame.locator("dialog").first).to_have_css(
                "background-color", "rgb(33, 49, 69)" if dark else "rgb(255, 255, 255)")
        elif group == "studio":
            expect(frame.locator("html")).to_have_css(
                "background-color", "rgb(22, 35, 53)" if dark else "rgb(243, 241, 235)")
            expect(frame.locator(".continuation")).to_have_value("I expected my three matches in a new order.")
        if record and story in screens:
            if "capture" in story:
                expect(frame.locator("#include-image")).to_have_attribute("aria-pressed", "true")
            elif "popup" in story:
                expect(frame.locator("#snippet")).to_have_text("Sort by title")
            selector = "dialog[open]" if "composer" in story else "body"
            frame.locator(selector).screenshot(
                path=snapshots / (story.removeprefix("feedback--") + ".png"),
                animations="disabled", caret="hide",
            )
        if "studio" in story:
            expect(frame.locator("#remember")).to_be_disabled()
            frame.get_by_role("button", name="More actions").click()
            expect(frame.locator("#save-draft")).to_be_disabled()
            expect(frame.get_by_role("button", name="Save bundle")).to_be_enabled()
            page.keyboard.press("Escape")
            if "details" in story:
                expect(frame.locator("#target")).to_contain_text("Reading list · Private")
                expect(frame.locator("#form summary")).to_contain_text("web, Chrom")
            frame.locator("#send").click()
            if "details" in story:
                frame.get_by_role("button", name="Send anyway").click()
            expect(frame.locator("#status")).to_have_text(re.compile(r"Feedback #\d+ sent"), use_inner_text=True)
            frame.locator("#open").click()
            frame.locator("#history button").click()
            expect(frame.locator("#content")).to_contain_text("Changing the sort order")
            frame.locator("#back").click()
            expect(frame.locator("#heading")).to_have_text("Recent feedback")
            frame.get_by_role("button", name="Back to draft").click()
            expect(frame.locator("#message")).to_be_focused()
        elif "composer" in story:
            if "suggestion" in story:
                expect(frame.locator("#generated")).to_be_visible()
                frame.locator("#subject").fill("Sorting clears the search field")
                expect(frame.locator("#generated")).to_be_hidden()
            frame.get_by_role("button", name="Leave out Selected text").click()
            frame.locator("button.send").first.click()
            expect(frame.locator("output")).to_have_text("Feedback sent")
            expect(frame.locator("#details")).to_have_text(re.compile(r"#\d+"))
        else:
            if "capture" not in story:
                expect(frame.locator("#include-image")).to_have_attribute("aria-pressed", "true")
                expect(frame.locator("#instructions")).to_contain_text("Selected by default")
                frame.locator("#exclude-all").click()
                expect(frame.locator("#exclude-image")).to_have_attribute("aria-pressed", "true")
                frame.locator("#include-all").click()
                expect(frame.locator("#include-text")).to_have_attribute("aria-pressed", "true")
                frame.locator("#exclude-text").click()
                expect(frame.locator("#exclude-text")).to_have_attribute("aria-pressed", "true")
            expect(frame.locator("canvas")).to_be_visible()
            expected = "rgb(22, 35, 53)" if story.endswith("-dark") else "rgb(243, 241, 235)"
            expect(frame.locator("body")).to_have_css("background-color", expected)
            frame.locator("#open").click()
            frame.get_by_role("button", name="Back to draft").click()
            expect(frame.locator("textarea")).to_be_focused()
            expect(frame.locator("canvas")).to_be_visible()
        assert not errors, errors
        print(story, "OK")
    browser.close()
