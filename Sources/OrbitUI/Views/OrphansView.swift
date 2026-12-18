import SwiftUI
import OrbitKit
import OrbitCore

// MARK: - Orphans

public struct OrphansView: View {
    public var model: AppModel
    public var palette: OrbitPalette

    public init(model: AppModel, palette: OrbitPalette) {
        self.model = model
        self.palette = palette
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if !model.hasFullDiskAccess {
                fdaBanner
            }
            if model.orphans.isEmpty {
                emptyState
            } else {
                noteCard
                listCard
                batchBar
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 22)
        .padding(.bottom, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var header: some View {
        PageHeader(title: model.t("orphans.title"), subtitle: model.t("orphans.subtitle"), palette: palette) {
            HStack(spacing: 8) {
                Text(model.t("orphans.highOnly"))
                    .font(.system(size: 12))
                    .foregroundStyle(palette.text2)
                OrbitToggle(isOn: Binding(get: { model.orphanHighOnly }, set: { model.orphanHighOnly = $0 }), palette: palette)
            }
        }
    }

    private var fdaBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.trianglebadge.exclamationmark")
                .font(.system(size: 11))
                .foregroundStyle(palette.amber)
            Text(model.t("fda.limited"))
                .font(.system(size: 11.5))
                .foregroundStyle(palette.amber)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            Button {
                model.openSystemSettingsFullDiskAccess()
            } label: { Text(model.t("uninstall.unreadableBtn")) }
                .buttonStyle(OrbitButtonStyle(kind: .small, palette: palette))
                .fixedSize()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.amber.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(palette.amber.opacity(0.26), lineWidth: 1))
    }

    private var noteCard: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(palette.raised2)
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(palette.stroke, lineWidth: 1))
                Image(systemName: "circle.hexagongrid")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(palette.magenta)
            }
            .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 3) {
                Text(model.tf("orphans.noteTitle", model.orphans.count, ByteFormat.size(model.orphansTotalBytes)))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.text)
                Text(model.t("orphans.noteBody"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: OrbitMetrics.cardRadius, style: .continuous)
                .fill(LinearGradient(colors: [palette.violet.opacity(0.14), palette.cyan.opacity(0.04)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .background(RoundedRectangle(cornerRadius: OrbitMetrics.cardRadius, style: .continuous).fill(palette.raised))
        )
        .overlay(RoundedRectangle(cornerRadius: OrbitMetrics.cardRadius, style: .continuous).stroke(palette.stroke, lineWidth: 1))
    }

    private var listCard: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                (
                    Text(model.t("orphans.showing") + " ")
                    + Text("\(model.visibleOrphans.count)").foregroundColor(palette.text).fontWeight(.semibold)
                    + Text(" \(model.t("history.items")) · \(model.t("orphans.total")) ")
                    + Text(ByteFormat.size(model.visibleOrphans.reduce(Int64(0)) { $0 + $1.size })).foregroundColor(palette.text).fontWeight(.semibold)
                    + Text(model.orphanHighOnly ? " · \(model.t("orphans.highOnly"))" : "")
                )
                .font(.system(size: 12))
                .foregroundStyle(palette.text2)
                .monospacedDigit()
                Spacer(minLength: 8)
                Button {
                    model.selectAllOrphans()
                } label: { Text(model.t("orphans.selectAll")) }
                    .buttonStyle(OrbitButtonStyle(kind: .small, palette: palette))
                    .disabled(model.visibleOrphans.allSatisfy { $0.isDenied })
                    .opacity(model.visibleOrphans.allSatisfy { $0.isDenied } ? 0.5 : 1)
                Button {
                    model.selectHighConfidenceOrphans()
                } label: { Text(model.t("orphans.selectHigh")) }
                    .buttonStyle(OrbitButtonStyle(kind: .small, palette: palette))
                Button {
                    model.clearOrphanSelection()
                } label: { Text(model.t("orphans.clear")) }
                    .buttonStyle(OrbitButtonStyle(kind: .smallGhost, palette: palette))
                    .disabled(model.selectedOrphans.isEmpty)
                    .opacity(model.selectedOrphans.isEmpty ? 0.5 : 1)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider().overlay(palette.stroke)

            if model.visibleOrphans.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Text(model.t("orphans.empty"))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(palette.text2)
                    Spacer()
                }
                .frame(maxWidth: .infinity, minHeight: 180)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(model.visibleOrphans) { item in
                            orphanRow(item)
                        }
                    }
                    .padding(8)
                }
                .scrollIndicators(.hidden)
                .frame(maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .glassCard(palette: palette, padding: 0)
    }

    private func orphanRow(_ item: OrphanItem) -> some View {
        let denied = item.isDenied
        let selected = item.isSelected && !denied
        return HStack(spacing: 10) {
            OrbitCheckbox(isOn: selected, disabled: denied, palette: palette) {
                model.toggleOrphan(item.id)
            }
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(palette.raised2)
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(palette.stroke, lineWidth: 1))
                Image(systemName: icon(for: item.category))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(palette.text2)
            }
            .frame(width: 32, height: 32)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.name)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(denied ? palette.text3 : palette.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if item.isRegistrationOnly {
                        OrbitTag(text: model.t("uninstall.regBadge"), color: palette.cyan, palette: palette)
                    }
                    if item.requiresAuthorization && !denied {
                        OrbitTag(text: model.t("uninstall.authBadge"), color: palette.amber, palette: palette)
                    }
                    if denied {
                        OrbitTag(text: model.t("uninstall.blockedBadge"), color: palette.red, palette: palette)
                    }
                    if item.confidence == .low {
                        OrbitTag(text: model.t("conf.low"), color: palette.text3, palette: palette)
                    }
                }
                Text(metaLine(item))
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.text3)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 3) {
                Text(ByteFormat.size(item.size))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(palette.text2)
                    .monospacedDigit()
                if let mod = item.modifiedAt {
                    Text(DateText.relative(mod, language: model.lang))
                        .font(.system(size: 9.5))
                        .foregroundStyle(palette.text3)
                }
            }
            ConfidenceBadge(confidence: item.confidence, palette: palette, lang: model.lang)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selected ? palette.violet.opacity(0.10) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture { model.toggleOrphan(item.id) }
    }

    private func metaLine(_ item: OrphanItem) -> String {
        var parts: [String] = [PathUtil.pretty(item.url)]
        if !item.inferredAppName.isEmpty {
            parts.append("\(model.t("orphans.inferred"))：\(item.inferredAppName)")
        }
        if case .denied(let r) = item.guardVerdict {
            parts.append(model.guardReasonText(r))
        }
        parts.append(L10n.category(item.category, model.lang))
        return parts.joined(separator: " · ")
    }

    private func icon(for cat: FileCategory) -> String {
        switch cat {
        case .appSupport: return "shippingbox"
        case .caches: return "internaldrive"
        case .preferences: return "slider.horizontal.3"
        case .containers, .groupContainers: return "cube"
        case .launchAgents, .launchDaemons, .loginItems: return "gearshape.2"
        case .savedState: return "clock.arrow.circlepath"
        case .logs: return "doc.text"
        case .extensions, .quickLook, .spotlightImporters, .preferencePanes, .internetPlugins, .audioPlugins, .inputMethods, .colorPickers, .services, .scriptingAdditions, .mailPlugins: return "puzzlepiece"
        case .screenSavers: return "display"
        case .receipts, .receiptFiles: return "doc.badge.gearshape"
        case .privilegedHelpers: return "key"
        case .systemExtensions: return "square.stack.3d.up"
        case .privacyRecords: return "hand.raised"
        case .httpStorages, .webKit, .cookies: return "globe"
        default: return "doc"
        }
    }

    private var batchBar: some View {
        HStack(spacing: 8) {
            (
                Text(model.t("orphans.selected") + " ")
                + Text("\(model.selectedOrphans.count)").foregroundColor(palette.text).fontWeight(.semibold)
                + Text(" \(model.t("history.items")) · \(model.t("uninstall.willDelete")) ")
                + Text(ByteFormat.size(model.selectedOrphansBytes)).foregroundColor(palette.amber).fontWeight(.semibold)
            )
            .font(.system(size: 12))
            .foregroundStyle(palette.text2)
            .monospacedDigit()
            Spacer()
            Button {
                model.requestDeleteOrphans()
            } label: {
                Text(model.canExecute ? (model.selectedOrphans.isEmpty ? model.t("orphans.delete") : "\(model.t("orphans.delete")) · \(ByteFormat.size(model.selectedOrphansBytes))") : model.t("files.buy"))
            }
            .buttonStyle(OrbitButtonStyle(kind: model.canExecute ? .danger : .secondary, palette: palette))
            .disabled(model.selectedOrphans.isEmpty)
            .opacity(model.selectedOrphans.isEmpty ? 0.5 : 1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .glassCard(palette: palette, radius: OrbitMetrics.blockRadius, padding: 0)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Spacer()
            Image(systemName: "checkmark.circle")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(model.orphansLoaded ? palette.green : palette.text3)
            Text(model.orphansLoaded ? model.t("orphans.empty") : model.t("dash.analyzing"))
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(palette.text)
            Text(model.t("orphans.emptyHint"))
                .font(.system(size: 11.5))
                .foregroundStyle(palette.text2)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .glassCard(palette: palette)
    }
}
