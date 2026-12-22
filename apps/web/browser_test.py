"""Run from the repository root with the development dependencies installed."""

from email import policy
from email.parser import BytesParser
import json
import os
import socket
import sys
import tempfile
import threading
import time
import zipfile
from pathlib import Path

import uvicorn
from fastapi.staticfiles import StaticFiles
from playwright.sync_api import expect, sync_playwright

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))
from ufb.archive import unpack
from ufb.server import create
from ufb.store import SQLiteStore


def exercise(browser, base, folder):
    page = browser.new_page()
    page.set_default_timeout(4000)
    requests, errors = [], []
    page.on("pageerror", lambda error: errors.append(str(error)))
    page.on("request", lambda r: requests.append((r.method, r.url)) if "/ufb/" in r.url or r.url.endswith("/ufb") else None)
    page.add_init_script("""navigator.mediaDevices.getDisplayMedia = async () => {
        throw Error("Permission denied");
    }""")
    page.goto(base + "/app/")
    page.evaluate("""async () => {
        const { ReportBuilder } = await import("/web/client.js");
        const { archive } = await import("/web/archive.js");
        const { inspect } = await import("/app/bundle.js");
        const report = await new ReportBuilder({
            message: "Example", app: "Target", reportingApp: "Reporter", reportingAppVersion: " 1.0 "
        }).prepare();
        const imported = await inspect(await report.export());
        const { manifest } = await inspect(await archive(imported));
        if (manifest.id !== report.id || manifest.app !== "Target" ||
            manifest.reportingApp !== "Reporter" || manifest.reportingAppVersion !== " 1.0 ")
            throw Error("Reporting metadata changed during import");
    }""")
    ui = page.locator
    page.emulate_media(color_scheme="dark")
    expect(ui("#message")).to_have_css("background-color", "rgb(33, 49, 69)")
    page.emulate_media(color_scheme="light")
    expect(ui("#message")).to_have_css("background-color", "rgb(255, 255, 255)")
    expect(ui("#delivery-info")).to_contain_text("read or delete")
    expect(ui("#delivery-info")).to_be_visible()
    ui("#add-tool").click()
    expect(ui("#tools")).to_be_visible()
    with page.expect_file_chooser() as chooser:
        page.get_by_role("button", name="Attach", exact=True).click()
    chooser.value.set_files([])
    assert ui("#message").evaluate("""el => {
        const clipboardData = new DataTransfer();
        clipboardData.items.add(new File(["example"], "paste.png", {type:"image/png"}));
        return !el.dispatchEvent(new ClipboardEvent("paste", {
            clipboardData, bubbles:true, cancelable:true,
        }));
    }""")
    expect(ui("#list bdi")).to_have_text("paste.png")
    ui("#list button[aria-label^=Remove]").first.click()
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
    expect(ui("#list bdi")).to_have_text(["one.txt", "two.txt"])
    expect(ui("#list summary").first).to_have_text("Files · 2")
    expect(ui("#list small").first).to_have_text("7 B")
    for _ in range(2):
        ui("#list button[aria-label^=Remove]").first.click()
    expect(ui("#total")).to_have_text("0 / 16 files")
    ui("#add-tool").click()
    ui("#capture").click()
    expect(ui("#status")).to_contain_text("Permission denied")
    ui("#message").fill("See attached screenshot")
    warning = page.get_by_role("dialog", name="Send checks")
    ui("#send").click()
    warning.get_by_text("Cancel", exact=True).click()
    assert not requests
    ui("#more").click()
    ui("#save").click()
    warning.get_by_text("Cancel", exact=True).click()
    expect(ui("#message")).to_have_value("See attached screenshot")
    ui("#add-tool").click()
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
    ui("#add-tool").click()
    ui("#record").click()
    page.get_by_role("dialog", name="Recording screen").get_by_text("Cancel", exact=True).click()
    expect(ui("#list video")).to_have_count(0)
    assert page.evaluate("track.readyState") == "ended"
    ui("#add-tool").click()
    ui("#record").click()
    page.evaluate("window.sampleFrames")
    page.get_by_text("Stop recording").click()
    expect(ui("#list video")).to_have_js_property("videoWidth", 80)
    assert page.evaluate("track.readyState") == "ended"
    ui("#message").fill("See attached screen recording")
    with page.expect_download() as recording:
        ui("#more").click()
        ui("#save").click()
    recorded, clips = unpack(recording.value.path())
    assert len(clips) == 1 and recorded.artifacts[0].mediaType.startswith("video/")
    # One-time saves are independent from continuous autosave and delivery.
    ui("#list .annotate").click()
    ui(".media-editor").get_by_text("Comment here").click()
    ui(".media-editor textarea").fill("Keep this note")
    ui(".media-editor").get_by_text("Done").click()
    expect(ui("#list ol li")).to_contain_text("Keep this note")
    page.get_by_label("Subject (optional)").fill("Video draft")
    ui("#more").click()
    page.keyboard.press("Escape")
    expect(ui("#more")).to_be_focused()
    expect(ui("#actions")).to_be_hidden()
    ui("#more").click()
    ui("#save-draft").click()
    expect(ui("#storage")).to_contain_text("saved once")
    expect(ui("#remember")).not_to_be_checked()
    ui("#message").fill("temporary")
    # Restore a draft written by a pre-subject client.
    page.evaluate("""() => new Promise((resolve, reject) => {
      const open = indexedDB.open("ufb-studio");
      open.onerror = reject;
      open.onsuccess = () => {
        const transaction = open.result.transaction("local", "readwrite");
        transaction.oncomplete = () => { open.result.close(); resolve(); };
        transaction.onabort = reject;
        const store = transaction.objectStore("local");
        const read = store.get("session");
        read.onsuccess = () => {
          const draft = read.result.values;
          draft.title = draft.subject;
          delete draft.subject;
          store.put(read.result, "session");
        };
      };
    })""")
    ui("#list button[aria-label^=Remove]").click()
    page.reload()
    expect(ui("#message")).to_have_value("")
    ui("#open").click()
    expect(ui("#resume")).to_have_text("Resume saved draft")
    ui("#resume").click()
    expect(ui("#message")).to_have_value("See attached screen recording")
    expect(ui("#report-subject")).to_have_value("Video draft")
    expect(ui("#list ol li")).to_contain_text("Keep this note")
    ui("#list .annotate").click()
    ui(".media-editor").get_by_label("Remove comment 1").click()
    ui(".media-editor").get_by_text("Done").click()
    expect(ui("#list ol")).to_have_count(0)
    expect(ui("#list video")).to_have_js_property("videoWidth", 80)
    expect(ui("#remember")).not_to_be_checked()
    assert not requests
    page.once("dialog", lambda dialog: dialog.accept())
    ui("#forget").click()
    expect(ui("#storage")).to_contain_text("Temporary")
    ui("#message").fill("temporary")
    page.reload()
    expect(ui("#message")).to_have_value("")
    ui("#report-subject").fill("Example")
    ui("#message").fill("Synthetic <script>alert(1)</script>")
    ui("#files").set_input_files(dict(name="sample.txt", mimeType="text/plain", buffer=b"x" * 1048580))
    ui("#remember").check()
    expect(ui("#storage")).to_have_text("Saved in this browser")
    with page.expect_download() as download:
        ui("#more").click()
        ui("#save").click()
    path = folder / "report.ufb"
    assert download.value.suggested_filename == "example.ufb"
    download.value.save_as(path)
    manifest, parts = unpack(path)
    assert len(parts) == 1
    bad = folder / "bad.ufb"
    with zipfile.ZipFile(path) as source, zipfile.ZipFile(bad, "w") as dest:
        for key in source.namelist():
            data = source.read(key)
            dest.writestr(key, data if key == "feedback.yaml" else b"y" * len(data))
    ui("#bundle").set_input_files(bad)
    expect(ui("#status")).to_contain_text("digest mismatch")
    page.once("dialog", lambda dialog: dialog.accept())
    ui("#bundle").set_input_files(path)
    expect(ui("#title")).to_have_text("Imported bundle")
    expect(ui("#tools")).to_be_hidden()
    expect(ui("#report-subject")).to_have_value("Example")
    expect(ui("#report-subject")).not_to_be_editable()
    drop()
    expect(ui("#status")).to_contain_text("Edit as new draft")
    expect(ui("#list bdi")).to_have_text(["sample.txt"])
    assert not requests
    page.route("**/artifacts/*?offset=1048576", lambda route: route.abort(), times=1)
    ui("#send").click()
    expect(ui("#status")).to_contain_text("partial")
    expect(ui("#storage")).to_have_text("Saved in this browser")
    page.reload()
    expect(ui("#message")).to_have_value("")
    ui("#restore").click()
    expect(ui("#message")).to_have_value(manifest.message)
    ui("#send").click()
    expect(ui("#status")).to_have_text("Feedback #1 sent", use_inner_text=True)
    ui("#status button").first.click()
    expect(ui("#status code")).to_have_text(str(manifest.id)[:8])
    assert sum(method == "PUT" and url.endswith("offset=0") for method, url in requests) == 1
    ui("#message").fill("Next report")
    ui("#report-subject").fill("Next subject")
    ui("#files").set_input_files(dict(name="next.txt", mimeType="text/plain", buffer=b"next"))
    expect(ui("#list")).to_contain_text("next.txt")
    ui("#open").click()
    expect(ui("#history")).to_contain_text("Example · " + str(manifest.id)[:8])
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
    def mismatch(route):
        response = route.fetch()
        result = response.json()
        result["manifest"].update(id="11111111-1111-1111-1111-111111111111", message="Other report")
        route.fulfill(json=result)
    page.route(f"**/submissions/{manifest.id}", mismatch, times=1)
    ui("#history button").click()
    expect(ui("#heading")).to_have_text("Example")
    expect(ui("#progress")).to_contain_text("Could not load or verify")
    expect(ui("#content code").first).to_have_text(str(manifest.id)[:8])
    expect(ui("#content details code")).not_to_be_visible()
    ui("#content summary").click()
    expect(ui("#content details code")).to_have_text(str(manifest.id))
    expect(ui("#content")).not_to_contain_text("Other report")
    expect(ui("#follow")).to_be_hidden()
    page.get_by_role("button", name="Retry", exact=True).click()
    expect(ui("#content")).to_contain_text("sample.txt")
    ui("#note").fill("Synthetic follow-up")
    ui("#post").click()
    expect(ui("#progress")).to_have_text("Note sent.")
    ui("#back").click()
    ui("#history button").click()
    expect(ui("#content")).to_contain_text("Synthetic follow-up")
    assert ("GET", base + "/ufb/submissions") not in requests
    back_to_draft = page.get_by_role("button", name="Back to draft")
    back_to_draft.click()
    expect(ui("#message")).to_be_focused()
    expect(ui("#message")).to_have_value("Next report")
    expect(ui("#report-subject")).to_have_value("Next subject")
    expect(ui("#list")).to_contain_text("next.txt")
    expect(ui("#storage")).to_have_text("Saved in this browser")
    page.goto(base + "/app/#recent")
    page.reload()
    expect(ui("#history")).not_to_contain_text("Example")
    ui("#restore-recent").click()
    expect(ui("#history")).to_contain_text("Example")
    back_to_draft.click()
    expect(ui("#message")).to_be_focused()
    expect(ui("#message")).to_have_value("Next report")
    expect(ui("#report-subject")).to_have_value("Next subject")
    expect(ui("#list")).to_contain_text("next.txt")
    page.wait_for_url(base + "/app/")
    ui("#remember").uncheck()
    expect(ui("#storage")).to_contain_text("Temporary")
    page.reload()
    expect(ui("#remember")).to_be_enabled()
    expect(ui("#recover")).to_be_hidden()
    page.set_viewport_size(dict(width=360, height=740))
    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
    # Exercise on-demand receipt previews with synthetic image bytes.
    png = bytes(page.evaluate("""async () => {
        const c = document.createElement("canvas");
        c.width = c.height = 8;
        c.getContext("2d").fillRect(0, 0, 8, 8);
        const blob = await new Promise(resolve => c.toBlob(resolve));
        return Array.from(new Uint8Array(await blob.arrayBuffer()));
    }"""))
    ui("#files").set_input_files([
        dict(name="sample.png", mimeType="image/png", buffer=png),
        dict(name="recording.webm", mimeType=recorded.artifacts[0].mediaType, buffer=next(iter(clips.values()))),
    ])
    expect(ui("#list img")).to_be_visible()
    expect(ui("#list summary").first).to_have_text("Media · 2")
    ui("#list .enlarge").click()
    expect(ui(".viewer img")).to_be_visible()
    page.keyboard.press("Escape")
    expect(ui(".viewer")).to_have_count(0)
    editor = ui(".media-editor")
    page.get_by_role("button", name="Annotate sample.png").click()
    editor.get_by_text("Add center pin").click()
    editor.get_by_label("Comment 1", exact=True).fill("Center")
    editor.get_by_text("Done").click()
    page.get_by_role("button", name="Annotate recording.webm").click()
    editor.get_by_text("Comment here").click()
    editor.get_by_label("Comment 1", exact=True).fill("First frame")
    editor.get_by_text("Done").click()
    page.get_by_role("button", name="Annotate sample.png").click()
    editor.get_by_label("Remove comment 1").click()
    editor.get_by_text("Cancel").click()
    expect(ui("#list ol li")).to_have_text(["Center", "0s · First frame"])
    with page.expect_download() as annotated:
        ui("#more").click()
        ui("#save").click()
    manifest, files = unpack(annotated.value.path())
    image, movie, notes = manifest.artifacts
    assert notes.profile == "annotations"
    pin, instant = json.loads(files[notes.id])["comments"]
    assert pin["artifactId"] == str(image.id) and pin["region"] == {"x": 0.5, "y": 0.5}
    assert instant["artifactId"] == str(movie.id) and instant["time"] == {"start": "0s"}
    ui("#send").click()
    expect(ui("#status")).to_have_text("Feedback #2 sent", use_inner_text=True)
    ui("#open").click()
    ui("#history button").click()
    view = page.get_by_role("button", name="View image")
    expect(view).to_be_visible()
    assert not any(method == "GET" and "/artifacts/" in url for method, url in requests)
    page.route("**/artifacts/*", lambda route: route.fulfill(body=b"x" * len(png)), times=1)
    view.click()
    expect(ui("#content")).to_contain_text("Could not load or verify")
    view.click()
    expect(ui("#content img")).to_be_visible()
    expect(ui("#content img")).to_have_js_property("naturalWidth", 8)
    page.get_by_role("button", name="View video").click()
    expect(ui("#content video")).to_have_js_property("videoWidth", 80)
    page.get_by_role("button", name="Hide image").click()
    expect(ui("#content img")).to_have_count(0)
    view.click()
    expect(ui("#content img")).to_be_visible()
    ui("#back").click()
    expect(ui("#content img")).to_have_count(0)
    back_to_draft.click()
    page.reload()
    from ufb.model import DESTINATION_SCHEMA
    page.route("https://mail.test/**", lambda route: route.fulfill(
        headers={"Access-Control-Allow-Origin": "*"},
        json={"$schema": DESTINATION_SCHEMA, "email": "feedback@example.org"},
    ))
    ui("#domain").fill("mail.test")
    ui("#discover").click()
    expect(ui("#target")).to_have_text("feedback@example.org")
    subject = "Playback 🌐 " * 7 + "issue"
    ui("#report-subject").fill(subject)
    ui("#message").fill("Test email")
    expect(ui("#send")).to_have_text("Save email draft")
    with page.expect_download() as event:
        ui("#send").click()
    assert event.value.suggested_filename == "feedback.eml"
    mail = BytesParser(policy=policy.default).parsebytes(event.value.path().read_bytes())
    assert mail["To"] == "feedback@example.org" and mail["Subject"] == subject
    assert mail.get_body().get_content() == "Test email"
    attachment, = mail.iter_attachments()
    bundle = folder / attachment.get_filename()
    assert bundle == folder / "feedback.ufb"
    bundle.write_bytes(attachment.get_payload(decode=True))
    report, _ = unpack(bundle)
    assert report.message == "Test email" and report.subject == subject
    expect(ui("#message")).to_have_value("Test email")
    expect(ui("#status")).to_contain_text("Nothing sent")
    ui("#report-subject").fill("")
    ui("#message").fill("")
    page.reload()
    posts = []
    def destination(route):
        request = route.request
        headers = {"Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "Idempotency-Key"}
        if request.method == "OPTIONS":
            route.fulfill(status=204, headers=headers)
        elif request.method == "GET":
            assert request.url == "https://sample.test/.well-known/ufb.json"
            assert "referer" not in request.headers
            auth = "oauth2" if ui_auth[0] else "none"
            route.fulfill(json={"$schema": DESTINATION_SCHEMA, "name": "<b>Reports</b>",
                                "organization": "Example Labs", "delivery": [
                {"method": "form", "accepts": ["text"], "url": "/submit",
                 "auth": auth, "resourceMetadata": "/resource"}
            ], "sendChecks": [
                {"id": "proof", "whenContains": "test", "ifMissing": "image",
                 "message": "<b>Add an image?</b>"}
            ]}, headers=headers)
        else:
            posts.append(request.url)
            body = request.post_data_buffer
            if len(posts) == 1:
                assert b'name="subject"' in body and b"Form subject" in body
                assert b"Test destination" in body and b"reportingApp" not in body
            else:
                assert b'name="reportingApp"' in body and b"Example reporter" in body
                assert b'name="reportingAppVersion"' in body and b"2.3.4" in body
                assert request.headers["idempotency-key"] == NOTE_ID
            if len(posts) == 1:
                route.fulfill(json={"id": "example-71"}, headers=headers)
            else:
                route.fulfill(status=204, headers=headers)
    ui_auth = [True]
    page.route("https://sample.test/**", destination)
    ui("#domain").fill("sample.test")
    expect(ui("#delivery-info")).to_be_hidden()
    ui("#local").click()
    expect(ui("#delivery-info")).to_be_visible()
    ui("#domain").fill("sample.test")
    ui("#discover").click()
    expect(ui("#lookup")).to_contain_text("Sign-in required")
    expect(ui("#send")).to_be_disabled()
    ui_auth[0] = False
    ui("#discover").click()
    expect(ui("#target")).to_contain_text("https://sample.test/submit")
    expect(ui("#target bdi")).to_have_text(["Example Labs", "<b>Reports</b>"])
    expect(ui("#target b")).to_have_count(0)
    expect(ui("#delivery-info")).to_be_hidden()
    ui("#message").fill("token: sample-value")
    ui("#files").set_input_files(dict(name="sample.txt", mimeType="text/plain", buffer=b"abc"))
    ui("#send").click()
    expect(warning).to_contain_text("https://sample.test")
    expect(warning).to_contain_text("one whole file")
    expect(warning).to_contain_text("potentially sensitive text")
    expect(warning).not_to_contain_text("sample-value")
    warning.get_by_text("Cancel", exact=True).click()
    expect(ui("#message")).to_have_value("token: sample-value")
    ui("#list button[aria-label^=Remove]").click()
    ui("#message").fill("Test destination")
    ui("#report-subject").fill("Form subject")
    ui("#send").click()
    expect(warning).to_contain_text("Destination · <b>Add an image?</b>")
    expect(warning.locator("b")).to_have_count(0)
    warning.get_by_text("Cancel", exact=True).click()
    ui("#more").click()
    ui("#save").click()
    expect(warning).to_contain_text("Destination · <b>Add an image?</b>")
    warning.get_by_text("Cancel", exact=True).click()
    expect(ui("main")).to_have_js_property("inert", False)
    ui("#domain").fill("other.test")
    expect(ui("#target")).to_have_text("")
    expect(ui("#send")).to_be_disabled()
    with page.expect_download():
        ui("#more").click()
        ui("#save").click()
    ui("#domain").fill("sample.test")
    ui("#discover").click()
    expect(ui("#target")).to_contain_text("https://sample.test/submit")
    assert not posts
    ui("#send").click()
    warning.get_by_text("Continue", exact=True).click()
    expect(ui("#status")).to_have_text("Feedback #3 sent", use_inner_text=True)
    ui("#status button").first.click()
    assert posts == ["https://sample.test/submit"]
    expect(ui("#status")).to_contain_text("Reference example-71")
    ui("#open").click()
    ui("#history button").click()
    expect(ui("#heading")).to_have_text("Form subject")
    expect(ui("#content code").first).to_have_text("example-71")
    expect(ui("#content")).to_contain_text("Test destination")
    expect(ui("#follow")).to_be_hidden()
    ui("#close").click()
    bundle = note_archive(folder)
    ui("#bundle").set_input_files(dict(name="note.ufb", mimeType="application/zip", buffer=bundle))
    expect(ui("#reporting")).to_contain_text("Example reporter 2.3.4")
    ui("#send").click()
    expect(warning).to_contain_text("app or trace details")
    warning.get_by_text("Continue", exact=True).click()
    expect(ui("#status")).to_have_text("Feedback #4 sent", use_inner_text=True)
    ui("#status button").first.click()
    expect(ui("#status")).to_contain_text("Reference " + NOTE_ID[:8] + " (from your draft)")
    assert len(posts) == 2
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
    }""", list(bundle))
    expect(ui("#message")).to_have_value("Local note")
    expect(ui("#report-subject")).to_have_value("Local subject")
    expect(ui("#generated")).to_be_visible()
    ui("#more").click()
    ui("#save-draft").click()
    expect(ui("#storage")).to_contain_text("saved once")
    page.once("dialog", lambda dialog: dialog.accept())
    ui("#clear").click()
    ui("#open").click()
    ui("#resume").click()
    expect(ui("#title")).to_have_text("Imported bundle")
    expect(ui("#send")).to_be_disabled()
    expect(ui("#domain")).to_have_value("https://sample.test")
    ui("#local").click()
    ui("#send").click()
    expect(warning).to_contain_text("started for https://sample.test")
    expect(warning).to_contain_text(base)
    warning.get_by_text("Cancel", exact=True).click()
    expect(ui("#report-subject")).not_to_be_editable()
    expect(ui("#generated")).to_be_visible()
    ui("#edit").click()
    ui("#report-subject").fill("Edited subject")
    expect(ui("#generated")).to_be_hidden()
    ui("#message").fill("Changed offline")
    with page.expect_download() as download:
        ui("#more").click()
        ui("#save").click()
    copy = folder / "copy.ufb"
    download.value.save_as(copy)
    edited, _ = unpack(copy)
    assert edited.subject == "Edited subject" and edited.subjectSource is None
    assert not {"reportingApp", "reportingAppVersion"}.intersection(edited.model_dump())
    assert edited.message == "Changed offline"
    assert str(edited.id) != NOTE_ID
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


NOTE_ID = "94939d95-4cd7-4099-8ea0-6b7cfbf0483e"


def note_archive(folder):
    from ufb.model import Manifest, VERSION
    from ufb.archive import pack

    path = folder / "note.ufb"
    pack(path, Manifest(
        ufb=VERSION, id=NOTE_ID, message="Local note", subject="Local subject",
        subjectSource="generated", reportingApp="Example reporter", reportingAppVersion="2.3.4",
    ), {})
    return path.read_bytes()


def main():
    with tempfile.TemporaryDirectory() as tmp, socket.socket() as sock:
        folder = Path(tmp)
        app = create(SQLiteStore(str(folder / "synthetic.db")))
        app.router.routes.pop()  # Replace the dist mount with the source assets.
        app.mount("/app", StaticFiles(directory=ROOT / "apps/web", html=True))
        app.mount("/web", StaticFiles(directory=ROOT / "web"))
        sock.bind(("127.0.0.1", 0))
        server = uvicorn.Server(uvicorn.Config(app, log_level="warning"))
        thread = threading.Thread(target=server.run, kwargs={"sockets": [sock]}, daemon=True)
        thread.start()
        try:
            for _ in range(100):
                if server.started:
                    break
                time.sleep(0.05)
            assert server.started
            with sync_playwright() as pw:
                browser = pw.chromium.launch(executable_path=os.environ.get("CHROMIUM"))
                exercise(browser, f"http://127.0.0.1:{sock.getsockname()[1]}", folder)
                browser.close()
        finally:
            server.should_exit = True
            thread.join(5)


if __name__ == "__main__":
    main()
