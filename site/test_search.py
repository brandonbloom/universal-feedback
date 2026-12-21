"""Exercise search, themes and screenshots at the Pages path and local root."""

import os
from pathlib import Path
from urllib.parse import urlparse

from playwright.sync_api import expect, sync_playwright

dist = Path("dist").resolve()
origin = "https://example.invalid"
static = "<body data-static>" in (dist / "start.html").read_text()
base = "/universal-feedback/" if static else "/"
requests = []


def serve(route):
    url = urlparse(route.request.url)
    requests.append(route.request.url)
    if not url.path.startswith(base) or url.netloc != "example.invalid":
        route.abort()
        return
    file = (dist / url.path.removeprefix(base)).resolve()
    if not file.is_relative_to(dist) or not file.is_file():
        route.abort()
        return
    headers = {} if static else {"Content-Security-Policy": "default-src 'self'; img-src 'self' blob: data:; style-src 'self' 'unsafe-inline'"}
    route.fulfill(path=file, headers=headers)


def luminance(rgb):
    channels = [int(x) / 255 for x in rgb.removeprefix("rgb(").removesuffix(")").split(", ")]
    linear = [x / 12.92 if x <= 0.04045 else ((x + 0.055) / 1.055) ** 2.4 for x in channels]
    return sum(c * weight for c, weight in zip(linear, [0.2126, 0.7152, 0.0722]))


def check_theme(page, scheme):
    page.emulate_media(color_scheme=scheme)
    page.goto(origin + base + "web.html")
    brightness = luminance(page.locator("body").evaluate("el => getComputedStyle(el).backgroundColor"))
    assert (brightness < 0.1) == (scheme == "dark")
    page.locator(".docs-toggle").click()
    pairs = page.locator("body, #site-feedback, #docs-menu a, .copy a, .codehilite span").evaluate_all("""els => {
      const pairs = new Map();
      for (const el of els) {
        let bg = el;
        while (getComputedStyle(bg).backgroundColor === "rgba(0, 0, 0, 0)") bg = bg.parentElement;
        const pair = [getComputedStyle(el).color, getComputedStyle(bg).backgroundColor];
        pairs.set(String(pair), pair);
      }
      return [...pairs.values()];
    }""")
    assert len(pairs) >= 7  # body, links, navigation, button and syntax tokens
    for fg, bg in pairs:
        low, high = sorted([luminance(fg), luminance(bg)])
        assert (high + 0.05) / (low + 0.05) >= 4.5, (scheme, fg, bg)
    for slug in ("macos", "ios", "web", "web-app", "extension", "safari"):
        page.goto(origin + base + slug + ".html")
        images = page.locator("picture img.screen")
        assert images.count(), slug
        for image in images.all():
            url = image.evaluate("async el => { await el.decode(); return el.currentSrc }")
            assert url.endswith("-dark.png") == (scheme == "dark"), url
    page.goto(origin + base + "handbook.html")
    assert page.locator("picture img.screen").evaluate_all("""async images => {
      await Promise.all(images.map(img => img.decode()));
      return images.length >= 9 && images.every(img => img.currentSrc.startsWith("data:image/png;"));
    }""")


with sync_playwright() as p:
    browser = p.chromium.launch(executable_path=os.getenv("CHROMIUM"))
    page = browser.new_page(has_touch=True)
    page.set_default_timeout(4200)
    page.route("**/*", serve)
    errors = []
    page.on("pageerror", lambda error: errors.append(str(error)))
    page.goto(origin + base + "start.html")
    trigger = page.get_by_role("button", name="Search docs")
    trigger.wait_for()
    for width in (1280, 941, 831, 721, 621, 481, 431, 416, 390, 371, 320):
        page.set_viewport_size({"width": width, "height": 760})
        assert page.locator("header").bounding_box()["height"] < 80, width
        assert page.evaluate("document.documentElement.scrollWidth <= innerWidth"), width
    assert not any("/pagefind/" in url for url in requests)
    trigger.tap()
    field = page.get_by_role("searchbox", name="Search documentation")
    expect(field).to_be_focused()
    field.fill("zxycantbefound")
    expect(page.locator("#search-status")).to_contain_text("No matches")
    field.fill("annotations")
    matches = page.locator("#search-results a")
    expect(matches.first).to_be_visible()
    assert all(link.startswith(origin + base) for link in matches.evaluate_all("els => els.map(e => e.href)"))
    matches.filter(has_text="Annotations").first.tap()
    page.wait_for_url(origin + base + "annotations.html")
    page.set_viewport_size({"width": 1200, "height": 800})
    page.keyboard.press("Control+k")
    expect(field).to_have_value("")
    field.fill("privacy")
    expect(matches.first).to_be_visible()
    page.keyboard.press("ArrowDown")
    expect(matches.first).to_be_focused()
    page.keyboard.press("Escape")
    expect(field).to_be_hidden()
    assert all(url.startswith(origin + base) and "zxycantbefound" not in url for url in requests)
    assert any("/pagefind/" in url for url in requests) == static
    for scheme in ("light", "dark"):
        check_theme(page, scheme)
    assert not errors, errors
    browser.close()
