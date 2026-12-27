import SwiftUI
import SwiftData
import Charts

/// How much and how fast the user reads over the last week, month, year, or
/// all time (``ReadingStatistics``): the time read, large, with the totals
/// and averages under it, time read per day or month, and speed with the
/// words alone and with the voice.
///
/// It counts every session in the library's store, including one a reader
/// in another window is still adding to, so the sheet keeps up as it goes.
struct StatisticsView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query private var sessions: [ReadingSession]
    @State private var period: ReadingStatistics.Period = .week

    var body: some View {
        // Added up here and handed down, so selecting a bar, which only the
        // charts' own views track, never goes through the sessions again.
        let stats = ReadingStatistics(sessions: sessions.map(\.snapshot), period: period)

        #if os(iOS)
        NavigationStack {
            content(stats: stats)
                .navigationTitle("Statistics")
                .navigationBarTitleDisplayMode(.inline)
        }
        #else
        // A macOS sheet shows no navigation title.
        VStack(spacing: 0) {
            Text("Statistics")
                .font(.headline)
                .padding(.top, 18)
                .padding(.bottom, 10)
            content(stats: stats)
        }
        .background { AmbientBackdrop(tone: .ember) }
        .frame(minWidth: 520, idealWidth: 600, minHeight: 480, idealHeight: 720)
        #endif
    }

    private func content(stats: ReadingStatistics) -> some View {
        Group {
            if sessions.isEmpty {
                EmptyReading(title: "No Reading Yet")
                    .padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                page(stats: stats)
            }
        }
        #if os(iOS)
        .background { AmbientBackdrop(tone: .ember) }
        #endif
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                DoneButton()
            }
        }
    }

    private func page(stats: ReadingStatistics) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                periodPicker
                reading(stats: stats)
                    .animation(reduceMotion ? nil : .smooth(duration: 0.45), value: period)
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 32)
            .constrainedAndCentered(maxWidth: 680)
        }
        .scrollBounceBehavior(.basedOnSize)
        .softTopEdge()
    }

    @ViewBuilder
    private func reading(stats: ReadingStatistics) -> some View {
        if stats.isEmpty {
            EmptyReading(title: "No reading \(stats.period.phrase)")
                .frame(maxWidth: .infinity, minHeight: 340)
                .transition(.opacity)
        } else {
            let timeline = ChartTimeline(stats)

            VStack(alignment: .leading, spacing: 28) {
                TimeReadHero(stats: stats)
                SummaryFigures(stats: stats)
                VStack(spacing: 16) {
                    TimeReadCard(timeline: timeline, average: stats.averageBucketSeconds)
                    SpeedCard(stats: stats, timeline: timeline, modes: ReadingMode.shown(in: stats))
                }
            }
            .transition(.opacity)
        }
    }

    /// The one filter, above everything it scopes.
    private var periodPicker: some View {
        Picker("Period", selection: $period) {
            ForEach(ReadingStatistics.Period.allCases) { period in
                Text(period.title).tag(period)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }
}

// MARK: - Nothing read

/// What stands in for the figures when there are none: a row of unlit bars
/// over the status.
private struct EmptyReading: View {
    let title: String

    /// The bars' heights, as fractions of the tallest.
    private static let bars: [CGFloat] = [0.3, 0.52, 0.4, 0.68, 0.5, 0.82, 1]

    var body: some View {
        VStack(spacing: 28) {
            HStack(alignment: .bottom, spacing: 10) {
                ForEach(Self.bars.indices, id: \.self) { index in
                    Capsule()
                        .fill(LinearGradient(
                            colors: [CoverTone.ember.foil.opacity(0.4), CoverTone.ember.foil.opacity(0.06)],
                            startPoint: .top,
                            endPoint: .bottom
                        ))
                        .frame(width: 14, height: 112 * Self.bars[index])
                }
            }
            .accessibilityHidden(true)

            Text(title)
                .displayType(30, relativeTo: .title)
                .multilineTextAlignment(.center)
        }
    }
}

// MARK: - Figures

/// A time or speed set large in Fraunces, its numerals at `size` and its
/// units small beside them, so "5 hr 12 min" reads as numbers first. Text
/// without a numeral is set at `size` throughout.
private struct FigureText: View {
    let text: String
    /// What the text says, which decides the way its numerals roll.
    let value: Double
    @ScaledMetric private var size: CGFloat
    @ScaledMetric private var unitSize: CGFloat

    init(_ text: String, value: Double, size: CGFloat, unitSize: CGFloat, relativeTo style: Font.TextStyle) {
        self.text = text
        self.value = value
        _size = ScaledMetric(wrappedValue: size, relativeTo: style)
        _unitSize = ScaledMetric(wrappedValue: unitSize, relativeTo: style)
    }

    var body: some View {
        Text(styled)
            .lineLimit(1)
            .minimumScaleFactor(0.4)
            .modifier(RollingNumber(value: value))
    }

    /// One attributed string, so the whole figure keeps one baseline and
    /// shrinks as one. `displayType` sets a whole view at one size.
    private var styled: AttributedString {
        guard text.contains(where: Self.isNumeral) else { return piece(text, isNumeral: true) }
        var result = AttributedString()
        var run = ""
        var runIsNumeral = false
        for character in text {
            let isNumeral = Self.isNumeral(character)
            if isNumeral != runIsNumeral, !run.isEmpty {
                result += piece(run, isNumeral: runIsNumeral)
                run = ""
            }
            runIsNumeral = isNumeral
            run.append(character)
        }
        result += piece(run, isNumeral: runIsNumeral)
        return result
    }

    private func piece(_ string: String, isNumeral: Bool) -> AttributedString {
        let pointSize = isNumeral ? size : unitSize
        var piece = AttributedString(string)
        piece.font = StrobeTheme.displayFont(fixedSize: pointSize)
        piece.foregroundColor = isNumeral ? StrobeTheme.textPrimary : ChartStyle.quietText
        // Large type is set a little tighter, as `displayType` sets it.
        piece[AttributeScopes.SwiftUIAttributes.TrackingAttribute.self] = pointSize >= 22 ? pointSize * -0.01 : 0
        return piece
    }

    /// Digits, and the marks written with them: "1,024". The "<" of "< 1" is
    /// set with the units, since at a figure's size it's a hairline.
    nonisolated private static func isNumeral(_ character: Character) -> Bool {
        character.isNumber || character == "," || character == "."
    }
}

/// Rolls a number's digits when it changes, or swaps them at once under
/// Reduce Motion.
private struct RollingNumber: ViewModifier {
    let value: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .contentTransition(reduceMotion ? .identity : .numericText(value: value))
            .animation(reduceMotion ? nil : .snappy(duration: 0.35), value: value)
    }
}

/// The time read over the period, the largest thing on the sheet.
private struct TimeReadHero: View {
    let stats: ReadingStatistics

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            FigureText(
                StatisticsFormat.time(stats.total.seconds),
                value: stats.total.seconds,
                size: 84,
                unitSize: 30,
                relativeTo: .largeTitle
            )
            Text("read \(stats.period.phrase)")
                .font(.title3)
                .foregroundStyle(ChartStyle.quietText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Time read")
        .accessibilityValue(StatisticsFormat.spokenTime(stats.total.seconds))
    }
}

/// The rest of the period's totals and averages in a row, or in a column at
/// text sizes where three across would cut them short.
private struct SummaryFigures: View {
    let stats: ReadingStatistics
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        let averageSession = stats.averageSessionSeconds ?? 0

        layout {
            StatFigure(
                label: "Words read",
                text: StatisticsFormat.words(stats.total.words),
                spokenValue: StatisticsFormat.spokenWords(stats.total.words),
                value: Double(stats.total.words)
            )
            StatFigure(
                label: "Daily average",
                text: StatisticsFormat.time(stats.dailyAverage.seconds),
                spokenValue: "\(StatisticsFormat.spokenTime(stats.dailyAverage.seconds)) a day",
                value: stats.dailyAverage.seconds
            )
            StatFigure(
                label: "Average session",
                text: StatisticsFormat.time(averageSession),
                spokenValue: StatisticsFormat.spokenTime(averageSession),
                value: averageSession
            )
        }
    }
}

/// One figure over its small label, read as one by VoiceOver.
private struct StatFigure: View {
    let label: String
    let text: String
    let spokenValue: String
    let value: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(text)
                .font(.title3.weight(.semibold))
                .modifier(RollingNumber(value: value))
            Text(label)
                .font(StrobeTheme.metadataFont)
                .foregroundStyle(ChartStyle.quietText)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(spokenValue)
    }
}

// MARK: - Timeline

/// A bucket placed on the charts' time axis.
private struct ChartBucket: Identifiable {
    let bucket: ReadingStatistics.Bucket
    /// The whole day, month, or year, so both charts span the same period
    /// whatever was read in it.
    let interval: DateInterval

    var id: Date { bucket.start }

    /// Where a line's point, an axis label, and the selection rule sit:
    /// over the middle of the bucket's bar.
    var middle: Date { interval.start.addingTimeInterval(interval.duration / 2) }
}

/// What the two charts share: one time axis over the period's buckets,
/// its labels, and the names of its buckets.
private struct ChartTimeline {
    let unit: Calendar.Component
    let buckets: [ChartBucket]

    init(_ stats: ReadingStatistics, calendar: Calendar = .current) {
        unit = stats.unit
        buckets = stats.buckets.map { bucket in
            let next = calendar.date(byAdding: stats.unit, value: 1, to: bucket.start)
            let end = next.map { max($0, bucket.start) } ?? bucket.start
            return ChartBucket(bucket: bucket, interval: DateInterval(start: bucket.start, end: end))
        }
    }

    /// Set on both charts, so the line chart spans the period even where
    /// nothing was read, and its points line up with the bars above.
    var domain: ClosedRange<Date> {
        guard let first = buckets.first, let last = buckets.last else { return Date.now...Date.now }
        return first.interval.start...last.interval.end
    }

    /// The bucket under the pointer, held to the period's ends.
    func bucket(at date: Date) -> ChartBucket? {
        buckets.last { $0.interval.start <= date } ?? buckets.first
    }

    /// The bucket the charts show until one is selected: today's, this
    /// month's, or this year's, or else the latest with any reading.
    var latestRead: ChartBucket? {
        buckets.last { $0.bucket.total.seconds > 0 } ?? buckets.last
    }

    // MARK: Axis

    /// The buckets the x axis names: every one up to a week or a year of
    /// months, and otherwise about five or six, counted back from the latest
    /// so the current day or month is always named.
    private var labeledBuckets: [ChartBucket] {
        let count = buckets.count
        let most = switch unit {
        case .day: count <= 7 ? 7 : 5
        case .month: count <= 12 ? 12 : 6
        default: 6
        }
        let step = max(1, (count + most - 1) / most)
        return buckets.indices.filter { (count - 1 - $0) % step == 0 }.map { buckets[$0] }
    }

    /// Weekday names over a week of days, day numbers over more, month
    /// names over months (initials where `plotWidth` leaves too little room
    /// between them for three letters), and years.
    private func labelFormat(plotWidth: CGFloat) -> Date.FormatStyle {
        switch unit {
        case .day:
            return buckets.count <= 7 ? .dateTime.weekday(.abbreviated) : .dateTime.day()
        case .month:
            let spacing = plotWidth / CGFloat(max(1, labeledBuckets.count))
            // Unmeasured, the width is 0: take the names, as most plots fit them.
            return plotWidth > 0 && spacing < 30 ? .dateTime.month(.narrow) : .dateTime.month(.abbreviated)
        default:
            return .dateTime.year()
        }
    }

    /// Labels under the buckets' middles, with no grid lines or ticks: the
    /// bars and points show where each bucket is. A date axis starts a label
    /// at its date whatever anchor it's given, so each one is drawn half its
    /// width back.
    @AxisContentBuilder
    func xAxis(plotWidth: CGFloat) -> some AxisContent {
        AxisMarks(values: labeledBuckets.map(\.middle)) { value in
            AxisValueLabel(horizontalSpacing: 0) {
                if let date = value.as(Date.self) {
                    Text(date, format: labelFormat(plotWidth: plotWidth))
                        .font(ChartStyle.axisFont)
                        .visualEffect { label, proxy in
                            label.offset(x: -proxy.size.width / 2)
                        }
                }
            }
        }
    }

    // MARK: Names

    /// One bucket: "day", "month", or "year".
    var unitName: String {
        switch unit {
        case .day: "day"
        case .month: "month"
        default: "year"
        }
    }

    /// The bucket as a card names it: "Today", "Mon, Oct 27",
    /// "October 2026", or "2026".
    func title(of bucket: ChartBucket) -> String {
        if let current = currentTitle(of: bucket) { return current }
        let start = bucket.interval.start
        return switch unit {
        case .day: start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        case .month: start.formatted(.dateTime.month(.wide).year())
        default: start.formatted(.dateTime.year())
        }
    }

    /// The bucket as VoiceOver names a card's figures: ``title(of:)`` in
    /// full.
    func spokenCardTitle(of bucket: ChartBucket) -> String {
        currentTitle(of: bucket) ?? spokenTitle(of: bucket)
    }

    /// The name of the bucket still going on, which is always the last.
    private func currentTitle(of bucket: ChartBucket) -> String? {
        guard bucket.id == buckets.last?.id else { return nil }
        return switch unit {
        case .day: "Today"
        case .month: "This month"
        default: "This year"
        }
    }

    /// The bucket as VoiceOver names its mark: "Monday, October 27".
    func spokenTitle(of bucket: ChartBucket) -> String {
        let start = bucket.interval.start
        return switch unit {
        case .day: start.formatted(.dateTime.weekday(.wide).month(.wide).day())
        case .month: start.formatted(.dateTime.month(.wide).year())
        default: start.formatted(.dateTime.year())
        }
    }
}

/// Colors and type the charts and figures share.
private enum ChartStyle {
    /// Labels and units: clear of 4.5:1 even at the top of the light, where
    /// `.secondary` isn't.
    static let quietText = Color.white.opacity(0.72)
    /// The selection rule: a hairline, recessive against the marks.
    static let rule = Color.white.opacity(0.35)
    static let gridLine = Color.white.opacity(0.09)
    /// The average line, over the bars.
    static let averageLine = Color.white.opacity(0.6)
    /// About what a card shows behind its marks, for the ring around a
    /// point. The card itself is translucent.
    static let pointRing = Color(hex: "171717")

    /// A bar: Strobe Red, a shade deeper toward the baseline.
    static let bar = LinearGradient(
        colors: [StrobeTheme.accent, Color(hex: "C4281F")],
        startPoint: .top,
        endPoint: .bottom
    )

    /// macOS's caption styles (10pt) are too small to read off an axis.
    static var axisFont: Font {
        #if os(macOS)
        .subheadline
        #else
        .caption2
        #endif
    }

    static let timeChartHeight: CGFloat = 230
    static let speedChartHeight: CGFloat = 200
}

/// A card's first line: what it charts, and the day, month, or year its
/// figures are for. The figures say both to VoiceOver, so the second part
/// is only seen.
private struct CardHeading: View {
    let title: String
    let caption: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .layoutPriority(1)
            Spacer(minLength: 0)
            Text(caption)
                .font(StrobeTheme.metadataFont)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }
}

private extension View {
    /// The card both charts sit in.
    func chartCard() -> some View {
        padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .strobeCard(cornerRadius: 22)
    }

    /// Ticks as the selection moves from one bucket to the next, but not as
    /// it lets go.
    func ticksOnSelection(of bucket: ChartBucket?) -> some View {
        onChange(of: bucket?.id) { _, id in
            if id != nil { HapticManager.shared.selectionTick() }
        }
    }
}

// MARK: - Time read

/// Time read per bucket as bars, with the average drawn across them. The
/// latest bucket read stands out and its time leads the card, until
/// selecting another puts that one in its place.
private struct TimeReadCard: View {
    let timeline: ChartTimeline
    /// Time read per bucket, on average.
    let average: TimeInterval
    @State private var selectedDate: Date?

    var body: some View {
        let selected = selectedDate.flatMap(timeline.bucket(at:))

        VStack(alignment: .leading, spacing: 10) {
            if let shown = selected ?? timeline.latestRead {
                CardHeading(title: "Time Read", caption: timeline.title(of: shown))
                BucketFigures(
                    title: timeline.spokenCardTitle(of: shown),
                    total: shown.bucket.total
                )
            }
            TimeReadChart(
                timeline: timeline,
                average: average,
                selected: selected,
                selectedDate: $selectedDate
            )
        }
        .chartCard()
        .ticksOnSelection(of: selected)
    }
}

/// One bucket's time, large, with its words beside it, or under it at
/// accessibility text sizes.
private struct BucketFigures: View {
    /// The bucket's name, for VoiceOver.
    let title: String
    let total: ReadingAmount
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        let hasReading = total.seconds > 0

        layout {
            FigureText(
                hasReading ? StatisticsFormat.time(total.seconds) : "No reading",
                value: total.seconds,
                size: 38,
                unitSize: 18,
                relativeTo: .title
            )
            .layoutPriority(1)
            // Hidden rather than removed without reading, so the chart
            // below never moves under the finger selecting in it.
            Text(StatisticsFormat.spokenWords(total.words))
                .font(StrobeTheme.metadataFont)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .opacity(hasReading ? 1 : 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(StatisticsFormat.spokenAmount(total))
    }
}

private struct TimeReadChart: View {
    let timeline: ChartTimeline
    let average: TimeInterval
    let selected: ChartBucket?
    @Binding var selectedDate: Date?
    @State private var plotWidth: CGFloat = 0
    /// How far an axis label has to be from the average's to clear it.
    @ScaledMetric(relativeTo: .caption2) private var labelClearance: CGFloat = 24

    var body: some View {
        let axis = TimeAxis(timeline: timeline, average: showsAverage ? average : nil)

        Chart {
            ForEach(timeline.buckets) { item in
                bar(for: item, on: axis)
            }
            if showsAverage {
                averageLine(on: axis)
            }
            if let selected {
                RuleMark(x: .value("Date", selected.middle))
                    .foregroundStyle(ChartStyle.rule)
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .zIndex(-1)
                    .accessibilityHidden(true)
            }
        }
        .chartXScale(domain: timeline.domain)
        .chartYScale(domain: 0...axis.top)
        .chartXAxis { timeline.xAxis(plotWidth: plotWidth) }
        .chartYAxis { yAxis(axis) }
        .chartXSelection(value: $selectedDate)
        .chartPlotStyle { plot in
            plot.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { plotWidth = $0 }
        }
        .frame(height: ChartStyle.timeChartHeight)
        // The figures above scale all the way; past this the axis would
        // take the plot's room.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    /// One bar is its own average.
    private var showsAverage: Bool { timeline.buckets.count > 1 }

    // MARK: Marks

    @ChartContentBuilder
    private func bar(for item: ChartBucket, on axis: TimeAxis) -> some ChartContent {
        let radius = min(6, (barWidth ?? 24) * 0.3)
        BarMark(
            x: .value("Date", item.bucket.start, unit: timeline.unit),
            y: .value(axis.name, item.bucket.total.seconds / axis.scale),
            width: barDimension
        )
        .foregroundStyle(ChartStyle.bar)
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: radius, topTrailingRadius: radius))
        .opacity(opacity(of: item))
        .accessibilityLabel(timeline.spokenTitle(of: item))
        .accessibilityValue(StatisticsFormat.spokenAmount(item.bucket.total))
    }

    @ChartContentBuilder
    private func averageLine(on axis: TimeAxis) -> some ChartContent {
        RuleMark(y: .value(axis.name, average / axis.scale))
            .foregroundStyle(ChartStyle.averageLine)
            .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
            .accessibilityLabel("Average")
            .accessibilityValue("\(StatisticsFormat.spokenTime(average)) a \(timeline.unitName)")
    }

    /// The bar the card's figures are for at full strength, and the rest
    /// back a little, or farther while one is selected.
    private func opacity(of item: ChartBucket) -> Double {
        if let selected { return selected.id == item.id ? 1 : 0.4 }
        return timeline.latestRead?.id == item.id ? 1 : 0.7
    }

    /// Bars take most of their bucket's width, up to 24 points, so a week's
    /// few bars stay slim and a month's many keep a gap between them. Nil
    /// until the plot is measured.
    private var barWidth: CGFloat? {
        guard plotWidth > 0, !timeline.buckets.isEmpty else { return nil }
        let band = plotWidth / CGFloat(timeline.buckets.count)
        return min(24, band * 0.6)
    }

    private var barDimension: MarkDimension {
        guard let barWidth else { return .ratio(0.6) }
        return .fixed(barWidth)
    }

    // MARK: Axis

    /// Faint lines at round times, and the average named at the end of its
    /// line. A time whose label would run into the average's keeps only its
    /// line, and zero goes without a label.
    @AxisContentBuilder
    private func yAxis(_ axis: TimeAxis) -> some AxisContent {
        // Held where the chart's own text size is.
        let clearance = Double(min(labelClearance, 36) / ChartStyle.timeChartHeight) * axis.top

        AxisMarks(position: .trailing, values: axis.times) { value in
            AxisGridLine(stroke: StrokeStyle(lineWidth: 1))
                .foregroundStyle(ChartStyle.gridLine)
            if axis.showsLabel(at: value.index, clearance: clearance) {
                AxisValueLabel(collisionResolution: .disabled) {
                    Text(axis.label(at: value.index))
                        .font(ChartStyle.axisFont)
                        .foregroundStyle(.secondary)
                }
            }
        }
        AxisMarks(position: .trailing, values: axis.averages) { _ in
            AxisValueLabel(collisionResolution: .disabled) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Average")
                    Text(StatisticsFormat.time(average))
                        .fontWeight(.semibold)
                }
                .font(ChartStyle.axisFont)
                .foregroundStyle(StrobeTheme.textPrimary)
            }
        }
    }
}

/// The Time Read chart's vertical axis: minutes, or hours once its steps
/// are that long.
private struct TimeAxis {
    /// The axis's quantity, as an audio graph names it.
    let name: String
    /// Seconds in one unit of the axis.
    let scale: Double
    /// The times marked, from zero, in the axis's unit.
    let times: [Double]
    /// The average in the axis's unit, or none.
    let averages: [Double]
    private let labels: [String]

    init(timeline: ChartTimeline, average: TimeInterval?) {
        let longest = timeline.buckets.map(\.bucket.total.seconds).max() ?? 0
        let marks = ReadingStatistics.axisTimes(upTo: longest)
        let inHours = marks[1] >= 3600
        let scale: Double = inHours ? 3600 : 60
        name = inHours ? "Hours" : "Minutes"
        self.scale = scale
        times = marks.map { $0 / scale }
        averages = average.map { [$0 / scale] } ?? []
        labels = marks.map { StatisticsFormat.axisTime($0, inHours: inHours) }
    }

    var top: Double { times.last ?? 1 }

    func label(at index: Int) -> String { labels[index] }

    func showsLabel(at index: Int, clearance: Double) -> Bool {
        guard index > 0 else { return false }
        return averages.allSatisfy { abs($0 - times[index]) >= clearance }
    }
}

// MARK: - Speed

/// A way of reading the Speed section compares, with its series color. The
/// two colors stay apart for every kind of color vision against the dark
/// cards.
private enum ReadingMode: CaseIterable, Identifiable {
    /// Reading with the words alone.
    case wordsOnly
    /// Reading while the voice paces the words.
    case readAloud

    var id: Self { self }

    /// The modes the Speed section compares. Reading aloud shows where it
    /// runs, and elsewhere only when another device's reading aloud synced
    /// here for the period.
    static func shown(in stats: ReadingStatistics) -> [ReadingMode] {
        allCases.filter { mode in
            mode != .readAloud || KokoroVoiceModel.isOffered || stats.voiced.seconds > 0
        }
    }

    var title: String {
        switch self {
        case .wordsOnly: "Words only"
        case .readAloud: "Read aloud"
        }
    }

    /// Words only takes Strobe Red, which marks reading; read aloud the
    /// system's dark-mode blue.
    var color: Color {
        switch self {
        case .wordsOnly: StrobeTheme.accent
        case .readAloud: Color(hex: "0A84FF")
        }
    }

    func amount(in stats: ReadingStatistics) -> ReadingAmount {
        switch self {
        case .wordsOnly: stats.plain
        case .readAloud: stats.voiced
        }
    }

    func amount(in bucket: ReadingStatistics.Bucket) -> ReadingAmount {
        switch self {
        case .wordsOnly: bucket.plain
        case .readAloud: bucket.voiced
        }
    }
}

/// One bucket's speed in one mode, as the speed chart plots it.
private struct SpeedPoint: Identifiable {
    let bucket: ChartBucket
    let mode: ReadingMode
    let wordsPerMinute: Double
    /// The unbroken run of buckets read in this mode that the point belongs
    /// to. Each run is a line of its own, so a bucket without reading in
    /// the mode breaks its line rather than dropping it to zero.
    let run: String

    var id: String { "\(run) \(bucket.interval.start.timeIntervalSinceReferenceDate)" }

    /// Every bucket's speed in each of `modes` it was read in, oldest
    /// first.
    static func points(in timeline: ChartTimeline, modes: [ReadingMode]) -> [SpeedPoint] {
        var points: [SpeedPoint] = []
        var runs: [ReadingMode: Int] = [:]
        for item in timeline.buckets {
            for mode in modes {
                if let speed = mode.amount(in: item.bucket).wordsPerMinute {
                    let run = "\(mode.title) \(runs[mode, default: 0])"
                    points.append(SpeedPoint(bucket: item, mode: mode, wordsPerMinute: speed, run: run))
                } else {
                    runs[mode, default: 0] += 1
                }
            }
        }
        return points
    }
}

/// The speed in each mode, large, over a chart of it per bucket. The
/// figures are the period's, or the selected bucket's.
private struct SpeedCard: View {
    let stats: ReadingStatistics
    let timeline: ChartTimeline
    let modes: [ReadingMode]
    @State private var selectedDate: Date?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let selected = selectedDate.flatMap(timeline.bucket(at:))
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 16))

        VStack(alignment: .leading, spacing: 12) {
            CardHeading(title: "Speed", caption: selected.map(timeline.title(of:)) ?? "Average")
            layout {
                ForEach(modes) { mode in
                    SpeedFigure(
                        mode: mode,
                        wordsPerMinute: speed(in: mode, selected: selected),
                        spokenBucket: selected.map(timeline.spokenCardTitle(of:))
                    )
                }
            }
            SpeedChart(timeline: timeline, modes: modes, selected: selected, selectedDate: $selectedDate)
        }
        .chartCard()
        .ticksOnSelection(of: selected)
    }

    private func speed(in mode: ReadingMode, selected: ChartBucket?) -> Double? {
        guard let selected else { return mode.amount(in: stats).wordsPerMinute }
        return mode.amount(in: selected.bucket).wordsPerMinute
    }
}

/// A mode's speed, keyed by its series color, which makes these the chart's
/// legend too. The text stays in text colors; the dot carries the identity.
private struct SpeedFigure: View {
    let mode: ReadingMode
    let wordsPerMinute: Double?
    /// The selected bucket's name for VoiceOver, or nil for the period.
    let spokenBucket: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            FigureText(
                StatisticsFormat.speed(wordsPerMinute),
                value: wordsPerMinute ?? 0,
                size: 38,
                unitSize: 18,
                relativeTo: .title
            )
            HStack(spacing: 6) {
                Circle()
                    .fill(mode.color)
                    .frame(width: 8, height: 8)
                Text(mode.title)
                    .font(StrobeTheme.metadataFont)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenBucket.map { "\($0), \(mode.title.lowercased())" } ?? mode.title)
        .accessibilityValue(StatisticsFormat.spokenSpeed(wordsPerMinute))
    }
}

/// Words per minute per bucket, a line for each mode, on one axis from
/// zero.
private struct SpeedChart: View {
    let timeline: ChartTimeline
    let modes: [ReadingMode]
    let selected: ChartBucket?
    @Binding var selectedDate: Date?
    @State private var plotWidth: CGFloat = 0

    var body: some View {
        let points = SpeedPoint.points(in: timeline, modes: modes)

        Chart {
            ForEach(points) { line(to: $0) }
            ForEach(points) { mark(for: $0) }

            if let selected {
                RuleMark(x: .value("Date", selected.middle))
                    .foregroundStyle(ChartStyle.rule)
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .zIndex(-1)
                    .accessibilityHidden(true)
            }
        }
        .chartForegroundStyleScale(
            domain: modes.map(\.title),
            range: modes.map(\.color)
        )
        .chartXScale(domain: timeline.domain)
        .chartYScale(domain: .automatic(includesZero: true))
        .chartXAxis { timeline.xAxis(plotWidth: plotWidth) }
        .chartYAxis { yAxis }
        // The figures above name the lines.
        .chartLegend(.hidden)
        .chartXSelection(value: $selectedDate)
        .chartPlotStyle { plot in
            plot.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { plotWidth = $0 }
        }
        .frame(height: ChartStyle.speedChartHeight)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    @ChartContentBuilder
    private func line(to point: SpeedPoint) -> some ChartContent {
        LineMark(
            x: .value("Date", point.bucket.middle),
            y: .value("Words per minute", point.wordsPerMinute),
            series: .value("Run", point.run)
        )
        .foregroundStyle(by: .value("Mode", point.mode.title))
        // Smooth, without rising or dipping past the points it joins.
        .interpolationMethod(.monotone)
        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        // The point says it; the line would say it again.
        .accessibilityHidden(true)
    }

    @ChartContentBuilder
    private func mark(for point: SpeedPoint) -> some ChartContent {
        let side = pointSide(of: point)
        // A ring of about the card's color keeps a point clear of the other
        // mode's line and point where they cross.
        PointMark(
            x: .value("Date", point.bucket.middle),
            y: .value("Words per minute", point.wordsPerMinute)
        )
        .symbolSize(CGSize(width: side + 4, height: side + 4))
        .foregroundStyle(ChartStyle.pointRing)
        .accessibilityHidden(true)
        PointMark(
            x: .value("Date", point.bucket.middle),
            y: .value("Words per minute", point.wordsPerMinute)
        )
        .symbolSize(CGSize(width: side, height: side))
        .foregroundStyle(by: .value("Mode", point.mode.title))
        .accessibilityLabel("\(timeline.spokenTitle(of: point.bucket)), \(point.mode.title.lowercased())")
        .accessibilityValue(StatisticsFormat.spokenSpeed(point.wordsPerMinute))
    }

    /// Points are smaller over a month of days, where full ones would run
    /// together, and larger at the selected bucket.
    private func pointSide(of point: SpeedPoint) -> CGFloat {
        if point.bucket.id == selected?.id { return 12 }
        return timeline.buckets.count > 14 ? 5 : 8
    }

    @AxisContentBuilder
    private var yAxis: some AxisContent {
        AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { _ in
            AxisGridLine(stroke: StrokeStyle(lineWidth: 1))
                .foregroundStyle(ChartStyle.gridLine)
            AxisValueLabel()
                .font(ChartStyle.axisFont)
        }
    }
}

// MARK: - Formatting

/// How the sheet writes times, words, and speeds, on screen and for
/// VoiceOver.
private enum StatisticsFormat {
    /// "5 hr 12 min" or "45 min"; "< 1 min" for a few seconds, so a little
    /// reading never reads as none, and "0 min" for none.
    static func time(_ seconds: TimeInterval) -> String {
        if seconds <= 0 { return minutes(0, width: .abbreviated) }
        if seconds < 60 { return "< \(minutes(1, width: .abbreviated))" }
        return ReadingTime.label(minutes: wholeMinutes(seconds))
    }

    /// "5 hours 12 minutes", "Less than 1 minute", or "0 minutes".
    static func spokenTime(_ seconds: TimeInterval) -> String {
        if seconds <= 0 { return minutes(0, width: .wide) }
        if seconds < 60 { return "Less than \(minutes(1, width: .wide))" }
        return ReadingTime.spokenLabel(minutes: wholeMinutes(seconds))
    }

    /// A time axis's mark: "30 min" or "90 min" where the axis steps by
    /// minutes, "2 hr" where it steps by hours.
    static func axisTime(_ seconds: TimeInterval, inHours: Bool) -> String {
        guard inHours else { return minutes(wholeMinutes(seconds), width: .abbreviated) }
        return Measurement(value: (seconds / 3600).rounded(), unit: UnitDuration.hours)
            .formatted(.measurement(width: .abbreviated, usage: .asProvided))
    }

    /// Grouped below 10,000 ("3,400") and compact from there ("12K"), so a
    /// figure stays short.
    static func words(_ count: Int) -> String {
        count < 10_000 ? count.formatted() : count.formatted(.number.notation(.compactName))
    }

    static func spokenWords(_ count: Int) -> String {
        count == 1 ? "1 word" : "\(count.formatted()) words"
    }

    /// "312 wpm", or a dash without any time to measure.
    static func speed(_ wordsPerMinute: Double?) -> String {
        guard let wordsPerMinute else { return "—" }
        return "\(Int(wordsPerMinute.rounded()).formatted()) wpm"
    }

    static func spokenSpeed(_ wordsPerMinute: Double?) -> String {
        guard let wordsPerMinute else { return "No reading" }
        return "\(Int(wordsPerMinute.rounded()).formatted()) words per minute"
    }

    /// "12 minutes, 3,400 words", or "No reading".
    static func spokenAmount(_ amount: ReadingAmount) -> String {
        guard amount.seconds > 0 else { return "No reading" }
        return "\(spokenTime(amount.seconds)), \(spokenWords(amount.words))"
    }

    private static func wholeMinutes(_ seconds: TimeInterval) -> Int {
        Int((seconds / 60).rounded())
    }

    private static func minutes(_ value: Int, width: Measurement<UnitDuration>.FormatStyle.UnitWidth) -> String {
        Measurement(value: Double(value), unit: UnitDuration.minutes)
            .formatted(.measurement(width: width, usage: .asProvided))
    }
}
