import SwiftUI
import OrbitKit
import OrbitCore

public struct TreemapTile: Identifiable {
    public var id: String
    public var file: LargeFile
    public var rect: CGRect
}

public enum TreemapLayout {
    /// Squarified treemap layout. Items are sorted by weight descending; area is proportional to allocated bytes.
    public static func layout(files: [LargeFile], in bounds: CGRect) -> [TreemapTile] {
        let pad: CGFloat = 2
        let inner = bounds.insetBy(dx: pad, dy: pad)
        guard inner.width > 1, inner.height > 1 else { return [] }
        guard !files.isEmpty else { return [] }
        let positive = files.filter { $0.size > 0 }.sorted { $0.size > $1.size }
        // Normally only non-empty files are shown; if every file is 0 bytes fall back to equal-weight tiles
        // instead of rendering an empty canvas.
        let source = positive.isEmpty ? Array(files.prefix(160)) : Array(positive.prefix(160))
        let items = source.map { (file: $0, weight: max(Double($0.size), 1)) }
        let totalWeight = items.reduce(0.0) { $0 + $1.weight }
        guard totalWeight > 0 else { return [] }
        let totalArea = Double(inner.width * inner.height)
        let scaled = items.map { (file: $0.file, area: $0.weight / totalWeight * totalArea) }

        var remaining = scaled
        var rect = inner
        var out: [TreemapTile] = []

        while !remaining.isEmpty, rect.width > 0.5, rect.height > 0.5 {
            let side = Double(min(rect.width, rect.height))
            var row: [(file: LargeFile, area: Double)] = []
            var rowSum = 0.0
            var best = Double.infinity
            while !remaining.isEmpty {
                let next = remaining[0]
                let newSum = rowSum + next.area
                let ratio = worstRatio(row: row.map { $0.area } + [next.area], side: side)
                if row.isEmpty || ratio <= best {
                    row.append(next)
                    rowSum = newSum
                    best = ratio
                    remaining.removeFirst()
                } else { break }
            }
            if row.isEmpty { break }
            let isColumn = rect.width >= rect.height
            let thickness = CGFloat(rowSum / max(side, 0.001))
            if isColumn {
                let colW = min(thickness, rect.width)
                var y = rect.minY
                for item in row {
                    let h = rowSum > 0 ? CGFloat(item.area / rowSum) * rect.height : 0
                    let r = CGRect(x: rect.minX, y: y, width: colW, height: max(0, h - 0.5))
                    out.append(TreemapTile(id: item.file.id, file: item.file, rect: r))
                    y += h
                }
                rect.size.width -= colW
                rect.origin.x += colW
            } else {
                let rowH = min(thickness, rect.height)
                var x = rect.minX
                for item in row {
                    let w = rowSum > 0 ? CGFloat(item.area / rowSum) * rect.width : 0
                    let r = CGRect(x: x, y: rect.minY, width: max(0, w - 0.5), height: rowH)
                    out.append(TreemapTile(id: item.file.id, file: item.file, rect: r))
                    x += w
                }
                rect.size.height -= rowH
                rect.origin.y += rowH
            }
        }
        return out
    }

    private static func worstRatio(row: [Double], side: Double) -> Double {
        guard let maxA = row.max(), let minA = row.min(), minA > 0, side > 0 else { return .infinity }
        let sum = row.reduce(0, +)
        let s2 = side * side
        let sum2 = sum * sum
        return max((s2 * maxA) / sum2, sum2 / (s2 * minA))
    }
}

public struct TreemapView: View {
    public var files: [LargeFile]
    public var selectedIDs: Set<String>
    public var palette: OrbitPalette
    public var onTap: (LargeFile) -> Void
    @State private var hoveredID: String?
    @State private var hoverLocation: CGPoint = .zero

    public init(files: [LargeFile], selectedIDs: Set<String>, palette: OrbitPalette, onTap: @escaping (LargeFile) -> Void) {
        self.files = files; self.selectedIDs = selectedIDs; self.palette = palette; self.onTap = onTap
    }

    public var body: some View {
        GeometryReader { geo in
            let rect = CGRect(origin: .zero, size: geo.size)
            let tiles = TreemapLayout.layout(files: files, in: rect)
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    for tile in tiles {
                        draw(tile: tile, context: &context)
                    }
                }
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { value in
                    if let t = tiles.first(where: { $0.rect.contains(value.location) }) { onTap(t.file) }
                })
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let loc):
                        hoverLocation = loc
                        hoveredID = tiles.first(where: { $0.rect.contains(loc) })?.id
                    case .ended:
                        hoveredID = nil
                    }
                }
                if let id = hoveredID, let tile = tiles.first(where: { $0.id == id }) {
                    tooltip(for: tile.file)
                        .offset(x: min(max(8, hoverLocation.x + 14), max(8, geo.size.width - 250)),
                                y: min(max(8, hoverLocation.y + 14), max(8, geo.size.height - 96)))
                        .allowsHitTesting(false)
                }
            }
        }
    }

    private func fillColors(for kind: FileKind) -> [Color] {
        switch kind {
        case .video: return [palette.cyan.opacity(0.42), palette.cyan.opacity(0.16)]
        case .installer, .diskImage: return [palette.violet.opacity(0.48), palette.violet.opacity(0.18)]
        case .archive: return [palette.magenta.opacity(0.44), palette.magenta.opacity(0.16)]
        case .image: return [palette.green.opacity(0.40), palette.green.opacity(0.14)]
        case .audio: return [palette.amber.opacity(0.42), palette.amber.opacity(0.15)]
        case .document: return [Color(hex: "#60A5FA").opacity(0.42), Color(hex: "#60A5FA").opacity(0.14)]
        default: return [palette.amber.opacity(0.34), palette.amber.opacity(0.12)]
        }
    }

    private func draw(tile: TreemapTile, context: inout GraphicsContext) {
        let r = tile.rect
        guard r.width > 0.5, r.height > 0.5 else { return }
        let isSelected = selectedIDs.contains(tile.id)
        let isHovered = hoveredID == tile.id
        let path = Path(roundedRect: r, cornerRadius: min(7, min(r.width, r.height) / 4))
        let colors = fillColors(for: tile.file.kind)
        context.fill(path, with: .linearGradient(Gradient(colors: tile.file.isSelectable ? colors : [palette.text3.opacity(0.22), palette.text3.opacity(0.08)]),
                                                 startPoint: r.origin, endPoint: CGPoint(x: r.maxX, y: r.maxY)))
        if isSelected {
            context.stroke(path, with: .color(Color.white.opacity(0.95)), lineWidth: 2)
        } else if isHovered {
            context.stroke(path, with: .color(palette.stroke2), lineWidth: 1.2)
        } else {
            context.stroke(path, with: .color(Color.white.opacity(palette.isDark ? 0.08 : 0.5)), lineWidth: 0.8)
        }
        guard r.width > 52, r.height > 34 else { return }
        let name = truncated(tile.file.name, maxChars: Int(r.width / 7.2))
        var text = Text(name).font(.system(size: 11, weight: .semibold)).foregroundColor(Color.white.opacity(0.94))
        context.draw(text, at: CGPoint(x: r.minX + 8, y: r.minY + 7), anchor: .topLeading)
        if r.height > 52 && r.width > 62 {
            text = Text(ByteFormat.size(tile.file.size)).font(.system(size: 10, weight: .medium)).foregroundColor(Color.white.opacity(0.72))
            context.draw(text, at: CGPoint(x: r.minX + 8, y: r.minY + 23), anchor: .topLeading)
        }
        if r.height > 72, tile.file.tags.contains(.onlyCloud) || tile.file.isAppBundle {
            let label = tile.file.isAppBundle ? "APP" : "iCloud"
            let t = Text(label).font(.system(size: 9, weight: .bold)).foregroundColor(Color.white.opacity(0.75))
            context.draw(t, at: CGPoint(x: r.minX + 8, y: r.minY + 38), anchor: .topLeading)
        }
    }

    private func truncated(_ s: String, maxChars: Int) -> String {
        guard maxChars >= 4 else { return String(s.prefix(max(1, maxChars))) }
        if s.count <= maxChars { return s }
        return String(s.prefix(maxChars - 1)) + "…"
    }

    private func tooltip(for file: LargeFile) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(file.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.text).lineLimit(2)
            Text(PathUtil.pretty(file.url)).font(.system(size: 10, design: .monospaced)).foregroundStyle(palette.text2).lineLimit(2)
            HStack(spacing: 8) {
                Text(ByteFormat.size(file.size)).font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.cyan)
                if let mod = file.modifiedAt { Text(DateText.day(mod)).font(.system(size: 10)).foregroundStyle(palette.text3) }
            }
        }
        .padding(10)
        .frame(width: 230, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(palette.modalBg))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.stroke2, lineWidth: 1))
        .shadow(color: Color.black.opacity(0.35), radius: 14, y: 6)
    }
}
