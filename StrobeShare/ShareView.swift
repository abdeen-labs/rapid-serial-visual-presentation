import SwiftUI

/// The share sheet: the shared text's title and opening lines with its
/// length, and Cancel and Add. Adding leaves the text for the app, which
/// puts it in the library the next time it's open.
struct ShareView: View {
    @Bindable var model: ShareModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(iOS)
    @FocusState private var titleIsFocused: Bool
    #endif

    var body: some View {
        container
            .preferredColorScheme(.dark)
            .tint(StrobeTheme.accent)
            .animation(.easeInOut(duration: 0.2), value: model.phase)
            .alert("Couldn't Add to Strobe", isPresented: addErrorIsPresented) {
                Button("OK") { model.addError = nil }
            } message: {
                Text(model.addError ?? "")
            }
            .onChange(of: model.phase) { _, phase in
                if phase == .added {
                    AccessibilityNotification.Announcement("Added to Library").post()
                }
            }
    }

    private var addErrorIsPresented: Binding<Bool> {
        Binding(
            get: { model.addError != nil },
            set: { if !$0 { model.addError = nil } }
        )
    }

    // MARK: - Layout

    // iOS presents the extension as a sheet with a navigation bar; the Mac
    // shows it as a panel with its buttons along the bottom, like its other
    // share sheets.
    @ViewBuilder
    private var container: some View {
        #if os(iOS)
        NavigationStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background { ShareLight() }
                .navigationTitle("Add to Strobe")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        cancelButton
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        addButton
                    }
                }
        }
        #else
        VStack(spacing: 0) {
            Text("Add to Strobe")
                .font(.headline)
                .padding(.vertical, 12)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 12) {
                Spacer(minLength: 0)
                cancelButton
                addButton
                    .buttonStyle(.borderedProminent)
            }
            .padding(16)
        }
        .frame(width: 480, height: 440)
        .background { ShareLight() }
        #endif
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .loading:
            ProgressView("Finding the text\u{2026}")
                .foregroundStyle(Self.quietText)
        case .ready:
            preview
        case .nothingToRead:
            ContentUnavailableView {
                Label {
                    Text("No Text Found")
                        .displayType(26, relativeTo: .title)
                } icon: {
                    Image(systemName: "doc.text.magnifyingglass")
                }
            }
        case .added:
            addedConfirmation
                .transition(confirmationTransition)
        }
    }

    /// The title, its length, and the opening lines scroll as one page, so
    /// large type or a short screen never squeezes the text out.
    private var preview: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                titleField

                VStack(alignment: .leading, spacing: 3) {
                    if let sourceName = model.sourceName {
                        Text(sourceName)
                            .lineLimit(1)
                    }
                    // Matches the count New Text shows under its editor.
                    Text(wordCountText)
                        .monospacedDigit()
                }
                .font(StrobeTheme.metadataFont)
                .foregroundStyle(Self.quietText)
                .padding(.top, 8)

                Text(model.excerpt)
                    .font(.system(.body, design: .serif))
                    .lineSpacing(5)
                    .foregroundStyle(.white.opacity(0.8))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 24)
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 24)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
    }

    @ViewBuilder
    private var titleField: some View {
        #if os(iOS)
        // Headlines run long, so the field wraps. Return types a line break
        // in a field that wraps; here it finishes editing, as Done says.
        TextField("Title", text: $model.title, axis: .vertical)
            .displayType(30, relativeTo: .title)
            .textFieldStyle(.plain)
            .submitLabel(.done)
            .focused($titleIsFocused)
            .onChange(of: model.title) { old, title in
                guard title.contains(where: \.isNewline) else { return }
                // Return can land inside a word, so the title goes back to
                // what it was. Pasted lines are joined.
                let isReturn = title.filter { !$0.isNewline } == old
                model.title = isReturn ? old : title.split(whereSeparator: \.isNewline).joined(separator: " ")
                titleIsFocused = false
            }
        #else
        TextField("Title", text: $model.title)
            .displayType(28, relativeTo: .title)
            .textFieldStyle(.plain)
        #endif
    }

    private var confirmationTransition: AnyTransition {
        reduceMotion ? .opacity : .scale(scale: 0.94).combined(with: .opacity)
    }

    private var addedConfirmation: some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 60))
                .symbolRenderingMode(.hierarchical)
                .accessibilityHidden(true)
            Text("Added to Library")
                .displayType(28, relativeTo: .title)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 24)
        .accessibilityElement(children: .combine)
    }

    /// Supporting text. `.secondary` is too faint where the light is
    /// brightest.
    private static let quietText = Color.white.opacity(0.72)

    private var wordCountText: String {
        let count = model.wordCount
        guard count != 1 else { return "1 word" }
        guard let wordsPerMinute = model.wordsPerMinute else {
            return "\(count.formatted()) words"
        }
        let minutes = ReadingTime.minutes(words: count, wordsPerMinute: wordsPerMinute)
        return "\(count.formatted()) words \u{00B7} about \(ReadingTime.label(minutes: minutes)) at \(wordsPerMinute) wpm"
    }

    // MARK: - Buttons

    // Controls stay neutral; the accent is kept for Add.
    private var cancelButton: some View {
        Button(model.phase == .nothingToRead ? "Done" : "Cancel") {
            model.cancel()
        }
        .tint(.primary)
        .keyboardShortcut(.cancelAction)
        .disabled(model.phase == .added)
    }

    @ViewBuilder
    private var addButton: some View {
        if model.phase != .nothingToRead {
            Button("Add") {
                model.add()
            }
            .keyboardShortcut(.defaultAction)
            .disabled(!model.canAdd)
        }
    }
}

/// Strobe's own light over its near-black canvas, as the app's sheets have
/// it. The extension doesn't compile the app's `AmbientBackdrop`.
private struct ShareLight: View {
    @Environment(\.colorSchemeContrast) private var contrast

    /// The light an ember throws: the app's `CoverTone.ember.glow`.
    private static let glow = Color(hex: "66150F")

    var body: some View {
        let strength = contrast == .increased ? 0.5 : 1.0

        ZStack(alignment: .top) {
            StrobeTheme.background
            GeometryReader { geo in
                EllipticalGradient(
                    stops: [
                        .init(color: Self.glow.opacity(strength), location: 0),
                        .init(color: Self.glow.opacity(strength * 0.72), location: 0.3),
                        .init(color: Self.glow.opacity(strength * 0.3), location: 0.62),
                        .init(color: Self.glow.opacity(strength * 0.08), location: 0.85),
                        .init(color: Self.glow.opacity(0), location: 1),
                    ],
                    center: .top,
                    startRadiusFraction: 0,
                    endRadiusFraction: 1
                )
                .frame(height: geo.size.height * 0.66)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
