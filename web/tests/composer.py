"""Exercise local Web SDK review in Chromium with an intercepted synthetic origin."""

import yaml
import json
import os
import re
from email import message_from_bytes
from email.policy import default
from urllib.parse import parse_qs, urlparse
from pathlib import Path
from zipfile import ZipFile

from playwright.sync_api import expect, sync_playwright

web = Path(__file__).resolve().parents[1]


def save_bundle(page):
    if page.locator("#more").is_visible():
        page.locator("#more").click()
    page.locator("#export").click()


def read(path):
    """Return a saved report's details, message and files."""
    files = {}
    data = Path(path).read_bytes()
    if data.startswith(b"PK"):
        with ZipFile(path) as archive:
            assert archive.testzip() is None
            files = {name: archive.read(name) for name in archive.namelist()}
        data = files.pop("feedback.md")
    _, head, message = data.decode().split("---\n", 2)
    return yaml.load(head, Loader=yaml.BaseLoader), message, files


def serve(route):
    path = route.request.url.removeprefix("https://sample.invalid/")
    if not path:
        route.fulfill(content_type="text/html", body="""
            <p data-ufb-share>Visible</p>
            <div data-ufb-private><p data-ufb-share>canary</p></div>
            <textarea data-ufb-share>canary</textarea>
        """)
    elif path in {file.name for file in web.glob("*.js")}:
        route.fulfill(path=web / path, content_type="text/javascript")
    else:
        route.abort()


with sync_playwright() as playwright:
    browser = playwright.chromium.launch(executable_path=os.getenv("CHROMIUM"))
    page = browser.new_page(viewport={"width": 390, "height": 800})
    page.set_default_timeout(5000)
    page.route("**/*", serve)
    errors = []
    page.on("pageerror", lambda error: errors.append(str(error)))
    failed = browser.new_page()
    failed.set_default_timeout(5000)
    failed.route("**/*", serve)
    failed.route("**/collect.js", lambda route: route.abort())
    failed.goto("https://sample.invalid/")
    failed.evaluate("""async () => {
      navigator.mediaDevices.getDisplayMedia = () => { window.requested = true };
      await (await import("./embed.js")).present({message:"Keep this draft"});
    }""")
    failed.locator("#shoot").click()
    failed.locator("#record").click()
    failed.get_by_text("Capture unavailable.", exact=False).wait_for()
    expect(failed.locator("#message")).to_have_value("Keep this draft")
    expect(failed.locator("#send")).to_be_enabled()
    assert not failed.evaluate("window.requested")
    failed.close()

    shaken = browser.new_page()
    shaken.set_default_timeout(5000)
    shaken.route("**/*", serve)
    shaken.goto("https://sample.invalid/")
    shaken.evaluate("""async () => {
      const { present } = await import("./embed.js");
      const { shakeToFeedback } = await import("./shake.js");
      window.shake = shakeToFeedback(() => present());
      if (await shake.start() !== "on") throw Error("Not listening");
      window.move = async () => {
        for (let i = 0; i < 60; i++) {
          const force = { x: 25 * Math.sin(i / 2.5), y: 0, z: 9.8 };
          window.dispatchEvent(new DeviceMotionEvent("devicemotion", { accelerationIncludingGravity: force }));
          await new Promise(resolve => setTimeout(resolve, 16));
        }
      };
      await move();
    }""")
    expect(shaken.locator("#message")).to_be_focused()
    shaken.wait_for_timeout(1100)
    shaken.evaluate("move()")
    expect(shaken.locator("[data-ufb-composer]")).to_have_count(1)
    shaken.keyboard.press("Escape")
    expect(shaken.locator("[data-ufb-composer]")).to_have_count(0)
    shaken.wait_for_timeout(1100)
    shaken.evaluate("move()")
    expect(shaken.locator("[data-ufb-composer]")).to_have_count(1)
    shaken.close()

    page.goto("https://sample.invalid/")
    requests = []
    page.on("request", lambda request: requests.append(request.url.removeprefix("https://sample.invalid/")))
    page.evaluate("async () => { await import('./embed.js') }")
    assert requests == ["embed.js", "selection.js"], requests
    discard = page.get_by_role("dialog", name="Delete this draft?")
    page.evaluate("""async () => {
        const {present} = await import("./embed.js");
        await present({exportOnly: true});
    }""")
    assert set(requests) == {
        "embed.js", "selection.js", "composer.js", "draft-fields.js", "draft-media.js", "suggestions.js", "draft.js",
        "report.js", "message.js", "message-editor.js", "from.js", "destination-details.js", "icons.js", "signature.js",
        "drafts.js", "id.js", "message-marks.js", "secrets.js", "send-check.js", "plugins.js",
    }, requests
    # The embedded form handles only images pasted into its own editable message.
    page.evaluate("""() => {
      window.pasteImage = (target, type = "image/png") => {
        const clipboardData = new DataTransfer();
        clipboardData.items.add(new File(["example"], "paste.png", {type}));
        return !target.dispatchEvent(new ClipboardEvent("paste", {
          clipboardData, bubbles:true, cancelable:true, composed:true,
        }));
      };
    }""")
    assert not page.evaluate("pasteImage(document.querySelector('textarea'))")
    assert not page.locator("#message").evaluate('el => pasteImage(el, "text/plain")')
    assert page.locator("#message").evaluate("el => pasteImage(el)")
    page.get_by_role("button", name="Enlarge paste.png").click()
    expect(page.get_by_role("dialog", name="paste.png")).to_be_visible()
    page.keyboard.press("Escape")
    page.locator(".attachment .handle").click()
    page.get_by_role("button", name="Move to gallery").click()
    page.locator(".attachment .handle").click()
    page.get_by_role("button", name="Put in message").click()
    page.locator(".attachment .handle").click()
    page.get_by_role("button", name="Annotate", exact=True).click()
    editor = page.locator(".media-editor")
    editor.get_by_text("Add center pin").click()
    editor.get_by_label("Comment 1", exact=True).fill("Discard this change")
    editor.get_by_text("Cancel").click()
    expect(page.locator(".attachment ol")).to_have_count(0)
    page.locator(".attachment .handle").click()
    page.get_by_role("button", name="Remove paste.png").click()
    expect(page.locator(".attachment")).to_have_count(0)
    page.evaluate("""() => {
      navigator.mediaDevices.getDisplayMedia = async options => {
        if (options.audio !== false) throw Error("Unexpected audio");
        const canvas = document.createElement("canvas");
        canvas.width = canvas.height = 80;
        const ctx = canvas.getContext("2d");
        const stream = canvas.captureStream(10);
        window.track = stream.getVideoTracks()[0];
        window.framesReady = new Promise(resolve => {
          let count = 0;
          const timer = setInterval(() => {
            if (track.readyState === "ended") clearInterval(timer);
            ctx.fillRect(0, 0, ++count, 5);
            if (count === 5) resolve();
          }, 60);
        });
        return stream;
      };
    }""")
    assert "collect.js" not in requests
    page.locator("#shoot").click()
    page.locator("#record").click()
    page.get_by_role("dialog", name="Recording screen").get_by_text("Cancel", exact=True).click()
    assert requests.count("collect.js") == 1
    expect(page.locator(".attachment video")).to_have_count(0)
    page.locator("#shoot").click()
    page.locator("#record").click()
    page.get_by_text("Stop recording").wait_for()
    page.evaluate("framesReady")
    page.get_by_text("Stop recording").click()
    expect(page.locator(".attachment video")).to_have_js_property("videoWidth", 80)
    assert page.evaluate("track.readyState") == "ended"
    page.locator(".attachment .handle").click()
    page.get_by_role("button", name="Annotate", exact=True).click()
    editor.get_by_text("Comment here").click()
    editor.get_by_label("Comment 1", exact=True).fill("First frame")
    editor.get_by_text("Done").click()
    expect(page.locator(".attachment ol")).to_have_text("0s · First frame")
    page.locator("#message").fill("Playback test")
    with page.expect_download() as download:
        save_bundle(page)
    _, text, sent = read(download.value.path())
    assert set(sent) == {"attachments/recording.webm", "data/annotations.json"}
    comment, = json.loads(sent["data/annotations.json"])["comments"]
    assert comment == {"file": "attachments/recording.webm", "time": {"start": "0s"}, "comment": "First frame"}
    assert text == "Playback test\n\n[recording.webm](<attachments/recording.webm>)"
    page.locator("#message").fill("")
    page.locator(".attachment .handle").click()
    page.locator(".tool-menu button[aria-label^=Remove]").click()
    composer = page.get_by_role("dialog", name="Feedback")
    expect(page.locator("#where, #notice, #more:visible")).to_have_count(0)
    box = composer.bounding_box()
    page.mouse.click(box["x"] + 5, box["y"] + 24)
    expect(composer).to_be_visible()
    page.mouse.click(1, 1)
    expect(composer).to_have_count(0)

    page.evaluate("""async () => {
        const {present} = await import("./embed.js");
        await present({exportOnly: true});
    }""")
    def drop(target, names):
        assert target.evaluate("""(el, names) => {
            const transfer = new DataTransfer();
            for (const name of names)
                transfer.items.add(new File([name], name, {type: "text/plain"}));
            return ["dragover", "drop"].every(type => !el.dispatchEvent(new DragEvent(type, {
                dataTransfer: transfer, bubbles: true, cancelable: true, composed: true,
            })));
        }""", names)

    drop(composer, ["outside.txt"])  # coordinates (0, 0) hit the backdrop
    expect(page.locator("#items pre")).to_have_count(0)
    drop(page.locator("#message"), ["too-many.txt"] * 17)
    expect(page.locator("output")).to_contain_text("up to 16 files")
    expect(page.locator("#items pre")).to_have_count(0)
    message = page.locator("#message")
    message.focus()
    message.evaluate("""el => {
        const dataTransfer = new DataTransfer();
        dataTransfer.items.add(new File(["one"], "one.txt"));
        el.dispatchEvent(new DragEvent("dragover", {dataTransfer, bubbles: true, cancelable: true}));
        el.dispatchEvent(new DragEvent("dragleave", {relatedTarget: el.parentElement, bubbles: true}));
    }""")
    expect(composer).to_have_attribute("data-file-drag", "")
    message.dispatch_event("dragleave")
    assert not composer.evaluate("el => el.hasAttribute('data-file-drag')")
    drop(message, ["one.txt", "two.txt"])
    expect(message).to_be_focused()
    assert not composer.evaluate("el => el.hasAttribute('data-file-drag')")
    expect(page.locator("#items pre")).to_have_text(["one.txt", "two.txt"])
    expect(page.locator("#message")).to_have_value("")
    with page.expect_download() as exported:
        save_bundle(page)
    assert list(read(exported.value.path())[2].values()) == [b"one.txt", b"two.txt"]
    page.get_by_role("button", name="Remove two.txt").click()
    page.get_by_role("button", name="Delete draft").click()
    expect(discard.get_by_text("Keep writing")).to_be_focused()
    drop(discard.get_by_text("Keep writing"), ["locked.txt"])
    page.keyboard.press("Escape")
    expect(discard).to_have_count(0)
    expect(page.locator("#items pre")).to_have_text("one.txt")
    # A picture leaves out where it was taken, and only one that says so gets a mark.
    exif = b"Exif\0\0MM\0*\0\0\0\x08\0\x01\x88\x25\0\x04\0\0\0\x01\0\0\0\x1a\0\0\0\0\0\x01\0\x02" + bytes(16)
    for name, data, marks in [("plain.jpg", b"\xff\xd8", 0), ("park.jpg", b"\xff\xd8" + exif, 1)]:
        page.locator("input[type=file]").set_input_files({"name": name, "mimeType": "image/jpeg", "buffer": data})
        expect(page.get_by_role("button", name=f"Enlarge {name}")).to_be_visible()
        expect(page.locator(".location-mark")).to_have_count(marks)
    page.get_by_role("button", name="Delete draft").click()
    discard.get_by_text("Delete draft", exact=True).click()
    expect(page.locator("#close")).to_have_count(0)
    expect(composer).to_have_count(0)
    page.evaluate("""async () => {
        const {present} = await import("./embed.js");
        const {outline, jsonEvidence} = await import("./collect.js");
        window.sent = [];
        await present({
          subject: "canary timeout", subjectSource: "generated",
          message: "canary failed", fields: {app: "Sample", version: "1.2.0", component: "Player"},
          delivery: {url: "/feedback", transport: async (url, {body}) => {
            sent.push([url, body.type, Array.from(new Uint8Array(await body.arrayBuffer()))]);
            return new Response(null, {status: 202});
          }},
          collectors: [
            {label: "Outline", collect: outline},
            {label: "Slow", collect: () => new Promise(resolve => {
              window.finish = () => resolve(jsonEvidence("late", ["canary"]));
            })},
          ]
        });
    }""")
    page.locator("#generated").wait_for()
    details_keys = {"app", "component", "version"}
    context = page.get_by_role("checkbox", name="Include app details", exact=True)
    privacy = page.locator("#privacy summary")
    # The site already knows these, so its own form keeps them in the fine print.
    expect(page.locator("#app-details")).to_be_hidden()
    privacy.click()
    expect(page.locator("#context input[type=checkbox]")).to_have_count(1)
    expect(page.locator("#app-details dt")).to_have_text(["app", "version", "component"])
    expect(page.locator("#app-details dd")).to_have_text(["Sample", "1.2.0", "Player"])
    expect(context).to_have_accessible_description(re.compile("Sample.*1.2.0.*Player"))
    assert context.is_checked()
    page.locator("#add-tool").click()
    page.get_by_text("Outline", exact=True).click()
    expect(page.locator("#items")).to_contain_text("Files · 1")
    page.locator("input[type=file]").set_input_files(
        {"name": "binary.bin", "mimeType": "application/octet-stream", "buffer": b"sample"}
    )
    identifier = page.get_by_label("Identifier to remove")
    identifier.fill("canary")
    assert "privacy.js" not in requests
    page.get_by_text("Preview scrub").click()
    page.get_by_text("Remove binary files", exact=False).wait_for()
    assert requests.count("privacy.js") == 1
    page.get_by_role("button", name="Send", exact=True).click()
    assert page.evaluate("sent.length") == 0
    identifier.fill("")
    page.get_by_role("button", name="Remove binary.bin").click()
    page.locator("input[type=file]").set_input_files(
        {"name": "canary.txt", "mimeType": "text/plain", "buffer": b"." * 5000 + b" canary"}
    )

    page.locator("#more").click()
    expect(page.locator("#export")).to_be_focused()
    page.keyboard.press("Escape")
    expect(page.locator("#more")).to_be_focused()
    expect(page.locator("#actions")).to_be_hidden()

    def save():
        with page.expect_download() as download:
            save_bundle(page)
        return read(download.value.path())

    original, _, _ = save()
    assert page.evaluate("sessionStorage.length") == 0
    assert original["subject"] == "canary timeout" and "subjectSource" not in original
    assert original["app"] == "Sample"
    assert original["component"] == "Player"
    context.uncheck()
    assert context.evaluate("el => el === el.getRootNode().activeElement")
    without_context = save()[0]
    assert details_keys.isdisjoint(without_context)
    assert original["id"] != without_context["id"]
    context.check()
    original = save()[0]
    assert original["app"] == "Sample" and original["component"] == "Player"
    assert original["version"] == "1.2.0"
    identifier.fill("canary")
    identifier.press("Enter")
    page.get_by_text("Apply changes").wait_for()
    assert "[removed]" in page.locator("#results").inner_text()
    assert page.evaluate("sent.length") == 0
    page.get_by_text("Keep original").click()
    assert save()[0] == original
    identifier.fill("canary")
    save_bundle(page)
    page.get_by_text("Preview the scrub or clear", exact=False).wait_for()
    page.locator("#add-tool").click()
    page.get_by_text("Slow", exact=True).click()
    page.get_by_text("Preview scrub").click()
    page.get_by_text("Apply changes").click()
    page.evaluate("finish()")
    with page.expect_download() as event:
        save_bundle(page)
    fields, text, files = read(event.value.path())
    assert fields["id"] != original["id"] and details_keys.isdisjoint(fields)
    expect(context).not_to_be_checked()
    assert fields["subject"] == "[removed] timeout"
    assert text == "[removed] failed"
    assert set(files) == {"attachments/[removed].txt", "data/page-outline.json"}
    assert b"canary" not in files["attachments/[removed].txt"]
    assert json.loads(files["data/page-outline.json"]) == [{"tag": "p", "text": "Visible"}]
    page.get_by_role("button", name="Send", exact=True).click()
    success = page.get_by_role("dialog", name="Feedback sent", exact=True)
    expect(success).to_be_visible()
    details = success.locator("#details")
    expect(success.get_by_role("heading")).to_have_text("Feedback #1 sent")
    expect(details).to_have_accessible_name("#1")
    expect(success.locator("output")).to_have_text("Feedback sent")
    expect(details).to_be_focused()
    expect(success.locator("#reference")).to_have_count(0)
    page.keyboard.press("Enter")
    expect(success.locator("#submitted")).to_contain_text("[removed] failed")
    expect(success.locator("#submitted")).not_to_contain_text("canary")
    expect(success.locator("#reference code")).to_have_text(fields["id"][:8])
    expect(success.locator("#reference span")).to_have_text(fields["id"])
    expect(success.locator("#reference span")).to_be_visible()
    expect(success.locator("#reference code")).to_have_css("user-select", "all")
    expect(page.locator("#where")).to_be_hidden()
    expect(success.get_by_role("button")).to_have_count(1)
    expect(success.get_by_role("button", name="Done")).to_be_focused()
    page.keyboard.press("Enter")
    expect(success).to_have_count(0)
    (url, kind, body), = page.evaluate("sent")
    assert url == "https://sample.invalid/feedback" and kind == "application/zip"
    assert bytes(body) == Path(event.value.path()).read_bytes()
    page.set_viewport_size({"width": 320, "height": 640})
    page.evaluate("""async () => {
        const { present } = await import("./embed.js");
        let attempts = 0;
        await present({
          selectedText: "", message: "Check the docs",
          fields: {app: "Guide", component: "Search", via: "Web 2"},
          delivery: {
            url: "https://example.invalid/feedback", name: "Support <b>display only</b>",
            notice: "Public <b>issue</b>",
            async send(report) {
              if (report.fields.app || report.fields.component || report.fields.via)
                throw Error("Page details leaked");
              if (++attempts === 1) throw Error("Delivery failed");
            },
          },
        });
    }""")
    privacy.click()
    expect(context).to_have_accessible_description(re.compile("Guide.*Search"))
    context.uncheck()
    page.get_by_role("checkbox", name="Include reporting app").uncheck()
    page.get_by_role("button", name="Send", exact=True).click()
    expect(page.locator("output")).to_have_text("Delivery failed")
    expect(context).to_be_disabled()
    drop(page.locator("#notice"), ["locked.txt"])
    expect(page.locator("#items pre")).to_have_count(0)
    page.get_by_role("button", name="Delete draft").click()
    discard.get_by_text("Keep writing").click()
    expect(page.locator("#where")).to_have_count(0)
    expect(page.locator("#notice")).to_have_text("Public <b>issue</b>")
    expect(page.locator("#notice b")).to_have_count(0)
    page.get_by_role("button", name="Retry").click()
    expect(success.get_by_role("heading")).to_have_text("Feedback #2 sent")
    details.click()
    expect(success.locator("#reference")).to_contain_text("Your copy")
    expect(success.locator("#submitted")).to_contain_text("Check the docs")
    expect(success.locator("#reference span")).to_be_visible()
    assert len(success.locator("#reference code").inner_text()) == 8
    expect(success.get_by_role("button")).to_have_count(1)
    expect(page.locator("#where")).to_be_hidden()
    assert success.evaluate("el => el.scrollWidth <= el.clientWidth && el.offsetWidth <= innerWidth")
    page.keyboard.press("Escape")
    expect(success).to_have_count(0)
    page.set_viewport_size({"width": 390, "height": 800})
    page.evaluate("""async () => {
        const { present } = await import("./embed.js");
        await present({
          message: "Contact me", subject: "private@example.invalid", selectedText: "",
          delivery: {
            url: "https://example.invalid/form",
            async send() { sent.push("custom"); },
          },
        });
    }""")
    page.get_by_role("button", name="Send", exact=True).click()
    checks = page.get_by_role("dialog", name="Send to example.invalid?")
    expect(checks).to_contain_text("Your feedback includes an email address.")
    checks.get_by_text("Back to draft", exact=True).click()
    assert page.evaluate("sent.length") == 1
    expect(page.locator("#subject")).to_have_value("private@example.invalid")
    page.get_by_role("button", name="Delete draft").click()
    discard.get_by_text("Delete draft", exact=True).click()
    expect(page.locator("#close")).to_have_count(0)
    page.evaluate("""async () => {
        const { present } = await import("./embed.js");
        getSelection().selectAllChildren(document.querySelector("p"));
        await present({
          message: "See attached screenshot",
          delivery: {url: "/feedback", async send(report) { sent.push([...report.files.keys()]) }},
        });
    }""")
    expect(page.locator("#suggestions .quote")).to_have_text("Visible")
    warn = page.locator(".send-check")
    page.get_by_role("button", name="Send", exact=True).click()
    expect(warn).to_contain_text("a screenshot")
    expect(warn).not_to_contain_text("Selected text")
    warn.get_by_text("Back to draft", exact=True).click()
    assert page.evaluate("sent.length") == 1
    expect(page.get_by_label("Message", exact=True)).to_be_enabled()
    save_bundle(page)
    expect(warn).to_contain_text("a screenshot")
    warn.get_by_text("Back to draft", exact=True).click()
    page.get_by_role("button", name="Send", exact=True).click()
    warn.get_by_text("Send", exact=True).click()
    expect(details).to_be_visible()
    page.keyboard.press("Escape")
    expect(success).to_have_count(0)
    assert page.evaluate("sent.length") == 2
    assert page.evaluate("sent[1]") == []
    page.evaluate("""async () => {
        const {present, selectedPageText} = await import("./embed.js");
        const el = document.createElement("p");
        document.body.append(el);
        function check(node, expected) {
          getSelection().selectAllChildren(node);
          if (selectedPageText() !== expected) throw Error("Unexpected selection");
        }
        check(document.querySelector("[data-ufb-private] p"));
        el.innerHTML = "public <span data-ufb-private>private</span> public";
        check(el);
        el.textContent = "secret";
        el.contentEditable = "true";
        check(el);
        el.removeAttribute("contenteditable");
        el.textContent = "x".repeat(16385);
        check(el);
        el.textContent = "x".repeat(16384);
        check(el, el.textContent);
        el.textContent = "<secret> 🪐";
        check(el, el.textContent);
        const opening = present({message: "Note", subject: "Typed subject", exportOnly: true});
        getSelection().removeAllRanges();
        await opening;
    }""")
    expect(page.locator("#suggestions .quote")).to_have_text("<secret> 🪐")
    # An undecided suggestion stays out without a prompt.
    with page.expect_download() as download:
        save_bundle(page)
    assert download.value.suggested_filename == "typed-subject.md"
    assert "secret" not in Path(download.value.path()).read_text()
    page.get_by_role("button", name="Leave out Selected text").click()
    expect(page.locator("#suggestions")).to_be_hidden()
    expect(page.locator("#add-tool")).to_be_focused()
    assert not save()[2]
    page.locator("#add-tool").click()
    page.get_by_role("button", name="Selected text", exact=True).click()
    with page.expect_download() as download:
        save_bundle(page)
    assert download.value.suggested_filename == "typed-subject.ufb"
    fields, _, files = read(download.value.path())
    assert fields["subject"] == "Typed subject"
    assert files == {"attachments/selection.txt": "<secret> 🪐".encode()}
    page.get_by_role("button", name="Remove selection.txt").click()
    assert not save()[2]
    page.locator("#add-tool").click()
    page.get_by_role("button", name="Selected text", exact=True).click()
    privacy.click()
    identifier.fill("secret")
    page.locator("#scrub").click()
    page.locator("#apply").click()
    expect(page.locator("#suggestions")).to_be_hidden()
    expect(page.locator("#items pre")).to_have_text("<[removed]> 🪐")
    page.get_by_role("button", name="Delete draft").click()
    discard.get_by_text("Delete draft", exact=True).click()
    expect(page.locator("#close")).to_have_count(0)

    # Entering the editor temporarily releases modal focus. A host that
    # observes dismissal must see only the final close, even after retries.
    page.evaluate("""async () => {
        const { present } = await import("./embed.js");
        window.closes = 0;
        window.deliveries = [];
        const dialog = await present({
            selectedText: "", visualFeedback: {design: true},
            fields: {app: "List", component: "Search", via: "Reporter 1.2.0"}, standalone: true,
            delivery: {url: location.origin, async send(report) {
                deliveries.push([report.fields.id, await report.files.get("data/annotations.json").text()]);
                if (deliveries.length === 1) throw Error("Receipt lost");
            }},
        });
        dialog.addEventListener("close", () => closes++, {once: true});
    }""")
    expect(page.locator("#where")).to_contain_text("https://sample.invalid")
    expect(privacy).to_be_hidden()
    expect(page.locator("#made-with")).to_have_text("Reporter 1.2.0")
    expect(page.locator("#app-details")).to_have_text("List / Search")
    page.get_by_role("checkbox", name="Include app details", exact=True).uncheck()
    editor = page.locator("ufb-visual-feedback")
    annotate = page.locator("#annotate")
    annotate.click()
    editor.locator("#surface").click(position={"x": 20, "y": 20})
    editor.locator("#note").fill("Make this <b>bigger</b>")
    editor.locator("#save").click()
    editor.locator("#done").click()
    expect(annotate).to_be_focused()
    expect(page.locator("#annotations li")).to_contain_text("Make this <b>bigger</b>")
    expect(page.locator("#annotations b")).to_have_count(0)
    original = save()
    assert "app" not in original[0] and original[0]["via"] == "Reporter 1.2.0"
    assert set(original[2]) == {"data/annotations.json"}
    annotate.click()
    editor.locator("#cancel").click()
    assert save() == original
    annotate.click()
    editor.locator("#list button").click()
    editor.locator("#note").fill("Make this larger")
    editor.locator("#save").click()
    editor.locator("#done").click()
    expect(page.locator("#annotations li")).to_contain_text("Make this larger")
    page.get_by_role("button", name="Delete draft").click()
    discard.get_by_text("Keep writing").click()
    updated = save()[0]
    assert updated["id"] != original[0]["id"]
    assert page.evaluate("closes") == 0
    page.get_by_role("button", name="Delete draft").click()
    discard.get_by_text("Keep writing").click()
    page.clock.install()
    page.emulate_media(reduced_motion="reduce")
    page.locator("#send").click()
    page.locator("#retry").click()
    expect(success).to_be_visible()
    first, second = page.evaluate("deliveries")
    assert first == second and first[0] == updated["id"]
    comment, = json.loads(first[1])["comments"]
    assert comment["comment"] == "Make this larger"
    assert set(comment) == {"comment", "page"}
    assert set(comment["page"]) == {"viewport", "selector"}
    expect(details).to_have_text("#4")
    details.hover()
    page.clock.fast_forward(3200)
    page.wait_for_function("closes === 1")
    expect(success).to_have_count(0)
    # Send waits for something to send. A keyboard can send from the message.
    page.evaluate("""async () => {
        const { present } = await import("./embed.js");
        await present({selectedText: "", delivery: {url: location.origin, async send(report) { window.typed = report.message; }}});
    }""")
    expect(page.locator("#send")).to_be_disabled()
    page.locator("#message").press("Control+Enter")
    page.locator("#message").fill("Typed")
    page.locator("#message").press("Control+Enter")
    expect(details).to_have_text("#5")
    assert page.evaluate("typed") == "Typed"
    page.keyboard.press("Escape")
    expect(success).to_have_count(0)
    page.evaluate("""async () => {
        const { present } = await import("./embed.js");
        const dialog = await present({
            selectedText: "", message: "Example <b>text</b>",
            delivery: {url: location.origin, async send() {return {ref: "Corkboard #12", page: "https://sample.invalid/12"}}},
        });
        dialog.addEventListener("close", () => closes++);
    }""")
    page.locator("#send").click()
    expect(details).to_have_text("#6")
    details.click()
    page.clock.fast_forward(3500)
    expect(success.locator("#submitted")).to_have_text("Example <b>text</b>")
    expect(success.locator("#submitted b")).to_have_count(0)
    assert page.evaluate("Object.values(sessionStorage)") == ["6"]
    expect(success.locator("#reference code")).to_have_text("Corkboard #12")
    expect(success.get_by_role("link", name="Track this")).to_have_attribute("href", "https://sample.invalid/12")
    expect(success.locator("#reference span")).to_have_count(0)
    page.locator("#close").click()
    page.wait_for_function("closes === 2")
    page.clock.fast_forward(3500)
    assert page.evaluate("closes") == 2
    page.close()

    # Pictures sit between paragraphs, and their order survives in the bundle.
    page = browser.new_page(viewport={"width": 900, "height": 800})
    page.set_default_timeout(5000)
    page.on("pageerror", lambda error: errors.append(str(error)))
    page.route("**/*", serve)
    page.goto("https://sample.invalid/")
    page.evaluate("""async () => {
        window.picture = async (name, width = 300) => {
          const canvas = document.createElement("canvas");
          canvas.width = width; canvas.height = 90;
          canvas.getContext("2d").fillRect(0, 0, width, 45);
          return new File([await new Promise(done => canvas.toBlob(done))], name, {type: "image/png"});
        };
        window.paste = async (target, name) => {
          const clipboardData = new DataTransfer();
          clipboardData.items.add(await picture(name));
          target.dispatchEvent(new ClipboardEvent("paste", {
            clipboardData, bubbles: true, cancelable: true, composed: true,
          }));
        };
        const {present} = await import("./embed.js");
        await present({selectedText: "", exportOnly: true});
    }""")

    def story():
        return page.locator("#story > *").evaluate_all(
            "els => els.map(el => el.matches('textarea') ? el.value : '[' + el.querySelector('img').alt + ']')")

    def menu(name, item):
        page.get_by_role("button", name="Actions for " + name).click()
        page.locator(".tool-menu:popover-open").get_by_role("button", name=item, exact=True).click()

    first = page.locator("#message")
    first.fill("One.\nTwo.")
    first.evaluate("el => { el.focus(); el.setSelectionRange(1, 1); }")
    first.evaluate("el => paste(el, 'a [1].png')")
    expect(page.locator(".placed")).to_have_count(1)
    assert story() == ["One.", "[a [1].png]", "Two."]
    page.get_by_label("Message after a [1].png").press("ControlOrMeta+End")
    page.keyboard.type(" Three.")
    page.locator("#files").set_input_files([])
    page.evaluate("async () => { window.b = await picture('b.png', 800) }")
    page.get_by_label("Message after a [1].png").evaluate("el => paste(el, 'b.png')")
    expect(page.locator(".placed")).to_have_count(2)
    page.get_by_label("Message after b.png").fill("Four.")
    assert story() == ["One.", "[a [1].png]", "Two. Three.", "[b.png]", "Four."]
    menu("b.png", "Move up")
    assert story() == ["One.", "[a [1].png]", "", "[b.png]", "Two. Three.\n\nFour."]
    expect(page.get_by_role("button", name="Actions for b.png")).to_be_focused()
    menu("b.png", "Move down")
    assert story() == ["One.", "[a [1].png]", "Two. Three.", "[b.png]", "Four."]
    page.get_by_role("button", name="Actions for b.png").hover()
    # The draft grows a place to drop as the drag starts, so look for the text again after that.
    page.mouse.down()
    first.hover(position={"x": 20, "y": 10})
    expect(page.locator(".composer.moving")).to_be_visible()
    page.wait_for_timeout(50)
    first.hover(position={"x": 20, "y": 3})
    page.mouse.up()
    assert story() == ["", "[b.png]", "One.", "[a [1].png]", "Two. Three.\n\nFour."]
    menu("b.png", "Move to gallery")
    assert story() == ["One.", "[a [1].png]", "Two. Three.\n\nFour."]
    expect(page.locator("#shelf-media .attachment")).to_have_count(1)
    menu("b.png", "Put in message")

    def bundle():
        with page.expect_download() as download:
            save_bundle(page)
        return read(download.value.path())

    assert "![a \\[1\\].png](<attachments/a [1].png>)\n\nTwo. Three.\n\nFour." in bundle()[1]
    menu("a [1].png", "Remove a [1].png")
    assert "One.\n\nTwo. Three." in "\n\n".join(filter(None, story()))
    page.get_by_role("button", name="Delete draft").click()
    page.get_by_role("dialog", name="Delete this draft?").get_by_text("Delete draft", exact=True).click()

    # A site asks for details. Fields depend on answers, and known ones collapse.
    page.evaluate("""async () => {
        const {present} = await import("./embed.js");
        window.sent = [];
        window.collected = 0;
        await present({
          selectedText: "Not needed", message: ["Look:", {file: await picture("start.png")}], fields: {app: "List"},
          delivery: {url: location.origin, visibility: "public", async send(report) { sent.push(report) }},
          suggestions: [{name: "log", async collect() {
            collected++;
            return {file: new File(["canary line"], "app.log", {type: "text/plain"})};
          }}],
          form: [
            {label: "Setup", when: {app: ["List"]}, fields: [
              {name: "platform", label: "Platform", options: ["web", "ios"]},
              {name: "browser", label: "Browser", when: {platform: ["web"]}},
              {name: "device", label: "Device", when: {platform: ["ios"]}},
            ]},
            {label: "Elsewhere", when: {app: ["Other"]}, fields: [{name: "other", label: "Other"}]},
            {label: "More", fields: [
              {name: "steps", label: "Steps", multiline: true},
              {name: "log", label: "App log", why: "Lists <b>titles</b>", file: ["text/plain"], important: true},
              {name: "account", label: "Account", value: "sam", important: true},
            ]},
          ],
        });
    }""")
    assert story() == ["Look:", "[start.png]", ""]
    form = page.locator("#form")
    expect(form.locator("summary")).to_contain_text("Setup")
    expect(form.locator("summary small")).to_contain_text("web, ")
    expect(form).not_to_contain_text("Elsewhere")
    expect(form.get_by_label("Browser")).to_be_hidden()
    form.locator("summary").click()
    expect(form.get_by_label("Device")).to_have_count(0)
    form.get_by_label("Platform").focus()
    form.get_by_label("Platform").select_option("ios")
    expect(form.get_by_label("Platform")).to_be_focused()
    expect(form.get_by_label("Browser")).to_have_count(0)
    form.get_by_label("Device").fill("Phone")
    expect(form.get_by_label("Steps")).to_have_count(0)
    page.get_by_role("button", name="Add Steps").click()
    expect(form.get_by_label("Steps", exact=True)).to_be_focused()
    form.get_by_label("Steps", exact=True).fill("Sort")
    expect(page.locator("#notice")).to_have_text("Anyone can read this report.")
    page.get_by_role("button", name="Send", exact=True).click()
    warn = page.locator(".send-check")
    expect(warn).to_contain_text("Anyone can read what you send")
    expect(warn).to_contain_text("Lists <b>titles</b>")
    expect(warn).not_to_contain_text("Selected text")
    expect(warn.locator("[aria-pressed=true]")).to_have_count(0)
    expect(warn.get_by_role("button", name="Send as is")).to_be_visible()
    assert page.evaluate("collected") == 0
    log = warn.get_by_role("group", name="App log")
    log.locator("summary").click()
    expect(log.locator("pre")).to_have_text("canary line")
    warn.get_by_role("button", name="Leave out App log").click()
    warn.get_by_role("button", name="Include App log").click()
    expect(warn.get_by_role("button", name="Include App log")).to_have_attribute("aria-pressed", "true")
    warn.get_by_role("button", name="Leave out Account").click()
    warn.get_by_role("button", name="Send", exact=True).click()
    page.locator("#details").click()
    expect(page.locator("#submitted")).to_contain_text("Look:\n\n[start.png]", use_inner_text=True)
    fields, result = page.evaluate("""async () => [sent[0].fields, Object.fromEntries(await Promise.all(
        [...sent[0].files].map(async ([path, file]) => [path, file.type.startsWith("image") ? "" : await file.text()])))]""")
    assert page.evaluate("collected") == 1 and len(page.evaluate("sent")) == 1
    assert {"app": "List", "platform": "ios", "device": "Phone", "steps": "Sort"}.items() <= fields.items()
    assert "account" not in fields and "browser" not in fields
    assert result == {"attachments/start.png": "", "data/log.log": "canary line"}
    page.locator("#close").click()

    # Ignoring an important suggestion slows sending down without preventing it.
    page.evaluate("""async () => {
        const {present} = await import("./embed.js");
        await present({
          selectedText: "", message: "Hi", suggestions: [{label: "Log", important: true,
            file: new File(["canary"], "app.log", {type: "text/plain"})}],
          delivery: {url: location.origin, async send(report) { sent.push(report) }},
        });
    }""")
    page.get_by_role("button", name="Send", exact=True).click()
    warn.get_by_role("button", name="Send without it").click()
    expect(page.get_by_role("dialog", name="Feedback sent")).to_be_visible()
    assert page.evaluate("sent[1].files.size") == 0
    page.locator("#details").click()
    page.locator("#close").click()

    # An email needs nothing from whoever gets it. Only the last line mentions UFB.
    page.evaluate("""async () => {
        const {present} = await import("./embed.js");
        document.addEventListener("click", event => {
          if (event.target.protocol !== "mailto:") return;
          event.preventDefault();
          window.mailed = event.target.href;
        }, true);
        await present({
          standalone: true, selectedText: "", message: "The captions freeze.", fields: {app: "Reader", version: "2.4"},
          delivery: {email: "sam@example.org"},
        });
    }""")
    expect(page.locator("#where")).to_contain_text("To sam@example.org")
    who = page.get_by_role("combobox", name="From")
    expect(who).to_have_count(0)
    page.get_by_role("button", name="Add more").click()
    page.get_by_role("button", name="From", exact=True).click()
    expect(who.locator("option")).to_have_text(["Your email address", "Your email address, as…"])
    send = page.get_by_role("button", name="Open email", exact=True)
    send.click()
    expect(page.locator("output")).to_contain_text("Send the email from there")
    mail = urlparse(page.evaluate("mailed"))
    fields = parse_qs(mail.query)
    assert mail.path == "sam@example.org" and fields["subject"] == ["The captions freeze."]
    assert fields["body"][0].startswith("The captions freeze.\r\n\r\nApp: Reader\r\nVersion: 2.4\r\n\r\nSent with UFB: https://")
    expect(page.locator("#security")).to_have_count(0)
    # The line about UFB shows where it will be sent. Leaving it out can be undone.
    signature = page.locator("#signature")
    expect(signature).to_have_text("Sent with UFB: https://ufb.brandonbloom.name/")
    page.get_by_role("button", name="Leave out signature").click()
    expect(signature).to_be_hidden()
    page.get_by_role("button", name="Add more").click()
    page.get_by_role("button", name="Signature", exact=True).click()
    expect(signature).to_be_visible()
    page.get_by_role("button", name="Leave out signature").click()
    page.locator("#files").set_input_files({"name": "note.txt", "mimeType": "text/plain", "buffer": b"private note"})
    with page.expect_download() as download:
        send.click()
    draft = message_from_bytes(Path(download.value.path()).read_bytes(), policy=default)
    assert draft["To"] == "sam@example.org" and draft["Subject"] == "The captions freeze."
    assert "UFB" not in draft.get_body().get_content()
    file, = draft.iter_attachments()
    assert file.get_filename() == "note.txt" and file.get_content().strip() == "private note"
    expect(page.locator("output")).to_contain_text("note.txt")
    expect(page.locator("#message")).to_have_value("The captions freeze.")
    page.locator("dialog.composer").evaluate("dialog => dialog.close()")
    expect(page.locator("dialog.composer")).to_have_count(0)

    # From stays hidden until it matters, and then says what the receiver learns.
    page.evaluate("""async () => {
        const {present} = await import("./embed.js");
        window.sent = [];
        window.show = extra => present({
          selectedText: "", message: "Sample",
          ...extra, delivery: {send: async report => { sent.push(report.fields); }, ...extra?.delivery},
        });
        await show();
    }""")
    expect(who).to_have_count(0)
    page.get_by_role("button", name="Add more").click()
    page.get_by_role("button", name="From", exact=True).click()
    expect(who).to_be_focused()
    who.select_option("A name…")
    page.get_by_label("Name", exact=True).fill("  Night   shift ")
    page.locator("#send").click()
    page.get_by_role("dialog", name="Feedback sent").wait_for()
    page.locator("dialog.composer").evaluate("dialog => dialog.close()")
    expect(page.locator("dialog.composer")).to_have_count(0)
    page.evaluate("show()")
    page.get_by_role("button", name="Add more").click()
    page.get_by_role("button", name="From", exact=True).click()
    who.select_option("Anonymous")
    page.locator("#send").click()
    page.get_by_role("dialog", name="Feedback sent").wait_for()
    page.locator("dialog.composer").evaluate("dialog => dialog.close()")
    expect(page.locator("dialog.composer")).to_have_count(0)
    assert page.evaluate("sent.map(fields => fields.from)") == ["Night shift", "anonymous"]

    # Someone who is signed in to the site sees that, and gets no promise that it would break.
    page.evaluate("""show({fields: {from: "Anonymous"}, delivery: {from: "sam@example.org"}})""")
    expect(page.locator("#from")).to_contain_text("can’t be anonymous")
    page.locator("#send").click()
    expect(page.locator("output")).to_contain_text("can’t be anonymous")
    assert len(page.evaluate("sent")) == 2
    who.select_option("sam@example.org")
    expect(who.locator("option")).to_have_text(["sam@example.org", "sam@example.org, as…"])
    page.locator("#send").click()
    page.get_by_role("dialog", name="Feedback sent").wait_for()
    assert page.evaluate("'from' in sent[2]") is False
    page.locator("dialog.composer").evaluate("dialog => dialog.close()")
    expect(page.locator("dialog.composer")).to_have_count(0)

    # An owner can name a separate place for security problems. A public form then offers it.
    page.evaluate("""async () => {
        const {present} = await import("./embed.js");
        window.sent = [];
        await present({
          selectedText: "", message: "Anyone can open my board",
          delivery: {visibility: "public", security: "security@example.org", send: async report => { sent.push(report.fields); }},
        });
    }""")
    page.locator("#send").click()
    page.locator(".send-check").get_by_role("button", name="Report it privately").click()
    panel = page.get_by_role("region", name="Security problem")
    expect(panel).to_contain_text("This goes to security@example.org.")
    page.evaluate("window.mailed = undefined")
    send.click()
    page.wait_for_function("window.mailed")
    assert "Security: yes" in parse_qs(urlparse(page.evaluate("mailed")).query)["body"][0]
    panel.get_by_role("button", name="Not a security problem").click()
    expect(panel).to_have_count(0)
    page.locator("#more").click()
    page.get_by_role("button", name="This is a security problem").click()
    expect(panel).to_be_visible()
    panel.get_by_role("button", name="Not a security problem").click()
    page.locator("#send").click()
    page.locator(".send-check .send").click()
    expect(page.get_by_role("dialog", name="Feedback sent")).to_be_visible()
    assert page.evaluate("sent.map(fields => fields.security ?? null)") == [None]
    page.keyboard.press("Escape")
    expect(page.locator("dialog.composer")).to_have_count(0)
    # A draft saves itself. Closing the form keeps it, with its files and comments, and opening it brings it back.
    page.set_viewport_size({"width": 900, "height": 800})
    page.evaluate("""() => {
        window.again = async (extra = {}) => {
          const {present} = await import("./embed.js");
          await present({selectedText: "", fields: {app: "Keeper"}, form: [{label: "Setup", fields: [{name: "steps", label: "Steps"}]}],
            delivery: {send: async () => {}}, ...extra});
        };
        window.saved = () => new Promise(resolve => {
          const open = indexedDB.open("ufb-drafts");
          open.onsuccess = () => {
            const tx = open.result.transaction(["drafts", "files"]);
            const all = tx.objectStore("drafts").getAll(), files = tx.objectStore("files").count();
            tx.oncomplete = () => {
              open.result.close();
              resolve([all.result.filter(draft => JSON.parse(draft.beginning)[0] === "Keeper").length, files.result]);
            };
          };
        });
        return again();
    }""")
    message = page.locator("#message")
    expect(page.get_by_role("button", name="Delete draft")).to_be_hidden()
    message.fill("Keep me")
    before = page.evaluate("saved()")[1]
    page.locator("#files").set_input_files({"name": "note.txt", "mimeType": "text/plain", "buffer": b"kept"})
    page.get_by_role("button", name="Add Steps").click()
    page.get_by_label("Steps", exact=True).fill("One")
    page.locator("#close").click()
    expect(page.locator("dialog.composer")).to_have_count(0)
    assert page.evaluate("saved()") == [1, before + 1]
    page.evaluate("again()")
    expect(message).to_have_value("Keep me")
    expect(page.locator("#items pre")).to_have_text("kept")
    expect(page.get_by_label("Steps", exact=True)).to_have_value("One")
    # Other words, such as an app's own error, start a draft of their own.
    page.locator("#close").click()
    page.evaluate("again({message: 'Error 5'})")
    expect(message).to_have_value("Error 5")
    page.wait_for_timeout(200)
    expect(message).to_have_value("Error 5")
    page.locator("#close").click()
    # Another tab has the draft open, so this one starts empty.
    page.evaluate("""() => new Promise(resolve => {
        const open = indexedDB.open("ufb-drafts");
        open.onsuccess = () => {
          const all = open.result.transaction("drafts").objectStore("drafts").getAll();
          all.onsuccess = () => {
            open.result.close();
            const {id} = all.result.find(draft => JSON.stringify(draft).includes("Keep me"));
            navigator.locks.request("ufb-draft " + id, () => new Promise(done => { window.letGo = done; resolve(); }));
          };
        };
    })""")
    page.evaluate("again()")
    page.wait_for_timeout(200)
    expect(message).to_have_value("")
    page.locator("#close").click()
    page.evaluate("letGo()")
    page.evaluate("again()")
    expect(message).to_have_value("Keep me")
    # Sending removes it.
    page.locator("#send").click()
    page.get_by_role("dialog", name="Feedback sent").wait_for()
    page.keyboard.press("Escape")
    expect(page.locator("dialog.composer")).to_have_count(0)
    assert page.evaluate("saved()") == [0, before]
    # So does deleting it, or thirty days.
    page.evaluate("again()")
    message.fill("Old")
    page.locator("#close").click()
    expect(page.locator("dialog.composer")).to_have_count(0)
    assert page.evaluate("saved()")[0] == 1
    page.evaluate("""() => {
        window.now = Date.now;
        Date.now = () => now() + 31 * 864e5;
        return again();
    }""")
    page.wait_for_timeout(200)
    expect(message).to_have_value("")
    assert page.evaluate("saved()")[0] == 0
    page.evaluate("Date.now = now")
    page.locator("#close").click()
    # Where the browser keeps nothing, closing asks first.
    page.evaluate("""() => {
        IDBFactory.prototype.open = () => { throw new DOMException("No storage", "SecurityError"); };
        return again();
    }""")
    message.fill("Gone on close")
    page.locator("#close").click()
    expect(page.get_by_role("dialog", name="Delete this draft?")).to_be_visible()
    page.get_by_role("dialog", name="Delete this draft?").get_by_text("Delete draft", exact=True).click()
    expect(page.locator("dialog.composer")).to_have_count(0)
    # Without HTTPS, as on a home network, drafts and reports still get their IDs.
    plain = browser.new_page()
    plain.set_default_timeout(5000)
    plain.on("pageerror", lambda error: errors.append(str(error)))
    plain.route("**/*", lambda route: serve(route) if route.request.url.startswith("https:") else
                route.fulfill(path=web / urlparse(route.request.url).path[1:], content_type="text/javascript")
                if route.request.url.endswith(".js") else route.fulfill(content_type="text/html", body="<p>Player</p>"))
    plain.goto("http://player.invalid/")
    assert plain.evaluate("!isSecureContext && !crypto.randomUUID")
    plain.evaluate("""async () => {
        window.keys = [];
        window.addEventListener("keydown", event => keys.push(event.key));
        window.open = () => import("./embed.js").then(({ present }) => present({
            delivery: { send: report => { window.sent = report; return Promise.resolve({}); } },
        }));
        await open();
    }""")
    note = plain.get_by_role("textbox", name="Message")
    note.fill("Audio stops")
    note.press("m")
    # The page's shortcuts don't hear what is typed in the form.
    assert plain.evaluate("keys") == []
    plain.locator("#send").click()
    plain.get_by_role("dialog", name="Feedback sent").wait_for()
    assert re.fullmatch(r"[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}", plain.evaluate("sent.fields.id"))
    plain.keyboard.press("Escape")
    # The form looks dark on a page that is always dark, whatever the system says, and light on one that is always light.
    background = "() => getComputedStyle(document.querySelector('[data-ufb-composer]').shadowRoot.querySelector('dialog')).backgroundColor"
    for system, page_scheme, color in [
        ("light", "dark", "rgb(31, 34, 38)"), ("dark", "light", "rgb(255, 255, 255)"),
        ("dark", "light dark", "rgb(31, 34, 38)"), ("dark", "normal", "rgb(31, 34, 38)"), ("light", "normal", "rgb(255, 255, 255)"),
    ]:
        plain.emulate_media(color_scheme=system)
        plain.evaluate("async scheme => { document.documentElement.style.colorScheme = scheme; await open(); }", page_scheme)
        assert plain.evaluate(background) == color, (system, page_scheme)
        plain.locator("#close").click()
    assert not errors, errors
    browser.close()
