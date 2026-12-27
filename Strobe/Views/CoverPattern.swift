import SwiftUI

/// The foil pattern stamped on a generated cover, chosen and varied by the
/// document's ID, so a book looks the same on every device and launch.
///
/// Patterns are drawn on a cover 100 units wide and 150 tall. The widget
/// extension compiles this file too.
nonisolated struct CoverPattern: Hashable, Sendable {
    nonisolated enum Motif: CaseIterable, Sendable {
        /// Circles spreading from a point.
        case ripples
        /// A sun with long and short rays.
        case sunburst
        /// Level lines raised into a ridge.
        case ridgeline
        /// Words as bars, each hung on its anchor letter.
        case words
        /// Dots that swell toward a point.
        case halftone
        /// Doorways within doorways.
        case arches
        /// The phases of a moon.
        case phases
        /// Rows of zigzags.
        case zigzag
    }

    let motif: Motif
    let seed: UInt32

    init(motif: Motif, seed: UInt32) {
        self.motif = motif
        self.seed = seed
    }

    /// The hash's low digits pick the tone (``CoverTone/index(for:)``), so
    /// its high bits pick the motif, and any motif can meet any tone.
    init(id: UUID) {
        let hash = CoverTone.hash(of: id)
        let motifs = Motif.allCases
        self.init(motif: motifs[Int(hash >> 20) % motifs.count], seed: hash)
    }

    /// Repeatable random numbers from 0 to 1 (SplitMix64).
    struct Randomness {
        private var state: UInt64

        init(seed: UInt32) {
            state = UInt64(seed)
        }

        mutating func next() -> Double {
            state &+= 0x9E37_79B9_7F4A_7C15
            var value = state
            value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
            value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
            value ^= value >> 31
            return Double(value >> 11) / Double(1 << 53)
        }

        mutating func next(in range: ClosedRange<Double>) -> Double {
            range.lowerBound + next() * (range.upperBound - range.lowerBound)
        }
    }
}

/// Draws a ``CoverPattern`` in foil over the lower part of a cover, fading
/// out below the title.
struct CoverPatternView: View {
    let pattern: CoverPattern
    let tone: CoverTone
    /// Where the fade starts and ends, as fractions of the cover's height.
    var fade: ClosedRange<Double> = 0.38...0.66

    var body: some View {
        Canvas { context, size in
            guard size.width > 0 else { return }
            let scale = size.width / 100
            let height = size.height / scale
            // At least a hairline on a small cover.
            let line = max(0.8, 0.55 / scale)
            let foil = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [tone.foil, tone.foil.opacity(0.72), tone.foil]),
                startPoint: CGPoint(x: 0, y: height * 0.45),
                endPoint: CGPoint(x: 100, y: height)
            )
            context.scaleBy(x: scale, y: scale)
            context.drawLayer { layer in
                pattern.draw(in: &layer, foil: foil, line: line)
                layer.opacity = 1
                layer.blendMode = .destinationIn
                layer.fill(
                    Path(CGRect(x: 0, y: 0, width: 100, height: height)),
                    with: .linearGradient(
                        Gradient(colors: [.clear, .black]),
                        startPoint: CGPoint(x: 0, y: height * fade.lowerBound),
                        endPoint: CGPoint(x: 0, y: height * fade.upperBound)
                    )
                )
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

nonisolated extension CoverPattern {
    /// Draws the motif on a canvas 100 units wide.
    func draw(in context: inout GraphicsContext, foil: GraphicsContext.Shading, line: Double) {
        var random = Randomness(seed: seed)
        switch motif {
        case .ripples: drawRipples(in: &context, foil: foil, line: line, random: &random)
        case .sunburst: drawSunburst(in: &context, foil: foil, line: line, random: &random)
        case .ridgeline: drawRidgeline(in: &context, foil: foil, line: line, random: &random)
        case .words: drawWords(in: &context, foil: foil, random: &random)
        case .halftone: drawHalftone(in: &context, foil: foil, random: &random)
        case .arches: drawArches(in: &context, foil: foil, line: line, random: &random)
        case .phases: drawPhases(in: &context, foil: foil, line: line, random: &random)
        case .zigzag: drawZigzag(in: &context, foil: foil, line: line, random: &random)
        }
    }

    private static func circle(x: Double, y: Double, radius: Double) -> Path {
        Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
    }

    private func drawRipples(
        in context: inout GraphicsContext, foil: GraphicsContext.Shading, line: Double, random: inout Randomness
    ) {
        let x = random.next(in: 28...74)
        let y = random.next(in: 98...112)
        for ring in 1...17 {
            context.opacity = max(0.2, 1 - Double(ring) * 0.045)
            context.stroke(Self.circle(x: x, y: y, radius: Double(ring) * 6), with: foil, lineWidth: line)
        }
        context.opacity = 1
        context.fill(Self.circle(x: x, y: y, radius: 3), with: foil)
    }

    private func drawSunburst(
        in context: inout GraphicsContext, foil: GraphicsContext.Shading, line: Double, random: inout Randomness
    ) {
        let center = CGPoint(x: random.next(in: 32...72), y: random.next(in: 116...130))
        let rayCount = 48
        var rays = Path()
        for ray in 0..<rayCount {
            let angle: Double = Double(ray) / Double(rayCount) * 2 * Double.pi
            let length: Double = ray.isMultiple(of: 2) ? 52 : 78
            let direction = CGPoint(x: cos(angle), y: sin(angle))
            rays.move(to: CGPoint(x: center.x + direction.x * 18, y: center.y + direction.y * 18))
            rays.addLine(to: CGPoint(x: center.x + direction.x * length, y: center.y + direction.y * length))
        }
        context.stroke(rays, with: foil, style: StrokeStyle(lineWidth: line, lineCap: .round))
        context.fill(Self.circle(x: center.x, y: center.y, radius: 13), with: foil)
    }

    private func drawRidgeline(
        in context: inout GraphicsContext, foil: GraphicsContext.Shading, line: Double, random: inout Randomness
    ) {
        let peak = random.next(in: 34...70)
        let spread = random.next(in: 12...19)
        let rows = 15
        for row in 0..<rows {
            let baseline: Double = 80 + Double(row) * 5
            let height: Double = 22 * sin(Double.pi * Double(row + 1) / Double(rows + 1))
            let phase = random.next(in: 0...(2 * .pi))
            var ridge = Path()
            for x in stride(from: 0.0, through: 100, by: 2) {
                let bump: Double = exp(-pow((x - peak) / spread, 2))
                let ripple: Double = 1 + 0.25 * sin(x * 0.5 + phase)
                let point = CGPoint(x: x, y: baseline - bump * height * ripple)
                if x == 0 { ridge.move(to: point) } else { ridge.addLine(to: point) }
            }
            // Each ridge hides the ones behind it.
            var ground = ridge
            ground.addLine(to: CGPoint(x: 100, y: 160))
            ground.addLine(to: CGPoint(x: 0, y: 160))
            ground.closeSubpath()
            context.blendMode = .destinationOut
            context.fill(ground, with: .color(.black))
            context.blendMode = .normal
            context.stroke(ridge, with: foil, style: StrokeStyle(lineWidth: line, lineJoin: .round))
        }
    }

    private func drawWords(
        in context: inout GraphicsContext, foil: GraphicsContext.Shading, random: inout Randomness
    ) {
        let anchor = 42.0
        let letter = 6.2
        for row in 0..<14 {
            let letters = Double(Int(random.next(in: 2...10.99)))
            // Where the reader puts the anchor: about a third of the way in.
            let before = (letters / 3).rounded(.down)
            let y = 62 + Double(row) * 6.4
            let bar = CGRect(x: anchor - before * letter, y: y, width: letters * letter - 1.4, height: 3.4)
            context.opacity = 0.42
            context.fill(Path(roundedRect: bar, cornerRadius: 1.7), with: foil)
            context.opacity = 1
            let mark = CGRect(x: anchor, y: y, width: letter - 1.4, height: 3.4)
            context.fill(Path(roundedRect: mark, cornerRadius: 1.7), with: foil)
        }
    }

    private func drawHalftone(
        in context: inout GraphicsContext, foil: GraphicsContext.Shading, random: inout Randomness
    ) {
        let focus = CGPoint(x: random.next(in: 26...76), y: random.next(in: 104...122))
        let step = 6.2
        var dots = Path()
        for row in 0..<15 {
            let y = 62 + Double(row) * step
            for column in 0..<17 {
                let x = Double(column) * step + (row.isMultiple(of: 2) ? 0 : step / 2)
                let distance = hypot(x - focus.x, y - focus.y)
                let radius = 2.75 * exp(-pow(distance / 38, 2))
                guard radius > 0.22 else { continue }
                dots.addPath(Self.circle(x: x, y: y, radius: radius))
            }
        }
        context.fill(dots, with: foil)
    }

    private func drawArches(
        in context: inout GraphicsContext, foil: GraphicsContext.Shading, line: Double, random: inout Randomness
    ) {
        let center = random.next(in: 40...64)
        for arch in 0..<9 {
            let radius = 8 + Double(arch) * 6.2
            let spring = 124 - Double(arch) * 7
            var path = Path()
            path.move(to: CGPoint(x: center - radius, y: 160))
            path.addLine(to: CGPoint(x: center - radius, y: spring))
            path.addArc(
                center: CGPoint(x: center, y: spring),
                radius: radius,
                startAngle: .degrees(180),
                endAngle: .degrees(360),
                clockwise: false
            )
            path.addLine(to: CGPoint(x: center + radius, y: 160))
            context.stroke(path, with: foil, lineWidth: line)
        }
    }

    private func drawPhases(
        in context: inout GraphicsContext, foil: GraphicsContext.Shading, line: Double, random: inout Randomness
    ) {
        let columns = 4
        let rows = 4
        let radius = 6.6
        let start = Int(random.next(in: 0...7.99))
        for index in 0..<(columns * rows) {
            let center = CGPoint(
                x: 21 + Double(index % columns) * 21,
                y: 79 + Double(index / columns) * 18
            )
            // 0 is new and 1 is full.
            let cycle = Double((index + start) % (columns * rows)) / Double(columns * rows)
            let light = 1 - abs(cycle * 2 - 1)
            context.stroke(
                Self.circle(x: center.x, y: center.y, radius: radius), with: foil, lineWidth: line * 0.8
            )
            // The lit half's outer edge, then the terminator back: a half
            // ellipse that crosses the middle as the moon fills.
            let terminator = (1 - 2 * light) * radius
            var lit = Path()
            let steps = 24
            for step in 0...steps {
                let angle: Double = Double.pi * (Double(step) / Double(steps) - 0.5)
                let point = CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
                if step == 0 { lit.move(to: point) } else { lit.addLine(to: point) }
            }
            for step in 0...steps {
                let angle: Double = Double.pi * (0.5 - Double(step) / Double(steps))
                lit.addLine(to: CGPoint(x: center.x + cos(angle) * terminator, y: center.y + sin(angle) * radius))
            }
            lit.closeSubpath()
            context.fill(lit, with: foil)
        }
    }

    private func drawZigzag(
        in context: inout GraphicsContext, foil: GraphicsContext.Shading, line: Double, random: inout Randomness
    ) {
        let peaks = Int(random.next(in: 3...6.99))
        let width = 100 / Double(peaks)
        for row in 0..<12 {
            let y = 80 + Double(row) * 7
            var path = Path()
            path.move(to: CGPoint(x: 0, y: y))
            for peak in 0..<peaks {
                path.addLine(to: CGPoint(x: (Double(peak) + 0.5) * width, y: y - width * 0.45))
                path.addLine(to: CGPoint(x: Double(peak + 1) * width, y: y))
            }
            context.stroke(path, with: foil, style: StrokeStyle(lineWidth: line, lineJoin: .miter))
        }
    }
}
