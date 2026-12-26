"""Offline popup tests. Pass --installed for a real Chromium toolbar capture."""

import json
import os
import shutil
import struct
import sys
import tempfile
import zipfile
from email import policy
from email.parser import BytesParser
from pathlib import Path
from urllib.parse import unquote, urlparse

import yaml
from playwright.sync_api import expect, sync_playwright

root = Path("extension-build").resolve()
manifest = json.loads((root / "manifest.json").read_text())
assert manifest["permissions"] == ["activeTab", "scripting"] and "host_permissions" not in manifest
for size in (16, 32, 48, 64, 96, 128, 256, 512):
    icon = (root / manifest["icons"][str(size)]).read_bytes()
    assert icon.startswith(b"\x89PNG\r\n\x1a\n")
    assert struct.unpack_from(">II", icon, 16) == (size, size)
origin = "https://popup.test"
assets = {"/" + str(f.relative_to(root)): f for f in root.rglob("*") if f.is_file()}


def asset(route):
    url = urlparse(route.request.url)
    if url.hostname == "popup.test" and url.path in assets:
        route.fulfill(path=assets[url.path])
    else:
        route.abort()


def installed(p, tmp, executable):
    # A browser-level DevTools action grants activeTab just like the toolbar.
    context = p.chromium.launch_persistent_context(
        tmp,
        channel="chromium" if not executable else None,
        executable_path=executable,
        ignore_default_args=["--disable-extensions"],
        args=["--enable-unsafe-extension-debugging", f"--load-extension={root}"],
    )
    page = context.pages[0]
    page.set_default_timeout(10000)
    page.goto("chrome://extensions")
    extension_id = page.locator("extensions-item").get_attribute("id")
    page.route("**/*", lambda route: route.fulfill(
        content_type="text/html", body='<body style="background:#ff0044">Sample</body>'
    ))
    page.goto("https://example.test/synthetic")
    page.screenshot()  # Wait for a rendered frame.
    browser = context.browser.new_browser_cdp_session()
    tabs = browser.send("Target.getTargets", {"filter": [{"type": "tab"}]})
    tab, = tabs["targetInfos"]
    browser.send("Extensions.triggerAction", {"targetId": tab["targetId"], "id": extension_id})
    url = f"chrome-extension://{extension_id}/popup.html"
    for _ in range(100):
        targets = browser.send("Target.getTargets")["targetInfos"]
        popup = next((t for t in targets if t["url"] == url), None)
        if popup:
            break
        page.wait_for_timeout(50)
    assert popup, "Toolbar popup did not open"
    # Playwright doesn't expose the toolbar popup as a regular Page.
    session = browser.send("Target.attachToTarget", {"targetId": popup["targetId"]})
    replies = []
    browser.on("Target.receivedMessageFromTarget", lambda e: replies.append(json.loads(e["message"])))
    expression = """(async () => {
      if (document.readyState !== 'complete')
        await new Promise(resolve => window.addEventListener('load', resolve));
      const root = () => [...document.querySelectorAll('div')].find(el => el.shadowRoot)?.shadowRoot;
      let image;
      for (let i = 0; i < 80 && !(image = root()?.querySelector('.suggestion img')); ++i)
        await new Promise(resolve => setTimeout(resolve, 25));
      if (!image) throw Error("Missing suggestion");
      await image.decode();
      const canvas = document.createElement('canvas');
      canvas.width = image.naturalWidth;
      canvas.height = image.naturalHeight;
      canvas.getContext('2d').drawImage(image, 0, 0);
      return Array.from(canvas.getContext('2d').getImageData(100,100,1,1).data);
    })()"""
    browser.send("Target.sendMessageToTarget", {
        "sessionId": session["sessionId"],
        "message": json.dumps({
            "id": 1, "method": "Runtime.evaluate",
            "params": {"expression": expression, "returnByValue": True, "awaitPromise": True},
        }),
    })
    for _ in range(100):
        if any(r.get("id") == 1 for r in replies):
            break
        page.wait_for_timeout(50)
    reply = next((r for r in replies if r.get("id") == 1), {})
    assert reply["result"]["result"]["value"] == [255, 0, 68, 255], reply
    context.close()
    print("Installed toolbar action and activeTab capture OK")


FAKE_BROWSER = """
  Object.defineProperty(window, "browser", {value: window.chrome ??= {}});
  Object.assign(chrome, {scripting: {
    executeScript: async ({target, func, args}) => {
      if (target.tabId !== 1 || target.frameIds.join() !== "0") throw Error();
      if (args) return [{result: await window.runInPage(func, args)}];
      return [{result: window.selected}];
    },
  }, tabs: {
    query: async () => [{id: 1, url: window.activePage}],
    create: async options => { window.opened = options.url; },
    sendMessage: async (id, message, {frameId}) => {
      if (id !== 1 || frameId !== 0 || !window.pageAsks) throw Error();
      if (message.type === "ufb:pending") return "request";
      window.shared = message;
      return true;
    },
    captureVisibleTab: async () => {
      window.captures = (window.captures ?? 0) + 1;
      if (window.denied) throw Error("Denied");
      const canvas = document.createElement("canvas");
      canvas.width = 1200;
      canvas.height = 600;
      const context = canvas.getContext("2d");
      context.fillStyle = "white";
      context.fillRect(0, 0, 1200, 600);
      context.fillStyle = "red";
      context.fillRect(400, 200, 400, 200);
      return canvas.toDataURL();
    },
  }});
  window.activePage ??= "https://site.test/private?q=secret";
  window.selected ??= "<i>Selected words</i>";
  window.close = () => { window.dismissed = true; };
  document.addEventListener("click", event => {
    if (event.target.protocol !== "mailto:") return;
    event.preventDefault();
    window.mailed = event.target.href;
  }, true);
"""
FORM = [{"label": "Where it happened", "fields": [
    {"name": "platform", "label": "Platform", "options": ["web", "ios"]},
    {"name": "browser", "label": "Browser", "when": {"platform": ["web"]}},
    {"name": "steps", "label": "Steps", "multiline": True},
]}]
CORS = {"Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "Content-Type"}
LOCAL = "http://127.0.0.1:57704"
DOCS = "https://ufb.brandonbloom.name/"


def unpack(path):
    """Return a saved report's details, message and files."""
    data, files = Path(path).read_bytes(), {}
    if data.startswith(b"PK"):
        with zipfile.ZipFile(path) as archive:
            assert archive.testzip() is None
            files = {name: archive.read(name) for name in archive.namelist()}
        data = files.pop("feedback.md")
    _, head, message = data.decode().split("---\n", 2)
    return yaml.load(head, Loader=yaml.BaseLoader), message, files


class Popup:
    """One popup over a synthetic site. Sites map an origin to its description."""

    def __init__(self, browser, sites, setup="", context=None, size=(540, 580)):
        self.sites, self.lookups, self.posts, self.answers = sites, [], [], []
        self.security = {}  # An origin and its security.txt.
        self.context = context or browser.new_context(viewport={"width": size[0], "height": size[1]})
        self.page = self.context.new_page()
        self.page.set_default_timeout(8000)
        self.errors = []
        self.page.on("pageerror", lambda error: self.errors.append(str(error)))
        self.page.route("**/*", self.serve)
        self.page.add_init_script(setup + FAKE_BROWSER)
        self.open()

    def open(self):
        self.page.goto(origin + "/" + manifest["action"]["default_popup"])
        self.message = self.page.get_by_label("Message", exact=True)
        expect(self.message).to_be_visible()
        expect(self.page.locator("#reason")).not_to_contain_text("Checking")

    def serve(self, route):
        request = route.request
        url = urlparse(request.url)
        site = self.sites.get(f"{url.scheme}://{url.netloc}")
        if url.hostname == "popup.test":
            return asset(route)
        if request.url.endswith("/.well-known/ufb.json"):
            assert request.method == "GET" and "cookie" not in request.headers and "referer" not in request.headers
            self.lookups.append(request.url)
            if site is None:
                return route.fulfill(status=404, headers=CORS)
            return route.fulfill(json=site, headers=CORS)
        if request.url.endswith("/.well-known/security.txt"):
            assert request.method == "GET" and "cookie" not in request.headers and "referer" not in request.headers
            self.lookups.append(request.url)
            text = self.security.get(f"{url.scheme}://{url.netloc}")
            return route.fulfill(status=200 if text else 404, headers=CORS, body=text or "")
        if site is None:
            return route.abort()
        if request.method == "OPTIONS":
            return route.fulfill(status=204, headers=CORS)
        assert "referer" not in request.headers and "cookie" not in request.headers
        assert b"q=secret" not in request.post_data_buffer
        self.posts.append((request.url, request.post_data_buffer))
        route.fulfill(headers=CORS, **(self.answers.pop(0) if self.answers else {"status": 204}))

    def button(self, name):
        return self.page.get_by_role("button", name=name, exact=True)

    def save(self):
        """Save a copy and read it back."""
        with self.page.expect_download() as event:
            if self.page.locator("#export").is_hidden():
                self.page.locator("#more").click()
            self.page.locator("#export").click()
        self.filename = event.value.suggested_filename
        return unpack(event.value.path())

    def find(self, address):
        self.page.locator("#to").fill(address)
        self.page.locator("#to").press("Enter")

    def done(self):
        assert not self.errors, self.errors
        self.context.close()


def drag(page, locator, start, end):
    box = locator.bounding_box()
    page.mouse.move(box["x"] + box["width"] * start[0], box["y"] + box["height"] * start[1])
    page.mouse.down()
    page.mouse.move(box["x"] + box["width"] * end[0], box["y"] + box["height"] * end[1])
    page.mouse.up()


RED = """async image => {
  await image.decode();
  const canvas = document.createElement("canvas");
  canvas.width = image.naturalWidth;
  canvas.height = image.naturalHeight;
  const context = canvas.getContext("2d");
  context.drawImage(image, 0, 0);
  const pixels = context.getImageData(0, 0, canvas.width, canvas.height).data;
  let red = 0;
  for (let i = 0; i < pixels.length; i += 4) red += pixels[i] !== pixels[i + 1];
  return [canvas.width, canvas.height, red];
}"""


def writing(browser):
    site = {"name": "<b>Reader</b>", "visibility": "private", "privacy": "/privacy", "form": FORM,
            "send": {"url": "/feedback"}}
    popup = Popup(browser, {"https://site.test": site})
    page = popup.page
    expect(popup.message).to_be_focused()
    assert popup.lookups == ["https://site.test/.well-known/ufb.json"]
    where = page.locator("#where")
    expect(where).to_contain_text("<b>Reader</b>")
    expect(where.locator(".about-button")).to_have_accessible_name("Private. About this destination")
    expect(where).to_contain_text("https://site.test/feedback")
    assert where.locator("b").count() == 0
    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")

    # Suggestions stay out until included, and Send doesn't ask about them.
    expect(page.locator(".suggestion")).to_have_count(2)
    expect(page.locator(".suggestion .quote")).to_have_text("<i>Selected words</i>")
    assert page.locator(".suggestion i").count() == 0
    popup.message.fill("The page went blank")
    page.locator("#send").click()
    expect(page.get_by_role("heading", name="Feedback #1 sent")).to_be_visible()
    (url, body), = popup.posts
    assert url == "https://site.test/feedback" and b"The page went blank" in body
    assert b"screenshot.png" not in body and b"selection.txt" not in body
    assert b"\nplatform: \"web\"\n" in body and b"\nbrowser: " in body, body
    page.keyboard.press("Escape")
    page.wait_for_function("window.dismissed")

    # Pictures sit between paragraphs. Private parts can be covered.
    popup.open()
    popup.message.fill("Before")
    popup.button("Include Screenshot of this tab").click()
    page.get_by_label("Message after screenshot.png").fill("After")
    picture = page.locator(".placed img")
    assert picture.evaluate(RED) == [1200, 600, 80000]
    page.locator(".attachment .handle").click()
    popup.button("Cover details").click()
    editor = page.get_by_role("dialog", name="Cover details in screenshot.png")
    drag(page, editor.locator(".stage"), (.2, .2), (.8, .8))
    popup.button("Done").click()
    expect(page.locator(".attachment .handle")).to_be_focused()
    assert picture.evaluate(RED) == [1200, 600, 0]
    # Taking it out and back never brings the uncovered picture back.
    page.locator(".attachment .handle").click()
    popup.button("Remove screenshot.png").click()
    page.locator("#shoot").click()
    assert picture.evaluate(RED) == [1200, 600, 0]
    assert page.evaluate("captures") == 1
    # The same with a keyboard.
    page.locator(".attachment .handle").click()
    popup.button("Cover details").click()
    popup.button("Add a box").click()
    page.keyboard.press("ArrowRight")
    page.keyboard.press("Delete")
    expect(popup.button("Done")).to_be_disabled()
    page.keyboard.press("Escape")

    popup.button("Add Steps").click()
    page.get_by_label("Steps", exact=True).fill("Opened a book")
    fields, text, files = popup.save()
    assert text.startswith("Before") and "![screenshot.png](<attachments/screenshot.png>)" in text
    assert popup.filename == fields["id"] + ".ufb" and fields["steps"] == "Opened a book"
    assert "via" not in fields and set(files) == {"attachments/screenshot.png"}
    popup.button("Leave out Selected text").click()

    # Mentioning a screenshot offers the one at hand.
    popup.open()
    checks = page.get_by_role("dialog", name="Send to site.test?")
    popup.message.fill("See the screenshot")
    page.locator("#send").click()
    expect(checks).to_contain_text("You mention a screenshot, but no image is attached.")
    expect(checks.get_by_role("button", name="Add screenshot")).to_have_count(0)
    popup.button("Include Screenshot of this tab").last.click()
    checks.get_by_role("button", name="Send", exact=True).click()
    expect(page.get_by_role("heading", name="sent")).to_be_visible()
    assert b"screenshot.png" in popup.posts[-1][1]
    popup.done()


def delivery(browser):
    sites = {"https://site.test": {"form": FORM, "send": {"url": "/feedback", "maxBytes": 3000}},
             "https://other.test": {"name": "Other", "visibility": "public", "send": {"url": "/in"},
                                    "form": [{"fields": [{"name": "version", "label": "Version"}]}]},
             "https://text.test": {"send": {"url": "/feedback", "accepts": ["text/markdown"]}, "form": FORM}}
    popup = Popup(browser, sites)
    page = popup.page
    send, status = page.locator("#send"), page.locator("dialog.composer output")
    expect(page.locator("#where")).to_contain_text("hasn’t said who can read reports")

    # A retry keeps the report's ID. Editing starts a new one.
    popup.message.fill("First")
    popup.answers += [{"status": 503}, {"status": 503, "json": {"detail": "Back at noon."}}]
    send.click()
    # A place that doesn't say who reads there asks until it is trusted.
    ask = page.get_by_role("dialog", name="Send to site.test?")
    expect(ask).to_contain_text("doesn’t say who can read what you send")
    ask.get_by_label("Trust site.test from now on").check()
    ask.get_by_role("button", name="Send", exact=True).click()
    expect(status).to_have_attribute("title", "Status 503")
    with page.expect_response("https://site.test/feedback"):
        popup.button("Retry").click()
    expect(popup.button("Edit as new draft")).to_be_visible()
    expect(popup.button("Retry")).to_be_enabled()
    expect(status).to_have_text("Back at noon.")
    assert len(popup.posts) == 2 and popup.posts[0] == popup.posts[1]
    expect(page.locator("#to")).to_be_disabled()
    popup.button("Edit as new draft").click()
    popup.message.fill("x" * 4000)
    send.click()
    expect(status).to_contain_text("larger than the site accepts")
    assert len(popup.posts) == 2
    popup.button("Edit as new draft").click()

    # The reporter can send elsewhere. Their answers come along.
    popup.message.fill("Second")
    popup.button("Add Steps").click()
    page.get_by_label("Steps", exact=True).fill("Opened a book")
    for address, problem in (("missing.test", "doesn’t say where to send"), ("sam@example", "Enter an email address"),
                             ("127.0.0.1:57704", "public website"), ("printer.local", "public website")):
        popup.find(address)
        expect(page.locator("#destination-error")).to_contain_text(problem)
        # Nothing can go to the last destination while the field names another.
        expect(send).to_be_hidden()
    assert not any("127.0.0.1" in url or "printer" in url for url in popup.lookups)
    popup.find("other.test")
    expect(popup.message).to_be_focused()
    expect(page.locator("#where")).to_contain_text("Other · Public")
    expect(page.get_by_label("Version")).to_be_visible()
    expect(page.get_by_label("From your draft").get_by_label("Steps", exact=True)).to_have_value("Opened a book")
    expect(page.locator(".about-button")).to_have_accessible_name("Public. About this destination")
    popup.answers.append({"json": {"ref": "example-42", "page": "javascript:alert(1)"}})
    send.click()
    page.get_by_role("dialog", name="Send to other.test?").get_by_role("button", name="Send", exact=True).click()
    page.locator("#details").click()
    expect(page.locator("#reference")).to_contain_text("example-42")
    assert popup.posts[-1][0] == "https://other.test/in" and b"Opened a book" in popup.posts[-1][1]
    assert page.locator("#reference a").count() == 0

    # A site that takes only text can have answers, but not files.
    popup.open()
    popup.find("text.test")
    icon = page.locator(".destination-icon")
    expect(icon).to_have_accessible_name("Website")
    expect(page.locator("#form")).to_be_visible()
    popup.message.fill("Words")
    expect(send).to_be_enabled()
    popup.button("Include Selected text").click()
    expect(page.locator("#reason")).to_contain_text("takes text only")
    expect(send).to_be_hidden()
    assert popup.save()[2] == {"attachments/selection.txt": b"<i>Selected words</i>"}
    popup.button("Remove selection.txt").click()
    expect(send).to_be_enabled()
    page.locator("#to").fill("")
    expect(page.locator(".destination-error")).to_be_hidden()
    expect(icon).to_be_hidden()
    # With nowhere chosen, Send waits. Saving takes over only where a place can't take the draft.
    expect(send).to_be_disabled()
    expect(page.locator("#export")).to_be_hidden()

    # A repository address opens an issue without probing GitHub or losing the draft.
    before = popup.lookups[:]
    popup.message.fill("Keep this")
    for address in ("ufb+github://github.com/owner/repo?query", "ufb+other://github.com/owner/repo"):
        popup.find(address)
        expect(page.locator("#destination-error")).to_contain_text("Check the destination address")
        expect(send).to_be_hidden()
    popup.find("ufb+github://github.com/owner/repo")
    expect(page.locator("#to")).to_have_value("owner/repo")
    expect(icon).to_have_accessible_name("GitHub Issues")
    expect(page.locator(".destination-error")).to_be_hidden()
    expect(send).to_have_text("Open issue")
    expect(send).to_be_enabled()
    expect(page.locator("#reason")).to_be_hidden()
    expect(popup.message).to_have_value("Keep this")
    assert popup.lookups == before

    # A site that only asks who is writing gets reports without a sign-in. One that has to know doesn't.
    asking = Popup(browser, {
        "https://site.test": {"visibility": "private", "send": {"url": "/in"}, "identity": {"why": "Hear when it is <b>fixed</b>."}},
        "https://members.test": {"send": {"url": "/in"}, "identity": {"required": True}}})
    asking.message.fill("Sample")
    expect(asking.page.locator("#to")).to_be_visible()
    expect(asking.page.locator("#from")).to_be_hidden()
    asking.button("Add more").click()
    asking.page.locator("#say-from").click()
    expect(asking.page.locator("#from")).not_to_contain_text("Hear when")
    asking.page.get_by_role("combobox", name="From").select_option("A name…")
    asking.page.get_by_label("Name", exact=True).fill("Sam")
    assert asking.save()[0]["from"] == "Sam"
    asking.find("members.test")
    expect(asking.page.locator("#destination-error")).to_contain_text("needs to know who is writing")
    expect(asking.page.locator("#send")).to_be_hidden()
    assert not asking.posts
    asking.done()

    popup.done()

    # A page that changed under the popup never gets the report.
    late = Popup(browser, {"https://site.test": {"visibility": "private", "send": {"url": "/in"}}})
    late.message.fill("Late")
    late.page.evaluate("activePage = 'https://site.test/elsewhere'")
    late.button("Send").click()
    expect(late.page.locator("dialog.composer output")).to_contain_text("The page changed")
    assert not late.posts
    late.done()

    issue = Popup(browser, {})
    issue.message.fill("Issue example")
    issue.find("owner/repo")
    issue.context.route("https://github.com/**", lambda route: route.fulfill(body="GitHub"))
    issue.button("Open issue").click()
    with issue.page.expect_popup() as opened:
        issue.page.get_by_role("dialog", name="Open an issue on owner/repo?").get_by_role("button", name="Open issue").click()
    assert opened.value.url.startswith("https://github.com/owner/repo/issues/new?title=Issue+example&body=Issue+example")
    expect(issue.page.locator("dialog.composer output")).to_contain_text("Submit the issue on GitHub")
    history = issue.page.evaluate("JSON.parse(localStorage['ufb.exports'])")
    assert [entry["recipient"] for entry in history] == ["owner/repo"]
    issue.done()

    mail = Popup(browser, {"https://site.test": {"email": "feedback@example.org"}})
    expect(mail.page.locator("#to")).to_have_value("feedback@example.org")
    mail.message.fill("Email example")
    mail.button("Open email").click()
    expect(mail.page.locator("dialog.composer output")).to_contain_text("Opening your mail app")
    # The person still has to send it, so the draft stays.
    expect(mail.message).to_have_value("Email example")
    expect(mail.message).to_be_enabled()
    address, query = mail.page.evaluate("mailed").split("?")
    assert address == "mailto:feedback@example.org" and "Email example" in unquote(query) and "UFB" in unquote(query)

    # Anyone can get an email, with files, whether or not they know UFB.
    mail.find("sam@example.net")
    expect(mail.page.locator("#to")).to_have_value("sam@example.net")
    mail.button("Include Selected text").click()
    with mail.page.expect_download() as event:
        mail.button("Open email").click()
    assert event.value.suggested_filename == "feedback.eml"
    draft = BytesParser(policy=policy.default).parsebytes(event.value.path().read_bytes())
    assert draft["To"] == "sam@example.net"
    assert [part.get_filename() for part in draft.iter_attachments()] == ["selection.txt"]
    assert not mail.posts
    # History gives the address back as a suggestion.
    mail.open()
    mail.page.locator("#to").fill("sam")
    mail.page.get_by_role("option", name="sam@example.net").click()
    expect(mail.button("Open email")).to_be_disabled()
    mail.message.fill("Again")
    expect(mail.button("Open email")).to_be_enabled()
    # Tab takes the highlighted match. A finished address offers only longer ones.
    to = mail.page.locator("#to")
    to.fill("example.net")
    to.press("Tab")
    expect(to).to_have_value("sam@example.net")
    to.fill("sam@example.ne")
    expect(mail.page.locator("#places [role=option]")).to_have_text(["sam@example.net"])
    to.press("Enter")
    expect(to).to_have_value("sam@example.ne")
    to.fill("sam@example.net")
    expect(mail.page.locator("#places [role=option]")).to_have_count(0)
    mail.done()


def security(browser):
    site = {"name": "Board", "visibility": "public", "send": {"url": "/feedback"}}
    popup = Popup(browser, {"https://site.test": site, "https://inside.test": {"visibility": "private", "send": {"url": "/in"}},
                            "https://listed.test": {**site, "security": "https://listed.test/report"}})
    popup.security = {"https://site.test": "Contact: mailto:security@site.test\nPolicy: https://site.test/policy\n"
                                           "Expires: 2020-01-01T00:00:00Z\n",
                      "https://bare.test": "Contact: security@bare.test\n"}
    page, panel = popup.page, popup.page.get_by_role("region", name="Security problem")
    undo = popup.button("Not a security problem")

    def mark():
        page.locator(".about-button").click()
        popup.button("Security problem?").click()


    # The question before a public report offers the private way. Nothing reads security.txt until then.
    popup.message.fill("Anyone can open my board")
    page.locator("#send").click()
    page.locator(".send-check").get_by_role("button", name="Report it privately").click()
    expect(panel).to_contain_text("security@site.test, from the site’s security.txt. That file has expired")
    expect(panel.get_by_role("link", name="Their policy")).to_have_attribute("href", "https://site.test/policy")
    expect(page.locator("#to")).to_have_value("security@site.test")
    expect(page.locator("#notice")).to_have_count(0)
    assert popup.lookups[-1] == "https://site.test/.well-known/security.txt" and len(popup.lookups) == 2
    popup.button("Open email").click()
    page.wait_for_function("window.mailed")
    assert "Security: yes" in unquote(page.evaluate("mailed")) and not popup.posts
    assert page.evaluate("localStorage.getItem('ufb.exports')") is None
    assert popup.save()[0]["security"] == "yes"

    # Taking the mark off goes back to the site.
    undo.click()
    expect(panel).to_have_count(0)
    expect(page.locator("#to")).to_have_value("site.test")
    expect(page.locator("#where")).to_contain_text("Public")
    assert "security" not in popup.save()[0]

    # A typed address wins. Sites without any feedback description still count.
    mark()
    expect(popup.message).to_be_focused()  # The lookup moves the focus when it ends.
    page.locator("#to").fill("sam@example.net")
    expect(panel).to_contain_text("the address you typed")
    expect(popup.button("Open email")).to_be_enabled()
    before = popup.lookups[:]
    popup.find("owner/repo")
    expect(panel.get_by_role("link", name="Open github.com")).to_have_attribute(
        "href", "https://github.com/owner/repo/security")
    expect(page.locator("#send")).to_be_hidden()
    assert popup.lookups == before
    undo.click()
    expect(page.locator("#send")).to_have_text("Open issue")
    mark()
    expect(panel.get_by_role("link", name="Open github.com")).to_be_visible()
    popup.find("bare.test")
    expect(page.locator("#to")).to_have_value("security@bare.test")
    popup.find("listed.test")
    expect(panel.get_by_role("link", name="Open listed.test")).to_have_attribute("href", "https://listed.test/report")
    expect(page.locator("#send")).to_be_hidden()
    popup.find("inside.test")
    expect(panel).to_contain_text("usual private address")
    page.locator("#send").click()
    expect(page.get_by_role("heading", name="sent")).to_be_visible()
    (url, body), = popup.posts
    assert url == "https://inside.test/in" and b'security: "yes"' in body

    # With no private contact, a public site gets nothing.
    del popup.security["https://site.test"]
    popup.open()
    popup.message.fill("Anyone can open my board")
    mark()
    expect(panel).to_contain_text("No private contact was found")
    expect(page.locator("#send")).to_be_hidden()
    popup.find("127.0.0.1")
    expect(page.locator("#send")).to_be_hidden()
    assert not any("127.0.0.1" in url for url in popup.lookups)
    assert len(popup.posts) == 1
    popup.done()


def dogfood(browser):
    popup = Popup(browser, {}, f"window.activePage = {json.dumps(DOCS + 'index.html?q=secret#private')};" + """
      window.posts = [];
      window.runInPage = (func, args) => Function("location", "fetch", "return (" + func + ")")(
        new URL(activePage), async (url, options) => {
          const request = new Request(url, options);
          posts.push([url, request.method, request.credentials, request.redirect, request.referrerPolicy,
            request.headers.get("Content-Type"), await request.text()]);
          return {ok: posts.length > 1};
        })(...args);
    """)
    page = popup.page
    assert not popup.lookups
    expect(page.locator("#where")).to_contain_text("Local collector · Private")
    popup.message.fill("Local docs")
    page.locator("#send").click()
    expect(page.locator("dialog.composer output")).to_contain_text("Couldn’t reach the collector")
    popup.button("Retry").click()
    expect(page.get_by_role("heading", name="sent")).to_be_visible()
    first, second = page.evaluate("posts")
    assert first == second and first[:5] == [LOCAL + "/feedback", "POST", "omit", "error", "no-referrer"]
    assert first[5].startswith("text/markdown") and first[6].endswith("Local docs") and not popup.posts
    popup.done()


def choices(browser):
    exif = b"Exif\0\0MM\0*\0\0\0\x08\0\x01\x88\x25\0\x04\0\0\0\x01\0\0\0\x1a\0\0\0\0\0\x01\0\x02" + bytes(16)
    photo = dict(name="park.jpg", mimeType="image/jpeg", buffer=b"\xff\xd8" + exif)
    site = {"visibility": "public", "send": {"url": "/feedback"}}
    popup = Popup(browser, {"https://site.test": site}, "window.selected = ''; window.denied = true;")
    page = popup.page
    ask = page.get_by_role("dialog", name="Send to site.test?")
    tip = page.locator(".mark-tip")
    send = page.locator("#send")
    sent = page.get_by_role("heading", name="sent")

    def rule(name, value):
        popup.button("Settings").click()
        popup.button("Photo locations").click()
        page.get_by_label(name, exact=True).select_option(value)
        popup.button("Close settings").click()

    # A likely password gets a mark where it stands. Its tip removes it, and puts it back.
    popup.message.fill("Broken with password: hunter2-maple today")
    word = page.locator(".mirror i")
    expect(word).to_have_text("hunter2-maple")
    word_box = word.bounding_box()
    page.mouse.move(word_box["x"] + 9, word_box["y"] + 9)
    tip.get_by_role("button", name="Remove").click()
    expect(popup.message).to_have_value("Broken with password: [removed] today")
    expect(page.locator(".mirror b")).to_have_count(1)
    page.get_by_role("button", name="Removed text").focus()
    tip.get_by_role("button", name="Put back").click()
    expect(popup.message).to_have_value("Broken with password: hunter2-maple today")

    # Send asks everything once, and what it changes shows only in the report.
    page.locator("input[type=file]").set_input_files(photo)
    expect(page.locator(".location-mark")).to_have_accessible_name("Location removed")
    send.click()
    expect(ask).to_contain_text("Anyone can read what you send to site.test.")
    expect(ask.locator("code")).to_have_text("hunter2-maple")
    popup.button("Back to draft").click()
    assert not popup.posts
    send.click()
    ask.get_by_label("Trust site.test from now on").check()
    ask.get_by_role("button", name="Send", exact=True).click()
    expect(sent).to_be_visible()
    body = popup.posts[-1][1]
    assert b"password: [removed] today" in body and b"hunter2" not in body
    assert b"park.jpg" in body and b"\x88\x25\0\x04" in body and exif not in body

    # The place is trusted now, and its own rule for photos counts.
    popup.open()
    popup.button("Settings").click()
    page.locator(".settings nav").get_by_role("button", name="Destinations").click()
    page.get_by_role("button", name="site.test, Public").click()
    expect(page.locator(".settings").get_by_label("Trust this destination")).to_be_checked()
    page.get_by_label("Photo locations", exact=True).select_option("always")
    popup.button("Close settings").click()
    popup.message.fill("Second")
    page.locator("input[type=file]").set_input_files(photo)
    expect(page.locator(".location-mark")).to_have_accessible_name("Location included")
    send.click()
    expect(sent).to_be_visible()
    assert exif in popup.posts[-1][1]

    # Ask puts it in the panel, which can set the rule.
    popup.open()
    rule("Photo locations for site.test", "ask")
    page.locator("input[type=file]").set_input_files(photo)
    popup.message.fill("Third")
    send.click()
    expect(ask).to_contain_text("park.jpg says where it was taken.")
    ask.get_by_label("Do this for site.test from now on").check()
    ask.get_by_role("button", name="Send", exact=True).click()
    expect(sent).to_be_visible()
    assert exif not in popup.posts[-1][1]
    popup.open()
    popup.button("Settings").click()
    popup.button("Photo locations").click()
    expect(page.get_by_label("Photo locations for site.test")).to_have_value("never")
    # The signature has one home for its words and its default.
    popup.button("Signature").click()
    page.get_by_role("textbox", name="Signature").fill("Sam, night shift")
    popup.button("Close settings").click()
    popup.find("sam@example.net")
    expect(page.locator("#signature")).to_contain_text("Sam, night shift")

    # A site that changes who can read reports has to be trusted again.
    site.pop("visibility")
    popup.open()
    popup.message.fill("Fourth")
    send.click()
    expect(ask).to_contain_text("site.test doesn’t say who can read what you send.")
    popup.button("Back to draft").click()
    popup.done()


def drafts(browser):
    context = browser.new_context(viewport={"width": 540, "height": 580})
    popup = Popup(browser, {
        "https://site.test": {"form": FORM, "visibility": "private", "send": {"url": "/feedback"}},
        "https://other.test": {"send": {"url": "/in"}}}, context=context)
    page = popup.page
    status = page.locator("dialog.composer output")
    history, back = popup.button("Drafts and history"), popup.button("Back to draft")
    steps = page.get_by_label("Steps", exact=True)

    def kept(text):
        """Wait until the newest saved draft has this text."""
        page.wait_for_function("""text => new Promise(resolve => {
          const open = indexedDB.open("ufb-popup");
          open.onsuccess = () => {
            const all = open.result.transaction("drafts").objectStore("drafts").getAll();
            all.onsuccess = () => {
              open.result.close();
              resolve(all.result.some(draft => JSON.stringify([draft.blocks, draft.answers, draft.to, draft.security]).includes(text)));
            };
          };
        })""", arg=text)

    expect(popup.button("Delete draft")).to_be_hidden()
    popup.message.fill("Before")
    popup.button("Include Screenshot of this tab").click()
    page.get_by_label("Message after screenshot.png").fill("After")
    page.locator("input[type=file]").set_input_files(
        dict(name="details.txt", mimeType="text/plain", buffer=b"saved details"))
    popup.button("Add Steps").click()
    expect(steps).to_be_focused()
    steps.fill("Opened a book")
    kept("Opened a book")
    # Saving says nothing. The draft is there when the popup opens again.
    expect(status).not_to_contain_text("aved")
    popup.open()
    expect(popup.message).to_have_value("Before")
    expect(page.get_by_label("Message after screenshot.png")).to_have_value("After")
    expect(page.locator("#to")).to_have_value("site.test")
    expect(page.get_by_label("Where it happened").get_by_label("Steps", exact=True)).to_have_value("Opened a book")
    # It has a screenshot, so another isn't offered. The passage left out still is.
    expect(popup.button("Include Selected text")).to_be_visible()
    expect(popup.button("Include Screenshot of this tab")).to_have_count(0)
    _, text, files = popup.save()
    assert text.startswith("Before\n\n![") and text.endswith("After")
    assert set(files) == {"attachments/screenshot.png", "attachments/details.txt"}
    assert files["attachments/details.txt"] == b"saved details"
    # Escape closes the suggestions and leaves the popup open.
    page.locator("#to").click()
    page.keyboard.press("Escape")
    expect(page.locator("#places")).to_be_hidden()

    # A saved copy waits in the list, and the popup starts with an empty draft.
    popup.open()
    expect(popup.message).to_have_value("")
    popup.message.fill("Second")
    popup.find("other.test")
    kept('"Second"],[],"other.test",false')
    popup.open()
    expect(popup.message).to_have_value("Second")
    expect(page.locator("#to")).to_have_value("other.test")
    expect(page.locator("#send")).to_be_enabled()
    popup.button("New feedback").click()
    expect(popup.message).to_have_value("")
    expect(page.locator("#to")).to_have_value("site.test")
    history.click()
    expect(page.locator(".draft")).to_have_count(2)
    expect(page.locator(".draft").first).to_contain_text("other.test")
    page.get_by_role("button", name="Resume Before").click()
    expect(popup.message).to_have_value("Before")
    expect(page.locator("#to")).to_have_value("site.test")
    expect(steps).to_have_value("Opened a book")

    # Deleting asks first, in the draft and in the list.
    popup.button("Delete draft").click()
    popup.button("Keep writing").click()
    expect(popup.message).to_have_value("Before")
    popup.button("Delete draft").click()
    page.locator(".confirm").get_by_role("button", name="Delete draft").click()
    expect(popup.message).to_have_value("")
    history.click()
    page.get_by_role("button", name="Delete Second").click()
    page.locator(".confirm").get_by_role("button", name="Delete draft").click()
    expect(page.locator(".draft")).to_have_count(0)
    back.click()

    # A sent draft is gone. Clearing one removes it too.
    popup.message.fill("Sent one")
    page.locator("#send").click()
    expect(page.get_by_role("heading", name="sent")).to_be_visible()
    popup.open()
    expect(popup.message).to_have_value("")
    # A security problem comes back with its mark.
    popup.message.fill("Private hole")
    page.locator(".about-button").click()
    popup.button("Security problem?").click()
    expect(page.locator(".security")).to_be_visible()
    kept('"Private hole"],[],"site.test",true')
    popup.open()
    expect(popup.message).to_have_value("Private hole")
    expect(page.locator(".security")).to_be_visible()
    popup.button("Delete draft").click()
    page.locator(".confirm").get_by_role("button", name="Delete draft").click()
    expect(page.locator(".security")).to_have_count(0)

    # A draft from before pictures could sit in the message still opens.
    page.evaluate("""() => new Promise((resolve, reject) => {
      const open = indexedDB.open("ufb-popup");
      open.onerror = reject;
      open.onsuccess = () => {
        const tx = open.result.transaction("drafts", "readwrite");
        tx.objectStore("drafts").put({message: "Old draft", subject: "Older", text: "quote",
          attachments: [], png: new Blob(["x"], {type: "image/png"})}, "current");
        tx.oncomplete = resolve;
      };
    })""")
    popup.open()
    history.click()
    page.get_by_role("button", name="Resume Older").click()
    expect(popup.message).to_have_value("Old draft")
    fields, _, files = popup.save()
    assert fields["subject"] == "Older" and popup.filename == "older.ufb"
    assert files["attachments/selection.txt"] == b"quote" and files["attachments/screenshot.png"] == b"x"

    # History never holds files or quoted text.
    popup.open()
    popup.message.fill("Pressing enter does nothing.")
    popup.button("Include Selected text").click()
    popup.save()
    page.locator("#send").click()
    expect(page.get_by_role("heading", name="Feedback #2 sent")).to_be_visible()
    popup.open()
    popup.message.fill("Unfinished")
    history.click()
    expect(page.locator("#exports summary").first).to_contain_text("Sent to site.test")
    assert "Selected words" not in page.evaluate("JSON.stringify(localStorage)")
    page.locator("#clear").click()
    expect(page.locator("#exports")).to_contain_text("Nothing here yet")
    # The draft is saved, so opening a tab takes nothing with it.
    page.locator("#studio").click()
    page.wait_for_function("window.opened")
    assert page.evaluate("opened") == LOCAL + "/app/#recent"
    popup.open()
    expect(popup.message).to_have_value("Unfinished")
    page.keyboard.press("Escape")
    page.wait_for_function("window.dismissed")
    popup.done()


def limits(browser):
    site = {"https://site.test": {"visibility": "private", "send": {"url": "/feedback"}}}
    # Without capture, a note and files still work.
    popup = Popup(browser, site, "window.denied = true; window.selected = '';", size=(320, 600))
    page = popup.page
    expect(page.locator("#suggestions")).to_be_hidden()
    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
    page.locator("#shoot").click()
    expect(page.locator("dialog.composer output")).to_contain_text("Couldn’t capture")
    page.evaluate("denied = false")
    page.locator("#shoot").click()
    expect(page.locator(".placed img")).to_be_visible()
    popup.done()

    # A page gets a screenshot only after an explicit yes.
    asks = "window.pageAsks = true;"
    popup = Popup(browser, site, asks)
    page = popup.page
    panel = page.get_by_role("dialog", name="Share a screenshot with this page?")
    expect(panel).to_contain_text("https://site.test asked")
    expect(panel.locator("#cancel-share")).to_be_focused()
    page.keyboard.press("Enter")
    expect(panel).to_have_count(0)
    assert page.evaluate("shared") == {"type": "ufb:share", "token": "request", "png": False}
    popup.open()
    panel.locator("#cover").click()
    drag(page, page.locator(".media-editor .stage"), (.2, .2), (.8, .8))
    popup.button("Done").click()
    expect(page.locator(".media-editor")).to_have_count(0)
    assert panel.locator("img").evaluate(RED) == [1200, 600, 0]
    panel.locator("#share").click()
    expect(panel).to_have_count(0)
    assert page.evaluate("""async run => {
      const image = new Image();
      image.src = shared.png;
      return (await Function("return " + run)()(image))[2];
    }""", RED) == 0
    assert "Selected words" not in page.evaluate("JSON.stringify(shared)")
    popup.done()

    for setup in ("window.activePage = 'chrome://settings/';",
                  "window.chrome = {extension: {inIncognitoContext: true}};"):
        popup = Popup(browser, site, setup)
        page = popup.page
        expect(page.locator("#reason")).to_be_hidden()
        assert not popup.lookups and not page.evaluate("window.captures")
        popup.message.fill("Still works")
        assert popup.save()[1] == "Still works"
        if "extension" in setup:
            # Nothing is kept here, so leaving for a new tab asks first.
            expect(page.locator("dialog.composer output")).to_contain_text("can’t keep drafts")
            expect(popup.button("New feedback")).to_be_hidden()
            popup.button("Drafts and history").click()
            page.locator("#studio").click()
            expect(page.locator(".confirm")).to_contain_text("lose this draft")
            popup.button("Keep writing").click()
            assert not page.evaluate("window.opened")
            page.locator("#studio").click()
            popup.button("Open Studio").click()
            page.wait_for_function("window.opened")
        popup.done()


with tempfile.TemporaryDirectory() as tmp, sync_playwright() as p:
    executable = os.getenv("CHROMIUM") or shutil.which("chromium")
    chosen = [arg for arg in sys.argv[1:] if not arg.startswith("--")]
    browser = p.chromium.launch(executable_path=executable)
    for check in (writing, delivery, security, dogfood, choices, drafts, limits):
        if not chosen or check.__name__ in chosen:
            check(browser)
            print(check.__name__, "OK")
    browser.close()
    if "--installed" in sys.argv:
        installed(p, tmp, executable)
