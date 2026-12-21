"""Exercise the static stories in a disposable browser with no external requests."""

import argparse
import json
import os
from pathlib import Path
from urllib.parse import urlparse

from playwright.sync_api import expect, sync_playwright


parser = argparse.ArgumentParser()
parser.add_argument("--record", action="store_true")
record = parser.parse_args().record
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
assert len(entries) >= 8
with sync_playwright() as p:
    origin = "https://preview.example"
    browser = p.chromium.launch(executable_path=os.getenv("CHROMIUM"))
    page = browser.new_page(viewport={"width": 1180, "height": 1200}, locale="en-US", timezone_id="UTC")
    page.set_default_timeout(5000)
    errors = []
    page.on("pageerror", lambda exc: errors.append(str(exc)))
    page.route("**/*", serve)
    for story in entries:
        page.goto(f"{origin}/iframe.html?viewMode=story&id={story}")
        frame = page.frame_locator("iframe[title]")
        expect(frame.locator("textarea").first).to_have_value("Changing the sort order clears my search.")
        if record and story in {"feedback--composer", "feedback--studio", "feedback--popup", "feedback--popup-dark", "feedback--capture"}:
            if "capture" in story:
                expect(frame.locator("#capture")).to_have_text("Remove screenshot")
            elif "popup" in story:
                expect(frame.locator("#capture")).to_have_text("Add screenshot")
            selector = "dialog" if "composer" in story else "body"
            frame.locator(selector).screenshot(
                path=snapshots / (story.removeprefix("feedback--") + ".png"),
                animations="disabled", caret="hide",
            )
        if "studio" in story:
            expect(frame.locator("#remember")).to_be_disabled()
            frame.get_by_role("button", name="More actions").click()
            expect(frame.locator("#save-draft")).to_be_disabled()
            expect(frame.get_by_role("button", name="Download bundle")).to_be_enabled()
            page.keyboard.press("Escape")
            frame.locator("#send").click()
            expect(frame.locator("#status")).to_contain_text("Delivered")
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
                frame.locator("#title").fill("Sorting clears the search field")
                expect(frame.locator("#generated")).to_be_hidden()
            frame.locator("button.send").first.click()
            expect(frame.locator("output")).to_contain_text("received")
        else:
            if "capture" not in story:
                frame.locator("#capture").click()
            expect(frame.locator("canvas")).to_be_visible()
            expected = "rgb(25, 24, 33)" if story.endswith("-dark") else "rgb(253, 253, 252)"
            expect(frame.locator("body")).to_have_css("background-color", expected)
            frame.locator("#open").click()
            frame.get_by_role("button", name="Back to draft").click()
            expect(frame.locator("textarea")).to_be_focused()
            expect(frame.locator("canvas")).to_be_visible()
        assert not errors, errors
        print(story, "OK")
    browser.close()
