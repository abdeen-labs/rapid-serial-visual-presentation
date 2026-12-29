import Observation
import SwiftUI
import SwiftData

/// The book page for a document with chapters: its cover and reading
/// progress, one button that starts, resumes, or restarts it, and the
/// chapters with their lengths and not-started / in-progress / completed
/// status, judged by the furthest position the user has read to. The page is
/// lit in the document's own color.
struct ChapterListView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let document: Document

    @FocusState private var pageFocused: Bool
    #if os(iOS)
    @State private var barTitle = BarTitleVisibility()
    /// The page below the navigation bar, where the header's title is
    /// followed as it scrolls.
    nonisolated private static let pageSpace = "bookPage"
    #endif

    /// Text beside the main things on the page: light enough to read where
    /// the document's color is brightest.
    fileprivate static let quietText = Color.white.opacity(0.72)

    private var isRegularWidth: Bool {
        #if os(macOS)
        true
        #else
        horizontalSizeClass == .regular
        #endif
    }

    /// A landscape iPhone: too short to stack the cover over the chapters
    /// with the main button in view.
    private var isCompactHeight: Bool {
        #if os(iOS)
        verticalSizeClass == .compact
        #else
        false
        #endif
    }

    var body: some View {
        let tone = CoverImageCache.shared.tone(for: document)

        GeometryReader { geo in
            if let spread = Self.spread(in: geo, isCompactHeight: isCompactHeight) {
                spreadPages(spread, height: geo.size.height, tone: tone)
            } else {
                singlePage(isWide: isWide(geo.size.width), tone: tone)
            }
        }
        #if os(iOS)
        .coordinateSpace(.named(Self.pageSpace))
        #endif
        .background { AmbientBackdrop(tone: tone) }
        .navigationTitle(document.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        // The header shows the title in full, so the bar's stays out of the
        // way until that has scrolled off.
        .toolbar {
            ToolbarItem(placement: .principal) {
                BookPageBarTitle(title: document.title, visibility: barTitle)
            }
        }
        #endif
        // Escape pops this page on macOS, matching the reader and passage
        // view. Focus is taken on appear so the key has a responder.
        .focusable()
        .focusEffectDisabled()
        .focused($pageFocused)
        .onAppear { pageFocused = true }
        .marksDocumentOpen(document.id)
        .onscreenDocument(document.id)
        // Works out the document's pace before the reader opens, so it
        // starts at the document's speed with the timing settings counted.
        .task(id: ReadingPace.shared.key(for: document)) {
            ReadingPace.shared.prepare(document)
        }
        .onKeyPress(.escape) {
            dismiss()
            return .handled
        }
    }

    // MARK: - Pages

    /// An open folding screen and a landscape phone show the book as a
    /// spread: the cover on the leading page and the chapters on the other.
    private func spreadPages(_ spread: Spread, height: CGFloat, tone: CoverTone?) -> some View {
        HStack(spacing: 0) {
            ScrollView {
                header(isWide: false, tone: tone)
                    .padding(.horizontal, 24)
                    .padding(.vertical, isCompactHeight ? 8 : 24)
                    .frame(maxWidth: .infinity, minHeight: height)
            }
            .frame(width: spread.leadingWidth)
            Spacer(minLength: spread.gap)
            ScrollView {
                chapterList(tone: tone)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 24)
            }
            .frame(width: spread.trailingWidth)
        }
    }

    /// The cover and title over the chapters, in one column. Where there's
    /// room the title stands beside the cover instead of under it.
    private func singlePage(isWide: Bool, tone: CoverTone?) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                header(isWide: isWide, tone: tone)
                    .padding(.top, isWide ? 32 : 16)
                chapterList(tone: tone)
                    .padding(.top, isWide ? 56 : 44)
            }
            .padding(.horizontal, isWide ? 40 : 24)
            .padding(.bottom, 40)
            .frame(maxWidth: isWide ? 940 : 640)
            .frame(maxWidth: .infinity)
        }
    }

    /// An iPad or Mac window with room for the title beside a large cover.
    /// The largest text sizes need the full width.
    private func isWide(_ width: CGFloat) -> Bool {
        isRegularWidth && width >= 680 && !dynamicTypeSize.isAccessibilitySize
    }

    /// The two pages either side of a fold running down the screen, open
    /// flat or half open, when both are wide enough for a page.
    private struct Spread {
        var leadingWidth: CGFloat
        var gap: CGFloat
        var trailingWidth: CGFloat
    }

    /// A landscape phone has no fold, and its two pages are its two halves.
    private static func spread(in geo: GeometryProxy, isCompactHeight: Bool) -> Spread? {
        let spread: Spread
        if let fold = ScreenFold.crossing(geo, includeInactive: true), fold.runsDown {
            spread = Spread(
                leadingWidth: fold.frame.minX,
                gap: fold.frame.width,
                trailingWidth: geo.size.width - fold.frame.maxX
            )
        } else if isCompactHeight {
            let half = (geo.size.width / 2).rounded(.down)
            spread = Spread(leadingWidth: half, gap: 0, trailingWidth: geo.size.width - half)
        } else {
            return nil
        }
        guard spread.leadingWidth >= 300, spread.trailingWidth >= 300 else { return nil }
        return spread
    }

    // MARK: - Header

    private func header(isWide: Bool, tone: CoverTone?) -> some View {
        // One layout, so a window resized past the width keeps its views.
        let layout = isWide
            ? AnyLayout(HStackLayout(alignment: .center, spacing: 44))
            : AnyLayout(VStackLayout(spacing: isCompactHeight ? 14 : 28))

        return layout {
            DocumentCover(document: document)
                .frame(width: coverWidth(isWide: isWide), height: coverWidth(isWide: isWide) * 1.5)
                .coverShadow(tone: tone, radius: isCompactHeight ? 12 : 24)

            headerText(isWide: isWide)
                .frame(maxWidth: .infinity, alignment: isWide ? .leading : .center)
        }
    }

    private func coverWidth(isWide: Bool) -> CGFloat {
        // Small enough on a landscape phone that the main button shows
        // without scrolling.
        if isCompactHeight { return 88 }
        return isWide ? 230 : 190
    }

    private func headerText(isWide: Bool) -> some View {
        let status = document.readingStatus

        return VStack(alignment: isWide ? .leading : .center, spacing: 0) {
            titleText(isWide: isWide)

            if let author = document.author {
                Text(author)
                    .font(isWide ? .title3 : .body)
                    .foregroundStyle(Self.quietText)
                    .multilineTextAlignment(isWide ? .leading : .center)
                    .lineLimit(2)
                    .padding(.top, isCompactHeight ? 4 : 10)
                    .accessibilityLabel("By \(author)")
            }

            Text(detailLine)
                .font(StrobeTheme.metadataFont)
                .foregroundStyle(Self.quietText)
                .multilineTextAlignment(isWide ? .leading : .center)
                .monospacedDigit()
                .padding(.top, isCompactHeight ? 3 : 6)

            primaryAction(status: status)
                .frame(maxWidth: isWide ? 340 : 420)
                .padding(.top, isCompactHeight ? 16 : 28)

            if status.isInProgress {
                progressSummary(status: status)
                    .frame(maxWidth: isWide ? 340 : 420)
                    .padding(.top, isCompactHeight ? 14 : 20)
            }
        }
    }

    private func titleText(isWide: Bool) -> some View {
        Text(document.title)
            .displayType(
                Self.titleSize(length: document.title.count, isWide: isWide, isCompactHeight: isCompactHeight),
                relativeTo: .largeTitle
            )
            .foregroundStyle(.white)
            .multilineTextAlignment(isWide ? .leading : .center)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
            #if os(iOS)
            // Runs the action only when the title crosses the bar's edge,
            // not on every frame of a scroll.
            .onGeometryChange(for: Bool.self) { proxy in
                proxy.frame(in: .named(Self.pageSpace)).maxY < 0
            } action: { isScrolledAway in
                barTitle.isShown = isScrolledAway
            }
            #endif
    }

    /// The title's size in points at the default text size: a headline for
    /// most books, stepping down for the long titles that would push the
    /// main button off the screen.
    nonisolated static func titleSize(length: Int, isWide: Bool, isCompactHeight: Bool) -> CGFloat {
        if isCompactHeight { return length > 50 ? 18 : 22 }
        switch length {
        case ...28: return isWide ? 46 : 34
        case ...56: return isWide ? 38 : 29
        case ...96: return isWide ? 30 : 24
        default: return isWide ? 25 : 20
        }
    }

    private func primaryAction(status: ReadingStatus) -> some View {
        NavigationLink(value: ReaderRoute(
            document: document,
            startingWordIndex: status == .finished ? 0 : nil
        )) {
            Label(primaryActionTitle(for: status), systemImage: status == .finished ? "arrow.counterclockwise" : "play.fill")
                .font(.body.weight(.semibold))
                .lineLimit(1)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
    }

    private var detailLine: String {
        let words = document.wordCount == 1 ? "1 word" : "\(document.wordCount.formatted()) words"
        let chapters = document.chapters.count == 1 ? "1 chapter" : "\(document.chapters.count) chapters"
        return "\(words) · \(chapters)"
    }

    private func primaryActionTitle(for status: ReadingStatus) -> String {
        switch status {
        case .new:
            return "Start Reading"
        case .inProgress:
            let chapter = ChapterTimeline(document.chapters).chapter(containing: document.currentWordIndex)
            return chapter.map { "Resume \($0.title)" } ?? "Resume"
        case .finished:
            return "Read Again"
        }
    }

    private func progressSummary(status: ReadingStatus) -> some View {
        let minutesLeft = document.remainingMinutes
        return VStack(spacing: 8) {
            ReadingProgressBar(progress: document.progress)
            HStack {
                Text(status.label)
                Spacer()
                Text("\(ReadingTime.label(minutes: minutesLeft)) left · \(document.wordsPerMinute) wpm")
            }
            .font(StrobeTheme.metadataFont)
            .foregroundStyle(Self.quietText)
            .monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Progress")
        .accessibilityValue("\(status.label), \(ReadingTime.spokenLabel(minutes: minutesLeft)) left, \(document.wordsPerMinute) words per minute")
    }

    // MARK: - Chapters

    private func chapterList(tone: CoverTone?) -> some View {
        // One snapshot per render: every row derives its bounds from it.
        let chapters = document.chapters
        let totalWordCount = document.wordCount
        let currentIndex = currentChapterIndex(in: chapters)
        let numbering = ChapterNumbering(chapters)

        return VStack(alignment: .leading, spacing: 12) {
            Text("Chapters")
                .displayType(26, relativeTo: .title)
                .foregroundStyle(.white)
                .accessibilityAddTraits(.isHeader)

            LazyVStack(spacing: 0) {
                ForEach(Array(chapters.enumerated()), id: \.element.id) { index, chapter in
                    let (start, end) = Self.chapterBounds(at: index, chapters: chapters, totalWordCount: totalWordCount)
                    let minutes = ReadingTime.minutes(
                        words: max(0, end - start),
                        wordsPerMinute: document.wordsPerMinute
                    )
                    let state = rowState(at: index, currentIndex: currentIndex, chapters: chapters)

                    NavigationLink(value: ReaderRoute(
                        document: document,
                        startingWordIndex: Self.startingWordIndex(
                            forChapterAt: index,
                            chapters: chapters,
                            totalWordCount: totalWordCount,
                            currentWordIndex: document.currentWordIndex
                        )
                    )) {
                        ChapterRow(
                            title: chapter.title,
                            minutes: minutes,
                            state: state,
                            number: numbering.label(at: index),
                            tone: tone
                        )
                    }
                    .buttonStyle(ChapterRowButtonStyle())
                    .accessibilityLabel(chapter.title)
                    .accessibilityValue(ChapterRow.accessibilityStatus(state: state, minutes: minutes))
                    .chapterRowDivider(isShown: ChapterRow.showsDivider(
                        below: index,
                        currentIndex: currentIndex,
                        count: chapters.count
                    ))
                }
            }
            // The rows' own insets hang in the margin, so their text lines
            // up with the heading.
            .padding(.horizontal, -ChapterRow.inset)
        }
    }

    /// The chapter holding the resume position, while the document is
    /// partway through.
    private func currentChapterIndex(in chapters: [Chapter]) -> Int? {
        guard document.readingStatus.isInProgress else { return nil }
        let position = document.currentWordIndex
        return chapters.indices.first { index in
            let (start, end) = Self.chapterBounds(at: index, chapters: chapters, totalWordCount: document.wordCount)
            return position >= start && position < end
        }
    }

    private func rowState(at index: Int, currentIndex: Int?, chapters: [Chapter]) -> ChapterRow.ReadState {
        let (start, end) = Self.chapterBounds(at: index, chapters: chapters, totalWordCount: document.wordCount)
        if index == currentIndex {
            let fraction = Double(document.currentWordIndex - start) / Double(max(1, end - start))
            return .current(fraction: fraction)
        }
        switch Self.chapterStatus(
            at: index,
            chapters: chapters,
            totalWordCount: document.wordCount,
            furthestWordIndex: document.displayedFurthestWordIndex
        ) {
        case .completed: return .completed
        case .inProgress: return .partial
        case .notStarted: return .unread
        }
    }

    // nonisolated so the synthesized Equatable can be used off the main
    // actor (tests compare statuses inside nonisolated #expect closures).
    nonisolated enum ChapterStatus {
        case notStarted, inProgress, completed
    }

    // MARK: - Pure helpers (testable)

    /// Half-open word-index bounds of the chapter at `index`.
    nonisolated static func chapterBounds(at index: Int, chapters: [Chapter], totalWordCount: Int) -> (start: Int, end: Int) {
        let start = chapters[index].wordIndex
        let end = index + 1 < chapters.count
            ? chapters[index + 1].wordIndex
            : totalWordCount
        return (start, end)
    }

    /// Where the reader should start when a chapter row is tapped.
    ///
    /// Resumes at the user's current position when it falls inside this
    /// chapter — otherwise tapping the chapter you're partway through (and
    /// then leaving the reader) would overwrite your saved position with the
    /// chapter start. Judged on `currentWordIndex`, not the furthest-read
    /// marker: status can say "in progress" for a chapter the user has read
    /// into and then scrubbed back out of.
    nonisolated static func startingWordIndex(
        forChapterAt index: Int,
        chapters: [Chapter],
        totalWordCount: Int,
        currentWordIndex: Int
    ) -> Int {
        let (start, end) = chapterBounds(at: index, chapters: chapters, totalWordCount: totalWordCount)
        if currentWordIndex > start && currentWordIndex < end - 1 {
            return currentWordIndex
        }
        return start
    }

    /// Chapter completion state, judged against the furthest position ever
    /// reached so navigating backward doesn't mark finished chapters
    /// un-finished.
    nonisolated static func chapterStatus(
        at index: Int,
        chapters: [Chapter],
        totalWordCount: Int,
        furthestWordIndex: Int
    ) -> ChapterStatus {
        let (start, end) = chapterBounds(at: index, chapters: chapters, totalWordCount: totalWordCount)
        if furthestWordIndex >= end - 1 {
            return .completed
        } else if furthestWordIndex > start {
            return .inProgress
        }
        return .notStarted
    }
}

#if os(iOS)
/// Whether the navigation bar shows the book's title. Held apart from the
/// page so that only the bar redraws when it changes, mid-scroll.
@Observable
private final class BarTitleVisibility {
    var isShown = false
}

/// The book's title in the navigation bar, once the header's own has
/// scrolled away.
private struct BookPageBarTitle: View {
    let title: String
    let visibility: BarTitleVisibility
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Text(title)
            .font(.headline)
            .lineLimit(1)
            .opacity(visibility.isShown ? 1 : 0)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: visibility.isShown)
            .accessibilityHidden(!visibility.isShown)
    }
}
#endif

/// The numbers beside a book's chapters: each one's place in the list, or
/// none at all when any title brings a number of its own, since the two
/// would soon disagree ("5" beside "Chapter 3").
nonisolated struct ChapterNumbering {
    /// How many digits the longest number has; 0 for no numbers.
    private let digits: Int

    init(_ chapters: [Chapter]) {
        let isNumbered = chapters.contains { Self.bringsNumber($0.title) }
        digits = isNumbered ? 0 : String(chapters.count).count
    }

    /// The number for the row at `index`, and a string as wide as the
    /// longest number, which keeps the titles in a column.
    func label(at index: Int) -> ChapterRow.Number? {
        guard digits > 0 else { return nil }
        return ChapterRow.Number(value: index + 1, widest: String(repeating: "0", count: digits))
    }

    /// Divisions whose titles count themselves, often in words ("Part Two").
    private static let divisions: Set<String> = ["act", "book", "canto", "chapter", "letter", "part", "section", "volume"]

    /// True for a title that starts with a number or a counted division:
    /// "1. Loomings", "XIV", "Kapitel 3", "Chapter One". A miss only costs
    /// the numbers, so it errs toward finding one.
    static func bringsNumber(_ title: String) -> Bool {
        let words = title
            .split(maxSplits: 2, whereSeparator: { $0.isWhitespace })
            .prefix(2)
            .map { $0.trimmingCharacters(in: .punctuationCharacters) }
        guard let first = words.first else { return false }
        if divisions.contains(first.lowercased()) { return true }
        return words.contains { word in
            word.contains { $0.isNumber } || isRomanNumeral(word)
        }
    }

    private static func isRomanNumeral(_ word: String) -> Bool {
        !word.isEmpty && word.allSatisfy { "IVXLC".contains($0) }
    }
}

/// One chapter on the book page and in the reader's chapter list, set like
/// a line in a table of contents: its number, its title, its length at the
/// document's speed, and where the reader stands in it. The chapter being
/// read is lifted off the page, in the document's color where that's known.
struct ChapterRow: View {
    enum ReadState: Equatable {
        /// The chapter holding the resume position, `fraction` of the way in.
        case current(fraction: Double)
        case completed
        case partial
        case unread
    }

    /// The chapter's place in the list (``ChapterNumbering``).
    nonisolated struct Number: Equatable {
        let value: Int
        /// A number as wide as the list's widest.
        let widest: String
    }

    let title: String
    let minutes: Int
    let state: ReadState
    var number: Number? = nil
    /// The document's color behind the chapter being read; a neutral lift
    /// when nil, as on the reading surface.
    var tone: CoverTone? = nil

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The room either side of a row's text, inside its highlight.
    static let inset: CGFloat = 14
    fileprivate static let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

    private var isCurrent: Bool {
        if case .current = state { true } else { false }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            if let number {
                numberText(number)
            }
            titleAndStatus
        }
        .padding(.horizontal, Self.inset)
        .padding(.vertical, 14)
        .frame(minHeight: 52)
        .background {
            if isCurrent {
                highlight
            }
        }
        .contentShape(Rectangle())
    }

    private var titleAndStatus: some View {
        // At the largest text sizes the length goes under the title, which
        // needs the width.
        let isLargeText = dynamicTypeSize.isAccessibilitySize
        let layout = isLargeText
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))

        return layout {
            Text(title)
                .font(isCurrent ? .body.weight(.semibold) : .body)
                .foregroundStyle(state == .completed ? ChapterListView.quietText : .white)
                .lineLimit(isLargeText ? 4 : 2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)

            trailing
        }
    }

    private func numberText(_ number: Number) -> some View {
        Text(verbatim: number.widest)
            .hidden()
            .overlay(alignment: .trailing) {
                Text(number.value, format: .number.grouping(.never))
                    .foregroundStyle(ChapterListView.quietText)
                    .fixedSize()
            }
            .font(.subheadline)
            .monospacedDigit()
            .lineLimit(1)
    }

    private var highlight: some View {
        ZStack {
            Self.shape.fill(.white.opacity(tone == nil ? 0.1 : 0.05))
            if let tone {
                Self.shape.fill(tone.glow.opacity(0.65))
            }
            Self.shape.strokeBorder(.white.opacity(0.12), lineWidth: 0.5)
        }
    }

    @ViewBuilder
    private var trailing: some View {
        switch state {
        case .current(let fraction):
            HStack(spacing: 8) {
                Text("Reading")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1)
                    .fixedSize()
                ChapterProgressRing(fraction: fraction)
            }
        case .completed:
            HStack(spacing: 6) {
                durationText
                Image(systemName: "checkmark")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(ChapterListView.quietText)
            }
        case .partial:
            HStack(spacing: 6) {
                durationText
                Image(systemName: "circle.lefthalf.filled")
                    .font(.footnote)
                    .foregroundStyle(ChapterListView.quietText)
            }
        case .unread:
            durationText
        }
    }

    private var durationText: some View {
        Text(ReadingTime.label(minutes: minutes))
            .font(.subheadline)
            .foregroundStyle(ChapterListView.quietText)
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
    }

    static func accessibilityStatus(state: ReadState, minutes: Int) -> String {
        let duration = ReadingTime.spokenLabel(minutes: minutes)
        return switch state {
        case .current: "Reading, \(duration)"
        case .completed: "Finished, \(duration)"
        case .partial: "Started, \(duration)"
        case .unread: duration
        }
    }

    /// Whether a hairline parts the row at `index` from the next: not after
    /// the last, and not where it would touch the current row's highlight.
    static func showsDivider(below index: Int, currentIndex: Int?, count: Int) -> Bool {
        guard index < count - 1 else { return false }
        return index != currentIndex && index + 1 != currentIndex
    }
}

/// How far the reader is into the current chapter.
private struct ChapterProgressRing: View {
    let fraction: Double

    var body: some View {
        ZStack {
            Circle()
                .stroke(.white.opacity(0.2), lineWidth: 2.5)
            Circle()
                .trim(from: 0, to: min(max(fraction, 0.04), 1))
                .stroke(StrobeTheme.accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 16, height: 16)
    }
}

/// Highlights a chapter row while it's pressed.
struct ChapterRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            // Over the row, whose own highlight would hide it.
            .overlay {
                ChapterRow.shape
                    .fill(.white.opacity(configuration.isPressed ? 0.08 : 0))
                    .allowsHitTesting(false)
            }
    }
}

extension View {
    /// The hairline under a chapter row. Drawn over the row rather than
    /// between rows, so a lazy list has one view for each chapter.
    func chapterRowDivider(isShown: Bool) -> some View {
        overlay(alignment: .bottom) {
            if isShown {
                Rectangle()
                    .fill(.white.opacity(0.1))
                    .frame(height: 0.5)
                    .padding(.horizontal, ChapterRow.inset)
                    .allowsHitTesting(false)
            }
        }
    }
}
