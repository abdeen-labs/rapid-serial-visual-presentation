import SwiftUI
import SwiftData

/// A sheet for typing or pasting plain text to add directly to the library:
/// a title, the text, and a running word count with its reading time.
struct TextInputView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(iOS)
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    #endif
    @AppStorage(ReaderSettings.Keys.defaultWPM) private var defaultWPM: Int = ReaderSettings.Defaults.defaultWPM

    @State private var title: String = ""
    @State private var inputText: String = ""
    @State private var saveError: String?
    @State private var isSaving = false
    @State private var showDiscardConfirmation = false
    @State private var approximateWordCount = 0
    @State private var wordCountTask: Task<Void, Never>?
    @FocusState private var editorFocused: Bool

    /// Whether the user has typed anything worth protecting from accidental dismissal.
    private var hasUnsavedInput: Bool {
        !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Recomputes the displayed word count, debounced and off the main actor.
    /// As a computed property this ran on every body evaluation — after
    /// pasting a book-length text, each keystroke in the *title* field
    /// re-scanned the whole text on the main thread.
    private func scheduleWordCount(for text: String) {
        wordCountTask?.cancel()
        wordCountTask = Task {
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            let count = await Task.detached(priority: .utility) {
                ApproximateWordCount.of(text)
            }.value
            guard !Task.isCancelled else { return }
            approximateWordCount = count
        }
    }

    private var canSave: Bool {
        !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        sheetContainer
            .onAppear {
                editorFocused = true
            }
            .onChange(of: inputText) { _, newText in
                scheduleWordCount(for: newText)
            }
            .interactiveDismissDisabled(hasUnsavedInput || isSaving)
            .confirmationDialog(
                "Discard this text?",
                isPresented: $showDiscardConfirmation,
                titleVisibility: .visible
            ) {
                Button("Discard", role: .destructive) { dismiss() }
                Button("Keep Editing", role: .cancel) {}
            }
            .alert("Save Error", isPresented: .init(isPresent: $saveError)) {
                Button("OK") { saveError = nil }
            } message: {
                Text(saveError ?? "")
            }
    }

    @ViewBuilder
    private var sheetContainer: some View {
        #if os(iOS)
        NavigationStack {
            editor
                .navigationTitle("New Text")
                .navigationBarTitleDisplayMode(.inline)
        }
        #else
        editor
            .frame(minWidth: 560, minHeight: 460)
        #endif
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 0) {
            TextField("Title", text: $title)
                .displayType(isShort ? 24 : 36, relativeTo: .largeTitle)
                .textFieldStyle(.plain)
                .disabled(isSaving)
                .padding(.horizontal, Self.margin)
                .padding(.top, titleTopPadding)
                .padding(.bottom, 6)
                #if os(iOS)
                .submitLabel(.next)
                #endif
                .onSubmit {
                    editorFocused = true
                }

            ZStack(alignment: .topLeading) {
                TextEditor(text: $inputText)
                    // Locked during save: the save uses a snapshot of the
                    // text, so edits made mid-save would be silently lost
                    // when the sheet dismisses.
                    .disabled(isSaving)
                    .font(Self.textFont)
                    .lineSpacing(Self.lineSpacing)
                    .scrollContentBackground(.hidden)
                    .focused($editorFocused)
                    .mask { editorMask }
                    // The text view insets its lines by 5 points itself.
                    .padding(.horizontal, Self.margin - 5)
                    .padding(.vertical, 8)
                    .accessibilityLabel("Text")

                if inputText.isEmpty {
                    emptyEditorPrompt
                        .padding(.horizontal, Self.margin)
                        .padding(.top, Self.promptTopInset)
                }
            }
            .frame(maxHeight: .infinity)
        }
        .constrainedAndCentered(maxWidth: Self.columnWidth)
        .background { AmbientBackdrop(tone: .ember, strength: 0.45) }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            footer
        }
        .toolbar {
            toolbarContent
        }
    }

    /// The page's side margins, and its widest column.
    private static let margin: CGFloat = 24
    private static let columnWidth: CGFloat = 720

    private var titleTopPadding: CGFloat {
        #if os(macOS)
        28
        #else
        isShort ? 4 : 12
        #endif
    }

    /// A landscape iPhone, where the keyboard leaves the text only a few
    /// lines, so what's around it takes less room.
    private var isShort: Bool {
        #if os(iOS)
        verticalSizeClass == .compact
        #else
        false
        #endif
    }

    /// Text set to be read over: a step up from macOS's 13-point body, with
    /// open lines.
    private static var textFont: Font {
        #if os(macOS)
        .title3
        #else
        .body
        #endif
    }
    private static let lineSpacing: CGFloat = 5

    /// Lines the prompt up with the editor's first line of text, which the
    /// platform text views inset by different amounts.
    private static var promptTopInset: CGFloat {
        #if os(macOS)
        8
        #else
        16
        #endif
    }

    private var emptyEditorPrompt: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Type or paste the text you want to read.")
                .font(Self.textFont)
                .lineSpacing(Self.lineSpacing)
                .foregroundStyle(.secondary)
                .allowsHitTesting(false)
                .accessibilityHidden(true)

            PasteButton(payloadType: String.self) { strings in
                let pasted = strings.joined(separator: "\n\n")
                guard !pasted.isEmpty else { return }
                inputText = pasted
            }
            .buttonBorderShape(.capsule)
            .labelStyle(.titleAndIcon)
            // Neutral: red is for the one primary action, Add.
            .tint(Color(white: 0.24))
            .disabled(isSaving)
        }
    }

    private var footer: some View {
        Text(wordCountLabel)
            .font(StrobeTheme.metadataFont)
            .foregroundStyle(.secondary)
            .monospacedDigit()
            .contentTransition(reduceMotion ? .identity : .numericText())
            .animation(reduceMotion ? nil : .snappy, value: approximateWordCount)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Self.margin)
            .padding(.top, isShort ? 8 : 22)
            .padding(.bottom, isShort ? 6 : 12)
            .constrainedAndCentered(maxWidth: Self.columnWidth)
    }

    /// Fades the text out at the editor's foot, where it scrolls away above
    /// the word count.
    private var editorMask: some View {
        VStack(spacing: 0) {
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 20)
        }
    }

    private var wordCountLabel: String {
        switch approximateWordCount {
        case 0:
            return "No text yet"
        case 1:
            return "1 word"
        default:
            let minutes = ReadingTime.minutes(words: approximateWordCount, wordsPerMinute: defaultWPM)
            return "\(approximateWordCount.formatted()) words · about \(ReadingTime.label(minutes: minutes)) at \(defaultWPM) wpm"
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Cancel") {
                if hasUnsavedInput {
                    showDiscardConfirmation = true
                } else {
                    dismiss()
                }
            }
            .tint(.primary)
            .disabled(isSaving)
        }
        ToolbarItem(placement: .confirmationAction) {
            if isSaving {
                ProgressView()
                    .controlSize(.small)
            } else {
                Button("Add") {
                    save()
                }
                .disabled(!canSave)
                .keyboardShortcut(.return, modifiers: .command)
            }
        }
    }

    // MARK: - Save

    private func save() {
        guard !isSaving else { return }
        let trimmedText = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty else { return }

        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        isSaving = true

        Task {
            defer { isSaving = false }

            // Tokenizing, complexity analysis (NLTagger), and storage-blob
            // encoding are expensive on long pasted texts — run them off the
            // main thread so the sheet stays responsive.
            let prepared = await Task.detached(priority: .userInitiated) {
                TextImport.prepare(trimmedText)
            }.value

            guard let prepared else {
                saveError = "No readable text found."
                return
            }

            let document = TextImport.makeDocument(
                from: prepared,
                title: trimmedTitle,
                wordsPerMinute: defaultWPM
            )
            modelContext.insert(document)
            do {
                try modelContext.save()
            } catch {
                modelContext.delete(document)
                saveError = "Could not save: \(error.localizedDescription)"
                return
            }

            dismiss()
        }
    }
}
