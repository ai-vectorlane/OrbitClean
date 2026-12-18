import SwiftUI
import OrbitKit

public struct RingSegment: Identifiable {
    public var id: String
    public var value: Double
    public var color: Color
    public init(id: String, value: Double, color: Color) {
        self.id = id; self.value = value; self.color = color
    }
}

/// Three-layer orbit ring: rotating tick outer ring, capacity segments, and scan progress arc.
public struct OrbitRing: View {
    public var segments: [RingSegment]
    public var total: Double
    public var usedFraction: Double
    public var scanning: Bool
    public var progress: Double
    public var size: CGFloat
    public var palette: OrbitPalette
    public var reduceMotion: Bool
    public var showSegments: Bool = true

    public init(segments: [RingSegment], total: Double, usedFraction: Double, scanning: Bool,
                progress: Double = 0, size: CGFloat = 280, palette: OrbitPalette, reduceMotion: Bool = false,
                showSegments: Bool = true) {
        self.segments = segments
        self.total = total
        self.usedFraction = usedFraction
        self.scanning = scanning
        self.progress = progress
        self.size = size
        self.palette = palette
        self.reduceMotion = reduceMotion
        self.showSegments = showSegments
    }

    public var body: some View {
        TimelineView(.animation(minimumInterval: 1, paused: !scanning || reduceMotion)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, canvasSize in
                draw(context: &context, size: canvasSize, time: scanning && !reduceMotion ? t : 0)
            }
        }
        .frame(width: size, height: size)
    }

    private func draw(context: inout GraphicsContext, size canvasSize: CGSize, time: TimeInterval) {
        let w = canvasSize.width
        let h = canvasSize.height
        let center = CGPoint(x: w / 2, y: h / 2)
        let R = min(w, h) / 2 - 10
        let ringR = R - 26
        let stroke = palette.stroke
        let stroke2 = palette.stroke2

        // Inner faint orbit circles
        for (r, op) in [(R - 52, 0.35), (R - 70, 0.22)] {
            let p = Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
            context.stroke(p, with: .color(palette.text3.opacity(op)), lineWidth: 1)
        }

        // Center glow
        let glowRect = CGRect(x: center.x - ringR + 14, y: center.y - ringR + 14, width: (ringR - 14) * 2, height: (ringR - 14) * 2)
        context.fill(Path(ellipseIn: glowRect), with: .radialGradient(
            Gradient(colors: [palette.violet.opacity(0.16), palette.cyan.opacity(0.03), .clear]),
            center: center, startRadius: 0, endRadius: ringR - 10))

        // Outer tick ring (3 layers), rotates while scanning
        let tickRotation = time * 38.0 // degrees per second
        let tickCount = 96
        for i in 0..<tickCount {
            let angle = (Double(i) / Double(tickCount)) * 360.0 + tickRotation
            let rad = angle * .pi / 180
            let isMajor = i % 8 == 0
            let isMid = i % 4 == 0
            let len: CGFloat = isMajor ? 9 : (isMid ? 6 : 3)
            let r1 = R - 2
            let r2 = R - 2 - len
            var p = Path()
            p.move(to: CGPoint(x: center.x + cos(rad) * r1, y: center.y + sin(rad) * r1))
            p.addLine(to: CGPoint(x: center.x + cos(rad) * r2, y: center.y + sin(rad) * r2))
            let op: Double = isMajor ? 0.36 : (isMid ? 0.22 : 0.12)
            context.stroke(p, with: .color(scanning ? palette.cyan.opacity(op * 1.5) : palette.text.opacity(op)),
                           style: StrokeStyle(lineWidth: isMajor ? 1.4 : 1, lineCap: .round))
        }

        // Main track
        let track = Path(ellipseIn: CGRect(x: center.x - ringR, y: center.y - ringR, width: ringR * 2, height: ringR * 2))
        context.stroke(track, with: .color(stroke), lineWidth: 16)
        let innerTrack = Path(ellipseIn: CGRect(x: center.x - ringR + 13, y: center.y - ringR + 13, width: (ringR - 13) * 2, height: (ringR - 13) * 2))
        context.stroke(innerTrack, with: .color(stroke.opacity(0.6)), lineWidth: 1)

        if scanning {
            // Track highlight gradient arc driven by progress
            let sweep = max(0.02, min(1.0, progress))
            let arc = arcPath(center: center, radius: ringR, startDeg: -90, sweepDeg: sweep * 360)
            let grad = Gradient(colors: palette.gradientColors + [palette.cyan])
            context.stroke(arc, with: .linearGradient(grad, startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: w, y: h)),
                           style: StrokeStyle(lineWidth: 12, lineCap: .round))
            // Rotating scan glint
            let glintStart = (time * 220).truncatingRemainder(dividingBy: 360) - 90
            let glint = arcPath(center: center, radius: ringR, startDeg: glintStart, sweepDeg: 34)
            context.stroke(glint, with: .color(Color.white.opacity(0.55)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            context.addFilter(.blur(radius: 4))
            context.stroke(glint, with: .color(palette.cyan.opacity(0.8)), style: StrokeStyle(lineWidth: 5, lineCap: .round))
        } else {
            // Capacity segments by category
            let sum = max(1, total)
            let gapDeg = 2.4
            var startDeg = -90.0
            if showSegments {
                for seg in segments where seg.value > 0 {
                    let sweep = (seg.value / sum) * 360.0
                    if sweep > gapDeg + 0.5 {
                        let arc = arcPath(center: center, radius: ringR, startDeg: startDeg + gapDeg / 2, sweepDeg: sweep - gapDeg)
                        context.stroke(arc, with: .color(seg.color.opacity(palette.isDark ? 0.92 : 0.85)),
                                       style: StrokeStyle(lineWidth: 12, lineCap: .round))
                    }
                    startDeg += sweep
                }
            }
            // Used-space outer arc with glow dot
            let used = max(0.004, min(1.0, usedFraction))
            let thinR = R - 8
            let usedArc = arcPath(center: center, radius: thinR, startDeg: -90, sweepDeg: used * 360)
            context.stroke(usedArc, with: .linearGradient(Gradient(colors: palette.gradientColors),
                                                          startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: w, y: h)),
                           style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
            let endRad = (-90.0 + used * 360.0) * .pi / 180
            let dot = CGPoint(x: center.x + cos(endRad) * thinR, y: center.y + sin(endRad) * thinR)
            context.fill(Path(ellipseIn: CGRect(x: dot.x - 4, y: dot.y - 4, width: 8, height: 8)),
                         with: .color(Color.white.opacity(0.95)))
            context.fill(Path(ellipseIn: CGRect(x: dot.x - 8, y: dot.y - 8, width: 16, height: 16)),
                         with: .color(palette.cyan.opacity(0.25)))
        }
    }

    private func arcPath(center: CGPoint, radius: CGFloat, startDeg: Double, sweepDeg: Double) -> Path {
        var p = Path()
        let steps = max(2, Int(abs(sweepDeg) / 3.0))
        for i in 0...steps {
            let deg = startDeg + sweepDeg * Double(i) / Double(steps)
            let rad = deg * .pi / 180
            let pt = CGPoint(x: center.x + cos(rad) * radius, y: center.y + sin(rad) * radius)
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        return p
    }
}
