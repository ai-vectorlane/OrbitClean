import SwiftUI
import OrbitKit
import OrbitCore

// MARK: - History

public struct HistoryView: View {
    public var model: AppModel
    public var palette: OrbitPalette
    @State private var expanded: Set<String> = []

    public init(model: AppModel, palette: OrbitPalette) {
        self.model = model
        self.palette = palette
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if model.history.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(model.history) { rec in
                            historyCard(rec)
                        }
                        HStack(spacing: 6) {
                            Image(systemName: "lock")
                                .font(.system(size: 9))
                            Text(model.t("history.noRestore"))
                                .font(.system(size: 10.5))
                        }
                        .foregroundStyle(palette.text3)
                        .padding(.top, 4)
                    }
                    .padding(.bottom, 18)
                }
                .scrollIndicators(.hidden)
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 22)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var header: some View {
        PageHeader(title: model.t("history.title"), subtitle: model.t("history.subtitle"), palette: palette) {
            HStack(spacing: 8) {
                Button {
                    model.clearHistory()
                } label: { Text(model.t("history.clear")) }
                    .buttonStyle(OrbitButtonStyle(kind: .ghost, palette: palette))
                    .disabled(model.history.isEmpty)
                    .opacity(model.history.isEmpty ? 0.45 : 1)
                Button {
                    model.exportAuditInteractive()
                } label: { Text(model.t("history.export")) }
                    .buttonStyle(OrbitButtonStyle(kind: .secondary, palette: palette))
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Spacer()
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(palette.text3)
            Text(model.t("history.empty"))
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(palette.text)
            Text(model.t("history.emptyHint"))
                .font(.system(size: 11.5))
                .foregroundStyle(palette.text2)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .glassCard(palette: palette)
    }

    private func statusColor(_ s: HistoryStatus) -> Color {
        switch s {
        case .committed: return palette.green
        case .rolledBack: return palette.red
        case .partial: return palette.amber
        case .pendingReboot: return palette.cyan
        case .inProgress: return palette.text2
        }
    }

    private func kindIcon(_ k: ScanKind) -> String {
        switch k {
        case .uninstall: return "trash"
        case .orphan: return "circle.hexagongrid"
        case .largeFile: return "doc"
        }
    }

    private func kindLabel(_ k: ScanKind) -> String {
        switch k {
        case .uninstall: return model.t("history.kind.uninstall")
        case .orphan: return model.t("history.kind.orphan")
        case .largeFile: return model.t("history.kind.largeFile")
        }
    }

    private func historyCard(_ rec: HistoryRecord) -> some View {
        let open = expanded.contains(rec.id)
        let detail = decodeDetail(rec.detailJSON)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(palette.raised2)
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(palette.stroke, lineWidth: 1))
                    Image(systemName: kindIcon(rec.kind))
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(statusColor(rec.status))
                }
                .frame(width: 40, height: 40)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(rec.targetName)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(palette.text)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        OrbitTag(text: kindLabel(rec.kind), color: palette.violet, palette: palette)
                        OrbitTag(text: L10n.status(rec.status, model.lang), color: statusColor(rec.status), palette: palette)
                    }
                    Text(subLine(rec))
                        .font(.system(size: 11))
                        .foregroundStyle(palette.text2)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(rec.freedBytes > 0 ? ByteFormat.size(rec.freedBytes) : "0 GB")
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(rec.status == .rolledBack ? palette.text2 : palette.text)
                        .monospacedDigit()
                    Text(DateText.timestamp(rec.createdAt, language: model.lang))
                        .font(.system(size: 10))
                        .foregroundStyle(palette.text3)
                }
                Button {
                    if open { expanded.remove(rec.id) } else { expanded.insert(rec.id) }
                } label: {
                    HStack(spacing: 4) {
                        Text(model.t("history.details"))
                            .font(.system(size: 11, weight: .medium))
                        Image(systemName: open ? "chevron.up" : "chevron.down")
                            .font(.system(size: 8, weight: .bold))
                    }
                    .foregroundStyle(palette.text2)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(palette.raised2))
                    .overlay(Capsule().stroke(palette.stroke, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
            .padding(16)

            if open {
                Divider().overlay(palette.stroke)
                detailView(rec: rec, detail: detail)
                    .padding(16)
            }
        }
        .glassCard(palette: palette, padding: 0)
    }

    private func subLine(_ rec: HistoryRecord) -> String {
        var parts: [String] = []
        parts.append(DateText.relative(rec.createdAt, language: model.lang))
        parts.append("\(rec.itemCount) \(model.t("history.items"))")
        if rec.freedBytes > 0 { parts.append("\(model.t("history.freed")) \(ByteFormat.size(rec.freedBytes))") }
        if rec.residueCount > 0 || rec.runtimeResidueCount > 0 {
            parts.append(String(format: model.t("history.residue"), rec.residueCount, rec.runtimeResidueCount))
        }
        if rec.pendingRebootCount > 0 { parts.append("\(model.t("history.pending")) \(rec.pendingRebootCount)") }
        if rec.blockedCount > 0 { parts.append(String(format: model.t("history.blockedCount"), rec.blockedCount)) }
        if rec.rollbackRestored > 0 { parts.append(String(format: model.t("history.restored"), rec.rollbackRestored)) }
        return parts.joined(separator: " · ")
    }

    private func decodeDetail(_ json: String?) -> HistoryDetailPayload? {
        guard let json, let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(HistoryDetailPayload.self, from: data)
    }

    private func detailView(rec: HistoryRecord, detail: HistoryDetailPayload?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let reason = rec.rollbackReason, !reason.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(palette.red)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.t("history.rollbackReason"))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(palette.red)
                        Text(model.t("rollback.\(reason)") == "rollback.\(reason)" ? reason : model.t("rollback.\(reason)"))
                            .font(.system(size: 11))
                            .foregroundStyle(palette.text2)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.red.opacity(0.08)))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(palette.red.opacity(0.24), lineWidth: 1))
            }

            if let outcomes = detail?.outcomes, !outcomes.isEmpty {
                detailSectionTitle(model.t("history.outcomes"))
                ForEach(Array(outcomes.enumerated()), id: \.offset) { _, o in
                    HStack(spacing: 8) {
                        Circle().fill(outcomeColor(o.result)).frame(width: 6, height: 6)
                        Text(o.label)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(palette.text)
                            .lineLimit(1)
                        Text(o.action)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(palette.text3)
                        Spacer(minLength: 8)
                        Text(o.result)
                            .font(.system(size: 10.5))
                            .foregroundStyle(outcomeColor(o.result))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.raised))
                }
            }

            if let blocked = detail?.blocked, !blocked.isEmpty {
                detailSectionTitle(model.t("history.blocked"))
                ForEach(Array(blocked.enumerated()), id: \.offset) { _, b in
                    HStack(spacing: 8) {
                        Image(systemName: "shield.lefthalf.filled")
                            .font(.system(size: 10))
                            .foregroundStyle(palette.amber)
                        Text(b.name)
                            .font(.system(size: 11.5))
                            .foregroundStyle(palette.text)
                            .lineLimit(1)
                        Text(PathUtil.pretty(URL(fileURLWithPath: b.path)))
                            .font(.system(size: 10.5))
                            .foregroundStyle(palette.text3)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 8)
                        Text(b.reason)
                            .font(.system(size: 10.5))
                            .foregroundStyle(palette.amber)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.raised))
                }
            }

            if let pending = detail?.pendingReboot, !pending.isEmpty {
                detailSectionTitle(model.t("result.pendingReboot"))
                ForEach(pending, id: \.self) { p in
                    Text(PathUtil.pretty(URL(fileURLWithPath: p)))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(palette.text2)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            if let manual = detail?.manualOnly, !manual.isEmpty {
                detailSectionTitle(model.t("result.manualOnly"))
                ForEach(manual, id: \.self) { p in
                    Text(PathUtil.pretty(URL(fileURLWithPath: p)))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(palette.text2)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            if let configs = detail?.systemConfigs, !configs.isEmpty {
                detailSectionTitle(model.t("history.configTitle"))
                Text(model.t("history.configNote"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.text3)
                ForEach(Array(configs.enumerated()), id: \.offset) { _, c in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Image(systemName: "gearshape.2")
                                .font(.system(size: 9.5))
                                .foregroundStyle(palette.amber)
                            Text(c.label)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(palette.text)
                                .lineLimit(1)
                            Spacer(minLength: 6)
                            Text(c.action)
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(palette.text3)
                        }
                        Text(PathUtil.pretty(URL(fileURLWithPath: c.path)))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(palette.text3)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if !c.programArguments.isEmpty {
                            Text(c.programArguments.joined(separator: " "))
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(palette.text2)
                                .lineLimit(2)
                                .truncationMode(.middle)
                        }
                        HStack(spacing: 10) {
                            if let bid = c.bundleID {
                                Text("bundleID: \(bid)")
                                    .font(.system(size: 9.5, design: .monospaced))
                                    .foregroundStyle(palette.text3)
                                    .lineLimit(1)
                            }
                            if let team = c.teamID {
                                Text("TeamID: \(team)")
                                    .font(.system(size: 9.5, design: .monospaced))
                                    .foregroundStyle(palette.text3)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.raised))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(palette.stroke, lineWidth: 1))
                }
            }
            if detail == nil && rec.rollbackReason == nil {
                Text(model.t("history.noRestore"))
                    .font(.system(size: 11))
                    .foregroundStyle(palette.text3)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func detailSectionTitle(_ s: String) -> some View {
        Text(s)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(palette.text3)
            .padding(.top, 2)
    }

    private func outcomeColor(_ result: String) -> Color {
        switch RuntimeActionResult(rawValue: result) {
        case .done: return palette.green
        case .failed: return palette.red
        case .pendingReboot, .manualOnly, .skippedNoAuth: return palette.amber
        default: return palette.text3
        }
    }
}
