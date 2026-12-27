import SwiftUI

extension DocumentCover {
    /// The document's own cover once it's decoded (``CoverImageCache``),
    /// or else the generated one.
    init(document: Document, showsText: Bool = true) {
        let cover = CoverImageCache.shared.cover(for: document)
        self.init(
            id: document.id,
            title: document.title,
            kind: document.kind,
            showsText: showsText && !cover.isPending,
            showsPattern: !cover.isPending,
            artwork: cover.image
        )
    }
}

/// A library grid item: the document's cover, which opens it, above its
/// reading status and a menu of document actions.
struct DocumentTile: View {
    let document: Document
    /// Where the book page's zoom transition finds the covers.
    let coverNamespace: Namespace.ID
    let onRename: () -> Void
    let onEditAuthor: () -> Void
    let onEditCover: () -> Void
    let onDelete: () -> Void

    #if os(macOS)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false
    #endif

    var body: some View {
        let status = document.readingStatus

        VStack(alignment: .leading, spacing: 10) {
            NavigationLink(value: document) {
                cover
            }
            .buttonStyle(StrobeCardButtonStyle())
            #if os(iOS)
            .contentShape([.contextMenuPreview, .hoverEffect], DocumentCover.shape)
            .hoverEffect(.lift)
            #endif
            .contextMenu { actions }
            .zoomTransitionSource(id: document.id, in: coverNamespace)
            .accessibilityLabel(document.spokenTitle)
            .accessibilityValue(status.label)

            HStack(spacing: 0) {
                statusLine(status)
                    .font(StrobeTheme.metadataFont)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .accessibilityHidden(true)

                Spacer(minLength: 0)

                // On macOS the cover's right-click menu is the way in.
                #if os(iOS)
                Menu {
                    actions
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        // Larger, it would hang over the next column.
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .frame(width: 44, height: 28)
                        .contentShape(Rectangle())
                }
                .iconMenuStyle()
                // The glyph sits near the cover's edge; the hit area spills
                // into the gap between columns.
                .padding(.trailing, -14)
                .accessibilityLabel("More")
                .accessibilityHint(document.title)
                #endif
            }
        }
    }

    private var cover: some View {
        DocumentCover(document: document)
            .coverShadow(tone: CoverImageCache.shared.tone(for: document), radius: 8)
            #if os(macOS)
            // The cover under the pointer stands a little closer.
            .scaleEffect(isHovered && !reduceMotion ? 1.025 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.75), value: isHovered)
            .onHover { isHovered = $0 }
            #endif
    }

    /// Only a book under way draws the eye: it has a bar. A new or finished
    /// one says so quietly.
    @ViewBuilder
    private func statusLine(_ status: ReadingStatus) -> some View {
        switch status {
        case .new:
            Text(status.label)
                .foregroundStyle(.secondary)
        case .inProgress:
            HStack(spacing: 8) {
                ReadingProgressBar(progress: document.progress, height: 3)
                    .frame(maxWidth: 56)
                Text(status.label)
                    .foregroundStyle(.white.opacity(0.8))
                    .layoutPriority(1)
            }
        case .finished:
            HStack(spacing: 4) {
                Image(systemName: "checkmark")
                    .imageScale(.small)
                    .fontWeight(.semibold)
                Text(status.label)
            }
            .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var actions: some View {
        Button(action: onRename) {
            Label("Rename…", systemImage: "pencil")
        }
        Button(action: onEditAuthor) {
            Label("Edit Author…", systemImage: "person")
        }
        Button(action: onEditCover) {
            Label("Edit Cover…", systemImage: "photo")
        }
        Button(role: .destructive, action: onDelete) {
            Label("Delete", systemImage: "trash")
        }
    }
}

/// Stands in the grid for a file that's still importing: a book being
/// bound, in plain gray cloth with its stitches still showing. When several
/// are queued, it counts them: file `position` of `count`.
struct ImportingTile: View {
    let fileName: String
    var position = 1
    var count = 1
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Color.clear
                .aspectRatio(2.0 / 3.0, contentMode: .fit)
                .overlay { boards }
                .overlay { coverText }
                .clipShape(DocumentCover.shape)
                .overlay {
                    DocumentCover.shape
                        .strokeBorder(.white.opacity(0.1), lineWidth: 0.5)
                }
                .coverShadow(radius: 8)
                // Bound on the left, as every cover is (``DocumentCover``).
                .environment(\.layoutDirection, .leftToRight)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(count > 1
                    ? "Importing \(fileName), \(position) of \(count)"
                    : "Importing \(fileName)")

            // A narrow tile has room only for Cancel; its cover shows the
            // import.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) {
                    Text("Importing…")
                        .font(StrobeTheme.metadataFont)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .accessibilityHidden(true)
                    Spacer(minLength: 8)
                    cancelButton
                }
                cancelButton
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var cancelButton: some View {
        Button("Cancel", action: onCancel)
            .font(StrobeTheme.metadataFont.weight(.semibold))
            .buttonStyle(.borderless)
            .lineLimit(1)
            // Neutral: red is for reading.
            .tint(.primary)
            .accessibilityHint(count > 1 ? "Stops this import and the files after it" : "Stops the import")
    }

    private var boards: some View {
        ZStack {
            LinearGradient(
                colors: [CoverTone.slate.lit, CoverTone.slate.shaded],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            // The groove beside the spine.
            LinearGradient(
                stops: [
                    .init(color: .white.opacity(0.08), location: 0),
                    .init(color: .black.opacity(0.3), location: 0.12),
                    .init(color: .white.opacity(0.1), location: 0.14),
                    .init(color: .white.opacity(0), location: 0.18),
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
            Grain()
            SpineStitches()
                .stroke(
                    CoverTone.slate.foil.opacity(0.7),
                    style: StrokeStyle(lineWidth: 1.5, lineCap: .round)
                )
        }
    }

    private var coverText: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(fileName)
                .displayType(16, relativeTo: .subheadline)
                .foregroundStyle(CoverTone.ink)
                .lineLimit(5)
                .minimumScaleFactor(0.6)
                .multilineTextAlignment(.leading)

            Spacer(minLength: 0)

            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                    .tint(CoverTone.ink)
                if count > 1 {
                    Text("\(position) of \(count)")
                        .font(StrobeTheme.metadataFont)
                        .monospacedDigit()
                        .foregroundStyle(CoverTone.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
            }
        }
        .padding(.leading, 28)
        .padding(.trailing, 12)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// The thread down the spine of a book that's still being bound.
private nonisolated struct SpineStitches: Shape {
    func path(in rect: CGRect) -> Path {
        let count = 9
        let step = rect.height / CGFloat(count)
        let x = rect.minX + rect.width * 0.06
        var path = Path()
        for stitch in 0..<count {
            let top = rect.minY + (CGFloat(stitch) + 0.28) * step
            path.move(to: CGPoint(x: x, y: top))
            path.addLine(to: CGPoint(x: x, y: top + step * 0.44))
        }
        return path
    }
}

/// The document the reader was last in, shown above the grid so resuming
/// is one tap from the library. Its cover, title, and the text where reading
/// resumes stand on the light the cover throws (``LibraryBackdrop``), with
/// no card around them.
struct ContinueReadingCard: View {
    let document: Document
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private enum Arrangement {
        /// The cover beside the title, with the preview under both.
        case compact
        /// A landscape iPhone: one short row, so the grid still shows.
        case short
        /// A large cover with everything beside it.
        case wide
        /// One column, for accessibility text sizes.
        case stacked
    }

    /// What the card says about the document, worked out once per update.
    private struct Details {
        let tone: CoverTone?
        let chapterTitle: String?
        let progressLine: String
        let preview: String?
    }

    private var arrangement: Arrangement {
        if dynamicTypeSize.isAccessibilitySize { return .stacked }
        #if os(macOS)
        return .wide
        #else
        if verticalSizeClass == .compact { return .short }
        return horizontalSizeClass == .regular ? .wide : .compact
        #endif
    }

    var body: some View {
        let status = document.readingStatus
        let minutesLeft = document.remainingMinutes
        let chapterTitle = ChapterTimeline(document.chapters).chapter(containing: document.currentWordIndex)?.title
        let preview = ResumePreviews.shared.preview(for: document)
        let details = Details(
            tone: CoverImageCache.shared.tone(for: document),
            chapterTitle: chapterTitle,
            progressLine: "\(status.label) · \(ReadingTime.label(minutes: minutesLeft)) left",
            preview: preview
        )

        NavigationLink(value: ReaderRoute(document: document)) {
            layout(details)
                // Its full height, so the cover and the preview never shrink
                // to share less.
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
        }
        .buttonStyle(StrobeCardButtonStyle())
        .accessibilityLabel("Continue reading \(document.title)")
        .accessibilityValue(
            [chapterTitle, status.label, "\(ReadingTime.spokenLabel(minutes: minutesLeft)) left", preview]
                .compactMap { $0 }
                .joined(separator: ", ")
        )
        // Works out the document's pace before the reader opens, so it
        // starts at the document's speed with the timing settings counted.
        .task(id: ReadingPace.shared.key(for: document)) {
            ReadingPace.shared.prepare(document)
        }
        .task(id: ResumePreviews.shared.key(for: document)) {
            ResumePreviews.shared.prepare(document)
        }
    }

    // MARK: - Arrangements

    @ViewBuilder
    private func layout(_ details: Details) -> some View {
        switch arrangement {
        case .compact: compactLayout(details)
        case .short: shortLayout(details)
        case .wide: wideLayout(details)
        case .stacked: stackedLayout(details)
        }
    }

    private func compactLayout(_ details: Details) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .bottom, spacing: 18) {
                cover(width: 140, tone: details.tone)

                VStack(alignment: .leading, spacing: 0) {
                    title(size: 26, style: .title2, lineLimit: 3)
                    chapter(details, font: .footnote)
                        .padding(.top, 5)
                    ReadingProgressBar(progress: document.progress)
                        .padding(.top, 14)
                    progressText(details, font: .footnote)
                        .padding(.top, 8)
                    resumePill(fillsWidth: true)
                        .padding(.top, 14)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            previewText(details, size: 17, lineLimit: 4)
        }
    }

    private func shortLayout(_ details: Details) -> some View {
        HStack(spacing: 18) {
            cover(width: 88, tone: details.tone)

            VStack(alignment: .leading, spacing: 0) {
                title(size: 24, style: .title2, lineLimit: 1)
                Text([details.chapterTitle, details.progressLine].compactMap { $0 }.joined(separator: " · "))
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.72))
                    .monospacedDigit()
                    .lineLimit(1)
                    .padding(.top, 3)
                previewText(details, size: 15, lineLimit: 2)
                    .padding(.top, 8)
                ReadingProgressBar(progress: document.progress)
                    .frame(maxWidth: 280)
                    .padding(.top, 12)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            resumePill(fillsWidth: false)
        }
    }

    private func wideLayout(_ details: Details) -> some View {
        HStack(spacing: Self.wideSpacing) {
            cover(width: Self.wideCoverWidth, tone: details.tone)

            VStack(alignment: .leading, spacing: 0) {
                title(size: Self.wideTitleSize, style: .largeTitle, lineLimit: 2)
                chapter(details, font: Self.wideDetailFont)
                    .padding(.top, 6)
                previewText(details, size: Self.widePreviewSize, lineLimit: 3)
                    .frame(maxWidth: 560, alignment: .leading)
                    .padding(.top, 14)
                HStack(spacing: 20) {
                    resumePill(fillsWidth: false)
                    VStack(alignment: .leading, spacing: 8) {
                        ReadingProgressBar(progress: document.progress)
                        progressText(details, font: StrobeTheme.metadataFont)
                    }
                    .frame(maxWidth: 260)
                }
                .padding(.top, 22)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func stackedLayout(_ details: Details) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            cover(width: 140, tone: details.tone)
            title(size: 26, style: .title2, lineLimit: 4)
            chapter(details, font: .footnote)
            ReadingProgressBar(progress: document.progress)
            progressText(details, font: .footnote)
            resumePill(fillsWidth: true)
            // Last, since at these sizes it would push Resume off the screen.
            previewText(details, size: 17, lineLimit: 6)
        }
    }

    // A Mac window can be as short as 540 points, where the first row of
    // the grid has to show under the card.
    #if os(macOS)
    private static let wideCoverWidth: CGFloat = 160
    private static let wideSpacing: CGFloat = 30
    private static let wideTitleSize: CGFloat = 32
    private static let widePreviewSize: CGFloat = 16
    private static let wideDetailFont = Font.body
    #else
    private static let wideCoverWidth: CGFloat = 190
    private static let wideSpacing: CGFloat = 34
    private static let wideTitleSize: CGFloat = 38
    private static let widePreviewSize: CGFloat = 19
    private static let wideDetailFont = Font.subheadline
    #endif

    // MARK: - Pieces

    private func cover(width: CGFloat, tone: CoverTone?) -> some View {
        DocumentCover(document: document)
            // Both sides: with a width alone, a stack short of room draws
            // the cover smaller than its shadow.
            .frame(width: width, height: width * 1.5)
            .coverShadow(tone: tone, radius: width * 0.12)
    }

    private func title(size: CGFloat, style: Font.TextStyle, lineLimit: Int) -> some View {
        Text(document.title)
            .displayType(size, relativeTo: style)
            .foregroundStyle(.white)
            .lineLimit(lineLimit)
            .minimumScaleFactor(0.8)
            .multilineTextAlignment(.leading)
    }

    @ViewBuilder
    private func chapter(_ details: Details, font: Font) -> some View {
        if let chapterTitle = details.chapterTitle {
            Text(chapterTitle)
                .font(font)
                .foregroundStyle(.white.opacity(0.72))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
        }
    }

    private func progressText(_ details: Details, font: Font) -> some View {
        Text(details.progressLine)
            .font(font)
            .foregroundStyle(.white.opacity(0.72))
            .monospacedDigit()
            .lineLimit(2)
            .multilineTextAlignment(.leading)
    }

    /// The document's own text where reading resumes, set to be read, and
    /// aligned the way its script reads.
    @ViewBuilder
    private func previewText(_ details: Details, size: CGFloat, lineLimit: Int) -> some View {
        if let preview = details.preview {
            Text(verbatim: preview)
                .font(ReaderFont.fraunces.regularFont(size: size, relativeTo: .body))
                .lineSpacing(size * 0.3)
                .foregroundStyle(.white.opacity(0.8))
                .lineLimit(lineLimit)
                .truncationMode(.tail)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .environment(\.layoutDirection, PassageView.isRTLDominant([preview]) ? .rightToLeft : .leftToRight)
        }
    }

    private func resumePill(fillsWidth: Bool) -> some View {
        Label("Resume", systemImage: "play.fill")
            .font(.headline)
            .foregroundStyle(.white)
            .lineLimit(1)
            .padding(.horizontal, fillsWidth ? 12 : 22)
            .padding(.vertical, 11)
            .frame(maxWidth: fillsWidth ? .infinity : nil)
            .background(StrobeTheme.accent, in: .capsule)
            .fixedSize(horizontal: !fillsWidth, vertical: false)
    }
}

/// A thin reading-progress bar in the accent color, brightest at the point
/// reading has reached.
struct ReadingProgressBar: View {
    let progress: Double
    /// The reader's bar thickens while it's dragged.
    var height: CGFloat = 4

    /// The accent, a little nearer the light.
    private static let head = Color(hex: "FF6A5C")

    var body: some View {
        let fraction = min(max(progress, 0), 1)

        Capsule()
            .fill(.white.opacity(0.16))
            .overlay {
                // A shape rather than a measured width, so a grid of bars
                // needs no GeometryReader.
                ProgressFill(fraction: fraction)
                    .fill(LinearGradient(
                        colors: [StrobeTheme.accent, StrobeTheme.accent, Self.head],
                        startPoint: UnitPoint(x: 0, y: 0.5),
                        endPoint: UnitPoint(x: max(fraction, 0.01), y: 0.5)
                    ))
            }
            .frame(height: height)
            // Drawn left to right, then mirrored whole, so the fill and its
            // gradient always turn together.
            .environment(\.layoutDirection, .leftToRight)
            .flipsForRightToLeftLayoutDirection(true)
            .accessibilityHidden(true)
    }
}

/// The filled part of a ``ReadingProgressBar``, from the left.
private nonisolated struct ProgressFill: Shape {
    var fraction: Double

    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    func path(in rect: CGRect) -> Path {
        guard fraction > 0 else { return Path() }
        // Never narrower than a dot, so a book just begun shows it.
        let width = min(rect.width, max(rect.height, rect.width * CGFloat(fraction)))
        let filled = CGRect(x: rect.minX, y: rect.minY, width: width, height: rect.height)
        return Path(roundedRect: filled, cornerRadius: rect.height / 2)
    }
}

/// The library's canvas, lit by the book being read, or else more quietly by
/// the newest one. An empty library has Strobe's own light. A view of its
/// own, so a cover that finishes decoding redraws only the light.
struct LibraryBackdrop: View {
    let documents: [Document]

    var body: some View {
        let light = self.light
        AmbientBackdrop(tone: light.tone, strength: light.strength)
    }

    private var light: (tone: CoverTone?, strength: Double) {
        if let reading = Document.mostRecentlyRead(in: documents) {
            return (CoverImageCache.shared.tone(for: reading), 0.75)
        }
        if let newest = documents.first {
            return (CoverImageCache.shared.tone(for: newest), 0.5)
        }
        return (.ember, 0.9)
    }
}

/// A library with nothing in it yet: a fan of blank books, waiting for their
/// titles, over the ways to add one.
struct EmptyLibraryView: View {
    let importFile: () -> Void
    let newText: () -> Void
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        // Scrolls only where it doesn't fit, as at the largest text sizes.
        ViewThatFits(in: .vertical) {
            content
            ScrollView {
                content
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var content: some View {
        // Beside each other on a landscape iPhone, which is too short to
        // stack them.
        let isShort = verticalSizeClass == .compact
        let layout = isShort
            ? AnyLayout(HStackLayout(spacing: 36))
            : AnyLayout(VStackLayout(spacing: 36))
        return layout {
            CoverFan()
            VStack(spacing: 0) {
                Text("Your Library Is Empty")
                    .displayType(isShort ? 28 : 34, relativeTo: .largeTitle)
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                Text("EPUB, PDF, Word, RTF, HTML, and text files")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.72))
                    .multilineTextAlignment(.center)
                    .padding(.top, 10)
                actions
                    .padding(.top, isShort ? 20 : 28)
            }
            .frame(maxWidth: 420)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 20)
    }

    private var actions: some View {
        // Side by side where the text size leaves room.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { buttons }
            VStack(spacing: 12) { buttons }
        }
        .buttonBorderShape(.capsule)
        .controlSize(.large)
    }

    @ViewBuilder
    private var buttons: some View {
        Button("Import File", action: importFile)
            .buttonStyle(.borderedProminent)
        Button("New Text", action: newText)
            .buttonStyle(.bordered)
            .tint(.primary)
    }
}

/// Blank covers held like a hand of cards, opening as they appear.
private struct CoverFan: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isOpen = false

    /// A book in the fan. Its ID picks its cloth and pattern, as a
    /// document's does.
    private struct Book: Identifiable {
        let id: UUID
        let degrees: Double
    }

    private static let coverWidth: CGFloat = 88

    /// In drawing order: the middle book last, on top.
    private static let books: [Book] = [
        // Forest with ripples, and olive with arches.
        book("8F8173D9-2F8D-5636-A693-24D9F79BA651", degrees: -26),
        book("292C8E99-2378-55AA-83D8-350E0AC3F1CC", degrees: 26),
        // Ink blue with a ridgeline, and plum with a halftone.
        book("52524D6E-10DC-5261-AA36-8B2EFCBAA5F0", degrees: -13),
        book("98123FDE-012F-5FF3-8B50-881449DAC91A", degrees: 13),
        // Wine with a sunburst.
        book("62D770E4-1E11-5556-8A43-D5FEC06B97FA", degrees: 0),
    ]

    private static func book(_ id: String, degrees: Double) -> Book {
        Book(id: UUID(uuidString: id) ?? UUID(), degrees: degrees)
    }

    var body: some View {
        ZStack(alignment: .top) {
            ForEach(Self.books) { book in
                DocumentCover(id: book.id, title: "", kind: .epub, showsText: false)
                    .frame(width: Self.coverWidth, height: Self.coverWidth * 1.5)
                    .coverShadow(tone: CoverTone.tone(for: book.id), radius: 10)
                    // Turned about a point well below, as from a hand.
                    .rotationEffect(
                        .degrees(isOpen ? book.degrees : 0),
                        anchor: UnitPoint(x: 0.5, y: 1.9)
                    )
            }
        }
        // Rotation doesn't count in layout: room for the outer corners.
        .frame(width: 300, height: 168, alignment: .top)
        .accessibilityHidden(true)
        .onAppear {
            withAnimation(reduceMotion ? nil : .spring(response: 0.7, dampingFraction: 0.72)) {
                isOpen = true
            }
        }
    }
}

extension View {
    /// Marks a tile as what its book page grows out of. iOS 18 and later;
    /// macOS has no zoom transition.
    @ViewBuilder
    func zoomTransitionSource(id: UUID, in namespace: Namespace.ID) -> some View {
        #if os(iOS)
        if #available(iOS 18.0, *) {
            matchedTransitionSource(id: id, in: namespace) { source in
                source.clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
        } else {
            self
        }
        #else
        self
        #endif
    }

    /// Grows a book page out of its cover in the grid. Never for the reader:
    /// the drag that closes a zoomed view would fight the drag that sets the
    /// speed.
    func zoomsFromCover(id: UUID, in namespace: Namespace.ID) -> some View {
        modifier(ZoomFromCover(id: id, namespace: namespace))
    }
}

private struct ZoomFromCover: ViewModifier {
    let id: UUID
    let namespace: Namespace.ID
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 18.0, *), !reduceMotion {
            content.navigationTransition(.zoom(sourceID: id, in: namespace))
        } else {
            content
        }
        #else
        content
        #endif
    }
}

extension View {
    /// Shows a `Menu` as its bare label in the label's own colors: no
    /// accent tint and no pull-down arrow.
    func iconMenuStyle() -> some View {
        self
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
    }
}
