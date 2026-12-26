#if os(iOS)
import SwiftUI

/// The form on iPhone and iPad.
struct FormBody: View {
    @ObservedObject var model: FormModel
    let close: () -> Void
    @State private var showingFrom = false
    @State private var showingPrivacy = false
    @State private var deleting = false

    private var showsFrom: Bool { showingFrom || model.draft.from != nil }
    private var addsScreenshot: Bool { model.screenshot != nil && model.dismissedScreenshot }

    var body: some View {
        NavigationStack {
            DraftForm(draft: $model.draft, tools: model.tools, offersMore: !showsFrom || addsScreenshot) {
                FormFields(model: model, showsFrom: showsFrom)
            } above: {
                FormNotice(model: model)
            } below: {
                SuggestedScreenshot(model: model) { model.tools.viewing = $0 }
            } more: {
                if addsScreenshot { Button("Screenshot", systemImage: "camera", action: model.addScreenshot) }
                if !showsFrom { Button("From", systemImage: "person.crop.circle") { showingFrom = true } }
            }
            .background(Color(uiColor: .systemBackground))
            .animation(.snappy, value: showsFrom)
            .animation(.snappy, value: model.offersScreenshot)
            .disabled(model.busy)
            .navigationTitle("Feedback")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark", action: close).disabled(model.busy)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("More options", systemImage: moreIcon) { options }.disabled(model.busy)
                        .confirmationDialog("Delete this draft?", isPresented: $deleting, titleVisibility: .visible) {
                            Button("Delete Draft", role: .destructive) {
                                Task {
                                    await model.delete()
                                    close()
                                }
                            }
                        }
                }
                if #available(iOS 26, *) { ToolbarSpacer(.fixed, placement: .topBarTrailing) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(model.saves ? "Save" : model.draft.tried ? "Retry" : "Send") {
                        if model.saves { saveCopy() } else { Task { await model.submit() } }
                    }
                    .mainButton().disabled(!model.isReady).keyboardShortcut(.return, modifiers: .command)
                }
            }
            .sheet(isPresented: $showingPrivacy) {
                NavigationStack {
                    Form { DetailRows(model: model) }
                        .navigationTitle("Privacy Controls")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showingPrivacy = false } } }
                }.presentationDetents([.medium, .large])
            }
            .sheet(isPresented: .presenting($model.questions)) {
                SendQuestionSheet("Send to \(FormModel.appName)?", place: FormModel.appName, action: "Send",
                                  questions: model.questions ?? [], remembers: false,
                                  addScreenshot: model.screenshot == nil ? nil : {
                                      // Adding returns to the draft, so the person sees the picture before it goes anywhere.
                                      model.questions = nil
                                      model.addScreenshot()
                                  }) { answers in Task { await model.submit(answers) } } extra: {}
            }
            .draftTools(model.tools, draft: $model.draft)
        }
    }

    /// A toolbar button already has a circle around it on newer systems.
    private var moreIcon: String { if #available(iOS 26, *) { "ellipsis" } else { "ellipsis.circle" } }

    @ViewBuilder private var options: some View {
        if !model.draft.details.isEmpty { Button("Privacy Controls", systemImage: "hand.raised") { showingPrivacy = true } }
        if !model.saves { Button("Save a Copy…", systemImage: "square.and.arrow.down", action: saveCopy).disabled(!model.canSaveCopy) }
        Divider()
        Button("Delete Draft", systemImage: "trash", role: .destructive) { deleting = true }.disabled(model.draft.isBlank)
    }

    private func saveCopy() {
        Task { if let copy = await model.copy() { model.tools.save(ExportDocument(bundle: copy.bundle, title: copy.title)) } }
    }
}
#endif
