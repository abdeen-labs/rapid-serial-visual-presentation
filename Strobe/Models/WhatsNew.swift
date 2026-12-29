import Foundation

/// What's new in each release: shown once after an update (`WhatsNewView`)
/// and again from Settings ▸ About.
///
/// To announce a release, add one ``Release`` at the top of ``releases``,
/// with the version in `MARKETING_VERSION` and a few items. Nothing else
/// changes. Anyone who updates to that version or later sees it once; a
/// fresh install never does, since the welcome comes first. A version with
/// no entry shows nothing, and an entry for a version that hasn't shipped
/// waits for it.
nonisolated enum WhatsNew {

    /// One change: an SF Symbol, a short title, and a sentence or two.
    struct Item: Hashable, Sendable {
        let symbol: String
        let title: String
        let detail: String
        /// What a device needs to show this item; nil for every device.
        var requirement: Requirement?
    }

    /// Something only some devices have.
    enum Requirement: Hashable, Sendable {
        /// Reading aloud is offered here (`KokoroVoiceModel.isOffered`).
        case readAloud
        /// Reading aloud is offered here and goes on in the background
        /// (`KokoroVoiceModel.rendersInBackground`).
        case readAloudInBackground
        /// Reading aloud is offered here, and long lines need a vocoder of
        /// their own (`KokoroVoiceModel.needsLongLineVocoder`).
        case longLineVocoder
        /// An iPhone or iPad rather than a Mac.
        case iOSDevice
        /// An iPad.
        case iPad
        /// A Mac.
        case mac
        /// Siri takes requests in the person's own words (iOS and macOS
        /// 27.3 and later).
        case siriRequests
        /// Spotlight finds the library's documents (iOS 18, macOS 15, and
        /// later).
        case spotlight
    }

    struct Release: Hashable, Sendable, Identifiable {
        /// The app version it shipped in, as in `MARKETING_VERSION`.
        let version: String
        let items: [Item]

        var id: String { version }

        /// This release with only the items a device that `meets` the given
        /// requirements shows, or nil if that leaves none.
        func shown(where meets: (Requirement) -> Bool) -> Release? {
            let shownItems = items.filter { item in
                item.requirement.map(meets) ?? true
            }
            return shownItems.isEmpty ? nil : Release(version: version, items: shownItems)
        }
    }

    /// Every release, newest first.
    static let releases: [Release] = [
        Release(version: "3.11", items: [
            Item(
                symbol: "magnifyingglass",
                title: "Spotlight Search",
                detail: "Find documents in Spotlight by title or author and open them right where you left off.",
                requirement: .spotlight
            ),
            Item(
                symbol: "sparkles",
                title: "Ask Siri Naturally",
                detail: "Ask Siri to resume a book, check how much is left, or speed read text without needing an exact phrase.",
                requirement: .siriRequests
            ),
            Item(
                symbol: "speaker.wave.2",
                title: "Clearer Long Sentences",
                detail: "Fixed a bug where Read Aloud garbled the start of long sentences on this device. If you already downloaded the voice, it will download a 49 MB update next time you use it.",
                requirement: .longLineVocoder
            ),
            Item(
                symbol: "bookmark",
                title: "Keep Your Place",
                detail: "Background playback now saves your reading position as you listen, so you won't lose your place if the app closes.",
                requirement: .readAloudInBackground
            ),
            Item(
                symbol: "safari",
                title: "Full Web Articles",
                detail: "Articles with collapsed sections, like mobile Wikipedia pages, now import in full."
            ),
            Item(
                symbol: "ipad",
                title: "iPad File Menu",
                detail: "New Text, Import File, and Add Article are back in the File menu along with their keyboard shortcuts.",
                requirement: .iPad
            ),
        ]),
        Release(version: "3.10", items: [
            Item(
                symbol: "sparkles",
                title: "A New Look",
                detail: "Every book lights the screen in the color of its cover, from the library to the moment you finish it."
            ),
            Item(
                symbol: "books.vertical",
                title: "Bound in Cloth and Foil",
                detail: "Books without a cover of their own get a cloth one, stamped with one of eight foil patterns. It's the same on all your devices."
            ),
            Item(
                symbol: "chart.bar",
                title: "Statistics at a Glance",
                detail: "Your reading time comes first, in large type, over new charts. Select a bar to see that day, month, or year."
            ),
            Item(
                symbol: "arrow.down.circle",
                title: "Smaller Voice Download",
                detail: "The voice that reads aloud is now a 132 MB download, down from 162 MB.",
                requirement: .readAloud
            ),
            Item(
                symbol: "moon",
                title: "Dark from the Start",
                detail: "Strobe no longer flashes white as it opens in Light Mode.",
                requirement: .iOSDevice
            ),
            Item(
                symbol: "checkmark.circle",
                title: "Fixes",
                detail: "Opening a book from the widget or a shortcut while you read another shows the right words, the text view opens on your word, the progress bar no longer sweeps when you pause, and chart labels line up with their bars."
            ),
        ]),
        Release(version: "3.9.1", items: [
            Item(
                symbol: "bolt",
                title: "Faster Imports",
                detail: "Books, web pages, and long documents import many times faster, with parallel word analysis and streamlined parsing and text cleaning."
            ),
            Item(
                symbol: "book.pages",
                title: "Quicker to Open, Smoother to Read",
                detail: "Opening a book loads its words and timing together, and playback does far less work between words."
            ),
            Item(
                symbol: "magnifyingglass",
                title: "Snappier Text View and Search",
                detail: "Searching inside a book and jumping between words in the full text view respond much faster, even on book-length documents."
            ),
        ]),
        Release(version: "3.9", items: [
            Item(
                symbol: "doc.richtext",
                title: "Word, Rich Text, and HTML",
                detail: "Import Word documents, rich text, and saved web pages. Headings become chapters, and menus, comments, and deleted text stay out of the words."
            ),
            Item(
                symbol: "link",
                title: "Add an Article by Link",
                detail: "Add Article, in the library's add menu, takes a link and adds the article, as sharing it from Safari does."
            ),
            Item(
                symbol: "arrow.up.forward.app",
                title: "Open With Strobe",
                detail: "Open a file with Strobe from Files, Finder, or another app's share sheet, and it's imported and ready to read."
            ),
            Item(
                symbol: "person",
                title: "Authors",
                detail: "A book's page shows its author, and searching the library finds books by author. Change it with Edit Author in a book's menu. Authors sync with iCloud."
            ),
            Item(
                symbol: "globe",
                title: "Older Text Files",
                detail: "Text files saved in older encodings, such as Japanese, Chinese, Korean, Arabic, and Western European ones, now read correctly."
            ),
            Item(
                symbol: "scissors",
                title: "Project Gutenberg Books",
                detail: "Project Gutenberg books you import now start at the book itself, without the header and the license."
            ),
            Item(
                symbol: "cursorarrow",
                title: "Pointer Out of the Way",
                detail: "The pointer hides while words play and comes back when you move it.",
                requirement: .mac
            ),
        ]),
        Release(version: "3.8", items: [
            Item(
                symbol: "book.closed",
                title: "Book Covers",
                detail: "EPUBs and PDFs you import now show the book's own cover in the library, the reader, and the widget. A book without one keeps its generated cover."
            ),
            Item(
                symbol: "photo",
                title: "Edit a Cover",
                detail: "Choose a photo for any cover, or remove one, with Edit Cover in a book's menu in the library. Covers sync with iCloud."
            ),
            Item(
                symbol: "text.quote",
                title: "Where You Left Off",
                detail: "Continue Reading and the medium widget show the sentence you stopped on."
            ),
            Item(
                symbol: "character.book.closed",
                title: "Look Up Has Moved",
                detail: "Look Up is now beside the progress bar, across from Reread, so the title at the top has its room back."
            ),
        ]),
        Release(version: "3.7", items: [
            Item(
                symbol: "arrow.uturn.backward",
                title: "Reread a Sentence",
                detail: "Paused, the new button beside the progress bar goes back to the start of the sentence. Press it again to step back a sentence at a time. With a keyboard, it's Option-Left."
            ),
            Item(
                symbol: "character.book.closed",
                title: "Look Up a Word",
                detail: "Pause on a word and use Look Up, beside the progress bar, to see it in the dictionary."
            ),
            Item(
                symbol: "sun.max",
                title: "Screen Stays Awake",
                detail: "The screen no longer dims or locks while words play, and locks as usual once you pause. Keep Screen Awake is in Settings, under Controls."
            ),
            Item(
                symbol: "gauge.with.dots.needle.33percent",
                title: "Ramp Up to Speed",
                detail: "Start each reading session slower and work up to your speed over a few minutes. Turn it on in Settings, under Timing."
            ),
            Item(
                symbol: "text.cursor",
                title: "Your Guide Line",
                detail: "Make the line at the highlighted letter stronger, thicker, or fainter, or switch it to ticks above and below the word. It's in Settings, under While Reading."
            ),
        ]),
        Release(version: "3.6", items: [
            Item(
                symbol: "iphone.landscape",
                title: "Landscape on iPhone",
                detail: "Turn your iPhone on its side to read. The reader, the book page, and the finished page fit the wider screen, with room for larger words.",
                requirement: .iOSDevice
            ),
            Item(
                symbol: "arrow.uturn.backward",
                title: "Slide Back to Reread",
                detail: "While the words play on their own, hands-free, with Tap to Read, or with the voice, slide back across the reader to go over them again. Reading goes on when you let go."
            ),
        ]),
        Release(version: "3.5", items: [
            Item(
                symbol: "doc.text",
                title: "Markdown",
                detail: "Import Markdown files, from notes apps like Obsidian too. Headings become chapters, and formatting, links, and code stay out of the words."
            ),
            Item(
                symbol: "paragraphsign",
                title: "Pauses Between Paragraphs",
                detail: "Headings, list items, and paragraphs without a final period now end with a pause, as a sentence does, in books, Markdown, and pasted text."
            ),
            Item(
                symbol: "waveform",
                title: "Smoother Voice",
                detail: "The voice says \"the\" and \"a\" the way people do, by the word that follows, and pauses between paragraphs.",
                requirement: .readAloud
            ),
        ]),
        Release(version: "3.4", items: [
            Item(
                symbol: "chart.bar",
                title: "Reading Statistics",
                detail: "Strobe now keeps track of your reading: time and words read, your average session, and your real speed, by week, month, year, or all time. Open it from the library's toolbar."
            ),
            Item(
                symbol: "gauge.with.dots.needle.67percent",
                title: "Speed Counts Every Pause",
                detail: "The speed you set is now how fast you read overall. Pauses and slowdowns take their time from the other words instead of adding to it."
            ),
            Item(
                symbol: "headphones",
                title: "Listen in the Background",
                detail: "The voice reads on while you use other apps or lock the screen, and plays and pauses from Now Playing and your headphones.",
                requirement: .readAloudInBackground
            ),
            Item(
                symbol: "gearshape",
                title: "Settings While Reading",
                detail: "The reader has its own Settings button, so you can change the timing and the look without leaving the book."
            ),
            Item(
                symbol: "slider.horizontal.3",
                title: "Simple and Complex Words",
                detail: "Complexity Timing has a slider for each: how much simple words speed up, and how much complex ones slow down."
            ),
            Item(
                symbol: "rectangle.split.3x1",
                title: "Previous and Next Words",
                detail: "Show the word before, the word after, or both, and choose how clearly they show while words play."
            ),
            Item(
                symbol: "waveform",
                title: "Steadier Voice",
                detail: "A passage the voice can't read now shows its words in silence, and the voice picks up after it.",
                requirement: .readAloud
            ),
        ]),
        Release(version: "3.3", items: [
            Item(
                symbol: "speaker.wave.2",
                title: "Read Aloud",
                detail: "A natural voice reads along as the words show, at up to 450 wpm. It downloads once and runs on this device, with 15 English voices to choose from.",
                requirement: .readAloud
            ),
            Item(
                symbol: "captions.bubble",
                title: "Pop Words In",
                detail: "Each word springs in as it appears, like video captions. Turn it on in Settings, under Reading."
            ),
        ]),
    ]

    /// The running app's version.
    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    // MARK: - When it shows

    /// The releases to show after an update, newest first: each one newer
    /// than the last version seen and no newer than the running one, with
    /// the items a device that `meets` the given requirements shows.
    ///
    /// Every unseen release shows, not just the newest, since someone who
    /// skipped an update missed its changes too. A stored value that isn't a
    /// version counts as nothing seen. None show on a fresh install, or when
    /// the running version can't be read.
    static func releasesToShow(
        currentVersion: String,
        lastSeen: String?,
        isFreshInstall: Bool,
        in catalog: [Release] = releases,
        meets: (Requirement) -> Bool = { _ in true }
    ) -> [Release] {
        guard !isFreshInstall, let current = Version(currentVersion) else { return [] }
        let seen = lastSeen.flatMap(Version.init)
        return newestFirst(catalog, upTo: current)
            .filter { entry in seen.map { entry.version > $0 } ?? true }
            .compactMap { $0.release.shown(where: meets) }
    }

    /// The release Settings shows: the newest one no newer than the running
    /// version that has something for this device.
    static func currentRelease(
        for currentVersion: String,
        in catalog: [Release] = releases,
        meets: (Requirement) -> Bool = { _ in true }
    ) -> Release? {
        guard let current = Version(currentVersion) else { return nil }
        return newestFirst(catalog, upTo: current).compactMap { $0.release.shown(where: meets) }.first
    }

    /// What to store as the last version seen once What's New has shown in
    /// `currentVersion`, or on a fresh install, where the welcome stands in
    /// for it. Never moves back, as after going back to an older build.
    static func lastSeen(afterShowing currentVersion: String, over stored: String?) -> String? {
        guard let current = Version(currentVersion) else { return stored }
        if let seen = stored.flatMap(Version.init), seen >= current { return stored }
        return currentVersion
    }

    /// The releases with a readable version no newer than `current`, newest
    /// first.
    private static func newestFirst(
        _ catalog: [Release],
        upTo current: Version
    ) -> [(release: Release, version: Version)] {
        catalog
            .compactMap { release in Version(release.version).map { (release: release, version: $0) } }
            .filter { $0.version <= current }
            .sorted { $0.version > $1.version }
    }

    // MARK: - Versions

    /// A version string read as numbers, so 2.10 comes after 2.9, and 3.2
    /// is the same as 3.2.0.
    struct Version: Comparable, Sendable {
        /// Without trailing zeros.
        let components: [Int]

        /// Nil unless `string` is numbers joined by dots, such as "3.2" or
        /// "3.2.1".
        init?(_ string: String) {
            let parts = string.trimmingCharacters(in: .whitespaces)
                .split(separator: ".", omittingEmptySubsequences: false)
            var numbers: [Int] = []
            for part in parts {
                guard !part.isEmpty, part.allSatisfy({ $0.isASCII && $0.isNumber }),
                      let number = Int(part) else { return nil }
                numbers.append(number)
            }
            while numbers.count > 1, numbers.last == 0 {
                numbers.removeLast()
            }
            components = numbers
        }

        static func < (lhs: Version, rhs: Version) -> Bool {
            lhs.components.lexicographicallyPrecedes(rhs.components)
        }
    }
}
