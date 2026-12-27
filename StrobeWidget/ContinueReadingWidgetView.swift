import CoreGraphics
import SwiftUI
import WidgetKit

private typealias Item = ContinueReadingSnapshot.Item

/// The Continue Reading widget in every family. Tapping it opens the
/// document's reader, or the library when there's nothing to pick up.
///
/// The Home Screen and desktop sizes are a small poster of the document: its
/// cover on the app's dark canvas, lit in the cover's own color, with the
/// title in Fraunces and progress in the accent red.
struct ContinueReadingWidgetView: View {
    let snapshot: ContinueReadingSnapshot?
    @Environment(\.widgetFamily) private var family

    private var item: Item? { snapshot?.item }

    private var emptyState: EmptyState {
        guard let snapshot else { return .notSaved }
        return snapshot.libraryIsEmpty ? .emptyLibrary : .allRead
    }

    /// The Lock Screen families draw no cover, so they never load one.
    private var showsCover: Bool {
        switch family {
        case .systemSmall, .systemMedium: true
        default: false
        }
    }

    var body: some View {
        // Read once here: the cover, its shadow, and the light all use it.
        let book = showsCover ? item.map { WidgetBook(item: $0) } : nil

        content(book: book)
            .widgetURL((item?.link ?? .library).url)
            .containerBackground(for: .widget) {
                if showsCover {
                    WidgetLight(tone: book?.tone ?? .ember)
                } else {
                    Color.clear
                }
            }
    }

    @ViewBuilder
    private func content(book: WidgetBook?) -> some View {
        switch family {
        #if os(iOS)
        case .accessoryCircular:
            CircularAccessory(item: item)
        case .accessoryRectangular:
            RectangularAccessory(item: item, emptyState: emptyState)
        case .accessoryInline:
            InlineAccessory(item: item)
        #endif
        case .systemMedium:
            if let book {
                MediumContent(book: book)
            } else {
                MediumEmptyContent(state: emptyState)
            }
        default:
            if let book {
                SmallContent(book: book)
            } else {
                SmallEmptyContent(state: emptyState)
            }
        }
    }
}

/// The document with its cover loaded, and the light the cover throws.
private struct WidgetBook {
    let item: Item
    /// The book's own cover, or nil for the generated one.
    let artwork: CGImage?
    let tone: CoverTone

    init(item: Item) {
        let artwork = item.loadCover()
        self.item = item
        self.artwork = artwork
        self.tone = artwork.flatMap { CoverTone.sampled(from: $0) } ?? CoverTone.tone(for: item.id)
    }
}

/// Supporting text. `.secondary` is too faint where the light is brightest.
private let quietText = Color.white.opacity(0.82)

// MARK: - Home Screen and desktop

private struct SmallContent: View {
    let book: WidgetBook

    private var item: Item { book.item }

    var body: some View {
        // Large type takes the title's second line first, then the cover.
        ViewThatFits(in: .vertical) {
            poster(titleLines: 2)
            poster(titleLines: 1)
            typeOnly
        }
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.accessibilityLabel)
    }

    /// The title takes the lines it needs, and the cover the height left.
    private func poster(titleLines: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                WidgetCover(book: book, showsText: false)
                    .frame(minHeight: 54, idealHeight: 54, maxHeight: 96)
                    .layoutPriority(1)

                VStack(alignment: .leading, spacing: 1) {
                    figure
                    Text(item.timeLabel)
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(quietText)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .layoutPriority(1)

            Spacer(minLength: 7)

            title(lines: titleLines)
                .layoutPriority(2)

            WidgetProgressBar(progress: item.progress)
                .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var typeOnly: some View {
        VStack(alignment: .leading, spacing: 0) {
            figure
            Spacer(minLength: 4)
            title(lines: 2)
                .layoutPriority(1)
            WidgetProgressBar(progress: item.progress)
                .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var figure: some View {
        Text(item.status.label)
            .displayType(26, relativeTo: .title2)
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
    }

    private func title(lines: Int) -> some View {
        Text(item.title)
            .displayType(17, relativeTo: .headline)
            .foregroundStyle(.white)
            .lineLimit(lines)
            .minimumScaleFactor(0.8)
    }
}

private struct MediumContent: View {
    let book: WidgetBook

    private var item: Item { book.item }

    var body: some View {
        HStack(spacing: 16) {
            WidgetCover(book: book, showsText: true)
                .frame(maxHeight: .infinity)
                .layoutPriority(1)

            // The preview takes what room the title leaves: three lines at
            // most, or none. The chapter goes last, at the largest type.
            ViewThatFits(in: .vertical) {
                details(previewLines: 3)
                details(previewLines: 2)
                details(previewLines: 1)
                details(previewLines: 0)
                details(previewLines: 0, showsChapter: false)
            }
        }
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.accessibilityLabelWithPreview)
    }

    private func details(previewLines: Int, showsChapter: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(item.title)
                .displayType(21, relativeTo: .title2)
                .foregroundStyle(.white)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .layoutPriority(1)

            if showsChapter, let chapterTitle = item.chapterTitle {
                Text(chapterTitle)
                    .font(.caption)
                    .foregroundStyle(quietText)
                    .lineLimit(1)
                    .padding(.top, 2)
            }

            if let preview = item.preview, previewLines > 0 {
                previewText(preview, lines: previewLines)
                    .padding(.top, 6)
            }

            Spacer(minLength: 8)

            WidgetProgressBar(progress: item.progress)

            progressLabels
                .padding(.top, 5)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// The document's own words, set as a page sets them.
    private func previewText(_ preview: String, lines: Int) -> some View {
        Text(verbatim: preview)
            .font(.system(.footnote, design: .serif))
            .foregroundStyle(.white.opacity(0.9))
            .lineLimit(lines)
            .truncationMode(.tail)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.layoutDirection, item.previewIsRightToLeft ? .rightToLeft : .leftToRight)
    }

    private var progressLabels: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(item.status.label)
                .fontWeight(.semibold)
                .foregroundStyle(.white)
            Spacer(minLength: 0)
            Text(item.timeLabel)
                .foregroundStyle(quietText)
        }
        .font(.caption)
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
}

// The empty sizes are the same poster with a blank book.

private struct SmallEmptyContent: View {
    let state: EmptyState

    var body: some View {
        ViewThatFits(in: .vertical) {
            VStack(alignment: .leading, spacing: 0) {
                BlankCover(symbolName: state.symbolName)
                    .frame(minHeight: 54, idealHeight: 54, maxHeight: 84)
                    .layoutPriority(1)
                Spacer(minLength: 8)
                EmptyTitle(state: state)
                    .layoutPriority(2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            EmptyTitle(state: state)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        }
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .combine)
    }
}

private struct MediumEmptyContent: View {
    let state: EmptyState

    var body: some View {
        HStack(spacing: 16) {
            BlankCover(symbolName: state.symbolName)
                .frame(maxHeight: .infinity)
                .layoutPriority(1)
            EmptyTitle(state: state)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .combine)
    }
}

private struct EmptyTitle: View {
    let state: EmptyState

    var body: some View {
        Text(state.title)
            .displayType(20, relativeTo: .title3)
            .foregroundStyle(.white)
            .lineLimit(2)
            .minimumScaleFactor(0.7)
    }
}

/// Why there's no document to show.
private enum EmptyState {
    /// The app hasn't saved a snapshot since the widget was added.
    case notSaved
    case emptyLibrary
    /// Every document is finished.
    case allRead

    var title: String {
        switch self {
        case .notSaved: "Nothing Open Yet"
        case .emptyLibrary: "Nothing to Read"
        case .allRead: "All Caught Up"
        }
    }

    var symbolName: String {
        switch self {
        case .notSaved: "book.closed"
        case .emptyLibrary: "books.vertical"
        case .allRead: "checkmark"
        }
    }
}

/// The app's ambient light at a widget's size. A wash of the same color
/// under it keeps the color down to the bottom edge, where the light alone
/// would leave a small widget nearly black.
private struct WidgetLight: View {
    let tone: CoverTone

    var body: some View {
        ZStack {
            AmbientBackdrop(tone: tone)
            LinearGradient(
                colors: [tone.glow.opacity(0.4), tone.glow.opacity(0.16)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }
}

/// The document's cover: the book's own when the app left a thumbnail,
/// or else the generated one. The tinted and clear styles keep only
/// each view's opacity, which would turn the cover into a solid block, so
/// there a book's own cover is drawn desaturated where the system can, and
/// anything else is a blank one.
private struct WidgetCover: View {
    let book: WidgetBook
    let showsText: Bool
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        if renderingMode == .fullColor {
            DocumentCover(
                id: book.item.id,
                title: book.item.title,
                kind: book.item.kind,
                showsText: showsText,
                artwork: book.artwork
            )
            .coverShadow(tone: book.tone, radius: 8)
        } else if renderingMode == .accented, let artwork = book.artwork {
            if #available(iOS 18.0, macOS 15.0, *) {
                desaturated(artwork)
            } else {
                BlankCover(symbolName: "book.closed")
            }
        } else {
            BlankCover(symbolName: "book.closed")
        }
    }

    @available(iOS 18.0, macOS 15.0, *)
    private func desaturated(_ artwork: CGImage) -> some View {
        Color.clear
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .overlay {
                Image(decorative: artwork, scale: 1)
                    .resizable()
                    .widgetAccentedRenderingMode(.desaturated)
                    .scaledToFill()
            }
            .clipShape(DocumentCover.shape)
            .accessibilityHidden(true)
    }
}

/// A translucent book with a symbol on its cover, for where there's no
/// cover to draw. It's made of opacity alone, so it holds up in every
/// rendering mode.
private struct BlankCover: View {
    let symbolName: String

    var body: some View {
        Color.clear
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .overlay {
                DocumentCover.shape
                    .fill(.white.opacity(0.14))
            }
            .overlay {
                DocumentCover.shape
                    .strokeBorder(.white.opacity(0.22), lineWidth: 0.5)
            }
            .overlay {
                // Sized for the cover, which doesn't grow with the type.
                Image(systemName: symbolName)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(quietText)
            }
            // A book is bound on the left whichever way the interface reads.
            .environment(\.layoutDirection, .leftToRight)
            .accessibilityHidden(true)
    }
}

/// A thin progress bar in the accent color, like the library's.
private struct WidgetProgressBar: View {
    let progress: Double

    var body: some View {
        Capsule()
            .fill(.white.opacity(0.18))
            .frame(height: 4)
            .overlay {
                GeometryReader { geo in
                    Capsule()
                        .fill(StrobeTheme.accent)
                        .frame(width: geo.size.width * min(max(progress, 0), 1))
                        .widgetAccentable()
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .accessibilityHidden(true)
    }
}

// MARK: - Lock Screen

#if os(iOS)
private struct CircularAccessory: View {
    let item: Item?

    var body: some View {
        if let item {
            Gauge(value: min(max(item.progress, 0), 1)) {
                Image(systemName: "book.closed")
            } currentValueLabel: {
                Text(verbatim: "\(item.status.percent)%")
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .accessibilityLabel(item.accessibilityLabel)
        } else {
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "book.closed")
                    .font(.title3)
            }
            .accessibilityLabel("Strobe")
        }
    }
}

private struct RectangularAccessory: View {
    let item: Item?
    let emptyState: EmptyState

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let item {
                Text(item.title)
                    .font(.headline)
                    .lineLimit(1)
                    .widgetAccentable()
                ProgressView(value: min(max(item.progress, 0), 1))
                    .progressViewStyle(.linear)
                Text(item.progressLine)
                    .font(.caption)
                    .monospacedDigit()
                    .lineLimit(1)
            } else {
                Text("Strobe")
                    .font(.headline)
                    .widgetAccentable()
                Text(emptyState.title)
                    .font(.caption)
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct InlineAccessory: View {
    let item: Item?

    var body: some View {
        if let item {
            Label {
                Text(verbatim: "\(item.status.label) · \(item.title)")
            } icon: {
                Image(systemName: "book.closed")
            }
        } else {
            Label("Strobe", systemImage: "book.closed")
        }
    }
}
#endif

// MARK: - Labels

private extension ContinueReadingSnapshot.Item {
    /// "3 hr 12 min left", or the whole length when it's not started.
    var timeLabel: String {
        let time = ReadingTime.label(minutes: remainingMinutes)
        return status == .new ? time : "\(time) left"
    }

    /// "42% · 3 hr 12 min left", for the Lock Screen's one line.
    var progressLine: String {
        "\(status.label) · \(timeLabel)"
    }

    var accessibilityLabel: String {
        let time = ReadingTime.spokenLabel(minutes: remainingMinutes)
        let isNew = status == .new
        return [
            isNew ? "Up next" : "Continue reading",
            title,
            chapterTitle,
            status.label,
            isNew ? time : "\(time) left",
        ]
        .compactMap { $0 }
        .joined(separator: ", ")
    }

    /// The label with the preview, for the medium size, the only one that
    /// shows it.
    var accessibilityLabelWithPreview: String {
        [accessibilityLabel, preview].compactMap { $0 }.joined(separator: ", ")
    }
}
