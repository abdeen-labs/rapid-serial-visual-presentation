import SwiftUI

/// Asks whether to sync the library with iCloud: once for someone who used
/// Strobe before sync, and when this device signs in to a different iCloud
/// account than the one the library synced with (see ``SyncPrompt``). Sync
/// stays off until the answer is yes, and closing the sheet any other way
/// counts as Not Now.
struct SyncPromptView: View {
    let prompt: SyncPrompt
    @AppStorage(ReaderSettings.Keys.iCloudSyncEnabled) private var iCloudSyncEnabled = ReaderSettings.Defaults.iCloudSyncEnabled
    @AppStorage(ReaderSettings.Keys.iCloudSyncPrompt) private var pendingPrompt: SyncPrompt?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        WelcomePage {
            picture
                .padding(.top, 44)

            VStack(spacing: 0) {
                WelcomeHeadline(text: headline, size: 44)

                Text(summary)
                    .font(.body)
                    .foregroundStyle(.white.opacity(0.72))
                    .multilineTextAlignment(.center)
                    .padding(.top, 10)

                WelcomeFeatureList(features: features)
                    .padding(.top, 20)
            }
            .padding(.top, 28)
            .welcomeColumn()
        } actions: {
            Button {
                answer(turnOn: true)
                dismiss()
            } label: {
                Text(turnOnTitle)
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)

            // Neutral: red is for the one primary action.
            Button {
                answer(turnOn: false)
                dismiss()
            } label: {
                Text("Not Now")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .tint(.primary)
            .keyboardShortcut(.cancelAction)
        }
        .onDisappear {
            // Closed without an answer: the same as Not Now.
            if pendingPrompt != nil {
                answer(turnOn: false)
            }
        }
    }

    @ViewBuilder
    private var picture: some View {
        switch prompt {
        case .returningUser:
            SyncedDevices()
        case .newAccount:
            // Nothing is in step here yet, so no devices.
            Image(systemName: "icloud")
                .font(.system(size: 88, weight: .thin))
                .foregroundStyle(CoverTone.ember.foil)
                .accessibilityHidden(true)
        }
    }

    /// Either answer clears the question first, so the sheet closing
    /// afterwards doesn't answer again, and other windows stop asking.
    private func answer(turnOn: Bool) {
        pendingPrompt = nil
        iCloudSyncEnabled = turnOn
        if turnOn {
            LibrarySync.shared.updateEnabled()
        }
    }

    private var headline: String {
        switch prompt {
        case .returningUser: "Sync with iCloud"
        case .newAccount: "A Different iCloud Account"
        }
    }

    private var summary: String {
        switch prompt {
        case .returningUser:
            "Keep your library and reading positions the same on your iPhone, iPad, and Mac."
        case .newAccount:
            "This device is signed in to a different iCloud account than the one your library synced with. Sync is off until you choose."
        }
    }

    private var turnOnTitle: String {
        switch prompt {
        case .returningUser: "Turn On iCloud Sync"
        case .newAccount: "Sync with This Account"
        }
    }

    private var features: [WelcomeFeature] {
        switch prompt {
        case .returningUser:
            [
                WelcomeFeature(
                    symbol: "books.vertical",
                    title: "Your Library Everywhere",
                    detail: "Books you add on one device show up on the others."
                ),
                WelcomeFeature(
                    symbol: "bookmark",
                    title: "Pick Up Where You Left Off",
                    detail: "Your place in each book follows you from device to device."
                ),
                WelcomeFeature(
                    symbol: "lock.icloud",
                    title: "Private to You",
                    detail: "Everything stays in your private iCloud. You can change this in Settings."
                ),
            ]
        case .newAccount:
            [
                WelcomeFeature(
                    symbol: "books.vertical",
                    title: "Your Library Stays",
                    detail: "The books on this device stay here either way."
                ),
                WelcomeFeature(
                    symbol: "arrow.triangle.2.circlepath.icloud",
                    title: "Sync with This Account",
                    detail: "Your library and reading positions sync with this account, and its books come to this device."
                ),
                WelcomeFeature(
                    symbol: "gearshape",
                    title: "Decide Later",
                    detail: "You can turn sync on in Settings at any time."
                ),
            ]
        }
    }
}

/// An iPad, a Mac, and an iPhone, each open to the same book at the same
/// place.
private struct SyncedDevices: View {
    /// Picked for its cover: ink blue with a sunburst, which stands out from
    /// the ember light.
    private static let book = UUID(uuid: (2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 34))

    var body: some View {
        HStack(alignment: .bottom, spacing: 12) {
            screen(width: 78, height: 106, cornerRadius: 9, coverWidth: 42)
            mac
            screen(width: 48, height: 98, cornerRadius: 11, coverWidth: 28)
        }
        // A picture, the same whichever way the interface reads.
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
    }

    private var mac: some View {
        VStack(spacing: 0) {
            screen(width: 150, height: 98, cornerRadius: 7, coverWidth: 40)
            // The keyboard half, seen edge on.
            UnevenRoundedRectangle(
                topLeadingRadius: 0,
                bottomLeadingRadius: 4,
                bottomTrailingRadius: 4,
                topTrailingRadius: 0,
                style: .continuous
            )
            .fill(Color(white: 0.34))
            .frame(width: 174, height: 6)
        }
    }

    private func screen(width: CGFloat, height: CGFloat, cornerRadius: CGFloat, coverWidth: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return VStack(spacing: 8) {
            cover(width: coverWidth)
            progress(width: coverWidth)
        }
        .frame(width: width, height: height)
        .background {
            RadialGradient(
                colors: [CoverTone.tone(for: Self.book).glow, StrobeTheme.background],
                center: .top,
                startRadius: 0,
                endRadius: height
            )
        }
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(Color(white: 0.34), lineWidth: 1.5)
        }
    }

    /// Drawn at one size and scaled, so the smallest screen shows the same
    /// pattern as the others rather than plain cloth.
    private func cover(width: CGFloat) -> some View {
        let drawnWidth: CGFloat = 60
        return DocumentCover(id: Self.book, title: "", kind: .epub, showsText: false)
            .frame(width: drawnWidth, height: drawnWidth * 1.5)
            .scaleEffect(width / drawnWidth)
            .frame(width: width, height: width * 1.5)
    }

    private func progress(width: CGFloat) -> some View {
        Capsule()
            .fill(.white.opacity(0.2))
            .frame(width: width, height: 2.5)
            .overlay(alignment: .leading) {
                Capsule()
                    .fill(StrobeTheme.accent)
                    .frame(width: width * 0.4)
            }
    }
}

extension View {
    /// Asks a waiting sync question (``SyncPrompt``) in a sheet once
    /// `canAsk` says nothing else is on screen. With the library open in
    /// several windows, only one asks.
    func syncPrompt(canAsk: Bool) -> some View {
        modifier(SyncPromptPresenter(canAsk: canAsk))
    }
}

private struct SyncPromptPresenter: ViewModifier {
    let canAsk: Bool
    @AppStorage(ReaderSettings.Keys.iCloudSyncPrompt) private var pendingPrompt: SyncPrompt?
    @Environment(\.scenePhase) private var scenePhase
    @State private var presentedPrompt: SyncPrompt?
    @State private var window = UUID()

    /// The question to ask in this window now: one is waiting, nothing else
    /// is on screen, and the window is in front.
    private var promptToAsk: SyncPrompt? {
        guard canAsk, scenePhase == .active else { return nil }
        return pendingPrompt
    }

    func body(content: Content) -> some View {
        content
            .sheet(item: $presentedPrompt) { prompt in
                SyncPromptView(prompt: prompt)
                    #if os(macOS)
                    .frame(width: 480, height: 640)
                    #endif
            }
            .onChange(of: promptToAsk, initial: true) { _, prompt in
                guard let prompt, presentedPrompt == nil, SyncPromptWindow.claim(window) else { return }
                presentedPrompt = prompt
            }
            .onChange(of: pendingPrompt) { _, pending in
                // Answered here, in another window, or in Settings.
                guard pending == nil else { return }
                presentedPrompt = nil
                SyncPromptWindow.release(window)
            }
            .onDisappear {
                SyncPromptWindow.release(window)
            }
    }
}

/// The window asking a sync question, so a library open in several windows
/// asks once.
private enum SyncPromptWindow {
    private static var asking: UUID?

    /// Whether `window` may ask: no other window is asking.
    static func claim(_ window: UUID) -> Bool {
        if let asking, asking != window { return false }
        asking = window
        return true
    }

    static func release(_ window: UUID) {
        if asking == window { asking = nil }
    }
}
