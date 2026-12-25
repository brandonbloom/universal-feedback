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


def check_contrast(elements, scheme):
    pairs = elements.evaluate_all("""els => {
      const pairs = new Map();
      for (const el of els) {
        let bg = el;
        while (getComputedStyle(bg).backgroundColor === "rgba(0, 0, 0, 0)") bg = bg.parentElement;
        const pair = [getComputedStyle(el).color, getComputedStyle(bg).backgroundColor];
        pairs.set(String(pair), pair);
      }
      return [...pairs.values()];
    }""")
    for fg, bg in pairs:
        low, high = sorted([luminance(fg), luminance(bg)])
        assert (high + 0.05) / (low + 0.05) >= 4.5, (scheme, fg, bg)
    return pairs


def check_theme(page, scheme):
    page.emulate_media(color_scheme=scheme)
    suffix = "-paper.svg" if scheme == "dark" else ".svg"
    for width, mark in ((390, "icon"), (1200, "ufb")):
        page.set_viewport_size({"width": width, "height": 800})
        page.goto(origin + base + "index.html")
        for selector, name in ((".brand img", mark), (".hero img", "gus")):
            source = page.locator(selector).evaluate("async img => { await img.decode(); return img.currentSrc }")
            assert source == origin + base + "brand/" + name + suffix, source
    page.goto(origin + base + "web.html")
    brightness = luminance(page.locator("body").evaluate("el => getComputedStyle(el).backgroundColor"))
    assert (brightness < 0.1) == (scheme == "dark")
    page.locator(".docs-toggle").click()
    ui = page.locator("body, #site-feedback, #docs-menu a, .copy a, .codehilite span")
    assert len(check_contrast(ui, scheme)) >= 7
    for slug in ("macos", "ios", "web", "web-app", "extension"):
        page.goto(origin + base + slug + ".html")
        images = page.locator("picture img.screen")
        assert images.count(), slug
        for image in images.all():
            url = image.evaluate("async el => { await el.decode(); return el.currentSrc }")
            assert url.endswith("-dark.png") == (scheme == "dark"), url
    page.goto(origin + base + "handbook.html")
    assert page.locator(".brand img").evaluate(
        "async img => { await img.decode(); return img.currentSrc.startsWith('data:image/svg+xml;') }"
    )
    # Check the plain block style and every token color in the published examples.
    page.locator(".copy").first.evaluate("""article => {
      const plain = document.createElement("pre");
      plain.append(document.createElement("code"));
      plain.firstChild.textContent = "Plain text";
      article.append(plain);
    }""")
    code_pairs = check_contrast(page.locator("pre, pre code, pre span"), scheme)
    assert len(code_pairs) >= 6
    for _, bg in code_pairs:
        assert luminance(bg) < 0.1 if scheme == "dark" else luminance(bg) > 0.8
    assert page.locator("picture img.screen").evaluate_all("""async images => {
      await Promise.all(images.map(img => img.decode()));
      return images.length >= 8 && images.every(img => img.currentSrc.startsWith("data:image/png;"));
    }""")


def check_screenshots(page):
    page.goto(origin + base + "extension.html")
    trigger = page.get_by_role("button", name="Enlarge screenshot").last
    viewer = page.get_by_role("dialog", name="Screenshot")
    page.set_viewport_size({"width": 390, "height": 700})
    trigger.tap()
    image = viewer.locator("img")
    expect(image).to_be_visible()
    assert image.bounding_box()["width"] <= 390
    assert image.bounding_box()["height"] <= 700
    for scheme in ("light", "dark"):
        page.emulate_media(color_scheme=scheme)
        suffix = "-dark.png" if scheme == "dark" else ".png"
        expect(image).to_have_js_property("currentSrc", origin + base + "screens/capture" + suffix)
    expect(viewer).to_have_text("")
    page.set_viewport_size({"width": 1200, "height": 1000})
    assert image.evaluate("img => img.width === img.naturalWidth && img.height === img.naturalHeight")
    page.set_viewport_size({"width": 700, "height": 390})
    assert image.bounding_box()["height"] <= 390
    assert image.evaluate("img => Math.abs(img.width - img.height * img.naturalWidth / img.naturalHeight) < 1")
    image.tap()
    expect(trigger).to_be_focused()
    trigger.press("Enter")
    expect(viewer.get_by_role("button", name="Close screenshot")).to_be_focused()
    page.keyboard.press("Space")
    expect(trigger).to_be_focused()
    trigger.press("Enter")
    page.keyboard.press("Escape")
    expect(trigger).to_be_focused()
    page.set_viewport_size({"width": 1200, "height": 800})
    page.goto(origin + base + "extension.html")
    page.get_by_role("button", name="Enlarge screenshot").first.click()
    expect(image).to_be_visible()
    assert image.evaluate("img => img.width === img.naturalWidth && img.height === img.naturalHeight")
    page.mouse.click(40, 350)
    expect(viewer).to_be_hidden()


def check_sections(page):
    page.set_viewport_size({"width": 1200, "height": 800})
    page.goto(origin + base + "macos.html")
    # The Apps group starts below the fold of the sidebar.
    expect(page.locator(".sidebar [aria-current]")).to_be_in_viewport()
    link = page.locator(".sidebar .contents a").nth(2)
    link.click()
    expect(link).to_have_class("here")
    expect(page.locator(page.evaluate("location.hash"))).to_be_in_viewport()
    page.locator(".around [rel=next]").click()
    page.wait_for_url(origin + base + "extension.html")
    page.set_viewport_size({"width": 390, "height": 700})
    folded = page.locator(".on-page")
    expect(folded.get_by_role("link").first).to_be_hidden()
    folded.locator("summary").tap()
    folded.get_by_role("link").nth(1).tap()
    expect(folded.get_by_role("link").first).to_be_hidden()
    page.goto(origin + base + "handbook.html")
    broken = page.evaluate("""[...document.querySelectorAll("a[href^='#']")]
      .map(a => a.getAttribute("href").slice(1)).filter(id => !document.getElementById(id))""")
    assert not broken, broken


def check_floating_feedback(page):
    page.goto(origin + base + "sink.html")
    button = page.get_by_role("button", name="Feedback", exact=True)
    for width in (1200, 390, 320):
        page.set_viewport_size({"width": width, "height": 700})
        page.evaluate("scrollTo(0, 600)")
        expect(button).to_have_css("position", "fixed")
        box = button.bounding_box()
        assert width - 32 < box["x"] + box["width"] <= width
        assert 668 < box["y"] + box["height"] <= 700
        before = page.evaluate("scrollY")
        button.tap()
        expect(page.locator("dialog[open] #close")).to_be_visible()
        page.locator("dialog[open] #close").click()
        expect(button).to_be_focused()
        assert page.evaluate("scrollY") == before
        page.evaluate("scrollTo(0, 0)")
        expect(button).to_have_css("position", "static")
        expect(button).to_be_in_viewport()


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
    expect(matches.first.locator("mark").first).to_contain_text("privacy", ignore_case=True)
    page.keyboard.press("Escape")
    expect(field).to_be_hidden()
    page.keyboard.press("Control+k")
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
    check_screenshots(page)
    check_sections(page)
    check_floating_feedback(page)
    page.goto(origin + base + "demo.html")
    page.get_by_label("New task").fill("Private task")
    page.get_by_role("button", name="Add", exact=True).click()
    expect(page.locator("#total")).to_have_text("3 remaining")
    assert page.locator("#sent").is_hidden() == static
    page.locator("#give").click()
    expect(page.get_by_label("Message", exact=True)).to_be_visible()
    if static:
        expect(page.locator("#send")).to_be_hidden()
    assert not errors, errors
    browser.close()
