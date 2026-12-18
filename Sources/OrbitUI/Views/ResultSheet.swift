import SwiftUI
import OrbitKit
import OrbitCore

// MARK: - Result sheet

public struct ResultSheet: View {
    public var model: AppModel
    public var palette: OrbitPalette
    public var report: UninstallReport
    public var ctx: ResultContext

    public init(model: AppModel, palette: OrbitPalette, report: UninstallReport, ctx: ResultContext) {
        self.model = model
        self.palette = palette
        self.report = report
        self.ctx = ctx
    }

    private var isRolledBack: Bool { report.status == .rolledBack }
    private var isAborted: Bool { report.aborted }
    private var isPartial: Bool { !isRolledBack && !isAborted && report.status != .committed }

    public var body: some View {
        ModalContainer(palette: palette, width: 500) {
            VStack(alignment: .leading, spacing: 0) {
                badge
                    .padding(.bottom, 12)
                titleBlock
                    .padding(.bottom, 12)
                if isRolledBack || isAborted || isPartial {
                    failureBlock
                } else {
                    successBlock
                }
                blockedSection
                actionRow
                    .padding(.top, 16)
            }
        }
    }

    // MARK: Badge

    private var badge: some View {
        ZStack {
            Circle()
                .fill(badgeGradient)
                .overlay(Circle().stroke(Color.white.opacity(0.25), lineWidth: 1))
                .shadow(color: badgeColor.opacity(0.45), radius: 18)
            Image(systemName: badgeIcon)
                .font(.system(size: 21, weight: .bold))
                .foregroundStyle(Color.white)
        }
        .frame(width: 54, height: 54)
    }

    private var badgeIcon: String {
        if isRolledBack { return "arrow.uturn.backward" }
        if isAborted { return "xmark" }
        if isPartial { return "exclamationmark" }
        return "checkmark"
    }

    private var badgeColor: Color {
        if isRolledBack { return palette.red }
        if isAborted { return palette.amber }
        if isPartial { return palette.amber }
        return palette.violet
    }

    private var badgeGradient: LinearGradient {
        if isRolledBack {
            return LinearGradient(colors: [palette.red.opacity(0.85), palette.magenta.opacity(0.55)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        if isAborted || isPartial {
            return LinearGradient(colors: [palette.amber.opacity(0.85), palette.magenta.opacity(0.4)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        return LinearGradient(colors: [palette.cyan.opacity(0.75), palette.violet.opacity(0.75)], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    // MARK: Title

    private var titleText: String {
        if isAborted { return model.t("result.abortedTitle") }
        if isRolledBack { return model.t("result.rollbackTitle") }
        if isPartial { return model.t("result.partialTitle") }
        return model.tf("result.successTitle", ctx.itemTitle)
    }

    private var subtitleText: String {
        if isAborted { return model.t("result.abortedDesc") }
        if isRolledBack { return model.t("result.rollbackDesc") }
        if isPartial { return model.t("result.pendingNote") }
        return model.t("result.freedDesc")
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(titleText)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(palette.text)
                .fixedSize(horizontal: false, vertical: true)
            if !isAborted && !isRolledBack {
                Text(ByteFormat.size(report.freedBytes))
                    .font(.system(size: 30, weight: .semibold, design: .rounded))
                    .foregroundStyle(palette.amber)
                    .monospacedDigit()
                    .padding(.top, 4)
                Text(model.t("result.freed"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.text2)
            }
            Text(subtitleText)
                .font(.system(size: 12.5))
                .foregroundStyle(palette.text2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
        }
    }

    // MARK: Success

    private var successBlock: some View {
        let v = report.verification
        return ModalRowsBox(palette: palette) {
            ModalRow(label: model.t("result.filesDeleted"), value: "\(report.deletedFileCount) \(model.t("history.items"))", palette: palette)
            if report.unboundRegistrationCount > 0 {
                ModalRow(label: model.t("result.runtimeUnbound"), value: "\(report.unboundRegistrationCount) \(model.t("history.items"))", palette: palette)
            }
            ModalRow(label: model.t("result.filesResidue"),
                     value: "\(v.fileResidues.count) \(model.t("history.items"))",
                     valueColor: v.fileResidues.isEmpty ? palette.green : palette.red, palette: palette)
            ModalRow(label: model.t("result.runtimeResidue"),
                     value: "\(v.runtimeResidues.count) \(model.t("history.items"))",
                     valueColor: v.runtimeResidues.isEmpty ? palette.green : palette.red, palette: palette)
            if !v.pendingReboot.isEmpty {
                ModalRow(label: model.t("result.pendingReboot"), value: "\(v.pendingReboot.count) \(model.t("history.items"))", valueColor: palette.cyan, palette: palette)
            }
            if !v.manualOnly.isEmpty {
                ModalRow(label: model.t("result.manualOnly"), value: "\(v.manualOnly.count) \(model.t("history.items"))", valueColor: palette.amber, palette: palette)
            }
            if !v.skipped.isEmpty {
                ModalRow(label: model.t("result.blockedItems"), value: "\(v.skipped.count) \(model.t("history.items"))", valueColor: palette.amber, palette: palette)
            }
            ModalRow(label: model.t("result.guard"),
                     value: report.healthPassed ? model.t("result.guardOK") : model.t("result.guardTriggered"),
                     valueColor: report.healthPassed ? palette.green : palette.red, palette: palette)
            ModalRow(label: model.t("result.staging"), value: model.t("result.stagingDone"), palette: palette)
            ModalRow(label: model.t("result.deletionMode"), value: model.t("result.permanent"), valueColor: palette.red, palette: palette)
            if ctx.kind == .uninstall, model.residualRecheckApp != nil {
                let n = model.residualRecheckItems.count
                ModalRow(label: model.t("result.recheckTitle"),
                         value: n == 0 ? model.t("result.recheckValueNone") : model.tf("result.recheckValue", n),
                         valueColor: n == 0 ? palette.green : palette.amber, palette: palette)
            }
        }
    }

    // MARK: Failure / rollback

    private var failureBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            ModalRowsBox(palette: palette) {
                if let rb = report.rollback {
                    ModalRow(label: model.t("result.staging"), value: model.tf("result.stagingRolled", rb.restoredCount), palette: palette)
                    ModalRow(label: model.t("result.rollback"),
                             value: model.tf("result.rollbackStats", rb.restoredCount, rb.failedCount),
                             valueColor: rb.failedCount > 0 ? palette.red : palette.green, palette: palette)
                }
                ModalRow(label: model.t("result.guard"),
                         value: report.circuitTrigger != nil ? model.t("result.guardTriggered") : (report.healthPassed ? model.t("result.guardOK") : model.t("result.guardTriggered")),
                         valueColor: report.circuitTrigger != nil ? palette.red : palette.green, palette: palette)
                ModalRow(label: model.t("result.filesResidue"), value: "\(report.fileResidueCount) \(model.t("history.items"))", palette: palette)
                ModalRow(label: model.t("result.runtimeResidue"), value: "\(report.runtimeResidueCount) \(model.t("history.items"))", palette: palette)
            }
            if let trigger = report.circuitTrigger {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "bolt.trianglebadge.exclamationmark.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(palette.red)
                        .padding(.top, 1)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.t("circuit.\(trigger.kind.rawValue)"))
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(palette.red)
                        Text(trigger.detail)
                            .font(.system(size: 11.5))
                            .foregroundStyle(palette.text2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.red.opacity(0.08)))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(palette.red.opacity(0.24), lineWidth: 1))
            }
            if !report.notes.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(report.notes, id: \.self) { n in
                        Text("· \(model.t("rollback.\(n)") == "rollback.\(n)" ? n : model.t("rollback.\(n)"))")
                            .font(.system(size: 11))
                            .foregroundStyle(palette.text2)
                    }
                }
            }
            let applied = report.outcomes.filter { $0.result == .done }
            if !applied.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.t("result.unboundApplied"))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(palette.text3)
                    ForEach(applied.indices, id: \.self) { idx in
                        let o = applied[idx]
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.circle")
                                .font(.system(size: 9.5))
                                .foregroundStyle(palette.green)
                            Text(o.label)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(palette.text)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 6)
                            Text(o.action.rawValue)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(palette.text3)
                                .lineLimit(1)
                        }
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.raised))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(palette.stroke, lineWidth: 1))
            }
        }
    }

    // MARK: Blocked

    @ViewBuilder
    private var blockedSection: some View {
        let items = report.blocked
        let outcomes = report.outcomes.filter { $0.result != .done }
        if !items.isEmpty || !outcomes.isEmpty || !report.verification.skipped.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(model.t((isRolledBack || isAborted || isPartial) ? "result.unexecuted" : "result.blockedItems"))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(palette.text3)
                    .padding(.top, 12)
                if !items.isEmpty || !outcomes.isEmpty {
                    ScrollView {
                        VStack(spacing: 4) {
                            ForEach(Array(outcomes.enumerated()), id: \.offset) { _, o in
                                HStack(spacing: 8) {
                                    Image(systemName: "arrow.triangle.branch")
                                        .font(.system(size: 10))
                                        .foregroundStyle(palette.text3)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(o.label)
                                            .font(.system(size: 11.5, weight: .medium))
                                            .foregroundStyle(palette.text)
                                            .lineLimit(1)
                                        Text(PathUtil.pretty(URL(fileURLWithPath: o.targetPath)))
                                            .font(.system(size: 10))
                                            .foregroundStyle(palette.text3)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                    Spacer(minLength: 8)
                                    Text(model.t("runtime.result.\(o.result.rawValue)") == "runtime.result.\(o.result.rawValue)" ? o.result.rawValue : model.t("runtime.result.\(o.result.rawValue)"))
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(palette.text2)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.raised))
                            }
                            ForEach(items) { b in
                                HStack(spacing: 8) {
                                    Image(systemName: "shield.lefthalf.filled")
                                        .font(.system(size: 10))
                                        .foregroundStyle(palette.amber)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(b.name)
                                            .font(.system(size: 11.5, weight: .medium))
                                            .foregroundStyle(palette.text)
                                            .lineLimit(1)
                                        Text(PathUtil.pretty(URL(fileURLWithPath: b.path)))
                                            .font(.system(size: 10))
                                            .foregroundStyle(palette.text3)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                    Spacer(minLength: 8)
                                    Text(L10n.guardReason(b.reason, model.lang))
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(palette.amber)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.raised))
                            }
                        }
                    }
                    .frame(maxHeight: 130)
                }
                let fdaSkipped = items.filter { $0.reason == .permissionDenied }.count
                if fdaSkipped > 0 {
                    HStack(spacing: 8) {
                        Text(model.tf("result.fdaHint", fdaSkipped))
                            .font(.system(size: 10.5))
                            .foregroundStyle(palette.amber)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 6)
                        Button {
                            model.openSystemSettingsFullDiskAccess()
                        } label: { Text(model.t("uninstall.unreadableBtn")) }
                            .buttonStyle(OrbitButtonStyle(kind: .small, palette: palette))
                            .fixedSize()
                    }
                    .padding(.top, 6)
                }
                let adminSkipped = items.filter { $0.reason == .adminRequired }.count
                if adminSkipped > 0 {
                    HStack(spacing: 8) {
                        Text(model.tf("result.adminHint", adminSkipped))
                            .font(.system(size: 10.5))
                            .foregroundStyle(palette.amber)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 6)
                        Button {
                            model.openAppManagementSettings()
                        } label: { Text(model.t("settings.appMgmtOpen")) }
                            .buttonStyle(OrbitButtonStyle(kind: .small, palette: palette))
                            .fixedSize()
                    }
                    .padding(.top, 6)
                }
            }
        }
    }

    // MARK: Actions

    private var actionRow: some View {
        HStack(spacing: 8) {
            if isRolledBack || isAborted || isPartial {
                Button {
                    model.exportAuditInteractive()
                } label: { Text(model.t("result.exportDiag")) }
                    .buttonStyle(OrbitButtonStyle(kind: .smallGhost, palette: palette))
            }
            Spacer(minLength: 4)
            if isRolledBack || isAborted {
                Button {
                    model.dismissResult(action: "history")
                } label: { Text(model.t("result.views")) }
                    .buttonStyle(OrbitButtonStyle(kind: .ghost, palette: palette))
                Button {
                    model.dismissResult(action: ctx.kind == .uninstall ? "replan" : "done")
                } label: { Text(ctx.kind == .uninstall ? model.t("result.replan") : model.t("result.continueClean")) }
                    .buttonStyle(OrbitButtonStyle(kind: .primary, palette: palette))
            } else {
                if isPartial {
                    Button {
                        model.dismissResult(action: "history")
                    } label: { Text(model.t("result.views")) }
                        .buttonStyle(OrbitButtonStyle(kind: .ghost, palette: palette))
                }
                if ctx.kind == .uninstall, !model.residualRecheckItems.isEmpty {
                    Button {
                        model.dismissResult(action: "history")
                    } label: { Text(model.t("result.views")) }
                        .buttonStyle(OrbitButtonStyle(kind: .ghost, palette: palette))
                    Button {
                        model.dismissResult(action: "residual")
                    } label: { Text(model.t("result.continueClean")) }
                        .buttonStyle(OrbitButtonStyle(kind: .primary, palette: palette))
                        .keyboardShortcut(.defaultAction)
                    Button {
                        model.dismissResult(action: "done")
                    } label: { Text(model.t("result.done")) }
                        .buttonStyle(OrbitButtonStyle(kind: .ghost, palette: palette))
                } else {
                    if ctx.kind == .uninstall && !isPartial {
                        Button {
                            model.dismissResult(action: "history")
                        } label: { Text(model.t("result.views")) }
                            .buttonStyle(OrbitButtonStyle(kind: .ghost, palette: palette))
                    }
                    Button {
                        model.dismissResult(action: "done")
                    } label: { Text(model.t("result.done")) }
                        .buttonStyle(OrbitButtonStyle(kind: .primary, palette: palette))
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
    }
}
