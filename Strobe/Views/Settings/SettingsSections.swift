import SwiftUI

// MARK: - Rows

/// A settings row: a title and the current value above a stepped slider,
/// with a haptic tick when the slider is let go.
struct SettingsSliderRow<Title: View>: View {
    let value: String
    let accessibilityLabel: String
    let accessibilityValue: String
    @Binding var sliderValue: Double
    let range: ClosedRange<Double>
    let step: Double
    let title: Title

    init(
        value: String,
        accessibilityLabel: String,
        accessibilityValue: String? = nil,
        sliderValue: Binding<Double>,
        in range: ClosedRange<Double>,
        step: Double,
        @ViewBuilder title: () -> Title
    ) {
        self.value = value
        self.accessibilityLabel = accessibilityLabel
        self.accessibilityValue = accessibilityValue ?? value
        self._sliderValue = sliderValue
        self.range = range
        self.step = step
        self.title = title()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                title
                Spacer(minLength: 12)
                Text(value)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .accessibilityHidden(true)

            Slider(value: $sliderValue, in: range, step: step) { editing in
                if !editing {
                    HapticManager.shared.selectionTick()
                }
            }
            // Neutral, as the reader's speed slider is: the accent marks
            // reading.
            .tint(.white)
            .accessibilityLabel(accessibilityLabel)
            .accessibilityValue(accessibilityValue)
        }
        .padding(.vertical, 2)
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
    }
}

extension SettingsSliderRow where Title == Text {
    init(
        _ title: String,
        value: String,
        accessibilityValue: String? = nil,
        sliderValue: Binding<Double>,
        in range: ClosedRange<Double>,
        step: Double
    ) {
        self.init(
            value: value,
            accessibilityLabel: title,
            accessibilityValue: accessibilityValue,
            sliderValue: sliderValue,
            in: range,
            step: step
        ) {
            Text(title)
        }
    }
}

/// A settings row: a title, the current value, and − and + buttons that
/// move it a step at a time (``GuideLine/stepped(_:by:up:in:)``), each
/// going dim at its end of the range.
struct SettingsStepperRow: View {
    let title: String
    let value: String
    let accessibilityValue: String
    @Binding var steppedValue: Double
    let range: ClosedRange<Double>
    let step: Double

    init(
        _ title: String,
        value: String,
        accessibilityValue: String? = nil,
        steppedValue: Binding<Double>,
        in range: ClosedRange<Double>,
        step: Double
    ) {
        self.title = title
        self.value = value
        self.accessibilityValue = accessibilityValue ?? value
        self._steppedValue = steppedValue
        self.range = range
        self.step = step
    }

    var body: some View {
        Stepper(
            label: {
                HStack(alignment: .firstTextBaseline) {
                    Text(title)
                    Spacer(minLength: 12)
                    Text(value)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            },
            onIncrement: move(up: true),
            onDecrement: move(up: false)
        )
        .accessibilityLabel(title)
        .accessibilityValue(accessibilityValue)
    }

    /// What − or + does, or nil at that end of the range.
    private func move(up: Bool) -> (() -> Void)? {
        guard let next = GuideLine.stepped(steppedValue, by: step, up: up, in: range) else { return nil }
        return {
            steppedValue = next
            HapticManager.shared.selectionTick()
        }
    }
}

/// An `Int` setting as the `Double` a `Slider` edits.
private func sliderBinding(_ value: Binding<Int>) -> Binding<Double> {
    Binding(
        get: { Double(value.wrappedValue) },
        set: { value.wrappedValue = Int($0.rounded()) }
    )
}

// MARK: - Reading

/// The preview at the head of a page of appearance settings, filling its row
/// on iOS.
struct ReaderPreviewSection: View {
    var body: some View {
        Section {
            ReaderPreview()
                #if os(iOS)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                #endif
        }
    }
}

/// The word "Strobe" on a stage of its own as the reader draws it, in the
/// current font, size, color, and background, so appearance changes show as
/// they're made. It pops in once when Pop Words In turns on, at the default
/// speed's pace.
struct ReaderPreview: View {
    @AppStorage(ReaderSettings.Keys.defaultWPM) private var defaultWPM: Int = ReaderSettings.Defaults.defaultWPM
    @AppStorage(ReaderSettings.Keys.fontSize) private var fontSize: Int = ReaderSettings.Defaults.fontSize
    @AppStorage(ReaderSettings.Keys.contextWordsEnabled) private var contextWordsEnabled: Bool = ReaderSettings.Defaults.contextWordsEnabled
    @AppStorage(ContextWords.Sides.storageKey) private var contextWordsSides = ContextWords.Sides.defaultValue.rawValue
    @AppStorage(ReaderSettings.Keys.wordPopEnabled) private var wordPopEnabled: Bool = ReaderSettings.Defaults.wordPopEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    /// Counts the times Pop Words In turned on, so each one pops the word.
    @State private var popCount = 0

    /// Room for the largest text size, so the controls below hold still
    /// while its slider moves; less on a landscape iPhone.
    private var stageHeight: CGFloat {
        verticalSizeClass == .compact ? 172 : 216
    }

    private static let shape: RoundedRectangle = {
        #if os(iOS)
        RoundedRectangle(cornerRadius: 28, style: .continuous)
        #else
        // Set inside the system's row, whose corners are tighter.
        RoundedRectangle(cornerRadius: 12, style: .continuous)
        #endif
    }()

    var body: some View {
        WordView(
            word: "Strobe",
            fontSize: CGFloat(fontSize),
            context: contextWordsEnabled
                ? ContextWordsPreview.neighbors.showing(ContextWords.Sides.resolve(contextWordsSides))
                : nil,
            pop: WordPop.Cue(
                trigger: popCount,
                style: wordPopEnabled ? WordPop.style(reduceMotion: reduceMotion) : .still,
                duration: WordPop.duration(wordsPerMinute: defaultWPM)
            )
        )
        .onChange(of: wordPopEnabled) { _, isOn in
            if isOn { popCount += 1 }
        }
        .frame(maxWidth: .infinity)
        .frame(height: stageHeight)
        .background { ReaderBackdrop() }
        .clipShape(Self.shape)
        .overlay {
            // An edge that catches the light from above, as a card's does.
            Self.shape.strokeBorder(
                LinearGradient(
                    colors: [.white.opacity(0.2), .white.opacity(0.06)],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 1
            )
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview")
        .accessibilityValue("Strobe, \(fontSize) points")
    }
}

/// The word "Strobe" with the previous and next words beside it, as they
/// show while words play, so the context words' settings show as they're
/// made.
struct ContextWordsPreview: View {
    @AppStorage(ReaderSettings.Keys.fontSize) private var fontSize: Int = ReaderSettings.Defaults.fontSize
    @AppStorage(ContextWords.Sides.storageKey) private var contextWordsSides = ContextWords.Sides.defaultValue.rawValue
    @AppStorage(ReaderSettings.Keys.contextWordsOpacity) private var contextWordsOpacity: Double = ReaderSettings.Defaults.contextWordsOpacity

    /// The words either side of "Strobe" in every preview.
    static let neighbors = ContextWords.Neighbors(previous: "read", next: "faster")

    var body: some View {
        let context = Self.neighbors.showing(ContextWords.Sides.resolve(contextWordsSides))
        WordView(
            word: "Strobe",
            fontSize: CGFloat(fontSize),
            context: context,
            contextIsPlaying: true,
            contextOpacityLevel: contextWordsOpacity
        )
        .frame(maxWidth: .infinity)
        .background { ReaderBackdrop() }
        .clipShape(.rect(cornerRadius: 10, style: .continuous))
        .padding(.vertical, 4)
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview")
        .accessibilityValue([context.previous, "Strobe", context.next].compactMap(\.self).joined(separator: " "))
    }
}

/// The word "Strobe" with the guide line through its anchor letter, so the
/// guide line's settings show as they're made.
struct GuideLinePreview: View {
    @AppStorage(ReaderSettings.Keys.fontSize) private var fontSize: Int = ReaderSettings.Defaults.fontSize

    var body: some View {
        WordView(word: "Strobe", fontSize: CGFloat(fontSize))
            .frame(maxWidth: .infinity)
            .background { ReaderBackdrop() }
            .clipShape(.rect(cornerRadius: 10, style: .continuous))
            .padding(.vertical, 4)
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            .accessibilityHidden(true)
    }
}

/// Speed, size, font, colors, background, and how words come in.
struct ReadingAppearanceSection: View {
    @AppStorage(ReaderSettings.Keys.defaultWPM) private var defaultWPM: Int = ReaderSettings.Defaults.defaultWPM
    @AppStorage(ReaderSettings.Keys.fontSize) private var fontSize: Int = ReaderSettings.Defaults.fontSize
    @AppStorage(ReaderSettings.Keys.trueBlackBackgroundEnabled) private var trueBlackBackgroundEnabled: Bool = ReaderSettings.Defaults.trueBlackBackgroundEnabled
    @AppStorage(ReaderSettings.Keys.wordPopEnabled) private var wordPopEnabled: Bool = ReaderSettings.Defaults.wordPopEnabled
    @AppStorage(ReaderFont.storageKey) private var readerFontSelection = ReaderFont.defaultValue.rawValue
    @AppStorage(ReaderTextTone.storageKey) private var readerTextToneSelection = ReaderTextTone.defaultValue.rawValue
    @AppStorage(ReaderHighlightColor.storageKey) private var readerHighlightColorSelection = ReaderHighlightColor.defaultValue.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Section {
            SettingsSliderRow(
                "Default Speed",
                value: "\(defaultWPM) wpm",
                accessibilityValue: "\(defaultWPM) words per minute",
                sliderValue: sliderBinding($defaultWPM),
                in: ReaderSettings.wpmRange,
                step: ReaderSettings.wpmStep
            )

            SettingsSliderRow(
                "Text Size",
                value: "\(fontSize) pt",
                accessibilityValue: "\(fontSize) points",
                sliderValue: sliderBinding($fontSize),
                in: 24...72,
                step: 2
            )

            #if os(iOS)
            NavigationLink {
                FontPage()
            } label: {
                let font = ReaderFont.resolve(readerFontSelection)
                LabeledContent("Font") {
                    Text(font.displayName)
                        .font(font.regularFont(size: 17))
                }
            }
            #else
            Picker("Font", selection: $readerFontSelection) {
                ForEach(ReaderFont.allCases) { font in
                    Text(font.displayName)
                        .font(font.regularFont(size: 17))
                        .tag(font.rawValue)
                }
            }
            .tint(.primary)
            #endif

            ToneRow(
                selection: $readerTextToneSelection,
                font: ReaderFont.resolve(readerFontSelection),
                highlight: ReaderHighlightColor.resolve(readerHighlightColorSelection)
            )

            HighlightColorRow(
                selection: $readerHighlightColorSelection,
                tone: ReaderTextTone.resolve(readerTextToneSelection)
            )

            Toggle("True Black Background", isOn: $trueBlackBackgroundEnabled)

            // Reduce Motion holds it off without changing the stored choice,
            // which comes back when Reduce Motion is turned off.
            Toggle(isOn: Binding(
                get: { wordPopEnabled && !reduceMotion },
                set: { wordPopEnabled = $0 }
            )) {
                Text("Pop Words In")
                if reduceMotion {
                    Text("Off because Reduce Motion is turned on in Accessibility settings")
                }
            }
            .disabled(reduceMotion)
        } header: {
            Text("Reading")
        }
    }
}

#if os(iOS)
/// The reader's fonts, each name set in its own face under the preview, which
/// shows the chosen one.
private struct FontPage: View {
    @AppStorage(ReaderFont.storageKey) private var readerFontSelection = ReaderFont.defaultValue.rawValue

    var body: some View {
        Form {
            ReaderPreviewSection()
            Section {
                ForEach(ReaderFont.allCases) { font in
                    SettingsChoiceRow(isSelected: ReaderFont.resolve(readerFontSelection) == font) {
                        guard readerFontSelection != font.rawValue else { return }
                        readerFontSelection = font.rawValue
                        HapticManager.shared.selectionTick()
                    } content: {
                        Text(font.displayName)
                            .font(font.regularFont(size: 24, relativeTo: .title2))
                            .padding(.vertical, 6)
                    }
                }
            }
            .settingsRows()
        }
        .settingsForm()
        .navigationTitle("Font")
        .navigationBarTitleDisplayMode(.inline)
    }
}
#endif

/// The text color choices, each drawn the way the reader draws a word: the
/// name in the tone's color on the reader background, with the anchor
/// letter in the chosen highlight color.
private struct ToneRow: View {
    @Binding var selection: String
    let font: ReaderFont
    let highlight: ReaderHighlightColor
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// All four side by side, or two by two where the names are set too
    /// large for that.
    private var columns: [GridItem] {
        Array(
            repeating: GridItem(.flexible(), spacing: 8),
            count: dynamicTypeSize.isAccessibilitySize ? 2 : 4
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Text Color")
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(ReaderTextTone.allCases) { tone in
                    ToneSwatch(
                        sample: ToneSwatch.makeSample(tone.displayName, font: font, tone: tone, highlight: highlight),
                        name: tone.displayName,
                        isSelected: selection == tone.rawValue
                    ) {
                        guard selection != tone.rawValue else { return }
                        selection = tone.rawValue
                        HapticManager.shared.selectionTick()
                    }
                }
            }
        }
        .padding(.vertical, 6)
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
    }
}

/// The highlight color choices, as dabs of paint in the shade each takes on
/// the current text color, under the name of the chosen one.
private struct HighlightColorRow: View {
    @Binding var selection: String
    let tone: ReaderTextTone

    private static let foldedColumns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 4)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Highlight Color")
                Spacer(minLength: 12)
                Text(ReaderHighlightColor.resolve(selection).displayName)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)

            // One line, or two where the row is too narrow for it.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) {
                    swatches
                }
                LazyVGrid(columns: Self.foldedColumns, spacing: 4) {
                    swatches
                }
            }
        }
        .padding(.vertical, 6)
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
    }

    private var swatches: some View {
        ForEach(ReaderHighlightColor.allCases) { highlight in
            HighlightSwatch(
                color: tone.anchorColor(for: highlight),
                name: highlight.displayName,
                isSelected: selection == highlight.rawValue
            ) {
                guard selection != highlight.rawValue else { return }
                selection = highlight.rawValue
                HapticManager.shared.selectionTick()
            }
        }
    }
}

/// A highlight color choice: a dab of the color, ringed in white while
/// selected.
private struct HighlightSwatch: View {
    let color: Color
    let name: String
    let isSelected: Bool
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(color)
                .frame(width: 32, height: 32)
                .frame(width: 42, height: 42)
                .overlay {
                    Circle()
                        .strokeBorder(.white, lineWidth: 2)
                        .scaleEffect(isSelected || reduceMotion ? 1 : 0.76)
                        .opacity(isSelected ? 1 : 0)
                }
                .animation(
                    reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.7),
                    value: isSelected
                )
                .frame(maxWidth: .infinity, minHeight: 48)
                .contentShape(.rect)
        }
        // Each swatch keeps its own tap target inside the form row.
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

/// A text color choice: a sample word on the reader background, outlined in
/// white while selected.
private struct ToneSwatch: View {
    let sample: AttributedString
    let name: String
    let isSelected: Bool
    let action: () -> Void

    private static let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

    var body: some View {
        Button(action: action) {
            Text(sample)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: 72)
                .background { ReaderBackdrop() }
                .clipShape(Self.shape)
                .overlay {
                    Self.shape
                        .strokeBorder(
                            Color.white.opacity(isSelected ? 1 : 0.14),
                            lineWidth: isSelected ? 2 : 0.5
                        )
                }
                .contentShape(Self.shape)
        }
        // Each swatch keeps its own tap target inside the form row.
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    /// `text` the way the reader draws a word: in the tone's color, with the
    /// anchor letter bold in the highlight color.
    static func makeSample(
        _ text: String,
        font: ReaderFont,
        tone: ReaderTextTone,
        highlight: ReaderHighlightColor
    ) -> AttributedString {
        var sample = AttributedString(text)
        sample.font = font.regularFont(size: 20)
        sample.foregroundColor = tone.textColor

        let anchorOffset = WordView.orpLetterPosition(letterCount: text.count)
        let anchorStart = sample.index(sample.startIndex, offsetByCharacters: anchorOffset)
        let anchorEnd = sample.index(anchorStart, offsetByCharacters: 1)
        sample[anchorStart..<anchorEnd].foregroundColor = tone.anchorColor(for: highlight)
        sample[anchorStart..<anchorEnd].font = font.boldFont(size: 20)
        return sample
    }
}

// MARK: - Controls

/// How playback is started and how speed changes mid-read.
struct ReadingControlsSection: View {
    @AppStorage(ReaderSettings.Keys.holdToReadEnabled) private var holdToReadEnabled: Bool = ReaderSettings.Defaults.holdToReadEnabled
    @AppStorage(ReaderSettings.Keys.holdSpeedAdjustEnabled) private var holdSpeedAdjustEnabled: Bool = ReaderSettings.Defaults.holdSpeedAdjustEnabled
    @AppStorage(ReaderSettings.Keys.keepScreenAwakeEnabled) private var keepScreenAwakeEnabled: Bool = ReaderSettings.Defaults.keepScreenAwakeEnabled

    var body: some View {
        Section {
            #if os(iOS)
            Toggle("Hold to Read", isOn: $holdToReadEnabled.animation())
            if holdToReadEnabled {
                Toggle("Drag to Change Speed", isOn: $holdSpeedAdjustEnabled)
            }
            #else
            Toggle("Drag to Change Speed", isOn: $holdSpeedAdjustEnabled)
            #endif
            Toggle("Keep Screen Awake", isOn: $keepScreenAwakeEnabled)
        } header: {
            Text("Controls")
        }
    }
}

// MARK: - While reading

/// Optional text shown around the word.
struct WhileReadingSections: View {
    @AppStorage(ReaderSettings.Keys.readingHeaderTitleEnabled) private var readingHeaderTitleEnabled: Bool = ReaderSettings.Defaults.readingHeaderTitleEnabled
    @AppStorage(ReaderSettings.Keys.readingHeaderChapterEnabled) private var readingHeaderChapterEnabled: Bool = ReaderSettings.Defaults.readingHeaderChapterEnabled
    @AppStorage(ReaderSettings.Keys.contextWordsEnabled) private var contextWordsEnabled: Bool = ReaderSettings.Defaults.contextWordsEnabled
    @AppStorage(ContextWords.Sides.storageKey) private var contextWordsSides = ContextWords.Sides.defaultValue.rawValue
    @AppStorage(ReaderSettings.Keys.contextWordsOpacity) private var contextWordsOpacity: Double = ReaderSettings.Defaults.contextWordsOpacity
    @AppStorage(ReaderSettings.Keys.enclosingMarksEnabled) private var enclosingMarksEnabled: Bool = ReaderSettings.Defaults.enclosingMarksEnabled
    @AppStorage(ReaderSettings.Keys.enclosingMarksSize) private var enclosingMarksSize: Double = ReaderSettings.Defaults.enclosingMarksSize
    @AppStorage(ReaderSettings.Keys.enclosingMarksOpacity) private var enclosingMarksOpacity: Double = ReaderSettings.Defaults.enclosingMarksOpacity
    @AppStorage(ReaderTextTone.storageKey) private var readerTextToneSelection = ReaderTextTone.defaultValue.rawValue
    @AppStorage(GuideLine.Style.storageKey) private var guideLineStyle = GuideLine.Style.defaultValue.rawValue
    @AppStorage(ReaderSettings.Keys.guideLineOpacity) private var guideLineOpacity: Double = ReaderSettings.Defaults.guideLineOpacity
    @AppStorage(ReaderSettings.Keys.guideLineWidth) private var guideLineWidth: Double = ReaderSettings.Defaults.guideLineWidth

    private var guideLineOpacityPercent: Int {
        Int((guideLineOpacity * 100).rounded())
    }

    private var enclosingMarksSizePercent: Int {
        Int((enclosingMarksSize * 100).rounded())
    }

    /// The marks' opacity in the current tone. The setting's default lands
    /// on each tone's own faded opacity, so the same level reads differently
    /// from tone to tone.
    private var enclosingMarksOpacityPercent: Int {
        let opacity = ReaderTextTone.resolve(readerTextToneSelection).opacity(level: enclosingMarksOpacity)
        return Int((opacity * 100).rounded())
    }

    /// The context words' opacity while words play, in the current tone, as
    /// for the marks.
    private var contextWordsOpacityPercent: Int {
        let opacity = ReaderTextTone.resolve(readerTextToneSelection).opacity(level: contextWordsOpacity)
        return Int((opacity * 100).rounded())
    }

    var body: some View {
        Section {
            Toggle("Document Title", isOn: $readingHeaderTitleEnabled)
            Toggle("Current Chapter", isOn: $readingHeaderChapterEnabled)
        } header: {
            Text("Top of the Screen")
        }

        Section {
            GuideLinePreview()
            Picker("Style", selection: $guideLineStyle) {
                ForEach(GuideLine.Style.allCases) { style in
                    Text(style.displayName)
                        .tag(style.rawValue)
                }
            }
            .pickerStyle(.segmented)
            SettingsStepperRow(
                "Opacity",
                value: guideLineOpacityPercent == 0 ? "Off" : "\(guideLineOpacityPercent)%",
                accessibilityValue: guideLineOpacityPercent == 0 ? "Off" : "\(guideLineOpacityPercent) percent",
                steppedValue: $guideLineOpacity,
                in: GuideLine.opacityRange,
                step: GuideLine.opacityStep
            )
            SettingsStepperRow(
                "Thickness",
                value: String(format: "%g pt", guideLineWidth),
                accessibilityValue: String(format: "%g points", guideLineWidth),
                steppedValue: $guideLineWidth,
                in: GuideLine.widthRange,
                step: GuideLine.widthStep
            )
        } header: {
            Text("Guide Line")
        }

        Section {
            Toggle("Previous and Next Words", isOn: $contextWordsEnabled.animation())
            if contextWordsEnabled {
                ContextWordsPreview()
                Picker("Show", selection: $contextWordsSides) {
                    ForEach(ContextWords.Sides.allCases) { sides in
                        Text(sides.displayName)
                            .tag(sides.rawValue)
                    }
                }
                .pickerStyle(.segmented)
                SettingsSliderRow(
                    value: "\(contextWordsOpacityPercent)%",
                    accessibilityLabel: "Previous and next word opacity while playing",
                    accessibilityValue: "\(contextWordsOpacityPercent) percent",
                    sliderValue: $contextWordsOpacity,
                    in: 0...1,
                    step: 0.05
                ) {
                    Text("Opacity While Playing")
                }
            }
            Toggle("Open Quotes and Parentheses", isOn: $enclosingMarksEnabled.animation())
            if enclosingMarksEnabled {
                EnclosingMarksPreview()
                SettingsSliderRow(
                    value: "\(enclosingMarksSizePercent)%",
                    accessibilityLabel: "Quote and parenthesis size",
                    accessibilityValue: "\(enclosingMarksSizePercent) percent",
                    sliderValue: $enclosingMarksSize,
                    in: EnclosingMarksLayout.sizeRange,
                    step: 0.1
                ) {
                    Text("Size")
                }
                SettingsSliderRow(
                    value: "\(enclosingMarksOpacityPercent)%",
                    accessibilityLabel: "Quote and parenthesis opacity",
                    accessibilityValue: "\(enclosingMarksOpacityPercent) percent",
                    sliderValue: $enclosingMarksOpacity,
                    in: 0...1,
                    step: 0.05
                ) {
                    Text("Opacity")
                }
            }
        } header: {
            Text("Around the Word")
        }
    }
}

// MARK: - Importing

struct ImportSettingsSection: View {
    @AppStorage(TextCleaningLevel.storageKey) private var textCleaningLevel = TextCleaningLevel.defaultValue.rawValue

    private var textCleaningEnabled: Binding<Bool> {
        Binding(
            get: { textCleaningLevel == TextCleaningLevel.standard.rawValue },
            set: { textCleaningLevel = $0 ? TextCleaningLevel.standard.rawValue : TextCleaningLevel.none.rawValue }
        )
    }

    var body: some View {
        Section {
            Toggle("Clean Up Text", isOn: textCleaningEnabled)
        } header: {
            Text("Importing")
        }
    }
}

// MARK: - About

struct AboutSection: View {
    @Binding var showWelcome: Bool
    @Binding var showWhatsNew: Bool
    #if os(macOS)
    @State private var showAcknowledgements = false
    #endif

    var body: some View {
        Section {
            Button("Show Welcome Screen") {
                showWelcome = true
            }
            .tint(.primary)
            if WhatsNew.runningRelease != nil {
                Button("What's New") {
                    showWhatsNew = true
                }
                .tint(.primary)
            }
            ExternalLinkRow(title: "Rate Strobe", url: Self.writeReviewURL)
            ExternalLinkRow(title: "Source Code", url: URL(string: "https://github.com/abdeen-labs/rapid-serial-visual-presentation")!)
            #if os(macOS)
            Button("Acknowledgements") {
                showAcknowledgements = true
            }
            .tint(.primary)
            .sheet(isPresented: $showAcknowledgements) {
                AcknowledgementsSheet()
            }
            #else
            NavigationLink("Acknowledgements") {
                AcknowledgementsView()
            }
            #endif
        } footer: {
            Text(appVersionLabel)
        }
    }

    /// Opens the App Store's review form for Strobe.
    private static let writeReviewURL: URL = {
        #if os(macOS)
        URL(string: "macappstore://apps.apple.com/app/id6759187873?action=write-review")!
        #else
        URL(string: "https://apps.apple.com/app/id6759187873?action=write-review")!
        #endif
    }()

    private var appVersionLabel: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "x.x"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "x"
        return "Strobe \(version) (\(build))"
    }
}

/// A settings row that opens a web page, marked with an arrow.
struct ExternalLinkRow: View {
    let title: String
    let url: URL

    var body: some View {
        Link(destination: url) {
            HStack {
                // The colors themselves: on macOS the `.primary` style inside a
                // link is the link's own blue.
                Text(title)
                    .foregroundStyle(Color.primary)
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.secondary)
            }
        }
        .tint(.primary)
    }
}
