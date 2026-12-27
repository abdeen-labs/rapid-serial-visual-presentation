import SwiftUI
import SwiftData
internal import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Add Article: a sheet that takes a link and adds the article it leads
/// to, read as the share extension reads a shared link
/// (``WebArticleLoader``). A link to a PDF or EPUB downloads and goes to
/// the library's import queue instead (`onImportFile`).
///
/// A link on the clipboard is one Paste away. The sheet looks for one
/// without reading the clipboard (no paste prompt), and the system's
/// paste button reads it only when tapped.
struct AddArticleView: View {
    /// Takes a downloaded file to import, which the import queue deletes
    /// once imported.
    let onImportFile: (URL) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(ReaderSettings.Keys.defaultWPM) private var defaultWPM: Int = ReaderSettings.Defaults.defaultWPM
    @Query private var documents: [Document]

    @State private var form = WebArticleImport()
    @State private var loadTask: Task<Void, Never>?
    @State private var clipboardMayHoldLink = false
    /// The library's web articles by ``WebArticleLink/matchKey(for:)``, to
    /// their titles, gathered when the sheet opens.
    @State private var libraryLinks: [String: String] = [:]
    @FocusState private var isLinkFocused: Bool

    /// The title of the article already in the library at this link.
    private var existingTitle: String? {
        guard let key = form.link.flatMap(WebArticleLink.matchKey(for:)) else { return nil }
        return libraryLinks[key]
    }

    var body: some View {
        sheetContainer
            .onAppear {
                libraryLinks = Self.links(in: documents)
                isLinkFocused = true
            }
            .onDisappear {
                loadTask?.cancel()
            }
            .task(id: scenePhase) {
                guard scenePhase == .active else { return }
                clipboardMayHoldLink = await Self.clipboardMayHoldLink()
            }
            #if os(iOS)
            .onReceive(NotificationCenter.default.publisher(for: UIPasteboard.changedNotification)) { _ in
                Task { clipboardMayHoldLink = await Self.clipboardMayHoldLink() }
            }
            #endif
    }

    @ViewBuilder
    private var sheetContainer: some View {
        #if os(iOS)
        NavigationStack {
            content
                .navigationTitle("Add Article")
                .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
        #else
        // A macOS sheet shows no navigation title.
        VStack(spacing: 0) {
            Text("Add Article")
                .displayType(28, relativeTo: .title)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Self.margin)
                .padding(.top, 24)
                .accessibilityAddTraits(.isHeader)
            content
        }
        .frame(minWidth: 460, idealWidth: 500, minHeight: 240)
        .background { AmbientBackdrop(tone: .ember, strength: 0.45) }
        #endif
    }

    private static let margin: CGFloat = 24

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                linkField
                if clipboardMayHoldLink && form.text.isEmpty && !form.isBusy {
                    PasteButton(supportedContentTypes: [.url, .plainText]) { providers in
                        paste(providers)
                    }
                    .buttonBorderShape(.capsule)
                    .labelStyle(.titleAndIcon)
                    // Neutral: red is for the one primary action, Add.
                    .tint(Color(white: 0.24))
                }
                statusRow
                    .font(.callout)
            }
            .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: form.phase)
            .padding(.horizontal, Self.margin)
            .padding(.vertical, 20)
            .constrainedAndCentered(maxWidth: 560)
        }
        .scrollBounceBehavior(.basedOnSize)
        #if os(iOS)
        .background { AmbientBackdrop(tone: .ember, strength: 0.45) }
        #endif
        .toolbar { toolbarContent }
    }

    private var linkField: some View {
        TextField("Link", text: $form.text, prompt: Text(verbatim: "https://"))
            .textFieldStyle(.plain)
            .font(.title3)
            .autocorrectionDisabled()
            #if os(iOS)
            .keyboardType(.URL)
            .textContentType(.URL)
            .textInputAutocapitalization(.never)
            .submitLabel(.go)
            #endif
            .focused($isLinkFocused)
            .disabled(form.isBusy)
            .onSubmit { submit() }
            .padding(16)
            // The room around the text takes a tap too. Behind the field, so
            // it never takes one meant for the text.
            .background {
                Color.clear
                    .contentShape(.rect)
                    .onTapGesture { isLinkFocused = true }
                    .accessibilityHidden(true)
            }
            .strobeCard(cornerRadius: 16)
    }

    @ViewBuilder
    private var statusRow: some View {
        switch form.phase {
        case .loading(let url):
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("Loading \(Self.displayHost(of: url))\u{2026}")
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .foregroundStyle(.secondary)
        case .adding, .done:
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("Adding\u{2026}")
            }
            .foregroundStyle(.secondary)
        case .failed, .short:
            if let status = form.status {
                Label(status, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
            }
        case .editing:
            if let existingTitle {
                Label("In your library as \u{201C}\(existingTitle)\u{201D}", systemImage: "books.vertical")
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Cancel") {
                loadTask?.cancel()
                dismiss()
            }
            .tint(.primary)
        }
        ToolbarItem(placement: .confirmationAction) {
            if form.isBusy {
                ProgressView()
                    .controlSize(.small)
            } else {
                Button(form.confirmationTitle) {
                    submit()
                }
                .disabled(!form.canSubmit)
            }
        }
    }

    // MARK: - Adding

    private func submit() {
        guard let action = form.submit() else { return }
        loadTask?.cancel()
        loadTask = Task {
            do {
                switch action {
                case .load(let url):
                    let outcome = try await WebArticleLoader.load(url)
                    if case .file(let file) = outcome {
                        guard !Task.isCancelled else {
                            try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
                            return
                        }
                        _ = form.finishLoading(outcome)
                        onImportFile(file)
                        dismiss()
                        return
                    }
                    try Task.checkCancellation()
                    // Short pages wait for Add Anyway.
                    guard let item = form.finishLoading(outcome) else { return }
                    try await add(item)
                case .add(let item):
                    try await add(item)
                }
            } catch {
                form.fail(error)
            }
        }
    }

    private func add(_ item: SharedItem) async throws {
        try await WebArticleLoader.add(item, to: modelContext, wordsPerMinute: defaultWPM)
        form.finishAdding()
        dismiss()
    }

    // MARK: - Clipboard

    /// Fills in the link from the system paste button and adds it.
    private func paste(_ providers: [NSItemProvider]) {
        guard let provider = providers.first else { return }
        if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                let text = url?.absoluteString
                Task { @MainActor in receivePaste(text) }
            }
        } else {
            _ = provider.loadObject(ofClass: String.self) { string, _ in
                Task { @MainActor in receivePaste(string) }
            }
        }
    }

    private func receivePaste(_ text: String?) {
        guard let text, !form.isBusy else { return }
        form.text = text
        submit()
    }

    /// Whether the clipboard may hold a link, found without reading what it
    /// holds, so the system doesn't ask to allow pasting. On macOS that
    /// means a copied URL; a link inside copied text still pastes with ⌘V.
    private static func clipboardMayHoldLink() async -> Bool {
        #if os(iOS)
        let pasteboard = UIPasteboard.general
        if pasteboard.hasURLs { return true }
        guard pasteboard.hasStrings else { return false }
        let probableWebURL = \UIPasteboard.DetectedValues.probableWebURL
        let patterns = try? await pasteboard.detectedPatterns(for: [probableWebURL])
        return patterns?.contains(probableWebURL) ?? false
        #else
        return NSPasteboard.general.types?.contains(.URL) ?? false
        #endif
    }

    // MARK: - Library

    private static func links(in documents: [Document]) -> [String: String] {
        var links: [String: String] = [:]
        for document in documents {
            guard let url = SharedItem.webURL(from: document.fileName),
                  let key = WebArticleLink.matchKey(for: url) else { continue }
            links[key] = document.title
        }
        return links
    }

    /// The host as people read it, such as "nytimes.com".
    private static func displayHost(of url: URL) -> String {
        let host = url.host() ?? url.absoluteString
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}
