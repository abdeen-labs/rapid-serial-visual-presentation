import SwiftUI
import os
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

// MARK: - Word view

/// Displays a single word with Optimal Recognition Point (ORP) highlighting.
///
/// The ORP anchor letter (approximately at the 1/3 position of the word's letters)
/// is displayed in the chosen highlight color and centered on screen. The rest of the word is offset
/// so the reader's eye stays fixed at the center. Font size scales down
/// automatically for very long words.
///
/// Uses `AttributedString` to render the word as a single text run, which
/// preserves cursive shaping for Arabic and correct glyph order for all scripts.
struct WordView: View, Equatable {
    let word: String
    let fontSize: CGFloat
    /// The words before and after this one, shown faded beside it in reading
    /// order. Nil shows the word alone, and so does a nil neighbour.
    var context: ContextWords.Neighbors? = nil
    /// Whether the document reads right to left, which puts the previous word
    /// on the right.
    var contextIsRightToLeft = false
    /// Whether words are playing, which shows the neighbours at
    /// `contextOpacityLevel` rather than readable (see
    /// ``ContextWords/opacity(isPlaying:level:tone:)``).
    var contextIsPlaying = false
    /// The context words' opacity setting while words play.
    var contextOpacityLevel = ReaderSettings.Defaults.contextWordsOpacity
    /// How the word pops in when it replaces the last one (see
    /// ``WordPop``). Nil never pops.
    var pop: WordPop.Cue? = nil
    @AppStorage(ReaderFont.storageKey) private var readerFontSelection = ReaderFont.defaultValue.rawValue
    @AppStorage(ReaderTextTone.storageKey) private var readerTextToneSelection = ReaderTextTone.defaultValue.rawValue
    @AppStorage(ReaderHighlightColor.storageKey) private var readerHighlightColorSelection = ReaderHighlightColor.defaultValue.rawValue
    @AppStorage(GuideLine.Style.storageKey) private var guideLineStyleSelection = GuideLine.Style.defaultValue.rawValue
    @AppStorage(ReaderSettings.Keys.guideLineOpacity) private var guideLineOpacity: Double = ReaderSettings.Defaults.guideLineOpacity
    @AppStorage(ReaderSettings.Keys.guideLineWidth) private var guideLineWidth: Double = ReaderSettings.Defaults.guideLineWidth

    static func == (lhs: WordView, rhs: WordView) -> Bool {
        lhs.word == rhs.word && lhs.fontSize == rhs.fontSize
            && lhs.context == rhs.context && lhs.contextIsRightToLeft == rhs.contextIsRightToLeft
            && lhs.contextIsPlaying == rhs.contextIsPlaying
            && lhs.contextOpacityLevel == rhs.contextOpacityLevel
            && lhs.pop == rhs.pop
            && lhs.readerFontSelection == rhs.readerFontSelection
            && lhs.readerTextToneSelection == rhs.readerTextToneSelection
            && lhs.readerHighlightColorSelection == rhs.readerHighlightColorSelection
            && lhs.guideLineStyleSelection == rhs.guideLineStyleSelection
            && lhs.guideLineOpacity == rhs.guideLineOpacity
            && lhs.guideLineWidth == rhs.guideLineWidth
    }

    private var readerFont: ReaderFont {
        ReaderFont.resolve(readerFontSelection)
    }

    private var textTone: ReaderTextTone {
        ReaderTextTone.resolve(readerTextToneSelection)
    }

    private var highlightColor: ReaderHighlightColor {
        ReaderHighlightColor.resolve(readerHighlightColorSelection)
    }

    /// Everything derived from `word` that the body needs, computed once per
    /// evaluation — as separate computed properties, `redIndex` alone was
    /// recomputed four times per word tick (by `before`/`after`/`anchor`/
    /// `attributedWord`) on the playback hot path.
    private struct WordParts {
        let redIndex: Int
        let anchorRange: Range<String.Index>?
        let isArabic: Bool
        let before: String
        let anchor: String
        let after: String
    }

    private func makeParts() -> WordParts {
        let (redIndex, anchorStart) = Self.redIndexAndStart(of: word)
        let anchorRange: Range<String.Index>?
        let before: String
        let anchor: String
        let after: String
        if let start = anchorStart {
            let end = word.index(after: start)
            anchorRange = start..<end
            before = start > word.startIndex ? String(word[..<start]) : ""
            anchor = String(word[start..<end])
            after = end < word.endIndex ? String(word[end...]) : ""
        } else {
            anchorRange = nil
            before = word
            anchor = ""
            after = ""
        }
        return WordParts(
            redIndex: redIndex,
            anchorRange: anchorRange,
            isArabic: Self.isArabic(word),
            before: before,
            anchor: anchor,
            after: after
        )
    }

    /// The character index of the ORP anchor letter (the highlighted letter).
    /// Calculated from the positions of letters and digits, skipping
    /// punctuation and the space inside a number unit (`2000 BCE`), so a
    /// number or unit is anchored like a word of the same length.
    /// For short CJK words (≤3 characters), centers the anchor instead.
    nonisolated static func redIndex(of word: String) -> Int {
        redIndexAndStart(of: word).offset
    }

    /// Single-pass ORP anchor finder with zero heap allocations: remembers only
    /// the first 5 letter/digit positions (since `orpLetterPosition` caps at 4).
    nonisolated private static func redIndexAndStart(of word: String) -> (offset: Int, start: String.Index?) {
        // Fast pure-ASCII path avoids grapheme-cluster breaking when all bytes < 0x80.
        var isAllASCII = true
        for b in word.utf8 where b >= 0x80 {
            isAllASCII = false
            break
        }

        if isAllASCII {
            let utf8 = word.utf8
            var l0Offset = 0, l1Offset = 0, l2Offset = 0, l3Offset = 0, l4Offset = 0
            var l0Idx = utf8.startIndex, l1Idx = utf8.startIndex, l2Idx = utf8.startIndex
            var l3Idx = utf8.startIndex, l4Idx = utf8.startIndex
            var letterCount = 0
            var offset = 0
            var idx = utf8.startIndex
            let end = utf8.endIndex

            while idx < end {
                let b = utf8[idx]
                if (b >= 0x61 && b <= 0x7A) || (b >= 0x41 && b <= 0x5A) || (b >= 0x30 && b <= 0x39) {
                    switch letterCount {
                    case 0: l0Offset = offset; l0Idx = idx
                    case 1: l1Offset = offset; l1Idx = idx
                    case 2: l2Offset = offset; l2Idx = idx
                    case 3: l3Offset = offset; l3Idx = idx
                    case 4: l4Offset = offset; l4Idx = idx
                    default: break
                    }
                    letterCount += 1
                }
                offset += 1
                utf8.formIndex(after: &idx)
            }

            guard letterCount > 0 else {
                let mid = offset / 2
                let midIdx = mid < offset ? utf8.index(utf8.startIndex, offsetBy: mid) : nil
                return (mid, midIdx)
            }

            switch Self.orpLetterPosition(letterCount: letterCount) {
            case 0: return (l0Offset, l0Idx)
            case 1: return (l1Offset, l1Idx)
            case 2: return (l2Offset, l2Idx)
            case 3: return (l3Offset, l3Idx)
            default: return (l4Offset, l4Idx)
            }
        }

        // General Unicode path: zero-allocation single pass over Characters.
        var l0Offset = 0, l1Offset = 0, l2Offset = 0, l3Offset = 0, l4Offset = 0
        var l0Idx = word.startIndex, l1Idx = word.startIndex, l2Idx = word.startIndex
        var l3Idx = word.startIndex, l4Idx = word.startIndex
        var letterCount = 0
        var offset = 0
        var idx = word.startIndex
        let end = word.endIndex

        while idx < end {
            let char = word[idx]
            if char.isLetter || isDigit(char) {
                switch letterCount {
                case 0: l0Offset = offset; l0Idx = idx
                case 1: l1Offset = offset; l1Idx = idx
                case 2: l2Offset = offset; l2Idx = idx
                case 3: l3Offset = offset; l3Idx = idx
                case 4: l4Offset = offset; l4Idx = idx
                default: break
                }
                letterCount += 1
            }
            offset += 1
            word.formIndex(after: &idx)
        }

        guard letterCount > 0 else {
            let mid = offset / 2
            let midIdx = mid < offset ? word.index(word.startIndex, offsetBy: mid) : nil
            return (mid, midIdx)
        }

        // Short CJK words look better with the anchor centered rather than
        // at the 1/3 position used for longer Latin words.
        let pos: Int
        if letterCount <= 3, word.unicodeScalars.contains(where: { CJKUtilities.isHanIdeograph($0) }) {
            pos = letterCount / 2
        } else {
            pos = Self.orpLetterPosition(letterCount: letterCount)
        }

        switch pos {
        case 0: return (l0Offset, l0Idx)
        case 1: return (l1Offset, l1Idx)
        case 2: return (l2Offset, l2Idx)
        case 3: return (l3Offset, l3Idx)
        default: return (l4Offset, l4Idx)
        }
    }

    /// Returns `true` for a decimal digit in any script. Superscripts and
    /// subscripts (the `²` of `m²`, the `₂` of `H₂O`) are not digits here.
    nonisolated private static func isDigit(_ character: Character) -> Bool {
        character.unicodeScalars.first?.properties.generalCategory == .decimalNumber
    }

    /// Letter position (index into the word's letters) of the ORP anchor.
    ///
    /// The classic RSVP mapping: the eye's optimal fixation point sits left of
    /// center, around the 1/3 mark — 2nd letter for short words, drifting one
    /// letter rightward as words get longer (1 → 1st, 2–5 → 2nd, 6–9 → 3rd,
    /// 10–13 → 4th, 14+ → 5th).
    nonisolated static func orpLetterPosition(letterCount: Int) -> Int {
        switch letterCount {
        case ..<2: return 0
        case 2...5: return 1
        case 6...9: return 2
        case 10...13: return 3
        default: return 4
        }
    }

    /// Whether the word contains Arabic script. Arabic is cursive — changing
    /// the font weight on individual characters breaks glyph connections,
    /// so only color is changed for the anchor letter.
    nonisolated private static func isArabic(_ word: String) -> Bool {
        word.unicodeScalars.contains { scalar in
            let v = scalar.value
            return (v >= 0x0600 && v <= 0x06FF)
                || (v >= 0x0750 && v <= 0x077F)
                || (v >= 0x08A0 && v <= 0x08FF)
                || (v >= 0xFB50 && v <= 0xFDFF)
                || (v >= 0xFE70 && v <= 0xFEFF)
        }
    }

    /// Builds an `AttributedString` with the anchor letter in `anchorColor`.
    /// For non-Arabic scripts the anchor is also bolded. For Arabic, only
    /// color is changed to avoid breaking cursive glyph connections.
    private func attributedWord(
        font: ReaderFont,
        fontSize: CGFloat,
        parts: WordParts,
        anchorColor: Color
    ) -> AttributedString {
        var attributed = AttributedString(word)
        // The reader's font size is user-controlled via a slider, so we opt out
        // of Dynamic Type scaling here — otherwise accessibility sizes would
        // compound with the chosen size and overflow the fitted layout.
        attributed.font = font.regularFont(size: fontSize, relativeTo: nil)
        attributed.foregroundColor = textTone.textColor

        guard let range = parts.anchorRange else { return attributed }

        if let attrStart = AttributedString.Index(range.lowerBound, within: attributed),
           let attrEnd = AttributedString.Index(range.upperBound, within: attributed) {
            attributed[attrStart..<attrEnd].foregroundColor = anchorColor
            // Bold breaks Arabic cursive shaping — only apply for non-Arabic.
            if !parts.isArabic {
                attributed[attrStart..<attrEnd].font = font.boldFont(size: fontSize, relativeTo: nil)
            }
        }

        return attributed
    }

    /// Horizontal breathing room kept between the word and the view edges.
    /// Must match the `Text`'s horizontal padding below.
    private static let horizontalTextMargin: CGFloat = 6

    /// Space between the word and each neighbour, as a fraction of the
    /// word's size, so the gap looks the same in every font.
    private static let contextGapRatio: CGFloat = 0.75

    /// Hard floor for the fitted font size. Below this, the clamped offset
    /// falls back to plain centering and `minimumScaleFactor` takes over.
    private static let minimumDisplayFontSize: CGFloat = 12

    /// The guide line's height as a multiple of the font size. The open quote
    /// and parenthesis marks are laid out past its top end.
    nonisolated static let guideLineHeightRatio: CGFloat = 1.6

    var body: some View {
        let parts = makeParts()
        let anchorColor = textTone.anchorColor(for: highlightColor)
        // Read here, not in the geometry reader's closure: a setting only
        // read in there doesn't redraw the word when it changes, and a
        // paused reader kept the old font or guide line until the next
        // word, as did the preview in Settings.
        let font = readerFont
        let guideLineStyle = GuideLine.Style.resolve(guideLineStyleSelection)
        let guideLineOpacity = self.guideLineOpacity
        let guideLineWidth = CGFloat(self.guideLineWidth)
        GeometryReader { geo in
            let metrics = layoutMetrics(for: geo.size.width, parts: parts, font: font)

            ZStack {
                ZStack {
                    // The guide line at the anchor position, as Settings
                    // draws it (see `GuideLine`).
                    GuideLineView(
                        style: guideLineStyle,
                        color: anchorColor,
                        opacity: guideLineOpacity,
                        width: guideLineWidth,
                        fontSize: metrics.fontSize
                    )

                    let gap = metrics.fontSize * Self.contextGapRatio

                    Text(attributedWord(font: font, fontSize: metrics.fontSize, parts: parts, anchorColor: anchorColor))
                        // Before the overlays, so the neighbours hold still
                        // while the word pops.
                        .modifier(WordPopEffect(cue: pop, anchor: metrics.popAnchor))
                        // Overlays, so the neighbours never change the word's
                        // own layout. The guides must sit on unconditional
                        // views: an alignment guide inside an `if` is dropped.
                        .overlay(alignment: .leadingFirstTextBaseline) {
                            contextWord(contextIsRightToLeft ? context?.next : context?.previous,
                                        font: font, fontSize: metrics.fontSize)
                                .alignmentGuide(.leading) { $0.width + gap }
                        }
                        .overlay(alignment: .trailingFirstTextBaseline) {
                            contextWord(contextIsRightToLeft ? context?.previous : context?.next,
                                        font: font, fontSize: metrics.fontSize)
                                .alignmentGuide(.trailing) { _ in -gap }
                        }
                        .offset(x: metrics.anchorOffset)
                        .lineLimit(1)
                        .minimumScaleFactor(0.58)
                        .padding(.horizontal, Self.horizontalTextMargin)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(height: max(120, fontSize * 2.3))
        .accessibilityElement()
        .accessibilityLabel(word)
    }

    /// A neighbouring word at the word's size, in the reader's regular face
    /// and the tone's text color at the context words' opacity; empty when
    /// there is none. Never proposed a width, so a long neighbour
    /// runs past the screen edge rather than shrinking.
    private func contextWord(_ text: String?, font: ReaderFont, fontSize: CGFloat) -> some View {
        Text(text ?? "")
            .font(font.regularFont(size: fontSize, relativeTo: nil))
            .foregroundStyle(textTone.textColor)
            .opacity(ContextWords.opacity(isPlaying: contextIsPlaying, level: contextOpacityLevel, tone: textTone))
            .fixedSize()
    }

    private struct LayoutMetrics {
        let fontSize: CGFloat
        let anchorOffset: CGFloat
        /// The anchor letter's center within the word, which a pop scales
        /// around.
        var popAnchor: UnitPoint = .center
    }

    /// Computes the fitted font size and the ORP centering offset together.
    ///
    /// The anchor letter sits at screen center, so each half of the word must
    /// fit within half the available width — fitting the *total* width isn't
    /// enough, because the centering offset shifts the wider (usually
    /// trailing) half toward the edge. The offset is then clamped so the
    /// shifted word can never extend past the view bounds.
    private func layoutMetrics(for availableWidth: CGFloat, parts: WordParts, font: ReaderFont) -> LayoutMetrics {
        let textAreaWidth = availableWidth - 2 * Self.horizontalTextMargin
        guard textAreaWidth > 0, !word.isEmpty else {
            return LayoutMetrics(fontSize: fontSize, anchorOffset: 0)
        }

        // Measure once at the base size; glyph widths scale linearly with
        // font size. The anchor is measured bold to match its rendering.
        let (beforeWidth, anchorWidth, afterWidth) = Self.measuredWidths(
            for: word,
            before: parts.before,
            anchor: parts.anchor,
            after: parts.after,
            isArabic: parts.isArabic,
            font: font,
            fontSize: fontSize
        )

        let neededHalfWidth = max(beforeWidth, afterWidth) + anchorWidth / 2
        let availableHalfWidth = textAreaWidth / 2

        var scale: CGFloat = 1
        if neededHalfWidth > availableHalfWidth {
            scale = availableHalfWidth / neededHalfWidth
        }
        let displayFontSize = max(Self.minimumDisplayFontSize, fontSize * scale)
        let appliedScale = displayFontSize / fontSize

        let idealOffset = (afterWidth - beforeWidth) / 2 * appliedScale
        let wordWidth = (beforeWidth + anchorWidth + afterWidth) * appliedScale
        let anchorOffset = Self.clampedAnchorOffset(
            idealOffset: parts.isArabic ? -idealOffset : idealOffset,
            wordWidth: wordWidth,
            availableWidth: textAreaWidth
        )

        // A share of the width, so measuring at the base size serves the
        // fitted word too.
        let popAnchorX = WordPop.anchorX(
            beforeWidth: beforeWidth,
            anchorWidth: anchorWidth,
            afterWidth: afterWidth,
            isRightToLeft: parts.isArabic
        )

        return LayoutMetrics(
            fontSize: displayFontSize,
            anchorOffset: anchorOffset,
            popAnchor: UnitPoint(x: popAnchorX, y: 0.5)
        )
    }

    /// Clamps the ORP centering offset so the shifted word stays inside the
    /// available width. When the word is at least as wide as the space (the
    /// minimum font size was reached), falls back to plain centering.
    nonisolated static func clampedAnchorOffset(
        idealOffset: CGFloat,
        wordWidth: CGFloat,
        availableWidth: CGFloat
    ) -> CGFloat {
        let slack = (availableWidth - wordWidth) / 2
        guard slack > 0 else { return 0 }
        return min(max(idealOffset, -slack), slack)
    }

    /// Thread-safe cache of measured (before, anchor, after) widths keyed by
    /// (word, font, fontSize), so repeated words (~70%+ of prose) resolve in
    /// O(1) without invoking AppKit/UIKit text measurement on every word tick.
    private nonisolated struct WidthCacheKey: Hashable, Sendable {
        let word: String
        let font: ReaderFont
        let sizeTenths: Int
    }

    private nonisolated struct MeasuredWidths: Sendable {
        let before: CGFloat
        let anchor: CGFloat
        let after: CGFloat
    }

    private nonisolated static let widthCache = OSAllocatedUnfairLock<[WidthCacheKey: MeasuredWidths]>(initialState: [:])
    private nonisolated static let maxWidthCacheEntries = 4_096

    /// Measures (or returns cached) widths of a word's before, anchor, and
    /// after segments at the reader's base font and size.
    nonisolated static func measuredWidths(
        for word: String,
        before: String,
        anchor: String,
        after: String,
        isArabic: Bool,
        font: ReaderFont,
        fontSize: CGFloat
    ) -> (before: CGFloat, anchor: CGFloat, after: CGFloat) {
        let key = WidthCacheKey(word: word, font: font, sizeTenths: Int((fontSize * 10).rounded()))
        if let cached = widthCache.withLock({ $0[key] }) {
            return (cached.before, cached.anchor, cached.after)
        }

        let regularAttrs: [NSAttributedString.Key: Any] = [.font: font.platformFont(size: fontSize, bold: false)]
        let beforeWidth = before.isEmpty ? 0 : ceil((before as NSString).size(withAttributes: regularAttrs).width)
        let afterWidth = after.isEmpty ? 0 : ceil((after as NSString).size(withAttributes: regularAttrs).width)
        let anchorAttrs: [NSAttributedString.Key: Any] = isArabic
            ? regularAttrs
            : [.font: font.platformFont(size: fontSize, bold: true)]
        let anchorWidth = anchor.isEmpty ? 0 : ceil((anchor as NSString).size(withAttributes: anchorAttrs).width)

        widthCache.withLock { cache in
            if cache.count >= maxWidthCacheEntries {
                cache.removeAll(keepingCapacity: true)
            }
            cache[key] = MeasuredWidths(before: beforeWidth, anchor: anchorWidth, after: afterWidth)
        }
        return (beforeWidth, anchorWidth, afterWidth)
    }

    /// Convenience used by benchmarks to measure a word end-to-end through the
    /// exact `WordView` parts + cached measurement path.
    nonisolated static func measureWordForLayout(_ word: String, font: ReaderFont, fontSize: CGFloat) -> (before: CGFloat, anchor: CGFloat, after: CGFloat) {
        let key = WidthCacheKey(word: word, font: font, sizeTenths: Int((fontSize * 10).rounded()))
        if let cached = widthCache.withLock({ $0[key] }) {
            return (cached.before, cached.anchor, cached.after)
        }
        let (_, anchorStart) = Self.redIndexAndStart(of: word)
        let before: String
        let anchor: String
        let after: String
        if let start = anchorStart {
            let end = word.index(after: start)
            before = start > word.startIndex ? String(word[..<start]) : ""
            anchor = String(word[start..<end])
            after = end < word.endIndex ? String(word[end...]) : ""
        } else {
            before = word
            anchor = ""
            after = ""
        }
        return measuredWidths(
            for: word,
            before: before,
            anchor: anchor,
            after: after,
            isArabic: Self.isArabic(word),
            font: font,
            fontSize: fontSize
        )
    }
}
