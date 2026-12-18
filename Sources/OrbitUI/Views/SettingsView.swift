import SwiftUI
import OrbitKit
import OrbitCore

// MARK: - Settings

public struct SettingsView: View {
    public var model: AppModel
    public var palette: OrbitPalette
    @State private var showRoots = false

    public init(model: AppModel, palette: OrbitPalette) {
        self.model = model
        self.palette = palette
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                PageHeader(title: model.t("settings.title"), subtitle: model.t("settings.subtitle"), palette: palette)
                    .padding(.bottom, 4)
                generalCard
                filesCard
                safetyCard
                licenseCard
                privacyCard
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 22)
            .frame(maxWidth: 860, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.hidden)
    }

    // MARK: Row helper

    private func setRow<Control: View>(_ title: String, _ desc: String, @ViewBuilder control: () -> Control) -> some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(palette.text)
                Text(desc)
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            control()
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 13)
    }

    private func rowDivider() -> some View {
        Rectangle().fill(palette.stroke.opacity(0.6)).frame(height: 1).padding(.horizontal, 18)
    }

    // MARK: General

    private var generalCard: some View {
        VStack(spacing: 0) {
            setRow(model.t("settings.appearance"), model.t("settings.appearanceDesc")) {
                OrbitSegmented(options: [
                    (AppAppearance.dark, model.t("settings.dark")),
                    (AppAppearance.light, model.t("settings.light")),
                    (AppAppearance.system, model.t("settings.system"))
                ], selection: Binding(get: { model.settings.appearance }, set: { model.settings.appearance = $0 }), palette: palette)
            }
            rowDivider()
            setRow(model.t("settings.language"), model.t("settings.languageDesc")) {
                OrbitSegmented(options: [
                    (AppLanguage.zh, "简体中文"),
                    (AppLanguage.en, "English")
                ], selection: Binding(get: { model.settings.language }, set: { model.settings.language = $0 }), palette: palette)
            }
            rowDivider()
            setRow(model.t("settings.menuBar"), model.t("settings.menuBarDesc")) {
                OrbitToggle(isOn: Binding(get: { model.settings.menuBarWidget }, set: { model.settings.menuBarWidget = $0 }), palette: palette)
            }
            rowDivider()
            setRow(model.t("settings.reduceMotion"), model.t("settings.reduceMotionDesc")) {
                OrbitToggle(isOn: Binding(get: { model.settings.reduceMotion }, set: { model.settings.reduceMotion = $0 }), palette: palette)
            }
        }
        .glassCard(palette: palette, padding: 0)
    }

    // MARK: Large files defaults

    private var filesCard: some View {
        VStack(spacing: 0) {
            setRow(model.t("settings.threshold"), model.t("settings.thresholdDesc")) {
                HStack(spacing: 8) {
                    OrbitTag(text: model.thresholdLabel, color: palette.cyan, palette: palette)
                    Button {
                        model.promptCustomThreshold()
                    } label: { Text(model.t("files.customThreshold")) }
                        .buttonStyle(OrbitButtonStyle(kind: .small, palette: palette))
                }
                .fixedSize()
            }
            rowDivider()
            setRow(model.t("settings.scanRoots"), String(format: model.t("settings.scanRootsDesc"), model.settings.scanRoots.count)) {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) { showRoots.toggle() }
                } label: { Text(model.tf("settings.manage", model.settings.scanRoots.count)) }
                    .buttonStyle(OrbitButtonStyle(kind: .small, palette: palette))
            }
            if showRoots {
                VStack(spacing: 6) {
                    ForEach(model.settings.scanRoots, id: \.self) { root in
                        HStack(spacing: 8) {
                            Image(systemName: "folder")
                                .font(.system(size: 10.5))
                                .foregroundStyle(palette.text3)
                            Text(PathUtil.pretty(URL(fileURLWithPath: PathUtil.expand(root))))
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(palette.text)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 8)
                            Button {
                                model.removeScanRoot(root)
                            } label: { Text(model.t("settings.remove")) }
                                .buttonStyle(OrbitButtonStyle(kind: .smallGhost, palette: palette))
                                .fixedSize()
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.raised))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(palette.stroke, lineWidth: 1))
                    }
                    HStack {
                        Button {
                            model.addScanRootInteractive()
                        } label: { Text(model.t("settings.addRoot")) }
                            .buttonStyle(OrbitButtonStyle(kind: .small, palette: palette))
                        Spacer()
                    }
                    .padding(.top, 2)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 12)
            }
        }
        .glassCard(palette: palette, padding: 0)
    }

    // MARK: Safety

    private var safetyCard: some View {
        VStack(spacing: 0) {
            setRow(model.t("settings.deleteMode"), model.t("settings.deleteModeDesc")) {
                OrbitTag(text: model.t("settings.unrecoverable"), color: palette.red, palette: palette)
            }
            rowDivider()
            setRow(model.t("settings.fda"), model.hasFullDiskAccess ? model.t("settings.fdaOn") : model.t("settings.fdaOff")) {
                if model.hasFullDiskAccess {
                    OrbitTag(text: model.t("settings.fdaGranted"), color: palette.green, palette: palette)
                } else {
                    Button {
                        model.openSystemSettingsFullDiskAccess()
                    } label: { Text(model.t("settings.fdaDenied")) }
                        .buttonStyle(OrbitButtonStyle(kind: .small, palette: palette))
                }
            }
            rowDivider()
            setRow(model.t("settings.deepClean"), model.t("settings.deepCleanDesc")) {
                OrbitToggle(isOn: Binding(get: { model.settings.deepCleanEnabled }, set: { enabled in
                    model.settings.deepCleanEnabled = enabled
                    if let app = model.selectedApp { model.loadPlan(for: app) }
                }), palette: palette)
            }
            rowDivider()
            setRow(model.t("settings.whitelist"), model.t("settings.whitelistDesc")) {
                Button {
                    model.sheet = .whitelist
                } label: { Text(model.tf("settings.manage", model.settings.whitelist.count)) }
                    .buttonStyle(OrbitButtonStyle(kind: .small, palette: palette))
            }
            rowDivider()
            setRow(model.t("settings.audit"), model.t("settings.auditDesc")) {
                Button {
                    model.exportAuditInteractive()
                } label: { Text(model.t("settings.exportAudit")) }
                    .buttonStyle(OrbitButtonStyle(kind: .small, palette: palette))
            }
        }
        .glassCard(palette: palette, padding: 0)
    }

    // MARK: License

    private var licenseCard: some View {
        VStack(spacing: 0) {
            licenseSummaryRow
            rowDivider()
            expireRow
            rowDivider()
            devicesRow
            rowDivider()
            buyRow
            rowDivider()
            setRow(model.t("settings.analytics"), model.t("settings.analyticsDesc")) {
                OrbitToggle(isOn: Binding(get: { model.settings.analyticsEnabled }, set: { model.settings.analyticsEnabled = $0 }), palette: palette)
            }
            rowDivider()
            versionRow
        }
        .glassCard(palette: palette, padding: 0)
    }

    private var licenseSummaryRow: some View {
        let state = model.license.state
        return setRow(model.t("settings.license"), licenseSummaryDesc) {
            switch state {
            case .trial(let days, _):
                OrbitTag(text: model.tf("settings.licenseTagTrial", days), color: palette.amber, palette: palette)
            case .licensed:
                OrbitTag(text: model.t("settings.licenseTagLicensed"), color: palette.green, palette: palette)
            case .expired:
                OrbitTag(text: model.t("settings.licenseTagExpired"), color: palette.red, palette: palette)
            }
        }
    }

    private var licenseSummaryDesc: String {
        switch model.license.state {
        case .trial: return model.t("settings.licenseDescTrial")
        case .licensed: return model.t("settings.licenseDescLicensed")
        case .expired: return model.t("settings.licenseDescExpired")
        }
    }

    private var expireRow: some View {
        let date = DateText.timestamp(model.license.expiresAt, language: model.lang)
        let desc: String
        switch model.license.state {
        case .trial: desc = model.tf("settings.expireTrial", date)
        case .licensed: desc = model.t("settings.expireLicensed")
        case .expired: desc = model.tf("settings.expireExpired", date)
        }
        return setRow(model.t("settings.expire"), desc) { EmptyView() }
    }

    private var devicesRow: some View {
        let desc = model.license.state.isLicensed ? model.t("settings.devicesLicensed") : model.t("settings.devicesTrial")
        return setRow(model.t("settings.devices"), desc) { EmptyView() }
    }

    private var buyRow: some View {
        setRow(model.t("settings.buy"), model.t("settings.buyDesc")) {
            HStack(spacing: 8) {
                Button {
                    model.sheet = .activation
                } label: { Text(model.t("settings.offline")) }
                    .buttonStyle(OrbitButtonStyle(kind: .small, palette: palette))
                Button {
                    model.restorePurchase()
                } label: { Text(model.t("settings.restore")) }
                    .buttonStyle(OrbitButtonStyle(kind: .small, palette: palette))
                if !model.license.state.isLicensed {
                    Button {
                        model.sheet = .paywall
                    } label: { Text(model.t("settings.buyNow")) }
                        .buttonStyle(OrbitButtonStyle(kind: .primary, palette: palette))
                }
            }
            .fixedSize()
        }
    }

    private var versionRow: some View {
        setRow(model.t("settings.version"), model.t("settings.versionDesc")) {
            Button {
                model.checkUpdates()
            } label: { Text(model.t("settings.checkUpdate")) }
                .buttonStyle(OrbitButtonStyle(kind: .smallGhost, palette: palette))
        }
    }

    // MARK: Privacy

    private var privacyCard: some View {
        VStack(spacing: 0) {
            setRow(model.t("settings.legal"), model.t("settings.legalDesc")) {
                Button {
                    model.sheet = .legal
                } label: { Text(model.t("settings.legalBtn")) }
                    .buttonStyle(OrbitButtonStyle(kind: .small, palette: palette))
            }
            rowDivider()
            setRow(model.t("settings.privacy"), model.t("settings.deviceUnbind")) {
                Text("OrbitClean 1.0.0")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(palette.text3)
            }
        }
        .glassCard(palette: palette, padding: 0)
    }
}
