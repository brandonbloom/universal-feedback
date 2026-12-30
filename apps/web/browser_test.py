"""Run from the repository root with the development dependencies installed."""

from email import policy
from email.parser import BytesParser
import json
import os
import re
import socket
import subprocess
import tempfile
import zipfile
from pathlib import Path

import httpx
import yaml
from playwright.sync_api import expect, sync_playwright

ROOT = Path(__file__).resolve().parents[2]
CORS = {"Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "Content-Type"}


def unpack(path):
    """Return a report's details, message and files."""
    data, files = Path(path).read_bytes(), {}
    if data.startswith(b"PK"):
        with zipfile.ZipFile(path) as archive:
            assert archive.testzip() is None
            files = {name: archive.read(name) for name in archive.namelist()}
        data = files.pop("feedback.md")
    _, head, message = data.decode().split("---\n", 2)
    return yaml.load(head, Loader=yaml.BaseLoader), message, files


def source(page, base):
    """Serve the source files on the receiver's own origin."""
    def fulfill(route):
        path = route.request.url.removeprefix(base).split("?")[0].split("#")[0]
        name = path.replace("/app/", "/apps/web/", 1)
        route.fulfill(path=ROOT / (name + "index.html" if name.endswith("/") else name).lstrip("/"))

    page.route(base + "/app/**", fulfill)
    page.route(base + "/web/**", fulfill)


def exercise(browser, base, folder):
    page = browser.new_context().new_page()
    page.set_default_timeout(4000)
    requests, errors = [], []
    page.on("pageerror", lambda error: errors.append(str(error)))
    page.on("request", lambda r: requests.append((r.method, r.url))
            if re.search(r"/(feedback|reports|up)\b", r.url.removeprefix(base)) else None)
    source(page, base)
    page.add_init_script("""navigator.mediaDevices.getDisplayMedia = async () => {
        throw Error("Permission denied");
    }""")
    page.goto(base + "/app/")
    ui = page.locator

    def actions(name):
        return page.get_by_role("button", name="Actions for " + name)

    def agree(name):
        page.locator("dialog.ask").get_by_role("button", name=name).click()
        expect(page.locator("dialog.ask")).to_have_count(0)

    def about(text):
        ui(".about-button").click()
        expect(ui(".about")).to_contain_text(text)
        page.keyboard.press("Escape")

    def add_subject(text):
        ui("#subject").fill(text)

    def route(domain):
        ui("#to").fill(domain)

    def look_up(domain):
        route(domain)
        ui("#to").press("Enter")

    page.emulate_media(color_scheme="dark")
    expect(ui("#composer")).to_have_css("background-color", "rgb(31, 34, 38)")
    page.emulate_media(color_scheme="light")
    expect(ui("#composer")).to_have_css("background-color", "rgb(255, 255, 255)")
    expect(ui("#target")).to_be_hidden()
    about("Local demo")
    expect(ui("#send")).to_be_disabled()
    expect(ui("#clear")).to_be_hidden()
    expect(ui("#to")).to_have_value("Local demo")
    icon = ui(".destination-icon")
    expect(icon).to_have_accessible_name("Local demo")
    expect(icon).to_be_visible()
    with page.expect_file_chooser() as chooser:
        page.get_by_role("button", name="Attach files").click()
    chooser.value.set_files([])
    assert ui("#message").evaluate("""el => {
        const clipboardData = new DataTransfer();
        clipboardData.items.add(new File(["example"], "paste.png", {type:"image/png"}));
        return !el.dispatchEvent(new ClipboardEvent("paste", {
            clipboardData, bubbles:true, cancelable:true,
        }));
    }""")
    # One pasted picture goes where the person is writing.
    expect(ui("#story .placed img")).to_have_attribute("alt", "paste.png")
    actions("paste.png").click()
    page.get_by_role("button", name="Remove paste.png").click()
    expect(ui(".placed")).to_have_count(0)
    def drop():
        assert ui("#message").evaluate("""el => {
            const transfer = new DataTransfer();
            for (const name of ["one.txt", "two.txt"])
                transfer.items.add(new File([name], name, {type: "text/plain"}));
            return !el.dispatchEvent(new DragEvent("drop", {
                dataTransfer: transfer, bubbles: true, cancelable: true,
            }));
        }""")

    drop()
    expect(ui("#items bdi")).to_have_text(["one.txt", "two.txt"])
    expect(ui("#items summary").first).to_have_text("Files · 2")
    expect(ui("#items .line small").first).to_have_text("7 B")
    for _ in range(2):
        ui("#items button[aria-label^=Remove]").first.click()
    expect(ui("#items")).to_be_empty()
    ui("#shoot").click()
    ui("#capture").click()
    expect(ui("#status")).to_contain_text("Permission denied")
    ui("#message").fill("See attached screenshot")
    # The logo survives the styles that the shared parts add.
    assert ui("header .mark").first.bounding_box()["width"] > 40
    warning = page.locator(".send-check")
    ui("#send").click()
    warning.get_by_text("Back to draft", exact=True).click()
    assert not requests
    ui("#more").click()
    ui("#save").click()
    warning.get_by_text("Back to draft", exact=True).click()
    expect(ui("#message")).to_have_value("See attached screenshot")
    ui("#shoot").click()
    ui("#record").click()
    expect(ui("#status")).to_contain_text("Permission denied")
    page.evaluate("""() => {
      navigator.mediaDevices.getDisplayMedia = async options => {
        if (options.audio !== false) throw Error("Unexpected audio");
        const canvas = document.createElement("canvas");
        canvas.width = canvas.height = 80;
        const ctx = canvas.getContext("2d");
        const stream = canvas.captureStream(10);
        const track = stream.getVideoTracks()[0];
        window.track = track;
        let painted = 0;
        let framesReady;
        window.sampleFrames = new Promise(resolve => { framesReady = resolve; });
        const timer = setInterval(() => {
          if (track.readyState === "ended") clearInterval(timer);
          ctx.fillRect(0, 0, ++painted, 5);
          if (painted === 5) framesReady();
        }, 60);
        return stream;
      };
    }""")
    ui("#shoot").click()
    ui("#record").click()
    page.get_by_role("dialog", name="Recording screen").get_by_text("Cancel", exact=True).click()
    expect(ui("#story video")).to_have_count(0)
    assert page.evaluate("track.readyState") == "ended"
    ui("#shoot").click()
    ui("#record").click()
    page.evaluate("window.sampleFrames")
    page.get_by_text("Stop recording").click()
    expect(ui("#story video")).to_have_js_property("videoWidth", 80)
    assert page.evaluate("track.readyState") == "ended"
    ui("#message").fill("See attached screen recording")
    with page.expect_download() as recording:
        ui("#more").click()
        ui("#save").click()
    clip, = unpack(recording.value.path())[2].values()
    actions("recording").click()
    page.get_by_role("button", name="Annotate", exact=True).click()
    ui(".media-editor").get_by_text("Comment here").click()
    ui(".media-editor textarea").fill("Keep this note")
    ui(".media-editor").get_by_text("Done").click()
    expect(ui("#composer .attachment ol li")).to_contain_text("Keep this note")
    add_subject("Video draft")
    ui("#more").click()
    page.keyboard.press("Escape")
    expect(ui("#more")).to_be_focused()
    expect(ui("#actions")).to_be_hidden()
    # Every draft saves itself and comes back, with its files.
    page.reload()
    expect(ui("#message")).to_have_value("See attached screen recording")
    ui("#open").click()
    expect(ui("#delete-all")).to_be_hidden()
    ui("#resume").get_by_text("Video draft").click()
    # Only one tab saves, so two can’t overwrite each other.
    other = page.context.new_page()
    source(other, base)
    other.goto(page.url)
    expect(other.locator("#storage")).to_have_text("Not saving. Studio is open in another tab.")
    expect(other.locator("#message")).to_have_value("")
    other.locator("#message").fill("Elsewhere")
    other.close()
    expect(ui("#subject")).to_have_value("Video draft")
    expect(ui("#composer .attachment ol li")).to_contain_text("Keep this note")
    actions("recording").click()
    page.get_by_role("button", name="Annotate", exact=True).click()
    ui(".media-editor").get_by_label("Remove comment 1").click()
    ui(".media-editor").get_by_text("Done").click()
    expect(ui("#composer .attachment ol")).to_have_count(0)
    expect(ui("#composer video")).to_have_js_property("videoWidth", 80)
    assert not requests
    ui("#clear").click()
    agree("Delete draft")
    page.reload()
    expect(ui("#message")).to_have_value("")
    add_subject("Example")
    ui("#message").fill("Synthetic <script>alert(1)</script>")
    ui("#files").set_input_files(dict(name="sample.txt", mimeType="text/plain", buffer=b"x" * 1048580))
    with page.expect_download() as download:
        ui("#more").click()
        ui("#save").click()
    path = folder / "report.ufb"
    assert download.value.suggested_filename == "example.ufb"
    download.value.save_as(path)
    fields, text, files = unpack(path)
    assert fields["subject"] == "Example" and list(files) == ["attachments/sample.txt"]
    bad = folder / "bad.ufb"
    bad.write_bytes(path.read_bytes().replace(b"xxxx", b"yyyy", 1))
    ui("#bundle").set_input_files(bad)
    expect(ui("#status")).to_contain_text("is damaged")
    ui("#bundle").set_input_files(path)
    agree("Keep writing")
    expect(ui("#title")).to_have_text("New feedback")
    ui("#bundle").set_input_files(path)
    agree("Delete draft")
    expect(ui("#title")).to_have_text("Saved report")
    expect(ui("#title")).to_be_focused()
    expect(ui("#toolbar")).to_be_hidden()
    expect(ui("#subject")).to_have_value("Example")
    expect(ui("#subject")).not_to_be_editable()
    ui("#metadata summary").click()
    expect(ui("#json")).to_contain_text(fields["id"])
    drop()
    expect(ui("#status")).to_contain_text("Edit as new draft")
    expect(ui("#items bdi")).to_have_text(["sample.txt"])
    assert not requests
    # An answer that gets lost must not make a second report.
    page.route(base + "/feedback", lambda route: (route.fetch(), route.abort()), times=1)
    ui("#send").click()
    expect(ui("#status")).to_contain_text("connect")
    expect(ui("#send")).to_have_text("Retry")
    page.reload()
    expect(ui("#message")).to_have_value(text)
    ui("#send").click()
    expect(ui("#status")).to_have_text("Feedback #1 sent", use_inner_text=True)
    ui("#status button").first.click()
    expect(ui("#status code")).to_have_text("#1")
    ui("#message").fill("Next report")
    add_subject("Next subject")
    ui("#files").set_input_files(dict(name="next.txt", mimeType="text/plain", buffer=b"next"))
    expect(ui("#items")).to_contain_text("next.txt")
    ui("#open").click()
    expect(ui("#history")).to_contain_text("ExampleLocal demo · ")
    expect(ui("#resume")).to_contain_text("Next subject")
    # Keep the draft accessible while the local receiver is slow.
    page.evaluate("""() => {
        const original = window.fetch;
        window.fetch = (url, options) => {
            window.fetch = original;
            return new Promise((resolve, reject) => {
                options.signal.addEventListener("abort", () => {
                    document.body.dataset.cancelled = "true";
                    reject(new Error("Closed"));
                });
            });
        };
    }""")
    ui("#history button").click()
    expect(ui("#progress")).to_contain_text("Loading feedback")
    ui("#close").click()
    expect(ui("body")).to_have_attribute("data-cancelled", "true")
    expect(ui("#message")).to_have_value("Next report")
    ui("#open").click()
    page.route("**/reports/*", lambda route: route.fulfill(status=500), times=1)
    ui("#history button").click()
    expect(ui("#heading")).to_have_text("Example")
    expect(ui("#progress")).to_contain_text("Couldn’t load this report")
    expect(ui("#content code").first).to_have_text("#1")
    expect(ui("#follow")).to_be_hidden()
    page.get_by_role("button", name="Retry", exact=True).click()
    expect(ui("#follow")).to_be_visible()
    expect(ui("#content")).to_contain_text("sample.txt")
    ui("#note").fill("Synthetic follow-up")
    ui("#post").click()
    expect(ui("#progress")).to_have_text("Reply sent.")
    ui("#back").click()
    ui("#history button").click()
    expect(ui("#content")).to_contain_text("Synthetic follow-up")
    # Files can follow later, by drop, paste or picking. Each addition is a message of its own.
    expect(ui("#post")).to_be_disabled()
    page.evaluate("""() => {
        const transfer = new DataTransfer();
        transfer.items.add(new File(["dropped"], "dropped.txt", { type: "text/plain" }));
        document.querySelector("#content").dispatchEvent(
            new DragEvent("drop", { dataTransfer: transfer, bubbles: true, cancelable: true }));
    }""")
    expect(ui("#additions bdi")).to_have_text(["dropped.txt"])
    ui("#reply-files").set_input_files(dict(name="picked.txt", mimeType="text/plain", buffer=b"picked"))
    page.get_by_role("button", name="Remove picked.txt").click()
    # An unfinished reply waits with its report.
    ui("#back").click()
    ui("#history button").click()
    expect(ui("#additions bdi")).to_have_text(["dropped.txt"])
    ui("#note").fill("Half a thought")
    page.reload()
    ui("#open").click()
    ui("#history button").click()
    expect(ui("#note")).to_have_value("Half a thought")
    expect(ui("#additions bdi")).to_have_text(["dropped.txt"])
    ui("#post").click()
    expect(ui("#content .mine").last).to_contain_text("dropped.txt")
    expect(ui("#additions")).to_be_empty()
    ui("#back").click()
    ui("#history button").click()
    expect(ui("#content .mine").last).to_contain_text("dropped.txt7 B")
    expect(ui("#content .mine")).to_have_count(3)
    assert ("GET", base + "/reports") not in requests
    back_to_draft = page.get_by_role("button", name="Back to draft")
    back_to_draft.click()
    expect(ui("#message")).to_be_focused()
    expect(ui("#message")).to_have_value("Next report")
    expect(ui("#subject")).to_have_value("Next subject")
    expect(ui("#items")).to_contain_text("next.txt")
    # Let the previous dialog’s close handler finish before navigating to the same page’s hash.
    expect(ui("#history")).to_be_empty()
    page.goto(base + "/app/#recent")
    page.reload()
    expect(ui("#history")).to_contain_text("Example")
    back_to_draft.click()
    expect(ui("#message")).to_be_focused()
    expect(ui("#message")).to_have_value("Next report")
    expect(ui("#subject")).to_have_value("Next subject")
    expect(ui("#items")).to_contain_text("next.txt")
    page.wait_for_url(base + "/app/")
    ui("#open").click()
    ui("#delete-all").click()
    agree("Delete all")
    expect(ui("#drafts")).to_be_hidden()
    expect(ui("#delete-all")).to_be_hidden()
    page.reload()
    expect(ui("#message")).to_have_value("")
    assert page.evaluate("""() => new Promise(resolve => {
        const open = indexedDB.open("ufb-studio");
        open.onsuccess = () => {
            const keys = open.result.transaction("local").objectStore("local").getAllKeys();
            keys.onsuccess = () => { open.result.close(); resolve(keys.result); };
        };
    })""") == ["session"]
    page.set_viewport_size(dict(width=360, height=740))
    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
    # Show pictures and videos in a sent report, with synthetic image bytes.
    png = bytes(page.evaluate("""async () => {
        const c = document.createElement("canvas");
        c.width = c.height = 8;
        c.getContext("2d").fillRect(0, 0, 8, 8);
        const blob = await new Promise(resolve => c.toBlob(resolve));
        return Array.from(new Uint8Array(await blob.arrayBuffer()));
    }"""))
    ui("#files").set_input_files([
        dict(name="sample.png", mimeType="image/png", buffer=png),
        dict(name="recording.webm", mimeType="video/webm", buffer=clip),
    ])
    expect(ui("#items img")).to_be_visible()
    expect(ui("#items summary").first).to_have_text("Media · 2")
    ui("#items .thumbnail").click()
    expect(ui(".lightbox img")).to_be_visible()
    page.keyboard.press("Escape")
    expect(ui(".lightbox")).to_have_count(0)
    editor = ui(".media-editor")
    actions("sample.png").click()
    page.get_by_role("button", name="Annotate", exact=True).click()
    editor.get_by_text("Add center pin").click()
    editor.get_by_label("Comment 1", exact=True).fill("Center")
    editor.get_by_text("Done").click()
    actions("recording.webm").click()
    page.get_by_role("button", name="Annotate", exact=True).click()
    editor.get_by_text("Comment here").click()
    editor.get_by_label("Comment 1", exact=True).fill("First frame")
    editor.get_by_text("Done").click()
    actions("sample.png").click()
    page.get_by_role("button", name="Annotate", exact=True).click()
    editor.get_by_label("Remove comment 1").click()
    editor.get_by_text("Cancel").click()
    expect(ui("#composer .attachment ol li")).to_have_text(["Center", "0s · First frame"])
    with page.expect_download() as annotated:
        ui("#more").click()
        ui("#save").click()
    files = unpack(annotated.value.path())[2]
    pin, instant = json.loads(files["data/annotations.json"])["comments"]
    assert pin["file"] == "attachments/sample.png" and pin["region"] == {"x": 0.5, "y": 0.5}
    assert instant["file"] == "attachments/recording.webm" and instant["time"] == {"start": "0s"}
    ui("#send").click()
    expect(ui("#status")).to_have_text("Feedback #2 sent", use_inner_text=True)
    ui("#open").click()
    ui("#history button").click()
    expect(ui("#content img")).to_be_visible()
    expect(ui("#content img")).to_have_js_property("naturalWidth", 8)
    expect(ui("#content video")).to_have_js_property("videoWidth", 80)
    ui("#back").click()
    expect(ui("#content img")).to_have_count(0)
    back_to_draft.click()
    page.reload()
    page.evaluate("""() => document.addEventListener("click", event => {
        if (event.target.protocol !== "mailto:") return;
        event.preventDefault();
        window.mailed = event.target.href;
    }, true)""")
    page.route("https://mail.test/**", lambda route: route.fulfill(headers=CORS, json={"email": "feedback@example.org"}))
    page.route("https://nothing.test/**", lambda route: route.fulfill(headers=CORS, status=404))
    look_up("nothing.test")
    expect(ui("#destination-error")).to_contain_text("doesn’t say where to send feedback")
    expect(ui("#send")).to_have_text("Save")
    page.route("https://members.test/**", lambda route: route.fulfill(headers=CORS, json={
        "send": {"url": "/in"}, "identity": {"required": True}}))
    look_up("members.test")
    expect(ui("#destination-error")).to_contain_text("needs to know who is writing")
    expect(ui("#send")).to_be_disabled()
    look_up("mail.test")
    expect(ui("#to")).to_have_value("feedback@example.org")
    expect(icon).to_have_accessible_name("Email")
    # Nobody has to publish anything to get an email.
    # An address works as soon as it is complete, and stops working when it isn't.
    route("sam@example.org")
    expect(ui("#send")).to_be_disabled()
    ui("#message").fill("Something to send")
    expect(ui("#send")).to_be_enabled()
    # Add an overlapping matcher to exercise the same field with two integrations.
    page.evaluate("""async () => {
        const { destinationPlugins } = await import("/web/plugins.js");
        destinationPlugins.push({
            id: "another", name: "Another", scheme: "ufb+another",
            match: text => text === "owner/repo" ? {title: text, url: "ufb+another://owner/repo"} : undefined,
        });
    }""")
    look_up("owner/repo")
    expect(ui("#send")).to_be_disabled()
    expect(ui("#target")).to_contain_text("Choose a destination")
    expect(icon).to_be_hidden()
    options = ui("#places [role=option]")
    expect(options).to_have_text(["owner/repoAnother", "owner/repoGitHub Issues"])
    expect(ui("#places [aria-selected=true]")).to_have_count(0)
    ui("#to").press("Tab")
    expect(ui("#target")).to_contain_text("Choose a destination")
    ui("#to").focus()
    ui("#to").press("ArrowDown")
    ui("#to").press("Enter")
    expect(ui("#destination-error")).to_contain_text("Another")
    expect(icon).to_have_accessible_name("Another")
    # A recognized place that can't be reached from here still leaves a way to get the report there.
    expect(ui("#destination-error")).to_contain_text("Can’t send to Another")
    expect(ui("#send")).to_have_text("Save")
    look_up("https://github.com/Owner/Repo/issues/new?body=ignored")
    expect(ui("#to")).to_have_value("owner/repo")
    expect(icon).to_have_accessible_name("GitHub Issues")
    expect(icon).to_have_attribute("title", "GitHub Issues")
    expect(ui(".destination-error")).to_be_hidden()
    expect(ui("#send")).to_have_text("Open issue")
    page.context.route("https://github.com/**", lambda route: route.fulfill(body="GitHub"))
    ui("#send").click()
    check = page.get_by_role("dialog", name="Open an issue on owner/repo?")
    expect(check).to_contain_text("doesn’t say who can read what you send")
    with page.expect_popup() as opened:
        check.get_by_role("button", name="Open issue").click()
    assert opened.value.url == ("https://github.com/owner/repo/issues/new"
                                "?title=Something+to+send&body=Something+to+send%0A")
    opened.value.close()
    expect(ui("#status")).to_have_text("Submit the issue on GitHub.")
    expect(ui("#message")).to_have_value("Something to send")
    look_up("owner/repo")
    ui("#to").focus()
    ui("#to").press("ArrowDown")
    ui("#to").press("Enter")
    expect(ui("#send")).to_have_text("Save")
    ui(".destination-error").hover()
    expect(ui("#destination-error")).to_be_visible()
    ui("#message").hover()
    ui(".destination-error").focus()
    expect(ui("#destination-error")).to_be_visible()
    with page.expect_download():
        ui("#send").click()
    route("unfinished")
    expect(ui("#reason")).to_be_empty()
    expect(ui("#send")).to_have_text("Send")
    expect(icon).to_be_hidden()
    expect(ui(".destination-error")).to_be_hidden()
    expect(ui("#target")).not_to_contain_text("website")
    route("sam@exam")
    expect(icon).to_be_hidden()
    ui("#to").press("Enter")
    expect(ui("#destination-error")).to_contain_text("Enter an email address, such as sam@example.org.")
    expect(ui("#send")).to_be_disabled()
    route("sam@example.org")
    ui("#to").press("Enter")
    expect(ui("#message")).to_be_focused()
    subject = "Playback 🌐 " * 7 + "issue"
    add_subject(subject)
    ui("#message").fill("Test email")
    expect(ui("#send")).to_have_text("Open email")
    who = page.get_by_role("combobox", name="From")
    expect(who).to_have_count(0)
    ui("#add-tool").click()
    ui("#say-from").click()
    who.select_option("Your email address, as…")
    page.get_by_label("Name", exact=True).fill("Night shift")
    ui("#send").click()
    expect(ui("#status")).to_contain_text("Send the email from there")
    assert page.evaluate("mailed").startswith("mailto:sam@example.org?subject=Playback")
    assert "From%3A%20Night%20shift" in page.evaluate("mailed")
    who.select_option("Your email address")
    expect(ui("#signature")).to_contain_text("Sent with UFB")
    ui("#signature").hover()
    ui("#signature button").click()
    expect(ui("#signature")).to_be_hidden()
    ui("#add-tool").click()
    ui("#add-signature").click()
    expect(ui("#signature")).to_be_visible()
    ui("#signature button").focus()
    page.keyboard.press("Enter")
    ui("#files").set_input_files(dict(name="log.txt", mimeType="text/plain", buffer=b"line"))
    with page.expect_download() as event:
        ui("#send").click()
    assert event.value.suggested_filename == "feedback.eml"
    mail = BytesParser(policy=policy.default).parsebytes(event.value.path().read_bytes())
    assert mail["To"] == "sam@example.org" and mail["Subject"] == subject
    assert mail.get_body().get_content().split() == ["Test", "email"]
    assert "UFB" not in mail.get_body().get_content()
    attachment, = mail.iter_attachments()
    assert attachment.get_filename() == "log.txt" and attachment.get_payload(decode=True) == b"line"
    expect(ui("#message")).to_have_value("Test email")
    page.get_by_role("button", name="Remove log.txt").click()
    ui("#subject").fill("")
    ui("#message").fill("")
    page.reload()
    posts = []
    def destination(route):
        request = route.request
        if request.method == "OPTIONS":
            route.fulfill(status=204, headers=CORS)
        elif request.method == "GET":
            assert request.url == "https://sample.test/.well-known/ufb.json"
            assert "referer" not in request.headers
            route.fulfill(json={"name": "<b>Reports</b>", "send": {"url": "/submit"}}, headers=CORS)
        else:
            posts.append((request.url, request.post_data))
            if len(posts) == 1:
                route.fulfill(json={"ref": "example-71"}, headers=CORS)
            elif len(posts) == 2:
                route.fulfill(status=413, json={"detail": "Too long for us."}, headers=CORS)
            else:
                route.fulfill(status=204, headers=CORS)
    page.route("https://sample.test/**", destination)
    route("sample.test")
    expect(ui("#target")).to_contain_text("Press Enter")
    route("local")
    page.get_by_role("option", name="Local demo").click()
    expect(ui("#message")).to_be_focused()
    about("Local demo")
    look_up("sample.test")
    expect(ui(".about-button")).to_have_attribute("title", "Readers not stated")
    about("<b>Reports</b>")
    expect(ui(".about b")).to_have_count(0)
    about("https://sample.test/submit")
    ui("#message").fill("token: sample-value")
    ui("#files").set_input_files(dict(name="sample.txt", mimeType="text/plain", buffer=b"abc"))
    ui("#send").click()
    expect(warning).to_have_accessible_name("Send to sample.test?")
    expect(warning).to_contain_text("sample.test doesn’t say who can read what you send.")
    expect(warning.locator("code")).to_have_text("sample-value")
    warning.get_by_text("Back to draft", exact=True).click()
    expect(ui("#message")).to_have_value("token: sample-value")
    ui("#items button[aria-label^=Remove]").click()
    ui("#message").fill("Test destination")
    add_subject("Form subject")
    route("other")
    expect(ui("#target")).not_to_contain_text("Press Enter")
    expect(ui(".destination-error")).to_be_hidden()
    expect(ui("#send")).to_be_disabled()
    with page.expect_download():
        ui("#more").click()
        ui("#save").click()
    look_up("sample.test")
    about("https://sample.test/submit")
    assert not posts
    # Command or Control with Return sends, without adding a line.
    ui("#message").press("ControlOrMeta+Enter")
    warning.get_by_label("Trust sample.test from now on").check()
    warning.press("ControlOrMeta+Enter")
    expect(ui("#status")).to_have_text("Feedback #3 sent", use_inner_text=True)
    ui("#status button").first.click()
    (url, body), = posts
    assert url == "https://sample.test/submit"
    assert "Test destination" in body and 'subject: "Form subject"' in body
    expect(ui("#status")).to_contain_text("Reference example-71")
    ui("#settings").click()
    page.get_by_role("button", name="sample.test, Not stated").click()
    expect(ui(".settings").get_by_label("Trust this destination")).to_be_checked()
    page.get_by_role("button", name="Close settings").click()
    ui("#open").click()
    ui("#history button").first.click()
    expect(ui("#heading")).to_have_text("Form subject")
    expect(ui("#content code").first).to_have_text("example-71")
    expect(ui("#content")).to_contain_text("Test destination")
    expect(ui("#follow")).to_be_hidden()
    ui("#close").click()
    ui("#bundle").set_input_files(dict(name="note.md", mimeType="text/markdown", buffer=NOTE))
    expect(ui("#context")).to_contain_text("Example reporter 2.3.4")
    ui("#send").click()
    expect(ui("#status")).to_contain_text("Too long for us.")
    ui("#send").click()
    expect(ui("#status")).to_have_text("Feedback #4 sent", use_inner_text=True)
    ui("#status button").first.click()
    expect(ui("#status")).to_contain_text("Reference " + NOTE_ID[:8] + " (from your draft)")
    assert posts[1] == posts[2] and posts[2][1] == NOTE.decode()
    page.context.set_offline(True)
    ui("#open").click()
    ui("#history button").first.click()
    expect(ui("#content")).to_contain_text("Reference " + NOTE_ID[:8] + " (from your draft)")
    expect(ui("#content")).to_contain_text("Example reporter 2.3.4")
    ui("#close").click()
    page.evaluate("""async bytes => {
        const transfer = new DataTransfer();
        transfer.items.add(new File([new Uint8Array(bytes)], "note.ufb"));
        document.dispatchEvent(new DragEvent("drop", { dataTransfer: transfer }));
    }""", list(NOTE))
    expect(ui("#message")).to_have_value("Local note")
    expect(ui("#subject")).to_have_value("Local subject")
    page.reload()
    expect(ui("#title")).to_have_text("Saved report")
    expect(ui("#send")).to_be_disabled()
    expect(ui("#to")).to_have_value("sample.test")
    expect(icon).to_have_accessible_name("Website")
    # Pick with the keyboard.
    ui("#to").focus()
    ui("#to").press("ArrowDown")
    ui("#to").press("Enter")
    expect(ui("#to")).to_have_value("Local demo")
    ui("#send").click()
    expect(warning).to_contain_text("This draft was for sample.test.")
    expect(warning).to_have_accessible_name("Send to Local demo?")
    warning.get_by_text("Back to draft", exact=True).click()
    expect(ui("#subject")).not_to_be_editable()
    ui("#edit").click()
    ui("#subject").fill("Edited subject")
    ui("#message").fill("Changed offline")
    with page.expect_download() as download:
        ui("#more").click()
        ui("#save").click()
    assert download.value.suggested_filename == "edited-subject.md"
    edited, text, _ = unpack(download.value.path())
    assert edited["subject"] == "Edited subject" and text == "Changed offline"
    assert edited["id"] != NOTE_ID and edited["mood"] == "puzzled"
    # A success timer must never dismiss a subsequent error, clear a draft
    # or hide an expanded reference while the user is copying it.
    page.clock.install()
    page.mouse.move(0, 0)
    page.evaluate("""async () => {
        const {showSuccessfulSend} = await import("/web/draft-fields.js");
        const status = document.querySelector("#status");
        showSuccessfulSend(status, "example-1");
        status.textContent = "Retry needed";
        window.showNotice = () => showSuccessfulSend(status, "example-2");
    }""")
    page.clock.fast_forward(6000)
    expect(ui("#status")).to_have_text("Retry needed")
    page.evaluate("""() => {
        window.setHidden = hidden => {
            Object.defineProperty(document, "hidden", {configurable: true, value: hidden});
            document.dispatchEvent(new Event("visibilitychange"));
        };
        showNotice();
        setHidden(true);
    }""")
    page.clock.fast_forward(6000)
    expect(ui("#status button")).to_be_visible()
    page.evaluate("setHidden(false)")
    page.clock.fast_forward(2500)
    expect(ui("#status button")).to_be_visible()
    page.clock.fast_forward(600)
    expect(ui("#status")).to_be_empty()
    page.evaluate("showNotice()")
    ui("#status button").click()
    page.mouse.move(0, 0)
    ui("#message").focus()
    page.clock.fast_forward(6000)
    expect(ui("#status code")).to_be_visible()
    expect(ui("#message")).to_have_value("Changed offline")
    assert not errors, errors


def narrate(browser, base, folder):
    """Tell a story with pictures and answer what a site asks for."""
    page = browser.new_page()
    page.set_default_timeout(4000)
    errors = []
    page.on("pageerror", lambda error: errors.append(str(error)))
    ui = page.locator
    warning = page.locator(".send-check")
    posts = []
    sites = {
        "list.test": {"name": "Little List", "visibility": "public", "form": [
            {"label": "Where it happened", "fields": [
                {"name": "platform", "label": "Platform", "options": ["web", "ios"]},
                {"name": "browser", "label": "Browser", "when": {"platform": ["web"]}},
                {"name": "steps", "label": "Steps", "multiline": True},
                {"name": "log", "label": "App log", "file": ["text/plain"], "important": True},
            ]},
        ]},
        "other.test": {"name": "Other", "visibility": "private", "privacy": "/privacy"},
    }

    def serve(request):
        host = request.request.url.split("/")[2]
        if request.request.method == "POST":
            posts.append(request.request.post_data_buffer)
        if request.request.method == "GET":
            request.fulfill(headers=CORS, json={"send": {"url": "/submit"}, **sites[host]})
        else:
            request.fulfill(status=204, headers=CORS)

    def send_to(domain):
        ui("#to").fill(domain)
        ui("#to").press("Enter")
        # Back to where the person was writing.
        expect(page.locator("#composer textarea:focus")).to_have_count(1)

    def story():
        return ui("#story > *").evaluate_all(
            "els => els.map(el => el.matches('textarea') ? el.value : el.querySelector('img').alt)")

    source(page, base)
    page.route("https://*.test/**", serve)
    page.goto(base + "/app/")
    png = bytes(page.evaluate("""async () => {
        const c = document.createElement("canvas");
        c.width = c.height = 8;
        c.getContext("2d").fillRect(0, 0, 8, 8);
        const blob = await new Promise(resolve => c.toBlob(resolve));
        return Array.from(new Uint8Array(await blob.arrayBuffer()));
    }"""))
    ui("#message").fill("Before")
    ui("#files").set_input_files(dict(name="one.png", mimeType="image/png", buffer=png))
    page.get_by_label("Message after one.png").fill("After")
    assert story() == ["Before", "one.png", "After"]
    page.get_by_role("button", name="Actions for one.png").click()
    page.get_by_role("button", name="Move up").click()
    assert story() == ["", "one.png", "Before\n\nAfter"]
    page.get_by_role("button", name="Actions for one.png").click()
    page.get_by_role("button", name="Move down").click()
    assert story() == ["Before", "one.png", "After"]
    expect(ui("#form")).to_be_hidden()

    send_to("list.test")
    expect(ui(".about-button")).to_have_attribute("title", "Public")
    ui(".about-button").click()
    expect(ui(".about")).to_contain_text("Little List · Public")
    page.keyboard.press("Escape")
    expect(ui("#form summary")).to_contain_text("web, Chrom")
    page.get_by_role("button", name="Add Steps").click()
    page.get_by_label("Steps", exact=True).fill("Sorted by title")
    # Changing the destination keeps an answer the new site didn't ask for.
    send_to("other.test")
    expect(ui("#form strong")).to_have_text("From your draft")
    expect(page.get_by_label("Steps", exact=True)).to_have_value("Sorted by title")
    expect(page.get_by_label("Browser", exact=True)).to_have_count(0)
    expect(page.get_by_role("link", name="Privacy policy", include_hidden=True)).to_have_attribute("href", "https://other.test/privacy")
    send_to("list.test")
    expect(ui("#form strong")).to_have_text("Where it happened")
    expect(page.get_by_label("Steps", exact=True)).to_have_value("Sorted by title")

    # A saved draft keeps the order and the answers without contacting the site.
    page.reload()
    expect(ui("#items, #draft-fields").get_by_role("img", name="one.png").first).to_be_visible()
    assert story() == ["Before", "one.png", "After"]
    expect(page.get_by_label("Steps", exact=True)).to_have_value("Sorted by title")
    expect(ui("#send")).to_be_disabled()
    send_to("list.test")

    # An important field asks once. A public report also asks.
    ui("#send").click()
    expect(warning).to_contain_text("App log")
    expect(warning).to_contain_text("Anyone can read what you send to list.test.")
    warning.get_by_text("Back to draft", exact=True).click()
    ui("#more").click()
    with page.expect_download() as download:
        ui("#save").click()
        warning.get_by_text("Save without it").click()
    path = folder / "story.ufb"
    download.value.save_as(path)
    fields, text, files = unpack(path)
    assert text == "Before\n\n![one.png](<attachments/one.png>)\n\nAfter" and list(files) == ["attachments/one.png"]
    assert fields["browser"].startswith("Chrom") and fields["platform"] == "web"
    assert fields["steps"] == "Sorted by title"
    ui("#send").click()
    warning.get_by_text("Send without it").click()
    expect(ui("#status")).to_contain_text("sent")
    assert posts == [path.read_bytes()]
    ui("#open").click()
    ui("#history button").click()
    expect(ui("#content pre")).to_have_text(["Before", "After"])
    expect(ui("#content pre + .file + pre")).to_have_text("After")
    ui("#close").click()

    # What a report left out can follow in a reply. The original stays as it was.
    replies = []

    def later(route):
        request = route.request
        if request.url.endswith("/reports/1") and request.method == "POST":
            replies.append(request.post_data)
            return route.fulfill(headers=CORS, status=415 if len(replies) == 1 else 204)
        if request.url.endswith("/reports/1"):
            return route.fulfill(headers=CORS, json={"report": "https://later.test/reports/1", "messages": []})
        if request.method == "POST":
            return route.fulfill(headers=CORS, status=201, json={"report": "https://later.test/reports/1"})
        route.fulfill(headers=CORS, json={"name": "Later", "visibility": "private", "send": {"url": "/submit"},
            "form": [{"label": "Setup", "fields": [{"name": "browser", "label": "Browser"}]}]})

    page.route("https://later.test/**", later)
    send_to("later.test")
    page.get_by_role("button", name="Leave out Setup").click()
    ui("#message").fill("It happens again")
    ui("#send").click()
    expect(ui("#status")).to_contain_text("sent")

    # It can be added for 30 days.
    def return_after(days):
        page.reload()
        page.evaluate("""days => {
            const now = Date.now;
            Date.now = () => now() + days * 864e5;
        }""", days)
        ui("#open").click()
        ui("#history button").first.click()
        expect(ui("#post")).to_be_disabled()

    return_after(29)
    expect(ui("#reply-add")).to_be_visible()
    ui("#reply-add").click()
    page.get_by_role("button", name="Browser", exact=True).click()
    expect(ui("#additions bdi")).to_have_text(["Browser"])
    expect(ui("#reply-add")).to_be_hidden()
    ui("#post").click()
    expect(ui("#progress")).to_have_class("problem")
    expect(ui("#additions bdi")).to_have_text(["Browser"])
    ui("#post").click()
    expect(ui("#content .mine").last).to_contain_text("Browser: Chrom")
    assert replies[0] == replies[1] and "Browser: " in replies[1]
    expect(ui("#additions")).to_be_empty()
    ui("#close").click()
    send_to("later.test")
    page.get_by_role("button", name="Leave out Setup").click()
    ui("#message").fill("Once more")
    ui("#send").click()
    expect(ui("#status")).to_contain_text("sent")
    return_after(31)
    expect(ui("#follow")).to_be_visible()
    expect(ui("#reply-add")).to_be_hidden()
    ui("#close").click()

    # An opened bundle shows the same story, read-only.
    ui("#bundle").set_input_files(path)
    expect(ui("#title")).to_have_text("Saved report")
    assert story() == ["Before", "one.png", "After"]
    expect(ui("#message")).not_to_be_editable()
    expect(ui(".handle")).to_have_count(0)
    expect(ui("#form")).to_be_hidden()
    ui("#edit").click()
    expect(ui("#message")).to_be_editable()
    expect(ui(".handle")).to_have_count(1)
    page.set_viewport_size(dict(width=360, height=740))
    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
    assert not errors, errors


def security(browser, base, folder):
    page = browser.new_page()
    page.set_default_timeout(4000)
    errors, asked = [], []
    page.on("pageerror", lambda error: errors.append(str(error)))
    source(page, base)
    files = {"https://public.test/.well-known/ufb.json": json.dumps(
                 {"name": "Board", "visibility": "public", "send": {"url": "/in"}, "security": "security@public.test"}),
             "https://bare.test/.well-known/security.txt": "Contact: https://bare.test/report\n"}

    def site(route):
        asked.append(route.request.url)
        text = files.get(route.request.url)
        # Most sites don't let another page read security.txt.
        route.fulfill(status=200 if text else 404, headers=CORS if text else {}, body=text or "")

    page.route(re.compile(r"https://\w+\.test/"), site)
    page.goto(base + "/app/")
    ui = page.locator
    expect(ui("#to")).to_have_value("Local demo")
    panel = page.get_by_role("region", name="Security problem")
    undo = page.get_by_role("button", name="Not a security problem")

    def go(address):
        ui("#to").fill(address)
        ui("#to").press("Enter")

    # The question before a public report offers the private way.
    go("public.test")
    expect(ui(".about-button")).to_have_attribute("title", "Public")
    ui("#message").fill("Anyone can open my board")
    ui("#send").click()
    assert not any("security.txt" in url for url in asked)
    page.get_by_role("button", name="Report it privately").click()
    expect(panel).to_contain_text("This goes to security@public.test, from the site’s ufb.json.")
    expect(panel.get_by_role("link", name="Check their security.txt")).to_have_attribute(
        "href", "https://public.test/.well-known/security.txt")
    expect(ui("#to")).to_have_value("security@public.test")
    expect(ui("#send")).to_have_text("Open email")
    ui("#more").click()
    with page.expect_download() as event:
        ui("#save").click()
    assert unpack(event.value.path())[0]["security"] == "yes"
    undo.click()
    expect(ui("#to")).to_have_value("public.test")
    expect(ui(".about-button")).to_have_attribute("title", "Public")

    go("https://github.com/Owner/Repo/issues")
    ui(".about-button").click()
    page.get_by_role("button", name="Security problem?").click()
    expect(panel.get_by_role("link", name="Open github.com")).to_have_attribute(
        "href", "https://github.com/owner/repo/security")
    expect(ui("#send")).to_be_disabled()
    undo.click()
    expect(ui("#to")).to_have_value("owner/repo")
    expect(ui("#send")).to_have_text("Open issue")

    # A site can have a security contact and nothing for other feedback.
    go("bare.test")
    expect(ui("#destination-error")).to_contain_text("doesn’t say where to send feedback")
    ui(".about-button").click()
    page.get_by_role("button", name="Security problem?").click()
    expect(panel.get_by_role("link", name="Open bare.test")).to_have_attribute("href", "https://bare.test/report")
    expect(ui("#send")).to_be_disabled()
    go("none.test")
    expect(panel).to_contain_text("No private contact was found")
    expect(ui("#send")).to_be_disabled()
    ui("#to").fill("sam@example.net")
    expect(panel).to_contain_text("the address you typed")
    expect(ui("#send")).to_be_enabled()

    # The mark survives a saved draft, and starting over drops it.
    page.reload()
    expect(panel).to_contain_text("the address you typed")
    ui("#clear").click()
    page.locator("dialog.ask").get_by_role("button", name="Delete draft").click()
    expect(panel).to_have_count(0)
    assert not errors, errors
    page.close()


NOTE_ID = "94939d95-4cd7-4099-8ea0-6b7cfbf0483e"


NOTE = f"""---
id: {NOTE_ID}
subject: Local subject
via: Example reporter 2.3.4
mood: puzzled
---
Local note""".encode()


def main():
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp)
        with socket.socket() as sock:
            sock.bind(("127.0.0.1", 0))
            port = sock.getsockname()[1]
        ufb = str(folder / "ufb")
        subprocess.run(["go", "build", "-o", ufb, "./cmd/ufb-server"], cwd=ROOT, check=True)
        base = f"http://127.0.0.1:{port}"
        receiver = subprocess.Popen([ufb, "sink", "--tracker", "--port", str(port), "--dir", tmp + "/feedback"])
        try:
            with httpx.Client(trust_env=False, transport=httpx.HTTPTransport(retries=8)) as http:
                http.get(base + "/.well-known/ufb.json").raise_for_status()
            with sync_playwright() as pw:
                browser = pw.chromium.launch(executable_path=os.environ.get("CHROMIUM"))
                exercise(browser, base, folder)
                narrate(browser, base, folder)
                security(browser, base, folder)
                browser.close()
        finally:
            receiver.terminate()
            receiver.wait(timeout=10)


if __name__ == "__main__":
    main()
