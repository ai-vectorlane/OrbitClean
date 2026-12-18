import SwiftUI
import OrbitKit
import OrbitCore

// MARK: - Dashboard

public struct DashboardView: View {
    public var model: AppModel
    public var palette: OrbitPalette

    public init(model: AppModel, palette: OrbitPalette) {
        self.model = model
        self.palette = palette
    }

    private var greeting: String {
        let h = Calendar.current.component(.hour, from: Date())
        if h < 12 { return model.t("dash.morning") }
        if h < 18 { return model.t("dash.afternoon") }
        return model.t("dash.evening")
    }

    private var ringSegments: [RingSegment] {
        guard let disk = model.disk else { return [] }
        let colorMap: [String: Color] = ["apps": palette.violet, "docs": palette.cyan, "system": palette.amber, "other": palette.magenta]
        return disk.categories.map { slice in
            RingSegment(id: slice.id, value: Double(slice.bytes), color: colorMap[slice.id] ?? palette.text3)
        }
    }

    private var ringTotal: Double {
        Double(max(1, model.disk?.totalBytes ?? 1))
    }

    private var usedFraction: Double {
        guard let disk = model.disk, disk.totalBytes > 0 else { return 0 }
        return min(1, max(0, Double(disk.usedBytes) / Double(disk.totalBytes)))
    }

    private func legendLabel(_ id: String) -> String {
        switch id {
        case "apps": return model.t("ring.apps")
        case "docs": return model.t("ring.docs")
        case "system": return model.t("ring.system")
        default: return model.t("ring.other")
        }
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                HStack(alignment: .top, spacing: 18) {
                    ringCard
                    entryGrid
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 22)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.hidden)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("\(greeting)，\(L10n.userName)")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(palette.text)
                if model.dashboardScanning {
                    Text(model.t("dash.analyzing"))
                        .font(.system(size: 13))
                        .foregroundStyle(palette.text2)
                } else if model.reclaimableBytes > 0 {
                    (
                        Text(model.t("dash.subPre") + " ")
                        + Text(model.reclaimableText).foregroundColor(palette.amber)
                        + Text(" " + model.t("dash.subPost"))
                    )
                    .font(.system(size: 13))
                    .foregroundStyle(palette.text2)
                } else {
                    Text(model.t("dash.subNothing"))
                        .font(.system(size: 13))
                        .foregroundStyle(palette.text2)
                }
            }
            Spacer(minLength: 12)
            if model.dashboardScanning {
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small).tint(palette.text2)
                        Text(model.t("dash.analyzing"))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(palette.text2)
                            .lineLimit(1)
                    }
                    Button {
                        model.cancelAnalysis()
                    } label: { Text(model.t("confirm.cancel")) }
                        .buttonStyle(OrbitButtonStyle(kind: .secondary, palette: palette))
                        .fixedSize()
                }
            } else {
                Button {
                    model.startAnalysis(auto: false)
                } label: {
                    Text(model.appsLoaded ? model.t("dash.reanalyze") : model.t("dash.analyze"))
                }
                .buttonStyle(OrbitButtonStyle(kind: .primary, palette: palette))
            }
        }
    }

    private var ringCard: some View {
        VStack(spacing: 14) {
            ZStack {
                OrbitRing(segments: ringSegments, total: ringTotal, usedFraction: usedFraction,
                          scanning: model.dashboardScanning, progress: model.dashProgress,
                          size: 280, palette: palette, reduceMotion: model.settings.reduceMotion)
                ringCenter
            }
            .frame(width: 280, height: 280)

            legend
        }
        .frame(maxWidth: .infinity)
        .glassCard(palette: palette, padding: 20)
    }

    private var ringCenter: some View {
        let disk = model.disk
        let usedGB = Double(disk?.usedBytes ?? 0) / 1_073_741_824
        let totalGB = Double(disk?.totalBytes ?? 0) / 1_073_741_824
        return VStack(spacing: 3) {
            if model.dashboardScanning {
                Text(model.t("dash.ringCapScan"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.cyan)
                Text("\(Int(model.dashProgress * 100))%")
                    .font(.system(size: 38, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(palette.text)
                Text(model.t(model.dashPhaseKey.isEmpty ? "dash.phaseApps" : model.dashPhaseKey))
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.text2)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 132)
                    .lineLimit(2)
            } else {
                Text(model.t("dash.ringCapUsed"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.text2)
                Text(String(format: "%.0f", usedGB))
                    .font(.system(size: 40, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(palette.text)
                Text("GB / \(String(format: "%.0f", totalGB)) GB")
                    .font(.system(size: 11))
                    .foregroundStyle(palette.text2)
                    .monospacedDigit()
            }
        }
    }

    private var legend: some View {
        let slices = model.disk?.categories ?? []
        return HStack(spacing: 14) {
            ForEach(slices) { slice in
                let colorMap: [String: Color] = ["apps": palette.violet, "docs": palette.cyan, "system": palette.amber, "other": palette.magenta]
                HStack(spacing: 6) {
                    Circle().fill(colorMap[slice.id] ?? palette.text3).frame(width: 7, height: 7)
                    Text(legendLabel(slice.id))
                        .font(.system(size: 11))
                        .foregroundStyle(palette.text2)
                }
            }
        }
    }

    private var entryGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
            entryCard(icon: "square.stack.3d.up.fill", title: model.t("dash.card.uninstall"),
                      metric: ByteFormat.size(model.appResidueBytes + model.apps.filter { !$0.isProtected }.reduce(Int64(0)) { $0 + $1.bundleSize }),
                      sub: "\(model.appCleanableCount) " + model.t("dash.uninstallSub"),
                      tint: palette.violet, page: .uninstall)
            entryCard(icon: "chart.bar.doc.horizontal.fill", title: model.t("dash.card.files"),
                      metric: ByteFormat.size(model.visibleFilesBytes),
                      sub: "\(model.visibleFiles.count) " + model.t("dash.filesSub").replacingOccurrences(of: "%@", with: ByteFormat.size(model.settings.thresholdBytes)),
                      tint: palette.cyan, page: .files)
            entryCard(icon: "circle.hexagongrid.fill", title: model.t("dash.card.orphans"),
                      metric: ByteFormat.size(model.orphansTotalBytes),
                      sub: model.orphans.isEmpty ? model.t("dash.orphansSubNone") : "\(model.orphans.count) " + model.t("dash.orphansSub"),
                      tint: palette.magenta, page: .orphans)
            recentCard
        }
        .frame(maxWidth: .infinity)
    }

    private func entryCard(icon: String, title: String, metric: String, sub: String, tint: Color, page: NavPage) -> some View {
        Button {
            model.navigate(page)
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(tint.opacity(0.20))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(tint.opacity(0.32), lineWidth: 1))
                        Image(systemName: icon)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(tint)
                    }
                    .frame(width: 34, height: 34)
                    Spacer()
                    Text(model.t("dash.card.enter"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(palette.text3)
                }
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.text)
                    .padding(.top, 14)
                Spacer(minLength: 10)
                Text(metric)
                    .font(.system(size: 25, weight: .semibold, design: .rounded))
                    .foregroundStyle(palette.text)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(sub)
                    .font(.system(size: 11))
                    .foregroundStyle(palette.text2)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, minHeight: 128, alignment: .topLeading)
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: OrbitMetrics.cardRadius, style: .continuous)
                    .fill(palette.raised)
                    .background(RoundedRectangle(cornerRadius: OrbitMetrics.cardRadius, style: .continuous)
                        .fill(LinearGradient(colors: [tint.opacity(0.10), Color.clear], startPoint: .topLeading, endPoint: .bottomTrailing)))
            )
            .overlay(RoundedRectangle(cornerRadius: OrbitMetrics.cardRadius, style: .continuous).stroke(palette.stroke, lineWidth: 1))
            .overlay(RoundedRectangle(cornerRadius: OrbitMetrics.cardRadius, style: .continuous).stroke(LinearGradient(colors: [Color.white.opacity(palette.isDark ? 0.10 : 0.6), .clear], startPoint: .top, endPoint: .bottom), lineWidth: 1).allowsHitTesting(false))
        }
        .buttonStyle(.plain)
    }

    private var recentCard: some View {
        Button {
            model.navigate(.history)
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(palette.green.opacity(0.16))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(palette.green.opacity(0.28), lineWidth: 1))
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(palette.green)
                    }
                    .frame(width: 34, height: 34)
                    Spacer()
                    Text(model.t("dash.card.enter"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(palette.text3)
                }
                Text(model.t("dash.card.recent"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.text)
                    .padding(.top, 14)
                Spacer(minLength: 10)
                if let rec = model.history.first {
                    Text("\(DateText.relative(rec.createdAt, language: model.lang)) · \(model.t("history.freed")) \(ByteFormat.size(rec.freedBytes))")
                        .font(.system(size: 19, weight: .semibold, design: .rounded))
                        .foregroundStyle(palette.text)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text(L10n.status(rec.status, model.lang))
                        .font(.system(size: 11))
                        .foregroundStyle(palette.text2)
                        .padding(.top, 4)
                } else {
                    Text(model.t("dash.recentNone"))
                        .font(.system(size: 19, weight: .semibold, design: .rounded))
                        .foregroundStyle(palette.text2)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text(model.t("dash.recentHint"))
                        .font(.system(size: 11))
                        .foregroundStyle(palette.text2)
                        .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 128, alignment: .topLeading)
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: OrbitMetrics.cardRadius, style: .continuous)
                    .fill(palette.raised)
                    .background(RoundedRectangle(cornerRadius: OrbitMetrics.cardRadius, style: .continuous)
                        .fill(LinearGradient(colors: [palette.green.opacity(0.07), Color.clear], startPoint: .topLeading, endPoint: .bottomTrailing)))
            )
            .overlay(RoundedRectangle(cornerRadius: OrbitMetrics.cardRadius, style: .continuous).stroke(palette.stroke, lineWidth: 1))
            .overlay(RoundedRectangle(cornerRadius: OrbitMetrics.cardRadius, style: .continuous).stroke(LinearGradient(colors: [Color.white.opacity(palette.isDark ? 0.10 : 0.6), .clear], startPoint: .top, endPoint: .bottom), lineWidth: 1).allowsHitTesting(false))
        }
        .buttonStyle(.plain)
    }
}
