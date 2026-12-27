import SwiftUI

/// A chapter break set as a title page, with its own type scale, independent
/// of RSVP word size. The heading is centered where the word stands, with
/// the label above and the rule below hung from it, so the eye doesn't move
/// when the words come back.
struct ChapterAnnouncementView: View {
    let title: String
    @AppStorage(ReaderTextTone.storageKey) private var readerTextToneSelection = ReaderTextTone.defaultValue.rawValue
    @AppStorage(ReaderHighlightColor.storageKey) private var readerHighlightColorSelection = ReaderHighlightColor.defaultValue.rawValue
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        let parts = titleParts
        let tone = ReaderTextTone.resolve(readerTextToneSelection)
        let highlight = ReaderHighlightColor.resolve(readerHighlightColorSelection)

        Text(parts.heading)
            .displayType(headingSize(for: parts.heading), relativeTo: .largeTitle)
            .foregroundStyle(tone.textColor)
            .lineLimit(4)
            .minimumScaleFactor(0.7)
            .fixedSize(horizontal: false, vertical: true)
            // Full width, so a short heading doesn't squeeze its label.
            .frame(maxWidth: .infinity)
            .overlay(alignment: .top) {
                if let label = parts.label {
                    Text(label)
                        .displayType(18, relativeTo: .title3)
                        .foregroundStyle(tone.textColor.opacity(tone.opacity(level: 0.75)))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .alignmentGuide(.top) { $0[.bottom] + 12 }
                }
            }
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(tone.anchorColor(for: highlight))
                    .frame(width: 56, height: 1.5)
                    .alignmentGuide(.bottom) { $0[.top] - 20 }
            }
            .multilineTextAlignment(.center)
            // Past this size a word no longer fits a phone's line.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .frame(maxWidth: horizontalSizeClass == .regular ? 620 : 460)
            .padding(.horizontal, 24)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityAddTraits(.isHeader)
    }

    /// Smaller for a long title, and for one with a long word, which would
    /// break in the middle on a phone.
    private func headingSize(for heading: String) -> CGFloat {
        let longestWord = heading.split(whereSeparator: \.isWhitespace).map(\.count).max() ?? 0
        let isLong = longestWord > 12 || heading.count > 48
        if horizontalSizeClass == .regular {
            return isLong ? 42 : 52
        }
        return isLong ? 30 : 38
    }

    /// Give explicit labels like "Chapter Twelve:" their own line. Leave
    /// ordinary titles and unrecognized languages intact rather than guessing.
    private var titleParts: (label: String?, heading: String) {
        let normalized = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let labels: Set<String> = ["chapter", "part", "section", "book", "volume", "prologue", "epilogue", "interlude"]
        guard let firstWord = normalized.split(whereSeparator: { $0.isWhitespace || $0 == ":" }).first,
              labels.contains(firstWord.lowercased()),
              let separator = normalized.firstIndex(where: { $0 == ":" || $0 == "—" }) else {
            return (nil, normalized)
        }
        let label = normalized[..<separator].trimmingCharacters(in: .whitespacesAndNewlines)
        let heading = normalized[normalized.index(after: separator)...].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !heading.isEmpty else { return (nil, normalized) }
        return (label, heading)
    }
}
