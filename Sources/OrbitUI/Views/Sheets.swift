import SwiftUI
import AppKit
import OrbitKit
import OrbitCore

// MARK: - Shared pieces

struct WarnBox: View {
    var text: String
    var palette: OrbitPalette

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(palette.red)
                .padding(.top, 1)
            Text(text)
                .font(.system(size: 11.5))
                .foregroundStyle(palette.isDark ? Color(hex: "#FFB3C0") : palette.red)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(palette.red.opacity(palette.isDark ? 0.10 : 0.08)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(palette.red.opacity(0.30), lineWidth: 1))
    }
}

struct ModalRowsBox<Content: View>: View {
    var palette: OrbitPalette
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            content()
        }
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(palette.raised.opacity(0.6)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(palette.stroke, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct ModalRow: View {
    var label: String
    var value: String
    var valueColor: Color?
    var palette: OrbitPalette

    var body: some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(palette.text2)
                .lineLimit(1)
            Spacer(minLength: 8)
            Text(value)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(valueColor ?? palette.text)
                .monospacedDigit()
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .overlay(alignment: .bottom) {
            Rectangle().fill(palette.stroke.opacity(0.5)).frame(height: 1)
        }
    }
}

struct CheckBullet: View {
    var text: String
    var color: Color?
    var palette: OrbitPalette

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Circle()
                .fill(color ?? palette.green)
                .frame(width: 5, height: 5)
                .padding(.top, 5)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(color ?? palette.text2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2.5)
    }
}

// MARK: - Confirm: uninstall

struct FdaNotice: View {
    var text: String
    var palette: OrbitPalette

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "lock.trianglebadge.exclamationmark")
                .font(.system(size: 11))
                .foregroundStyle(palette.amber)
                .padding(.top, 1)
            Text(text)
                .font(.system(size: 11.5))
                .foregroundStyle(palette.amber)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.amber.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(palette.amber.opacity(0.26), lineWidth: 1))
    }
}

struct ConfirmUninstallSheet: View {
    var model: AppModel
    var palette: OrbitPalette

    var body: some View {
        if let plan = model.plan {
            let app = plan.app
            let selected = plan.selectedItems
            let residues = selected.filter { $0.category != .application }
            let lowCount = residues.filter { $0.confidence == .low }.count
            let rows = categorySums(plan)
            ModalContainer(palette: palette, width: 480) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(model.tf("confirm.title", app.displayName, residues.count))
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(palette.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(ByteFormat.size(plan.totalSize))
                        .font(.system(size: 28, weight: .semibold, design: .rounded))
                        .foregroundStyle(palette.amber)
                        .monospacedDigit()
                        .padding(.top, 8)
                    Text(model.tf("confirm.deleteCount", residues.count) + (lowCount > 0 ? model.tf("confirm.withLow", lowCount) : ""))
                        .font(.system(size: 12))
                        .foregroundStyle(palette.text2)
                        .padding(.top, 2)
                        .padding(.bottom, 12)

                    if !rows.isEmpty {
                        ModalRowsBox(palette: palette) {
                            ForEach(rows, id: \.0) { cat, size in
                                ModalRow(label: L10n.category(cat, model.lang), value: ByteFormat.size(size), palette: palette)
                            }
                        }
                        .padding(.bottom, 12)
                    }

                    WarnBox(text: model.t("confirm.warn"), palette: palette)
                        .padding(.bottom, 10)

                    if model.selectedPlanItemsNeedingFDA > 0 {
                        FdaNotice(text: model.tf("confirm.fdaSkip", model.selectedPlanItemsNeedingFDA), palette: palette)
                            .padding(.bottom, 10)
                    }

                    VStack(alignment: .leading, spacing: 0) {
                        if plan.runtimeSelectedCount > 0 {
                            CheckBullet(text: model.tf("confirm.unbind", plan.runtimeSelectedCount), palette: palette)
                        }
                        if plan.authSelectedCount > 0 {
                            CheckBullet(text: model.tf("confirm.auth", plan.authSelectedCount), color: palette.amber, palette: palette)
                        }
                        CheckBullet(text: model.t("confirm.verify"), palette: palette)
                        let blocked = plan.items.filter { $0.isDenied }.count
                        CheckBullet(text: (blocked > 0 ? model.tf("confirm.guardBlocked", blocked) : "") + model.t("confirm.guard"), palette: palette)
                        CheckBullet(text: licenseLine, palette: palette)
                    }
                    .padding(.bottom, 14)

                    HStack(spacing: 10) {
                        Spacer()
                        Button { model.sheet = nil } label: { Text(model.t("confirm.cancel")) }
                            .buttonStyle(OrbitButtonStyle(kind: .secondary, palette: palette))
                            .keyboardShortcut(.cancelAction)
                        Button { model.confirmUninstallAndRun() } label: { Text(model.t("confirm.ok")) }
                            .buttonStyle(OrbitButtonStyle(kind: .danger, palette: palette))
                    }
                }
            }
        }
    }

    private var licenseLine: String {
        switch model.license.state {
        case .trial(let days, _): return model.tf("confirm.trial", days)
        case .licensed: return model.t("confirm.licensed")
        case .expired: return model.t("settings.licenseTagExpired")
        }
    }

    private func categorySums(_ plan: RemovalPlan) -> [(FileCategory, Int64)] {
        var sums: [FileCategory: Int64] = [:]
        var order: [FileCategory] = []
        for item in plan.selectedItems where item.category != .application {
            if sums[item.category] == nil { order.append(item.category) }
            sums[item.category, default: 0] += item.size
        }
        return order.map { ($0, sums[$0] ?? 0) }
    }
}

// MARK: - Confirm: large files

struct ConfirmFilesSheet: View {
    var model: AppModel
    var palette: OrbitPalette

    var body: some View {
        let selected = model.selectedFiles
        let total = model.selectedFilesBytes
        let top = Array(selected.prefix(4))
        ModalContainer(palette: palette, width: 480) {
            VStack(alignment: .leading, spacing: 0) {
                Text(model.tf("confirm.filesTitle", selected.count))
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(palette.text)
                Text(ByteFormat.size(total))
                    .font(.system(size: 28, weight: .semibold, design: .rounded))
                    .foregroundStyle(palette.amber)
                    .monospacedDigit()
                    .padding(.top, 8)
                    .padding(.bottom, 12)

                ModalRowsBox(palette: palette) {
                    ForEach(top) { f in
                        ModalRow(label: f.name, value: ByteFormat.size(f.size), palette: palette)
                    }
                    if selected.count > top.count {
                        ModalRow(label: "…", value: "+\(selected.count - top.count) \(model.t("history.items"))", palette: palette)
                    }
                }
                .padding(.bottom, 10)

                ModalRowsBox(palette: palette) {
                    ForEach(kindSums(selected), id: \.0) { kind, size in
                        ModalRow(label: L10n.kind(kind, model.lang), value: "\(kindCount(selected, kind)) \(model.t("history.items")) · \(ByteFormat.size(size))", palette: palette)
                    }
                }
                .padding(.bottom, 12)

                WarnBox(text: model.t("confirm.warn"), palette: palette)
                    .padding(.bottom, 10)

                if model.selectedFilesNeedingFDA > 0 {
                    FdaNotice(text: model.tf("confirm.fdaSkip", model.selectedFilesNeedingFDA), palette: palette)
                        .padding(.bottom, 10)
                }

                VStack(alignment: .leading, spacing: 0) {
                    CheckBullet(text: model.t("confirm.filesBullets"), palette: palette)
                    CheckBullet(text: licenseLine, palette: palette)
                }
                .padding(.bottom, 14)

                HStack(spacing: 10) {
                    Spacer()
                    Button { model.sheet = nil } label: { Text(model.t("confirm.cancel")) }
                        .buttonStyle(OrbitButtonStyle(kind: .secondary, palette: palette))
                        .keyboardShortcut(.cancelAction)
                    Button { model.confirmDeleteFilesAndRun() } label: { Text(model.t("confirm.ok")) }
                        .buttonStyle(OrbitButtonStyle(kind: .danger, palette: palette))
                }
            }
        }
    }

    private var licenseLine: String {
        switch model.license.state {
        case .trial(let days, _): return model.tf("confirm.trial", days)
        case .licensed: return model.t("confirm.licensed")
        case .expired: return model.t("settings.licenseTagExpired")
        }
    }

    private func kindSums(_ files: [LargeFile]) -> [(FileKind, Int64)] {
        var sums: [FileKind: Int64] = [:]
        var order: [FileKind] = []
        for f in files {
            if sums[f.kind] == nil { order.append(f.kind) }
            sums[f.kind, default: 0] += f.size
        }
        return order.map { ($0, sums[$0] ?? 0) }
    }

    private func kindCount(_ files: [LargeFile], _ kind: FileKind) -> Int {
        files.filter { $0.kind == kind }.count
    }
}

// MARK: - Confirm: orphans

struct ConfirmOrphansSheet: View {
    var model: AppModel
    var palette: OrbitPalette

    var body: some View {
        let selected = model.selectedOrphans
        ModalContainer(palette: palette, width: 480) {
            VStack(alignment: .leading, spacing: 0) {
                Text(model.t("confirm.orphansTitle"))
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(palette.text)
                Text(ByteFormat.size(model.selectedOrphansBytes))
                    .font(.system(size: 28, weight: .semibold, design: .rounded))
                    .foregroundStyle(palette.amber)
                    .monospacedDigit()
                    .padding(.top, 8)
                Text("\(selected.count) \(model.t("history.items")) · \(model.t("orphans.delete"))")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.text2)
                    .padding(.top, 2)
                    .padding(.bottom, 12)

                ModalRowsBox(palette: palette) {
                    ForEach(Array(selected.prefix(6))) { o in
                        ModalRow(label: o.name, value: ByteFormat.size(o.size), palette: palette)
                    }
                    if selected.count > 6 {
                        ModalRow(label: "…", value: "+\(selected.count - 6) \(model.t("history.items"))", palette: palette)
                    }
                }
                .padding(.bottom, 12)

                WarnBox(text: model.t("confirm.warn"), palette: palette)
                    .padding(.bottom, 10)

                if model.selectedOrphansNeedingFDA > 0 {
                    FdaNotice(text: model.tf("confirm.fdaSkip", model.selectedOrphansNeedingFDA), palette: palette)
                        .padding(.bottom, 10)
                }

                VStack(alignment: .leading, spacing: 0) {
                    CheckBullet(text: model.t("confirm.orphansBullets"), palette: palette)
                    CheckBullet(text: model.t("confirm.verify"), palette: palette)
                    CheckBullet(text: licenseLine, palette: palette)
                }
                .padding(.bottom, 14)

                HStack(spacing: 10) {
                    Spacer()
                    Button { model.sheet = nil } label: { Text(model.t("confirm.cancel")) }
                        .buttonStyle(OrbitButtonStyle(kind: .secondary, palette: palette))
                        .keyboardShortcut(.cancelAction)
                    Button { model.confirmDeleteOrphansAndRun() } label: { Text(model.t("confirm.ok")) }
                        .buttonStyle(OrbitButtonStyle(kind: .danger, palette: palette))
                }
            }
        }
    }

    private var licenseLine: String {
        switch model.license.state {
        case .trial(let days, _): return model.tf("confirm.trial", days)
        case .licensed: return model.t("confirm.licensed")
        case .expired: return model.t("settings.licenseTagExpired")
        }
    }
}

// MARK: - Paywall

struct PaywallSheet: View {
    var model: AppModel
    var palette: OrbitPalette

    var body: some View {
        let expired = model.license.state.isExpired
        ModalContainer(palette: palette, width: 440) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: expired ? "lock.fill" : "sparkles")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(expired ? palette.amber : palette.cyan)
                    Text(expired ? model.t("pay.titleExpired") : model.t("pay.title"))
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(palette.text)
                }
                Text(model.t("pay.price"))
                    .font(.system(size: 38, weight: .semibold, design: .rounded))
                    .foregroundStyle(palette.text)
                    .padding(.top, 10)
                Text(model.t("pay.sub"))
                    .font(.system(size: 12.5))
                    .foregroundStyle(palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
                    .padding(.bottom, 14)

                if expired {
                    VStack(alignment: .leading, spacing: 0) {
                        CheckBullet(text: model.t("pay.expiredWarn"), color: palette.amber, palette: palette)
                        CheckBullet(text: model.t("pay.expiredBullet"), palette: palette)
                        CheckBullet(text: model.t("pay.expiredBullet2"), palette: palette)
                    }
                    .padding(.bottom, 12)
                } else if case .trial(let days, _) = model.license.state {
                    VStack(alignment: .leading, spacing: 0) {
                        CheckBullet(text: model.tf("pay.trialBullet", days), palette: palette)
                        CheckBullet(text: model.t("pay.trialBullet2"), palette: palette)
                    }
                    .padding(.bottom, 12)
                }

                HStack(spacing: 8) {
                    Button { model.sheet = nil } label: { Text(model.t("pay.later")) }
                        .buttonStyle(OrbitButtonStyle(kind: .ghost, palette: palette))
                    Spacer(minLength: 4)
                    Button { model.sheet = .activation } label: { Text(model.t("pay.enterCode")) }
                        .buttonStyle(OrbitButtonStyle(kind: .secondary, palette: palette))
                    Button {
                        if let url = URL(string: "https://orbitclean.app/buy") {
                            NSWorkspace.shared.open(url)
                        }
                    } label: { Text(model.t("pay.buy")) }
                        .buttonStyle(OrbitButtonStyle(kind: .primary, palette: palette))
                }
            }
        }
    }
}

// MARK: - Activation

struct ActivationSheet: View {
    var model: AppModel
    var palette: OrbitPalette
    @State private var code: String = ""

    var body: some View {
        ModalContainer(palette: palette, width: 480) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "key.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(palette.violet)
                    Text(model.t("act.title"))
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(palette.text)
                }
                Text(model.t("act.desc"))
                    .font(.system(size: 12.5))
                    .foregroundStyle(palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
                    .padding(.bottom, 12)

                TextField(model.t("act.placeholder"), text: $code, prompt: Text(model.t("act.placeholder")).foregroundColor(palette.text3))
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(palette.text)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.inputBg))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(palette.stroke2, lineWidth: 1))

                HStack(spacing: 8) {
                    Button {
                        code = LicenseManager.demoActivationCode
                    } label: { Text(model.t("act.demoFill")) }
                        .buttonStyle(OrbitButtonStyle(kind: .smallGhost, palette: palette))
                    Spacer()
                }
                .padding(.top, 8)
                .padding(.bottom, 10)

                CheckBullet(text: model.t("act.bullet"), palette: palette)
                    .padding(.bottom, 14)

                HStack(spacing: 10) {
                    Spacer()
                    Button {
                        model.sheet = nil
                    } label: { Text(model.t("act.cancel")) }
                        .buttonStyle(OrbitButtonStyle(kind: .secondary, palette: palette))
                        .keyboardShortcut(.cancelAction)
                    Button {
                        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
                        if trimmed.isEmpty {
                            model.showToast(model.t("act.empty"))
                        } else {
                            model.activate(code: trimmed)
                        }
                    } label: { Text(model.t("act.confirm")) }
                        .buttonStyle(OrbitButtonStyle(kind: .primary, palette: palette))
                }
            }
        }
    }
}

// MARK: - Licensed info

struct LicensedInfoSheet: View {
    var model: AppModel
    var palette: OrbitPalette

    var body: some View {
        ModalContainer(palette: palette, width: 420) {
            VStack(alignment: .leading, spacing: 0) {
                ZStack {
                    Circle()
                        .fill(LinearGradient(colors: [palette.green.opacity(0.35), palette.cyan.opacity(0.2)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .overlay(Circle().stroke(Color.white.opacity(0.22), lineWidth: 1))
                    Image(systemName: "checkmark")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(palette.text)
                }
                .frame(width: 50, height: 50)
                .padding(.bottom, 12)

                Text(model.t("pay.licensedTitle"))
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(palette.text)
                Text(model.t("pay.licensedSub"))
                    .font(.system(size: 12))
                    .foregroundStyle(palette.text2)
                    .padding(.top, 4)
                    .padding(.bottom, 14)

                ModalRowsBox(palette: palette) {
                    ModalRow(label: model.t("pay.rowType"), value: model.t("pay.rowTypeValue"), palette: palette)
                    ModalRow(label: model.t("pay.rowDevices"), value: model.t("pay.rowDevicesValue"), palette: palette)
                    ModalRow(label: model.t("pay.rowValid"), value: model.t("pay.rowValidValue"), valueColor: palette.green, palette: palette)
                    ModalRow(label: model.t("pay.rowVerify"), value: model.t("pay.rowVerifyValue"), palette: palette)
                }
                .padding(.bottom, 14)

                HStack {
                    Spacer()
                    Button { model.sheet = nil } label: { Text(model.t("pay.done")) }
                        .buttonStyle(OrbitButtonStyle(kind: .primary, palette: palette))
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
    }
}

// MARK: - Whitelist

struct WhitelistSheet: View {
    var model: AppModel
    var palette: OrbitPalette
    @State private var input: String = ""

    var body: some View {
        ModalContainer(palette: palette, width: 500) {
            VStack(alignment: .leading, spacing: 0) {
                Text(model.t("settings.whitelist"))
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(palette.text)
                Text(model.t("settings.whitelistDesc"))
                    .font(.system(size: 12))
                    .foregroundStyle(palette.text2)
                    .padding(.top, 4)
                    .padding(.bottom, 12)

                HStack(spacing: 8) {
                    TextField("", text: $input, prompt: Text(model.t("settings.whitelistAddPlaceholder")).foregroundColor(palette.text3))
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(palette.text)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.inputBg))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(palette.stroke, lineWidth: 1))
                        .onSubmit { add() }
                    Button { add() } label: { Text(model.t("settings.add")) }
                        .buttonStyle(OrbitButtonStyle(kind: .small, palette: palette))
                }
                .padding(.bottom, 12)

                if model.settings.whitelist.isEmpty {
                    Text(model.t("settings.whitelistEmpty"))
                        .font(.system(size: 12))
                        .foregroundStyle(palette.text3)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 22)
                } else {
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(model.settings.whitelist, id: \.self) { path in
                                HStack(spacing: 8) {
                                    Image(systemName: "shield")
                                        .font(.system(size: 11))
                                        .foregroundStyle(palette.cyan)
                                    Text(path)
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .foregroundStyle(palette.text)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer(minLength: 8)
                                    Button {
                                        model.removeWhitelist(path)
                                    } label: { Text(model.t("settings.remove")) }
                                        .buttonStyle(OrbitButtonStyle(kind: .smallGhost, palette: palette))
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.raised))
                                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(palette.stroke, lineWidth: 1))
                            }
                        }
                    }
                    .frame(maxHeight: 200)
                }

                HStack {
                    Spacer()
                    Button { model.sheet = nil } label: { Text(model.t("settings.close")) }
                        .buttonStyle(OrbitButtonStyle(kind: .secondary, palette: palette))
                        .keyboardShortcut(.cancelAction)
                }
                .padding(.top, 14)
            }
        }
    }

    private func add() {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        model.addWhitelist(trimmed)
        input = ""
    }
}

// MARK: - Interrupted transaction

struct InterruptedSheet: View {
    var model: AppModel
    var palette: OrbitPalette
    var txnID: String
    var count: Int

    var body: some View {
        ModalContainer(palette: palette, width: 460) {
            VStack(alignment: .leading, spacing: 0) {
                ZStack {
                    Circle()
                        .fill(palette.amber.opacity(0.18))
                        .overlay(Circle().stroke(palette.amber.opacity(0.4), lineWidth: 1))
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(palette.amber)
                }
                .frame(width: 46, height: 46)
                .padding(.bottom, 12)

                Text(model.t("interrupted.title"))
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(palette.text)
                Text(model.tf("interrupted.body", count, String(txnID.prefix(8))))
                    .font(.system(size: 12.5))
                    .foregroundStyle(palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
                    .padding(.bottom, 14)

                HStack(spacing: 10) {
                    Spacer()
                    Button {
                        model.sheet = nil
                        if !model.pendingInterruptions.isEmpty {
                            model.showToast(model.t("interrupted.later"))
                        }
                    } label: { Text(model.t("interrupted.later")) }
                        .buttonStyle(OrbitButtonStyle(kind: .ghost, palette: palette))
                    Button {
                        model.rollbackInterrupted(txnID: txnID)
                    } label: { Text(model.t("interrupted.rollback")) }
                        .buttonStyle(OrbitButtonStyle(kind: .primary, palette: palette))
                }
            }
        }
    }
}


// MARK: - License & privacy

struct LegalSheet: View {
    var model: AppModel
    var palette: OrbitPalette

    var body: some View {
        ModalContainer(palette: palette, width: 560) {
            VStack(alignment: .leading, spacing: 0) {
                Text(model.t("legal.title"))
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(palette.text)
                    .padding(.bottom, 12)
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(model.t("legal.eulaTitle"))
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(palette.text)
                            Text(model.t("legal.eulaBody"))
                                .font(.system(size: 11.5))
                                .foregroundStyle(palette.text2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        VStack(alignment: .leading, spacing: 5) {
                            Text(model.t("legal.privacyTitle"))
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(palette.text)
                            Text(model.t("legal.privacyBody"))
                                .font(.system(size: 11.5))
                                .foregroundStyle(palette.text2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(palette.raised))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(palette.stroke, lineWidth: 1))
                }
                .frame(maxHeight: 300)
                HStack {
                    Button {
                        if let url = URL(string: "https://orbitclean.app/privacy") { NSWorkspace.shared.open(url) }
                    } label: { Text(model.t("settings.privacyPolicy")) }
                        .buttonStyle(OrbitButtonStyle(kind: .smallGhost, palette: palette))
                    Spacer()
                    Button { model.sheet = nil } label: { Text(model.t("legal.close")) }
                        .buttonStyle(OrbitButtonStyle(kind: .secondary, palette: palette))
                        .keyboardShortcut(.cancelAction)
                }
                .padding(.top, 14)
            }
        }
    }
}
