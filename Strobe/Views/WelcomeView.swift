import SwiftUI

/// The first-launch welcome: a live word display showing how Strobe reads,
/// three things to know, and a button to start. Settings can show it again.
struct WelcomeView: View {
    @AppStorage(ReaderSettings.Keys.hasSeenTutorial) private var hasSeenTutorial = false
    @AppStorage(ReaderSettings.Keys.holdToReadEnabled) private var holdToReadEnabled: Bool = ReaderSettings.Defaults.holdToReadEnabled
    @AppStorage(ReaderSettings.Keys.holdSpeedAdjustEnabled) private var holdSpeedAdjustEnabled: Bool = ReaderSettings.Defaults.holdSpeedAdjustEnabled
    @AppStorage(ReaderTextTone.storageKey) private var readerTextToneSelection = ReaderTextTone.defaultValue.rawValue
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        WelcomePage(lightStrength: lightStrength) {
            WelcomeWordDemo()
                .padding(.top, 20)

            VStack(spacing: 0) {
                WelcomeHeadline(text: "Welcome to Strobe", size: 52)

                Text("Read one word at a time, at the speed you choose.")
                    .font(.body)
                    .foregroundStyle(.white.opacity(0.72))
                    .multilineTextAlignment(.center)
                    .padding(.top, 10)

                WelcomeFeatureList(features: features)
                    .padding(.top, 20)
            }
            .welcomeColumn()
        } actions: {
            Button {
                hasSeenTutorial = true
                dismiss()
            } label: {
                Text("Continue")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
        }
        .onDisappear {
            hasSeenTutorial = true
        }
    }

    /// The demo's word is drawn in the reader's colors, and the muted tones'
    /// anchor letters need a darker surface than the bright one's to stand
    /// out from the light.
    private var lightStrength: Double {
        ReaderTextTone.resolve(readerTextToneSelection) == .bright ? 0.9 : 0.45
    }

    private var features: [WelcomeFeature] {
        let bringReading = WelcomeFeature(
            symbol: "books.vertical",
            title: "Bring Your Reading",
            detail: "Import EPUB, PDF, Word, RTF, HTML, and text files, or paste text."
        )
        #if os(macOS)
        return [
            bringReading,
            WelcomeFeature(
                symbol: "keyboard",
                title: "Press Space to Read",
                detail: "Space starts and pauses. The arrow keys step through words."
            ),
            WelcomeFeature(
                symbol: "gauge.with.dots.needle.67percent",
                title: "Set Your Pace",
                detail: holdSpeedAdjustEnabled
                    ? "Click and drag up or down while you read to change speed. Pauses and timing are in Settings."
                    : "Change speed with the slider while paused. Pauses and timing are in Settings."
            ),
        ]
        #else
        return [
            bringReading,
            holdToReadEnabled
                ? WelcomeFeature(
                    symbol: "hand.tap",
                    title: "Hold to Read",
                    detail: "Let go to pause. Tap with two fingers to read hands-free. Swipe sideways to step through words."
                )
                : WelcomeFeature(
                    symbol: "hand.tap",
                    title: "Tap to Read",
                    detail: "Tap again to pause. Swipe sideways to step through words."
                ),
            WelcomeFeature(
                symbol: "gauge.with.dots.needle.67percent",
                title: "Set Your Pace",
                detail: holdToReadEnabled && holdSpeedAdjustEnabled
                    ? "Drag up or down while you hold to change speed. Pauses and timing are in Settings."
                    : "Change speed with the slider while paused. Pauses and timing are in Settings."
            ),
        ]
        #endif
    }
}

// MARK: - Shared with the sync prompt and What's New

/// The welcome's page: content that scrolls when it has to, on Strobe's own
/// light, over buttons that stay at the bottom.
struct WelcomePage<Content: View, Actions: View>: View {
    var lightStrength: Double = 1
    @ViewBuilder let content: () -> Content
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                content()
            }
            // Clears the fade above the buttons at the end of the scroll.
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 4) {
                actions()
            }
            .frame(maxWidth: 464)
            .padding(.horizontal, 28)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity)
            .background { footerFade.padding(.top, -24) }
        }
        .background { AmbientBackdrop(tone: .ember, strength: lightStrength) }
    }

    /// Rows scrolling under the buttons fade out rather than being cut off,
    /// and are gone by the first button's top edge.
    private var footerFade: some View {
        LinearGradient(
            stops: [
                .init(color: StrobeTheme.background.opacity(0), location: 0),
                .init(color: StrobeTheme.background, location: 0.28),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .ignoresSafeArea(edges: .bottom)
    }
}

/// The page's headline, in large Fraunces.
struct WelcomeHeadline: View {
    let text: String
    let size: CGFloat

    var body: some View {
        Text(text)
            .displayType(size, relativeTo: .largeTitle)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            // Already several times the size of the text around it. Any
            // larger and a phone would break its longer words.
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }
}

/// A row on the welcome screen, and on the sync prompt and What's New, which
/// are modeled on it.
struct WelcomeFeature: Identifiable {
    let symbol: String
    let title: String
    let detail: String

    var id: String { symbol + title }
}

/// Rows set straight on the page, with a hairline between each two.
struct WelcomeFeatureList: View {
    let features: [WelcomeFeature]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(features) { feature in
                if feature.id != features.first?.id {
                    Rectangle()
                        .fill(.white.opacity(0.1))
                        .frame(height: 0.5)
                        .accessibilityHidden(true)
                }
                WelcomeFeatureRow(feature: feature)
                    .padding(.vertical, 13)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct WelcomeFeatureRow: View {
    let feature: WelcomeFeature
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .title3) private var symbolWidth: CGFloat = 32

    var body: some View {
        rowLayout {
            Image(systemName: feature.symbol)
                .font(.title3)
                // Red marks reading, so the symbols take the foil's color.
                .foregroundStyle(CoverTone.ember.foil)
                .frame(width: symbolWidth, alignment: dynamicTypeSize.isAccessibilitySize ? .leading : .center)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(feature.title)
                    .font(.headline)
                Text(feature.detail)
                    .font(Self.detailFont)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// At accessibility sizes the symbol sits above the text, which then has
    /// the whole width.
    private var rowLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 14))
    }

    /// macOS's subheadline (11pt) is too small to read a sentence in.
    private static var detailFont: Font {
        #if os(macOS)
        .callout
        #else
        .subheadline
        #endif
    }
}

extension View {
    /// The column a welcome page's text sits in.
    func welcomeColumn() -> some View {
        padding(.horizontal, 28)
            .constrainedAndCentered(maxWidth: 520)
    }
}

// MARK: - Word demo

/// Plays a short sentence through the reader's own word display, in the
/// reader's font and colors, straight on the page's light. Shows a single
/// word under Reduce Motion.
private struct WelcomeWordDemo: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(iOS)
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    #endif
    @State private var index = 0

    private static let words = [
        "Read", "one", "word", "at", "a", "time,",
        "right", "where", "your", "eyes", "already", "are.",
    ]

    var body: some View {
        WordView(word: reduceMotion ? "Strobe" : Self.words[index], fontSize: fontSize)
            .accessibilityHidden(true)
            .task(id: reduceMotion) {
                guard !reduceMotion else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(Self.displayTime(for: index)))
                    guard !Task.isCancelled else { return }
                    index = (index + 1) % Self.words.count
                }
            }
    }

    /// As large as fits every word on the narrowest iPhone. A word that had
    /// to shrink would look like a change of size mid-sentence.
    private var fontSize: CGFloat {
        #if os(iOS)
        verticalSizeClass == .compact ? 56 : 64
        #else
        72
        #endif
    }

    /// About 250 wpm, longer after punctuation, with a rest before the
    /// sentence repeats.
    private static func displayTime(for index: Int) -> Int {
        if index == words.count - 1 { return 1400 }
        if let last = words[index].last, ",.;:".contains(last) { return 420 }
        return 240
    }
}

extension View {
    /// Presents the welcome screen as a sheet.
    func welcomeSheet(isPresented: Binding<Bool>) -> some View {
        sheet(isPresented: isPresented) {
            WelcomeView()
                #if os(macOS)
                .frame(width: 480, height: 640)
                #endif
        }
    }
}
