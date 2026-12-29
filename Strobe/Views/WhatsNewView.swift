import SwiftUI

/// What's new in Strobe: a fan of books, then the releases from
/// ``WhatsNew``, newest first, in rows like the welcome's. Shown once after
/// an update, and from Settings. Closing it marks the running version seen.
struct WhatsNewView: View {
    /// Newest first. The headline names the first; any older ones follow
    /// under their own version.
    let releases: [WhatsNew.Release]
    @AppStorage(ReaderSettings.Keys.lastSeenWhatsNewVersion) private var lastSeenVersion: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        WelcomePage {
            CoverFan()
                .padding(.top, 40)

            VStack(spacing: 0) {
                title
                    .padding(.top, 28)

                ForEach(releases) { release in
                    releaseSection(release)
                }
            }
            .welcomeColumn()
        } actions: {
            Button {
                markSeen()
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
            // Closed any other way, it still counts as seen.
            markSeen()
        }
    }

    /// The headline, set in two sizes and read as one.
    private var title: some View {
        VStack(spacing: 6) {
            WelcomeHeadline(text: "What\u{2019}s New", size: 52)
            if let newest = releases.first {
                Text("Strobe \(newest.version)")
                    .font(.title3.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.72))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(headline)
        .accessibilityAddTraits(.isHeader)
    }

    private func releaseSection(_ release: WhatsNew.Release) -> some View {
        let isNewest = release.id == releases.first?.id
        return VStack(alignment: .leading, spacing: 8) {
            if !isNewest {
                Text("Strobe \(release.version)")
                    .displayType(28, relativeTo: .title)
                    .accessibilityAddTraits(.isHeader)
            }
            WelcomeFeatureList(features: release.items.map { item in
                WelcomeFeature(symbol: item.symbol, title: item.title, detail: item.detail)
            })
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, isNewest ? 20 : 36)
    }

    private var headline: String {
        guard let newest = releases.first else { return "What's New in Strobe" }
        return "What's New in Strobe \(newest.version)"
    }

    private func markSeen() {
        lastSeenVersion = WhatsNew.lastSeen(afterShowing: WhatsNew.appVersion, over: lastSeenVersion)
    }
}

/// Five generated covers held like a hand of cards, which opens as the page
/// appears. The books are no one's: only their cloth and foil show.
private struct CoverFan: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isOpen = false

    /// Left to right. The IDs are picked for their covers, each a different
    /// tone and pattern.
    private static let books: [UUID] = [
        book(7, 4), // forest, arches
        book(3, 3), // plum, halftone
        book(2, 34), // ink blue, sunburst
        book(1, 0), // tobacco, ripples
        book(2, 2), // deep teal, ridgeline
    ]

    private static func book(_ first: UInt8, _ last: UInt8) -> UUID {
        UUID(uuid: (first, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, last))
    }

    var body: some View {
        ZStack(alignment: .top) {
            ForEach(Self.books.indices, id: \.self) { index in
                cover(at: index)
            }
        }
        .frame(height: 182, alignment: .top)
        // The fan is a picture, the same whichever way the interface reads.
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
        .onAppear {
            withAnimation(.spring(response: 0.7, dampingFraction: 0.78).delay(0.2)) {
                isOpen = true
            }
        }
    }

    private func cover(at index: Int) -> some View {
        let id = Self.books[index]
        // How far from the middle book, from -2 to 2.
        let place = Double(index - Self.books.count / 2)
        let spread = isOpen || reduceMotion ? 1 : 0.12
        return DocumentCover(id: id, title: "", kind: .epub, showsText: false)
            .frame(width: 100, height: 150)
            .coverShadow(tone: CoverTone.tone(for: id), radius: 10)
            .rotationEffect(.degrees(place * 9 * spread), anchor: .bottom)
            .offset(x: place * 34 * spread, y: place * place * 4 * spread)
            // The middle book lies on top.
            .zIndex(-abs(place))
    }
}

extension WhatsNew.Requirement {
    /// Whether this device has it.
    @MainActor var isMetOnThisDevice: Bool {
        switch self {
        case .readAloud: KokoroVoiceModel.isOffered
        case .readAloudInBackground: KokoroVoiceModel.isOffered && KokoroVoiceModel.rendersInBackground
        case .longLineVocoder: KokoroVoiceModel.isOffered && KokoroVoiceModel.needsLongLineVocoder
        case .iOSDevice: Self.isiOSDevice
        case .iPad: Self.isiPad
        case .mac: !Self.isiOSDevice
        case .siriRequests: if #available(iOS 27.3, macOS 27.3, *) { true } else { false }
        case .spotlight: if #available(iOS 18.0, macOS 15.0, *) { true } else { false }
        }
    }

    @MainActor private static var isiPad: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .pad
        #else
        false
        #endif
    }

    nonisolated private static var isiOSDevice: Bool {
        #if os(iOS)
        true
        #else
        false
        #endif
    }
}

extension View {
    /// Shows What's New once after an update (``WhatsNew/releasesToShow``)
    /// when `canShow` says nothing else is on screen. With the library open
    /// in several windows, only one shows it. On a fresh install it marks
    /// the running version seen instead, since the welcome introduces it.
    func whatsNewAfterUpdate(canShow: Bool) -> some View {
        modifier(WhatsNewPresenter(canShow: canShow))
    }

    /// Shows What's New for the running version, as Settings ▸ About does.
    func whatsNewSheet(isPresented: Binding<Bool>) -> some View {
        sheet(isPresented: isPresented) {
            WhatsNewView(releases: WhatsNew.runningRelease.map { [$0] } ?? [])
                #if os(macOS)
                .frame(width: 480, height: 640)
                #endif
        }
    }
}

extension WhatsNew {
    /// The release Settings shows, as this device shows it; nil when the
    /// running version has none, before or at it.
    @MainActor static var runningRelease: Release? {
        currentRelease(for: appVersion, meets: { $0.isMetOnThisDevice })
    }
}

private struct WhatsNewPresenter: ViewModifier {
    let canShow: Bool
    @AppStorage(ReaderSettings.Keys.hasSeenTutorial) private var hasSeenTutorial = false
    @AppStorage(ReaderSettings.Keys.lastSeenWhatsNewVersion) private var lastSeenVersion: String?
    @Environment(\.scenePhase) private var scenePhase
    @State private var shown: ShownReleases?
    @State private var window = UUID()

    /// What to show in this window now: releases not seen yet, with nothing
    /// else on screen and the window in front.
    private var releasesToShow: [WhatsNew.Release] {
        guard canShow, scenePhase == .active else { return [] }
        return WhatsNew.releasesToShow(
            currentVersion: WhatsNew.appVersion,
            lastSeen: lastSeenVersion,
            isFreshInstall: !hasSeenTutorial,
            meets: { $0.isMetOnThisDevice }
        )
    }

    func body(content: Content) -> some View {
        content
            .sheet(item: $shown, onDismiss: { WhatsNewWindow.release(window) }) { shown in
                WhatsNewView(releases: shown.releases)
                    #if os(macOS)
                    .frame(width: 480, height: 640)
                    #endif
            }
            // Restarts, and so stops waiting, whenever what can show changes.
            .task(id: releasesToShow.map(\.id)) {
                let releases = releasesToShow
                guard !releases.isEmpty, shown == nil else { return }
                // Lets a sheet closing first, the welcome or a sync
                // question, finish before this one comes up.
                try? await Task.sleep(for: .seconds(0.6))
                guard !Task.isCancelled, WhatsNewWindow.claim(window) else { return }
                shown = ShownReleases(releases: releases)
            }
            .onChange(of: hasSeenTutorial, initial: true) { _, seen in
                // A fresh install: the welcome stands in for this version's
                // What's New, so it never shows after the welcome.
                guard !seen else { return }
                lastSeenVersion = WhatsNew.lastSeen(afterShowing: WhatsNew.appVersion, over: lastSeenVersion)
            }
            .onDisappear {
                WhatsNewWindow.release(window)
            }
    }
}

/// The releases one What's New sheet shows.
private struct ShownReleases: Identifiable {
    let releases: [WhatsNew.Release]
    let id = UUID()
}

/// The window showing What's New, so a library open in several windows
/// shows it once.
private enum WhatsNewWindow {
    private static var showing: UUID?

    /// Whether `window` may show it: no other window is.
    static func claim(_ window: UUID) -> Bool {
        if let showing, showing != window { return false }
        showing = window
        return true
    }

    static func release(_ window: UUID) {
        if showing == window { showing = nil }
    }
}
