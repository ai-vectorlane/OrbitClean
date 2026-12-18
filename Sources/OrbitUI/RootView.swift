import SwiftUI
import OrbitKit
import OrbitCore

// MARK: - Root view (app shell)

public struct RootView: View {
    public var model: AppModel
    @Environment(\.colorScheme) private var systemScheme

    public init(model: AppModel) {
        self.model = model
    }

    private var preferredScheme: ColorScheme? {
        switch model.settings.appearance {
        case .dark: return .dark
        case .light: return .light
        case .system: return nil
        }
    }

    public var body: some View {
        let palette = model.palette(for: systemScheme)
        ZStack {
            OrbitBackground(palette: palette).ignoresSafeArea()

            HStack(spacing: 0) {
                sidebar(palette)
                VStack(spacing: 0) {
                    topBar(palette)
                    if model.trialBannerVisible {
                        trialBanner(palette)
                    }
                    Rectangle().fill(palette.stroke.opacity(0.6)).frame(height: 1)
                    content(palette)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }

            if model.sheet != nil {
                Color.black.opacity(palette.isDark ? 0.55 : 0.28)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { dismissBackdrop() }
                    .transition(.opacity)
                    .zIndex(40)
                sheetOverlay(palette)
                    .zIndex(50)
                    .transition(.opacity)
            }

            if model.executing {
                ExecOverlay(model: model, palette: palette)
                    .zIndex(60)
            }

            if model.executing, let app = model.pendingForceQuitApp {
                forceQuitLayer(app: app, palette: palette)
                    .zIndex(70)
            }

            if model.executing, let retryCount = model.pendingFDAPrompt {
                fdaPromptLayer(retryCount: retryCount, palette: palette)
                    .zIndex(75)
            }

            if let toast = model.toast {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        OrbitToastView(message: toast, palette: palette)
                            .padding(.trailing, 24)
                            .padding(.bottom, 22)
                    }
                }
                .allowsHitTesting(false)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .zIndex(80)
            }
        }
        .animation(.easeOut(duration: 0.18), value: model.toast)
        .animation(.easeOut(duration: 0.18), value: model.sheet?.id)
        .animation(.easeOut(duration: 0.2), value: model.executing)
        .preferredColorScheme(preferredScheme)
        .task { await model.bootstrap() }
    }

    private func dismissBackdrop() {
        guard let s = model.sheet else { return }
        switch s {
        case .confirmUninstall: model.sheet = nil
        case .confirmFiles: model.sheet = nil
        case .confirmOrphans: model.sheet = nil
        case .activation: model.sheet = nil
        case .whitelist: model.sheet = nil
        case .legal: model.sheet = nil
        case .licensedInfo: model.sheet = nil
        case .paywall: model.sheet = nil
        case .result: break
        case .interrupted: break
        }
    }

    /// Non-blocking, dismissible notice shown once on the expiry day (FR-PRO-05).
    private func trialBanner(_ palette: OrbitPalette) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "clock.badge.exclamationmark")
                .font(.system(size: 11.5))
                .foregroundStyle(palette.amber)
            Text(model.t("banner.trialToday"))
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(palette.text)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button {
                model.sheet = .paywall
            } label: {
                Text(model.t("banner.trialTodayCta"))
            }
            .buttonStyle(OrbitButtonStyle(kind: .small, palette: palette))
            .fixedSize()
            Button {
                model.dismissTrialBanner()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(palette.text3)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(model.t("banner.dismiss"))
            .accessibilityLabel(model.t("banner.dismiss"))
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 8)
        .background(palette.amber.opacity(palette.isDark ? 0.09 : 0.12))
        .overlay(alignment: .bottom) { Rectangle().fill(palette.amber.opacity(0.22)).frame(height: 1) }
    }

    /// Force-quit consent shown when a running app ignores the graceful quit for 5 seconds.
    private func forceQuitLayer(app: String, palette: OrbitPalette) -> some View {
        ZStack {
            Color.black.opacity(palette.isDark ? 0.62 : 0.34)
                .ignoresSafeArea()
            ModalContainer(palette: palette, width: 430) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 17))
                            .foregroundStyle(palette.amber)
                        Text(model.t("forceQuit.title"))
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(palette.text)
                    }
                    Text(model.tf("forceQuit.desc", app))
                        .font(.system(size: 12.5))
                        .foregroundStyle(palette.text2)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Spacer(minLength: 0)
                        Button {
                            model.respondForceQuit(false)
                        } label: { Text(model.t("forceQuit.cancel")) }
                            .buttonStyle(OrbitButtonStyle(kind: .ghost, palette: palette))
                            .keyboardShortcut(.cancelAction)
                        Button {
                            model.respondForceQuit(true)
                        } label: { Text(model.t("forceQuit.confirm")) }
                            .buttonStyle(OrbitButtonStyle(kind: .danger, palette: palette))
                    }
                    .padding(.top, 4)
                }
            }
        }
    }

    /// Full Disk Access recovery prompt shown mid-transaction when a protected item is denied.
    private func fdaPromptLayer(retryCount: Int, palette: OrbitPalette) -> some View {
        ZStack {
            Color.black.opacity(palette.isDark ? 0.62 : 0.34)
                .ignoresSafeArea()
            ModalContainer(palette: palette, width: 480) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        Image(systemName: "lock.trianglebadge.exclamationmark")
                            .font(.system(size: 17))
                            .foregroundStyle(palette.amber)
                        Text(model.t("fda.title"))
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(palette.text)
                    }
                    Text(retryCount > 0 ? model.t("fda.promptRetryDesc") : model.t("fda.promptDesc"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(palette.text2)
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(model.t("fda.step1"))
                        Text(model.t("fda.step2"))
                        Text(model.t("fda.step3"))
                    }
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.text3)
                    .fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(model.t("fda.addHint"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(palette.text2)
                            .fixedSize(horizontal: false, vertical: true)
                        Button {
                            model.revealAppInFinder()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "folder")
                                    .font(.system(size: 10.5))
                                Text(model.t("fda.btnReveal"))
                                    .font(.system(size: 11.5, weight: .medium))
                            }
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(palette.cyan)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.raised))
                    HStack(spacing: 8) {
                        Button {
                            model.respondPermissionPrompt(.skip)
                        } label: { Text(model.t("fda.btnSkip")) }
                            .buttonStyle(OrbitButtonStyle(kind: .ghost, palette: palette))
                            .keyboardShortcut(.cancelAction)
                        Spacer(minLength: 0)
                        Button {
                            model.openFullDiskAccessFromPrompt()
                        } label: { Text(model.t("fda.btnOpen")) }
                            .buttonStyle(OrbitButtonStyle(kind: .secondary, palette: palette))
                        Button {
                            model.respondPermissionPrompt(.retry)
                        } label: { Text(model.t("fda.btnContinue")) }
                            .buttonStyle(OrbitButtonStyle(kind: .primary, palette: palette))
                    }
                    .padding(.top, 4)
                }
            }
        }
    }

    // MARK: Sidebar

    private func sidebar(_ palette: OrbitPalette) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                brandMark(palette)
                VStack(alignment: .leading, spacing: 1) {
                    Text("OrbitClean")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.text)
                    Text(model.t("brand.sub"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(palette.text2)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.top, 18)
            .padding(.bottom, 18)

            Text(model.t("nav.workbench"))
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(palette.text3)
                .padding(.horizontal, 18)
                .padding(.bottom, 6)

            navItem(.dashboard, icon: "circle.grid.cross", palette: palette, badge: 0)
            navItem(.uninstall, icon: "square.stack.3d.up", palette: palette, badge: model.apps.filter { !$0.isProtected }.count)
            navItem(.files, icon: "chart.bar.doc.horizontal", palette: palette, badge: 0)
            navItem(.orphans, icon: "circle.hexagongrid", palette: palette, badge: model.orphans.count)
            navItem(.history, icon: "clock.arrow.circlepath", palette: palette, badge: 0)

            Text(model.t("nav.prefs"))
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(palette.text3)
                .padding(.horizontal, 18)
                .padding(.top, 16)
                .padding(.bottom, 6)

            navItem(.settings, icon: "gearshape", palette: palette, badge: 0)

            Spacer(minLength: 12)

            TrialCardView(model: model, palette: palette)
                .padding(.horizontal, 12)
                .padding(.bottom, 14)
        }
        .frame(width: OrbitMetrics.sidebarWidth)
        .background(
            ZStack {
                palette.sidebar
                if palette.isDark {
                    LinearGradient(colors: [Color.white.opacity(0.03), Color.clear], startPoint: .top, endPoint: .bottom)
                }
            }
            .ignoresSafeArea()
        )
        .overlay(alignment: .trailing) {
            Rectangle().fill(palette.stroke.opacity(0.7)).frame(width: 1).ignoresSafeArea()
        }
    }

    private func brandMark(_ palette: OrbitPalette) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(LinearGradient(colors: [palette.cyan, palette.violet, palette.magenta], startPoint: .topLeading, endPoint: .bottomTrailing))
            Circle()
                .stroke(Color.white.opacity(0.85), lineWidth: 1.4)
                .frame(width: 16, height: 16)
            Circle()
                .fill(Color.white)
                .frame(width: 5, height: 5)
            Circle()
                .fill(Color.white.opacity(0.9))
                .frame(width: 3, height: 3)
                .offset(x: 7, y: -7)
        }
        .frame(width: 32, height: 32)
        .shadow(color: palette.violet.opacity(0.5), radius: 8, y: 2)
    }

    private func navItem(_ page: NavPage, icon: String, palette: OrbitPalette, badge: Int) -> some View {
        let active = model.nav == page
        let titleKey: String
        switch page {
        case .dashboard: titleKey = "nav.dashboard"
        case .uninstall: titleKey = "nav.uninstall"
        case .files: titleKey = "nav.files"
        case .orphans: titleKey = "nav.orphans"
        case .history: titleKey = "nav.history"
        case .settings: titleKey = "nav.settings"
        }
        return Button {
            model.navigate(page)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(active ? palette.cyan : palette.text2)
                    .frame(width: 22, height: 22)
                Text(model.t(titleKey))
                    .font(.system(size: 12.5, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? palette.text : palette.text2)
                Spacer(minLength: 4)
                if badge > 0 {
                    Text("\(badge)")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(active ? palette.text : palette.text2)
                        .monospacedDigit()
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(active ? palette.violet.opacity(0.4) : palette.raised2))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(active ? AnyShapeStyle(LinearGradient(colors: [palette.cyan.opacity(0.14), palette.violet.opacity(0.18)], startPoint: .leading, endPoint: .trailing)) : AnyShapeStyle(Color.clear))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(active ? palette.violet.opacity(0.3) : Color.clear, lineWidth: 1)
            )
            .overlay(alignment: .leading) {
                if active {
                    Capsule().fill(LinearGradient(colors: [palette.cyan, palette.violet], startPoint: .top, endPoint: .bottom))
                        .frame(width: 2.5, height: 16)
                        .offset(x: -1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
        .padding(.vertical, 2)
    }

    // MARK: Top bar

    private func topBar(_ palette: OrbitPalette) -> some View {
        HStack(spacing: 14) {
            OrbitSearchField(placeholder: model.t("top.search"),
                             text: Binding(get: { model.globalQuery }, set: { model.globalQuery = $0 }),
                             palette: palette, showShortcut: true) {
                model.submitGlobalSearch()
            }
            .frame(maxWidth: 420)

            Spacer(minLength: 12)

            HStack(spacing: 7) {
                Circle().fill(palette.green).frame(width: 6, height: 6)
                Text("\(model.t("top.release")) \(model.reclaimableText)")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(palette.text2)
                    .monospacedDigit()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Capsule().fill(palette.raised))
            .overlay(Capsule().stroke(palette.stroke, lineWidth: 1))

            ZStack {
                Circle()
                    .fill(LinearGradient(colors: [palette.cyan.opacity(0.7), palette.violet.opacity(0.8)], startPoint: .topLeading, endPoint: .bottomTrailing))
                Text(L10n.userInitial)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color.white)
            }
            .frame(width: 28, height: 28)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
    }

    // MARK: Content

    @ViewBuilder
    private func content(_ palette: OrbitPalette) -> some View {
        switch model.nav {
        case .dashboard:
            DashboardView(model: model, palette: palette)
        case .uninstall:
            UninstallView(model: model, palette: palette)
        case .files:
            LargeFilesView(model: model, palette: palette)
        case .orphans:
            OrphansView(model: model, palette: palette)
        case .history:
            HistoryView(model: model, palette: palette)
        case .settings:
            SettingsView(model: model, palette: palette)
        }
    }

    // MARK: Sheets

    @ViewBuilder
    private func sheetOverlay(_ palette: OrbitPalette) -> some View {
        switch model.sheet {
        case .confirmUninstall:
            ConfirmUninstallSheet(model: model, palette: palette)
        case .confirmFiles:
            ConfirmFilesSheet(model: model, palette: palette)
        case .confirmOrphans:
            ConfirmOrphansSheet(model: model, palette: palette)
        case .result(let report, let ctx):
            ResultSheet(model: model, palette: palette, report: report, ctx: ctx)
        case .paywall:
            PaywallSheet(model: model, palette: palette)
        case .activation:
            ActivationSheet(model: model, palette: palette)
        case .licensedInfo:
            LicensedInfoSheet(model: model, palette: palette)
        case .whitelist:
            WhitelistSheet(model: model, palette: palette)
        case .legal:
            LegalSheet(model: model, palette: palette)
        case .interrupted(let txnID, let count):
            InterruptedSheet(model: model, palette: palette, txnID: txnID, count: count)
        case nil:
            EmptyView()
        }
    }
}
