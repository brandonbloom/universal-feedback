#if DEBUG
import SwiftUI
import UFB
@_spi(Apps) import UFBUI

@MainActor
private func composerPreview(failed: Bool = false) -> some View {
    let model = Composer()
    model.configureReceiver(port: "57704", approval: Approval(arguments: [
        "UFBPort": "57704", "UFBApprovalDirectory": "/example/approved"
    ]))
    model.draft.message = failed ? "Search loses my filters when I go back to the results."
        : "I filtered the list and opened a result."
    model.draft.title = FeedbackTitle(text: "Search filters reset on return", generated: true)
    model.suggestion = SelectedApp(name: "Sample Catalog", version: "2.1.0")
    if !failed {
        try! model.draft.addImage(sampleScreenshot(rows: 2))
        model.draft.place(model.draft.files[0], at: nil)
        model.draft.setText("Then I went back, and every result was there again.", after: model.draft.files[0].id)
        model.draft.title = FeedbackTitle(text: "Search filters reset on return", generated: true)
        model.capture.showPreview(try! Evidence(image: sampleScreenshot(rows: 2), name: "Sample"))
    }
    model.cursor.focus = MessagePosition(offset: .max)
    if failed {
        model.includesAppDetails = true
        model.report = try! Draft(id: UUID(uuidString: "82d1c1e9-217a-431e-980f-f1e16f534135")!,
                                  title: model.draft.title, message: model.draft.message, app: model.draft.app).review()
        model.destination = LocalReceiver.endpoint(port: model.port)
        model.status = "Delivery unconfirmed."
    }
    return Editor(model: model, dismiss: {}).frame(width: 720, height: 600)
}

private struct FrozenPreview: NSViewRepresentable {
    let screen: FrozenScreen
    let target: ScreenTarget

    func makeNSView(context: Context) -> FrozenScreenView {
        let view = FrozenScreenView(screen: screen)
        view.show(target)
        return view
    }
    func updateNSView(_ view: FrozenScreenView, context: Context) {}
}

@MainActor
private func quickPreview(access: Bool = true, _ change: (Composer) -> Void = { _ in }) -> some View {
    let size = CGSize(width: 860, height: 600)
    let image = NSBitmapImageRep(data: sampleScreenshot(rows: 7))!.cgImage!
    let app = ScreenWindow(id: 1, app: "Sample Tasks", pid: 1, frame: CGRect(x: 70, y: 40, width: 720, height: 380))
    let screen = FrozenScreen(display: 1, size: size, image: image, windows: [app])
    let state = QuickState()
    state.needsAccess = !access
    if access {
        state.front = screen.target(app)
        state.whole = screen.whole
    }
    let model = Composer()
    model.configureReceiver(port: "57704", approval: nil)
    change(model)
    model.cursor.focus = nil
    return ZStack(alignment: .bottom) {
        if access { FrozenPreview(screen: screen, target: screen.target(app)) } else { Color(nsColor: .underPageBackgroundColor) }
        QuickFeedbackForm(model: model, state: state, capture: { _ in }, allow: { _ in }, expand: {}, close: {}, resize: { _ in })
            .padding(.bottom, 22)
    }
    .frame(width: size.width, height: size.height)
}

#Preview("GitHub destination") {
    let model = Composer()
    model.enterDestination("github.com/example/catalog/issues")
    model.finishDestination()
    model.draft.message = "The search results disappear when I go back."
    model.cursor.focus = MessagePosition(offset: .max)
    return Editor(model: model, dismiss: {}).frame(width: 720, height: 600)
}

#Preview("GitHub account") {
    let model = Composer()
    model.github = .sample
    model.enterDestination("github.com/example/catalog/issues")
    model.finishDestination()
    model.draft.message = "The search results disappear when I go back."
    model.cursor.focus = MessagePosition(offset: .max)
    return Editor(model: model, dismiss: {}).frame(width: 720, height: 600)
}

#Preview("Quick Feedback") {
    quickPreview { model in
        model.draft.message = "The filters are gone when I come back from a result."
        for rows in [2, 4] { try! model.draft.addImage(sampleScreenshot(rows: rows)) }
    }
}
#Preview("Quick Feedback question") {
    quickPreview { model in
        model.draft.message = "Both. It happens right after I sign in."
        model.question = Question(report: UUID(), address: URL(string: "http://127.0.0.1:57704/reports/1")!,
                                  title: "Search filters reset on return",
                                  text: "Does this happen with saved filters, or only new ones?")
    }
}
#Preview("Quick Feedback checks") {
    quickPreview { model in
        model.draft.message = "See the attached screenshot."
        model.sendChecks = LocalSendChecks(id: model.draft.id, endpoint: model.receiver!, questions: [.missing(.screenshot)], screenshotID: nil)
    }
}
#Preview("Questions at Send") {
    let model = Composer()
    model.useEmail("support@shop.example")
    let checks = LocalSendChecks(id: model.draft.id, endpoint: URL(string: "mailto:support@shop.example")!, questions: [
        .missing(.screenshot), .secret("sunflower-42"), .app("Sample Catalog 2.1.0"), .locations(["Photo.jpg"])
    ], screenshotID: UUID())!
    return SendCheckPanel(model: model, checks: checks) { _ in }.padding(20).frame(width: 440)
}
#Preview("Questions for an issue") {
    let model = Composer()
    model.enterDestination("example/catalog")
    let checks = LocalSendChecks(id: model.draft.id, endpoint: URL(string: "ufb+github://github.com/example/catalog")!, questions: [
        .address, .unattachedIssue(["Results.png"])
    ], screenshotID: nil)!
    return SendCheckPanel(model: model, checks: checks) { _ in }.padding(20).frame(width: 440)
}
#Preview("Marks in a draft") {
    let model = Composer()
    model.useEmail("support@shop.example")
    model.suggestion = SelectedApp(name: "Sample Catalog", version: "2.1.0")
    model.draft.message = "I can’t sign in with password: sunflower-42 on the shop page.\nMy other one, tulip-77, works."
    model.removeSecret("tulip-77")
    let photo = samplePhoto()
    model.draft.append([photo])
    model.place([photo])
    model.cursor.focus = nil
    return Editor(model: model, dismiss: {}).frame(width: 720, height: 640)
}
#Preview("Quick Feedback without access") { quickPreview(access: false) }
#Preview("Menu bar icons") {
    HStack(spacing: 24) {
        Image(nsImage: .feedbackMark(draft: false, waiting: false)).resizable().frame(width: 80, height: 80)
        Image(nsImage: .feedbackMark(draft: true, waiting: false)).resizable().frame(width: 80, height: 80)
        Image(nsImage: .feedbackMark(draft: false, waiting: true)).resizable().frame(width: 80, height: 80)
        Image(nsImage: .feedbackMark(draft: true, waiting: false))
        Image(nsImage: .feedbackMark(draft: false, waiting: true))
    }
    .padding(24)
}

#Preview("Email") {
    let model = Composer()
    model.draft.message = "I filtered the list and opened a result."
    model.draft.title = FeedbackTitle(text: "Search filters reset on return")
    try! model.draft.addImage(sampleScreenshot(rows: 2))
    model.draft.place(model.draft.files[0], at: nil)
    model.draft.setText("Then I went back, and every result was there again.", after: model.draft.files[0].id)
    model.cursor.focus = MessagePosition(offset: .max)
    model.email = "sam@example.org"
    return Editor(model: model, dismiss: {}).frame(width: 720, height: 600)
}
#Preview("Security problem") {
    let model = Composer()
    model.draft.message = "Anyone with a link to my list can also delete it."
    model.draft.security = true
    model.unfinished = "example.org"
    model.cursor.focus = MessagePosition(offset: .max)
    let contact = SecurityContact("https://example.org/security")!
    model.foundSecurity = FoundSecurity(place: model.unfinished!, route: .contact(contact))
    return Editor(model: model, dismiss: {}).frame(width: 720, height: 600)
}
#Preview("Screen access") {
    let model = Composer()
    model.configureReceiver(port: "57704", approval: nil)
    model.suggestion = SelectedApp(name: "Sample Catalog", version: "2.1.0")
    model.capture.suggest(target: .current(1), permitted: { false })
    model.cursor.focus = MessagePosition(offset: .max)
    return Editor(model: model, dismiss: {}).frame(width: 720, height: 600)
}

#Preview("Screen access guide") {
    let app = GuideApp(url: URL(fileURLWithPath: "/Applications/Feedback.app"), name: "Feedback",
                       icon: .feedbackMark)
    return VStack(spacing: 32) {
        ForEach([GuideState.Step.drag, .done], id: \.self) { step in
            AccessGuideView(state: GuideState(step: step), app: app, animatesArrow: false) {}
                .frame(width: 512, height: GuideLayout.height)
        }
    }
    .padding(20)
}
#Preview("Draft") { composerPreview() }
#Preview("Retry") { composerPreview(failed: true) }

private func sent(_ id: String, at time: TimeInterval, subject: String, _ message: String,
                  files: [Evidence] = []) -> SentFeedback {
    let draft = Draft(id: UUID(uuidString: id)!, title: FeedbackTitle(text: subject), message: message, files: files)
    return SentFeedback(try! draft.review(), at: Date(timeIntervalSince1970: time))
}

#Preview("Sent feedback") {
    let file = try! Evidence(image: sampleScreenshot(rows: 3), name: "results")
    let history = HistorySelection()
    history.entries = [sent("82d1c1e9-217a-431e-980f-f1e16f534135", at: 1700000000,
                            subject: "Results scroll position", "The results list scrolls back to the top.", files: [file])]
    history.copies = [history.entries[0].id: SentFiles(files: [file], comments: [:])]
    return HistoryView(history: history, composer: Composer())
        .environment(\.locale, Locale(identifier: "en_US"))
        .environment(\.timeZone, TimeZone(secondsFromGMT: 0)!)
        .frame(width: 800, height: 600)
}

#Preview("Draft in the feedback window") {
    let composer = Composer()
    composer.configureReceiver(port: "57704", approval: nil)
    composer.draft.message = "Every result is in the list two times."
    composer.draft.title = FeedbackTitle(text: "Search results appear twice")
    composer.draftEntries = [DraftEntry(id: composer.localID, title: "Search results appear twice",
                                        modified: Date(timeIntervalSince1970: 1700100000), retry: false, fileCount: 0)]
    composer.cursor.focus = MessagePosition(offset: .max)
    let history = HistorySelection()
    history.entries = [sent("0a1b2c3d-217a-431e-980f-f1e16f534135", at: 1700000000,
                            subject: "Search filters reset on return", "Search loses my filters when I go back to the results.")]
    history.writing = true
    return HistoryView(history: history, composer: composer)
        .environment(\.locale, Locale(identifier: "en_US"))
        .environment(\.timeZone, TimeZone(secondsFromGMT: 0)!)
        .frame(width: 800, height: 600)
}

#Preview("Picture comments") {
    let file = try! Evidence(image: sampleScreenshot(rows: 4), name: "Results")
    return MediaCommentEditor(target: file, notes: [
        FileNote(file: file.id, comment: "This row shows up twice.", x: 0.62, y: 0.59),
        FileNote(file: file.id, comment: "The filter I chose is gone.", x: 0.5, y: 0.26),
        FileNote(file: file.id, comment: "It happens on every search.")
    ]) { _ in }.frame(width: 800, height: 540)
}

#Preview("Recent feedback") {
    let history = HistorySelection()
    history.entries = [
        sent("5ae975d1-9e07-4f9d-8b8f-76d58307443a", at: 1700000000,
             subject: "Search filters reset on return", "Search loses my filters when I go back to the results."),
        sent("82d1c1e9-217a-431e-980f-f1e16f534135", at: 1699900000,
             subject: "Results scroll position", "The results list scrolls back to the top.")
    ]
    history.questions = [history.entries[1].id]
    let composer = Composer()
    composer.draft.message = "Search results appear twice"
    composer.draftEntries = [
        DraftEntry(id: composer.localID, title: composer.draft.message,
                   modified: Date(timeIntervalSince1970: 1700100000), retry: false, fileCount: 0),
        DraftEntry(id: UUID(), title: "Collection page won’t load",
                   modified: Date(timeIntervalSince1970: 1700050000), retry: true, fileCount: 1)
    ]
    return HistoryView(history: history, composer: composer)
        .environment(\.locale, Locale(identifier: "en_US"))
        .environment(\.timeZone, TimeZone(secondsFromGMT: 0)!)
        .frame(width: 800, height: 600)
}
#endif
