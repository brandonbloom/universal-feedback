"""Exercise local Web SDK review in Chromium with an intercepted synthetic origin."""

import hashlib
import yaml
import json
import os
from pathlib import Path
from zipfile import ZipFile

from playwright.sync_api import expect, sync_playwright

web = Path(__file__).resolve().parents[1]


def save_bundle(page):
    if page.locator("#more").is_visible():
        page.locator("#more").click()
    page.locator("#export").click()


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
    failed.locator("#add-tool").click()
    failed.locator("#record").click()
    failed.get_by_text("Capture unavailable.", exact=False).wait_for()
    expect(failed.locator("#message")).to_have_value("Keep this draft")
    expect(failed.locator("#send")).to_be_enabled()
    assert not failed.evaluate("window.requested")
    failed.close()

    page.goto("https://sample.invalid/")
    requests = []
    page.on("request", lambda request: requests.append(request.url.removeprefix("https://sample.invalid/")))
    page.evaluate("async () => { await import('./embed.js') }")
    assert requests == ["embed.js", "selection.js"], requests
    discard = page.get_by_role("dialog", name="Discard feedback?")
    page.evaluate("""async () => {
        const {present} = await import("./embed.js");
        await present({exportOnly: true});
    }""")
    assert set(requests) == {
        "embed.js", "selection.js", "composer.js", "draft-fields.js", "client.js",
        "send-checks.js", "routes.js",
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
    page.locator("#items .handle").click()
    page.get_by_role("button", name="Move to gallery").click()
    page.locator("#items .handle").click()
    page.get_by_role("button", name="Insert inline").click()
    page.locator("#items .handle").click()
    page.get_by_role("button", name="Annotate", exact=True).click()
    editor = page.locator(".media-editor")
    editor.get_by_text("Add center pin").click()
    editor.get_by_label("Comment 1", exact=True).fill("Discard this change")
    editor.get_by_text("Cancel").click()
    expect(page.locator("#items ol")).to_have_count(0)
    page.get_by_role("button", name="Remove paste.png").click()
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
    page.locator("#add-tool").click()
    page.locator("#record").click()
    page.get_by_role("dialog", name="Recording screen").get_by_text("Cancel", exact=True).click()
    assert requests.count("collect.js") == 1
    expect(page.locator("#items video")).to_have_count(0)
    page.locator("#add-tool").click()
    page.locator("#record").click()
    page.get_by_text("Stop recording").wait_for()
    page.evaluate("framesReady")
    page.get_by_text("Stop recording").click()
    expect(page.locator("#items video")).to_have_js_property("videoWidth", 80)
    assert page.evaluate("track.readyState") == "ended"
    page.locator("#items .handle").click()
    page.get_by_role("button", name="Annotate", exact=True).click()
    editor.get_by_text("Comment here").click()
    editor.get_by_label("Comment 1", exact=True).fill("First frame")
    editor.get_by_text("Done").click()
    expect(page.locator("#items ol")).to_have_text("0s · First frame")
    page.locator("#message").fill("Playback test")
    with page.expect_download() as download:
        save_bundle(page)
    with ZipFile(download.value.path()) as archive:
        sent = yaml.safe_load(archive.read("feedback.yaml"))
        video, notes = sent["artifacts"]
        assert notes["name"] == "annotations.json"
        comment, = json.loads(archive.read("artifacts/" + notes["id"]))["comments"]
        assert comment["artifactId"] == video["id"]
        assert comment["time"] == {"start": "0s"}
        assert comment["comment"] == "First frame"
    page.locator("#message").fill("")
    page.locator("#items button[aria-label^=Remove]").first.click()
    composer = page.get_by_role("dialog", name="Create feedback")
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
    with ZipFile(exported.value.path()) as archive:
        artifacts = yaml.safe_load(archive.read("feedback.yaml"))["artifacts"]
        assert [archive.read("artifacts/" + f["id"]) for f in artifacts] == [b"one.txt", b"two.txt"]
    page.get_by_role("button", name="Remove two.txt").click()
    page.mouse.click(1, 1)
    expect(discard.get_by_text("Keep draft open")).to_be_focused()
    drop(discard.get_by_text("Keep draft open"), ["locked.txt"])
    page.keyboard.press("Escape")
    expect(discard).to_have_count(0)
    expect(page.locator("#items pre")).to_have_text("one.txt")
    page.keyboard.press("Escape")
    discard.get_by_text("Discard", exact=True).click()
    expect(page.locator("#close")).to_have_count(0)
    expect(composer).to_have_count(0)
    page.evaluate("""async () => {
        const {present} = await import("./embed.js");
        const {outline, jsonEvidence} = await import("./collect.js");
        window.sent = [];
        await present({
          subject: "canary timeout", subjectSource: "generated",
          message: "canary failed", app: "Sample", component: "Player",
          reportingApp: "Sample", reportingAppVersion: "1.2.0", client: {
            base: location.origin,
            async submit(manifest) { sent.push(manifest); return {id: manifest.id} },
            async resume() {},
          },
          collectors: [
            {label: "Outline", collect: outline},
            {label: "Slow", collect: () => new Promise(resolve => {
              window.finish = () => resolve(jsonEvidence("late", ["canary"]));
            })},
          ]
        });
    }""")
    page.locator("#generated").wait_for()
    details_keys = {"app", "component", "reportingApp", "reportingAppVersion"}
    context = page.get_by_role("checkbox", name="Include page details", exact=True)
    expect(page.locator("#items input[type=checkbox]")).to_have_count(1)
    expect(context).to_have_accessible_description("Sample 1.2.0 / Player")
    assert context.is_checked()
    warning = page.get_by_text("Check files and media metadata", exact=False)
    assert not warning.is_visible()
    page.locator("#add-tool").click()
    page.get_by_text("+ Outline").click()
    warning.wait_for()
    page.locator("input[type=file]").set_input_files(
        {"name": "binary.bin", "mimeType": "application/octet-stream", "buffer": b"sample"}
    )
    privacy = page.locator("#privacy summary")
    identifier = page.get_by_label("Identifier to remove")
    expect(identifier).to_be_hidden()
    privacy.click()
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
        with ZipFile(download.value.path()) as archive:
            return yaml.safe_load(archive.read("feedback.yaml")), archive.testzip()

    original, bad = save()
    assert page.evaluate("sessionStorage.length") == 0
    assert original["subject"] == "canary timeout" and original["subjectSource"] == "generated"
    assert bad is None and original["app"] == "Sample"
    assert original["component"] == "Player"
    context.uncheck()
    assert context.evaluate("el => el === el.getRootNode().activeElement")
    without_context, _ = save()
    assert details_keys.isdisjoint(without_context)
    assert original["id"] != without_context["id"]
    context.check()
    original, _ = save()
    assert original["app"] == "Sample" and original["component"] == "Player"
    assert original["reportingApp"] == "Sample" and original["reportingAppVersion"] == "1.2.0"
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
    page.get_by_text("+ Slow").click()
    page.get_by_text("Preview scrub").click()
    page.get_by_text("Apply changes").click()
    page.evaluate("finish()")
    with page.expect_download() as event:
        save_bundle(page)
    with ZipFile(event.value.path()) as archive:
        manifest = yaml.safe_load(archive.read("feedback.yaml"))
        assert manifest["id"] != original["id"] and details_keys.isdisjoint(manifest)
        expect(context).not_to_be_checked()
        assert manifest["subject"] == "[removed] timeout" and "subjectSource" not in manifest
        assert manifest["message"] == "[removed] failed"
        assert len(manifest["artifacts"]) == 2
        for item in manifest["artifacts"]:
            body = archive.read("artifacts/" + item["id"])
            assert b"canary" not in body and "canary" not in item["name"]
            assert hashlib.sha256(body).hexdigest() == item["sha256"]
            if item["profile"] == "page-outline":
                assert json.loads(body) == [{"tag": "p", "text": "Visible"}]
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
    expect(success.locator("#reference code")).to_have_text(manifest["id"][:8])
    expect(success.locator("#reference span")).to_have_text(manifest["id"])
    expect(success.locator("#reference span")).to_be_visible()
    expect(success.locator("#reference code")).to_have_css("user-select", "all")
    expect(page.locator("#where")).to_be_hidden()
    expect(success.get_by_role("button")).to_have_count(1)
    expect(success.get_by_role("button", name="Done")).to_be_focused()
    page.keyboard.press("Enter")
    expect(success).to_have_count(0)
    assert json.loads(page.evaluate("JSON.stringify(sent)")) == [manifest]
    page.set_viewport_size({"width": 320, "height": 640})
    page.evaluate("""async () => {
        const { present } = await import("./embed.js");
        let attempts = 0;
        await present({
          selectedText: "", message: "Check the docs",
          app: "Guide", component: "Search", reportingApp: "Web", reportingAppVersion: "2",
          delivery: {
            url: "https://example.invalid/ufb/form",
            organization: "Company <b>display only</b>", name: "Support",
            notice: "Public <b>issue</b>",
            async send(report) {
              if (report.app || report.component || report.reportingApp || report.reportingAppVersion)
                throw Error("Page details leaked");
              if (++attempts === 1) throw Error("Delivery failed");
            },
          },
        });
    }""")
    expect(context).to_have_accessible_description("Guide / Search · Web 2")
    context.uncheck()
    page.get_by_role("button", name="Send", exact=True).click()
    expect(page.locator("output")).to_have_text("Delivery failed")
    expect(context).to_be_disabled()
    drop(page.locator("#notice"), ["locked.txt"])
    expect(page.locator("#items pre")).to_have_count(0)
    page.mouse.click(1, 1)
    discard.get_by_text("Keep draft open").click()
    expect(page.locator("#where")).to_have_count(0)
    expect(page.locator("#notice")).to_have_text("Public <b>issue</b>")
    expect(page.locator("#notice b")).to_have_count(0)
    page.get_by_role("button", name="Retry delivery").click()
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
    checks = page.get_by_role("dialog", name="Send checks")
    expect(checks).to_contain_text("https://example.invalid")
    expect(checks).to_contain_text("potentially sensitive text")
    expect(checks).not_to_contain_text("private@example.invalid")
    checks.get_by_text("Cancel", exact=True).click()
    assert page.evaluate("sent.length") == 1
    expect(page.locator("#subject")).to_have_value("private@example.invalid")
    page.locator("#close").click()
    discard.get_by_text("Discard", exact=True).click()
    expect(page.locator("#close")).to_have_count(0)
    page.evaluate("""async () => {
        const { present } = await import("./embed.js");
        getSelection().selectAllChildren(document.querySelector("p"));
        await present({
          message: "See attached screenshot",
          sendChecks: [{ id: "proof", whenContains: "see", ifMissing: "file", message: "<b>Add evidence?</b>" }],
          client: {base: location.origin, async submit(m) { sent.push(m) }, async resume() {}},
        });
    }""")
    expect(page.locator("#suggestions pre")).to_have_text("Visible")
    warn = page.get_by_role("dialog", name="Send checks")
    page.get_by_role("button", name="Send", exact=True).click()
    expect(warn).to_contain_text("a screenshot")
    expect(warn).to_contain_text("Selected text")
    expect(warn).to_contain_text("App · <b>Add evidence?</b>")
    expect(warn.locator("b")).to_have_count(0)
    warn.get_by_text("Cancel", exact=True).click()
    assert page.evaluate("sent.length") == 1
    expect(page.get_by_label("Message", exact=True)).to_be_enabled()
    save_bundle(page)
    expect(warn).to_contain_text("App · <b>Add evidence?</b>")
    warn.get_by_text("Cancel", exact=True).click()
    page.get_by_role("button", name="Send", exact=True).click()
    warn.get_by_text("Continue", exact=True).click()
    expect(details).to_be_visible()
    page.keyboard.press("Escape")
    expect(success).to_have_count(0)
    assert page.evaluate("sent.length") == 2
    assert page.evaluate("sent[1].artifacts") == []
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
    expect(page.locator("#suggestions pre")).to_have_text("<secret> 🪐")
    with page.expect_download() as download:
        save_bundle(page)
        expect(warn).to_contain_text("Selected text")
        warn.get_by_text("Continue", exact=True).click()
    with ZipFile(download.value.path()) as archive:
        assert archive.namelist() == ["feedback.yaml"]
        assert b"secret" not in archive.read("feedback.yaml")
    save_bundle(page)
    warn.get_by_text("Add selected text").click()
    expect(page.locator("#include")).to_have_attribute("aria-pressed", "true")
    page.locator("#exclude").click()
    page.locator("#include-all").click()
    expect(page.locator("#include")).to_have_attribute("aria-pressed", "true")
    page.locator("#exclude").click()
    assert not save()[0]["artifacts"]
    page.locator("#include").click()
    with page.expect_download() as download:
        save_bundle(page)
    assert download.value.suggested_filename == "typed-subject.ufb"
    with ZipFile(download.value.path()) as archive:
        sent = yaml.safe_load(archive.read("feedback.yaml"))
        assert sent["subject"] == "Typed subject" and "subjectSource" not in sent
        artifact, = sent["artifacts"]
        assert artifact["name"] == "selection.txt" and artifact["mediaType"] == "text/plain"
        assert archive.read("artifacts/" + artifact["id"]).decode() == "<secret> 🪐"
    page.locator("#exclude-all").click()
    assert not save()[0]["artifacts"]
    page.locator("#include").click()
    privacy.click()
    identifier.fill("secret")
    page.locator("#scrub").click()
    page.locator("#apply").click()
    expect(page.locator("#suggestions")).to_be_hidden()
    expect(page.locator("#items pre")).to_have_text("<[removed]> 🪐")
    page.locator("#close").click()
    discard.get_by_text("Discard", exact=True).click()
    expect(page.locator("#close")).to_have_count(0)

    # Entering the editor temporarily releases modal focus. A host that
    # observes dismissal must see only the final close, even after retries.
    page.evaluate("""async () => {
        const { present } = await import("./embed.js");
        window.closes = 0;
        window.deliveries = [];
        const dialog = await present({
            selectedText: "", visualFeedback: {design: true},
            app: "List", component: "Search", reportingApp: "Reporter", reportingAppVersion: "1.2.0",
            separateReportingApp: true,
            delivery: {url: location.origin, async send(report) {
                deliveries.push([report.id, await report.files[0].file.text()]);
                if (deliveries.length === 1) throw Error("Receipt lost");
            }},
        });
        dialog.addEventListener("close", () => closes++, {once: true});
    }""")
    expect(page.locator("#where")).to_have_text("To: https://sample.invalid")
    expect(privacy).to_be_hidden()
    expect(page.locator("#reporting-app")).to_have_text("Reporter 1.2.0")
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
    original, _ = save()
    assert "app" not in original and original["reportingApp"] == "Reporter"
    assert original["reportingAppVersion"] == "1.2.0"
    assert original["artifacts"][0]["profile"] == "annotations"
    annotate.click()
    editor.locator("#cancel").click()
    assert save()[0] == original
    annotate.click()
    editor.locator("#list button").click()
    editor.locator("#note").fill("Make this larger")
    editor.locator("#save").click()
    editor.locator("#done").click()
    expect(page.locator("#annotations li")).to_contain_text("Make this larger")
    page.mouse.click(1, 1)
    discard.get_by_text("Keep draft open").click()
    updated, _ = save()
    assert updated["id"] != original["id"]
    assert page.evaluate("closes") == 0
    page.clock.install()
    page.emulate_media(reduced_motion="reduce")
    page.locator("#send").click()
    page.locator("#retry").click()
    expect(success).to_be_visible()
    first, second = page.evaluate("deliveries")
    assert first == second and first[0] == updated["id"]
    comment, = json.loads(first[1])["comments"]
    assert comment["comment"] == "Make this larger"
    assert set(comment) == {"id", "comment", "page"}
    assert set(comment["page"]) == {"viewport", "selector"}
    expect(details).to_have_text("#4")
    details.hover()
    page.clock.fast_forward(3200)
    page.wait_for_function("closes === 1")
    expect(success).to_have_count(0)
    page.evaluate("""async () => {
        const { present } = await import("./embed.js");
        const dialog = await present({
            selectedText: "", message: "Example <b>text</b>",
            delivery: {url: location.origin, async send() {return {id: "item-12"}}},
        });
        dialog.addEventListener("close", () => closes++);
    }""")
    page.locator("#send").click()
    expect(details).to_have_text("#5")
    details.click()
    page.clock.fast_forward(3500)
    expect(success.locator("#submitted")).to_have_text("Example <b>text</b>")
    expect(success.locator("#submitted b")).to_have_count(0)
    assert page.evaluate("Object.values(sessionStorage)") == ["5"]
    expect(success.locator("#reference code")).to_have_text("item-12")
    expect(success.locator("#reference span")).to_have_count(0)
    page.locator("#close").click()
    page.wait_for_function("closes === 2")
    page.clock.fast_forward(3500)
    assert page.evaluate("closes") == 2
    assert not errors, errors
    browser.close()
