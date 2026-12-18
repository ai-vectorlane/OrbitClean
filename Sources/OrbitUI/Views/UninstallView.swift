import SwiftUI
import OrbitKit
import OrbitCore

// MARK: - Uninstall

public struct UninstallView: View {
    public var model: AppModel
    public var palette: OrbitPalette

    public init(model: AppModel, palette: OrbitPalette) {
        self.model = model
        self.palette = palette
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            if !model.appUnreadable.isEmpty {
                unreadableBanner
            }
            HStack(alignment: .top, spacing: 16) {
                appListCard
                    .frame(width: 268)
                detailCard
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxHeight: .infinity)
        }
        .padding(.horizontal, 28)
        .padding(.top, 22)
        .padding(.bottom, 22)
    }

    // MARK: Header

    private var header: some View {
        PageHeader(title: model.t("uninstall.title"), subtitle: model.t("uninstall.subtitle"), palette: palette) {
            HStack(spacing: 8) {
                OrbitChip(text: model.t("uninstall.chip.all"), active: model.appFilter == .all, palette: palette) {
                    model.appFilter = .all
                }
                OrbitChip(text: model.t("uninstall.chip.unused"), active: model.appFilter == .unused, palette: palette) {
                    model.appFilter = .unused
                }
                OrbitChip(text: model.t("uninstall.chip.largest"), active: model.appFilter == .largest, palette: palette) {
                    model.appFilter = .largest
                }
                OrbitChip(text: "\(model.t("uninstall.chip.orphans")) \(model.orphans.count)", active: false, palette: palette) {
                    model.navigate(.orphans)
                }
            }
            .fixedSize()
        }
    }

    // MARK: Sort & unreadable notice

    private var sortRow: some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.up.arrow.down")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(palette.text3)
            Menu {
                ForEach(AppSort.allCases, id: \.self) { s in
                    Button {
                        model.appSort = s
                    } label: {
                        if model.appSort == s {
                            Label(model.t("sort.\(s.rawValue)"), systemImage: "checkmark")
                        } else {
                            Text(model.t("sort.\(s.rawValue)"))
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text("\(model.t("sort.label")) · \(model.t("sort.\(model.appSort.rawValue)"))")
                        .foregroundStyle(palette.text2)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(palette.text3)
                }
                .font(.system(size: 10.5, weight: .medium))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("\(model.t("sort.label")): \(model.t("sort.\(model.appSort.rawValue)"))")
            Spacer(minLength: 0)
            Text(model.tf("uninstall.appCount", model.filteredApps.count))
                .font(.system(size: 10.5))
                .foregroundStyle(palette.text3)
        }
        .padding(.horizontal, 2)
    }

    private var unreadableBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.trianglebadge.exclamationmark")
                .font(.system(size: 11))
                .foregroundStyle(palette.amber)
            Text(String(format: model.t("uninstall.unreadable"), model.appUnreadable.count))
                .font(.system(size: 11.5))
                .foregroundStyle(palette.amber)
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

    // MARK: Left list

    private var appListCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            OrbitSearchField(placeholder: model.t("uninstall.searchApp"),
                             text: Binding(get: { model.appQuery }, set: { model.appQuery = $0 }),
                             palette: palette)
            sortRow
            if model.filteredApps.isEmpty {
                Spacer()
                Text(model.appsLoaded ? model.t("uninstall.noMatch") : model.t("dash.analyzing"))
                    .font(.system(size: 12))
                    .foregroundStyle(palette.text2)
                    .frame(maxWidth: .infinity)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(model.filteredApps) { app in
                            appRow(app)
                        }
                    }
                }
                .scrollIndicators(.visible)
            }
        }
        .padding(12)
        .frame(maxHeight: .infinity, alignment: .top)
        .glassCard(palette: palette, radius: OrbitMetrics.cardRadius, padding: 0)
        .overlay(alignment: .top) { EmptyView() }
    }

    private func appRow(_ app: AppRecord) -> some View {
        let selected = model.selectedAppID == app.id
        return Button {
            model.selectApp(app.id)
        } label: {
            HStack(spacing: 10) {
                AppIconBadge(app: app, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(app.displayName)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(app.isProtected ? palette.text3 : palette.text)
                            .lineLimit(1)
                        if app.isRunning {
                            Circle().fill(palette.green).frame(width: 6, height: 6)
                        }
                    }
                    Text(app.bundleID ?? app.bundleURL.lastPathComponent)
                        .font(.system(size: 10.5))
                        .foregroundStyle(palette.text3)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 4)
                if app.isProtected {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(palette.text3)
                } else {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(ByteFormat.size(app.totalSize))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(palette.text2)
                            .monospacedDigit()
                        if app.residueSize > 0 {
                            Text("+\(ByteFormat.size(app.residueSize))")
                                .font(.system(size: 9.5))
                                .foregroundStyle(palette.violet)
                                .monospacedDigit()
                        }
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected ? palette.violet.opacity(0.16) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(selected ? palette.violet.opacity(0.45) : Color.clear, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Right detail

    private var detailCard: some View {
        Group {
            if let plan = model.plan, !model.planLoading {
                planDetail(plan)
            } else if model.planLoading {
                VStack {
                    Spacer()
                    ProgressView().controlSize(.small)
                    Text(model.t("dash.analyzing"))
                        .font(.system(size: 12))
                        .foregroundStyle(palette.text2)
                        .padding(.top, 8)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack {
                    Spacer()
                    Image(systemName: "square.stack.3d.up")
                        .font(.system(size: 26, weight: .light))
                        .foregroundStyle(palette.text3)
                    Text(model.t("uninstall.selectHint"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(palette.text2)
                        .padding(.top, 10)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: OrbitMetrics.cardRadius, style: .continuous)
                .fill(palette.raised)
        )
        .overlay(
            RoundedRectangle(cornerRadius: OrbitMetrics.cardRadius, style: .continuous)
                .stroke(palette.stroke, lineWidth: 1)
        )
        .overlay(
            RoundedRectangle(cornerRadius: OrbitMetrics.cardRadius, style: .continuous)
                .stroke(LinearGradient(colors: [Color.white.opacity(palette.isDark ? 0.10 : 0.6), .clear], startPoint: .top, endPoint: .bottom), lineWidth: 1)
                .allowsHitTesting(false)
        )
    }

    private func planDetail(_ plan: RemovalPlan) -> some View {
        let app = plan.app
        return VStack(spacing: 0) {
            detailHeader(app: app, plan: plan)
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 12)

            if !plan.deepCounts.isEmpty {
                deepStrip(plan.deepCounts)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 10)
            }

            guardStrip(plan: plan)
                .padding(.horizontal, 20)
                .padding(.bottom, 12)

            Divider().overlay(palette.stroke)

            planScroll(plan)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider().overlay(palette.stroke)

            detailFooter(plan)
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
        }
    }

    private func detailHeader(app: AppRecord, plan: RemovalPlan) -> some View {
        HStack(alignment: .center, spacing: 14) {
            AppIconBadge(app: app, size: 46)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(app.displayName)
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(palette.text)
                        .lineLimit(1)
                    OrbitTag(text: L10n.source(app.source, model.lang),
                             color: app.source == .appStore ? palette.cyan : palette.violet, palette: palette)
                    if app.isRunning {
                        OrbitTag(text: "●", color: palette.green, palette: palette)
                    }
                }
                Text(metaLine(app))
                    .font(.system(size: 11))
                    .foregroundStyle(palette.text3)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 10)
            VStack(alignment: .trailing, spacing: 3) {
                Text(ByteFormat.size(app.totalSize))
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(palette.text)
                Text("\(model.t("uninstall.bodyLabel")) \(ByteFormat.size(app.bundleSize)) + \(model.lang == .zh ? "残留" : "residue") \(ByteFormat.size(app.residueSize))")
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.text2)
                    .monospacedDigit()
                    .lineLimit(1)
            }
        }
    }

    private func metaLine(_ app: AppRecord) -> String {
        var parts: [String] = []
        if let bid = app.bundleID { parts.append(bid) }
        if let v = app.version { parts.append("v\(v)") }
        if let last = app.lastUsed {
            let est = app.lastUsedEstimated ? " (\(model.t("uninstall.estimateLastUsed")))" : ""
            parts.append("\(model.t("uninstall.lastUsed")) \(DateText.relative(last, language: model.lang))\(est)")
        }
        return parts.joined(separator: " · ")
    }

    private func deepStrip(_ c: DeepCounts) -> some View {
        HStack(spacing: 8) {
            Text(model.t("uninstall.deep"))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(palette.text2)
            if c.extensions > 0 { deepChip(model.t("uninstall.deep.ext"), c.extensions, auth: false) }
            if c.launchAgents > 0 { deepChip(model.t("uninstall.deep.agent"), c.launchAgents, auth: false) }
            if c.launchDaemons > 0 { deepChip(model.t("uninstall.deep.daemon"), c.launchDaemons, auth: false) }
            if c.loginItems > 0 { deepChip(model.t("uninstall.deep.login"), c.loginItems, auth: false) }
            if c.screenSavers > 0 { deepChip(model.t("uninstall.deep.saver"), c.screenSavers, auth: false) }
            if c.systemExtensions > 0 { deepChip(model.t("uninstall.deep.sysExt"), c.systemExtensions, auth: true) }
            if c.privilegedHelpers > 0 { deepChip(model.t("uninstall.deep.helper"), c.privilegedHelpers, auth: true) }
            if c.selectedAuth > 0 {
                Text(model.tf("uninstall.deep.auth", c.selectedAuth))
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.amber)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.raised))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(palette.stroke, lineWidth: 1))
    }

    private func deepChip(_ title: String, _ n: Int, auth: Bool) -> some View {
        HStack(spacing: 4) {
            Text(title).font(.system(size: 10.5)).foregroundStyle(auth ? palette.amber : palette.text2)
            Text("\(n)").font(.system(size: 11, weight: .semibold)).foregroundStyle(auth ? palette.amber : palette.text).monospacedDigit()
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(Capsule().fill(auth ? palette.amber.opacity(0.12) : palette.raised2))
        .overlay(Capsule().stroke(auth ? palette.amber.opacity(0.3) : palette.stroke, lineWidth: 0.8))
    }

    private func guardStrip(plan: RemovalPlan) -> some View {
        let blocked = plan.items.filter { $0.isDenied }.count
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: "checkmark.shield")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(palette.green)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                (
                    Text(model.t("uninstall.guardOn")).foregroundColor(palette.green).fontWeight(.semibold)
                    + Text(" · \(model.t("uninstall.guardSummary"))")
                    + (blocked > 0 ? Text(" · " + model.tf("uninstall.guardBlocked", blocked)).foregroundColor(palette.amber) : Text(""))
                )
                .font(.system(size: 11.5))
                .foregroundStyle(palette.text2)
                .fixedSize(horizontal: false, vertical: true)
                Text(model.t("uninstall.guardHealth"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.text3)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.green.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(palette.green.opacity(0.22), lineWidth: 1))
    }

    // Plan grouping

    private var normalItems: [ResidueItem] {
        guard let plan = model.plan else { return [] }
        return plan.items.filter { !$0.isMandatory && $0.confidence != .low }
    }

    private var lowItems: [ResidueItem] {
        guard let plan = model.plan else { return [] }
        return plan.items.filter { !$0.isMandatory && $0.category != .application && $0.confidence == .low }
    }

    private var grouped: [(FileCategory, [ResidueItem])] {
        let items = normalItems
        var order: [FileCategory] = []
        for cat in FileCategory.allCases where items.contains(where: { $0.category == cat }) { order.append(cat) }
        return order.map { cat in (cat, items.filter { $0.category == cat }) }
    }

    private func planScroll(_ plan: RemovalPlan) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(model.t("uninstall.planTitle"))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(palette.text)
                    Spacer()
                    Text(model.tf("uninstall.planSub", plan.items.count))
                        .font(.system(size: 11))
                        .foregroundStyle(palette.text3)
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)

                ForEach(grouped, id: \.0) { cat, items in
                    groupView(cat: cat, items: items)
                        .padding(.horizontal, 14)
                }

                if !lowItems.isEmpty {
                    lowZone
                        .padding(.horizontal, 14)
                        .padding(.top, 4)
                }
            }
            .padding(.bottom, 14)
        }
        .scrollIndicators(.hidden)
    }

    private func groupView(cat: FileCategory, items: [ResidueItem]) -> some View {
        let collapsed = model.collapsedGroups.contains(cat)
        let locked = items.allSatisfy { $0.isDenied || $0.isShared }
        let sum = items.reduce(Int64(0)) { $0 + $1.size }
        return VStack(spacing: 0) {
            Button {
                if !locked { model.toggleGroup(cat) }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(palette.text3)
                        .frame(width: 10)
                    Text(L10n.category(cat, model.lang))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(palette.text2)
                        .lineLimit(1)
                    Text("\(items.count) \(model.t("history.items"))")
                        .font(.system(size: 10.5))
                        .foregroundStyle(palette.text3)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(palette.raised2))
                    Spacer(minLength: 6)
                    Text(ByteFormat.size(sum))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(palette.text2)
                        .monospacedDigit()
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !collapsed {
                VStack(spacing: 2) {
                    ForEach(items) { item in
                        itemRow(item)
                    }
                }
                .padding(.bottom, 4)
            }
        }
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(palette.raised.opacity(0.55)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(palette.stroke.opacity(0.7), lineWidth: 1))
    }

    private func itemRow(_ item: ResidueItem) -> some View {
        let locked = item.isMandatory || item.isDenied || item.isShared
        return HStack(alignment: .center, spacing: 10) {
            OrbitCheckbox(isOn: item.isSelected && !item.isDenied, disabled: locked, palette: palette) {
                model.togglePlanItem(item.id)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.url.lastPathComponent)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(item.isDenied ? palette.text3 : palette.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if item.isMandatory {
                        OrbitTag(text: model.t("uninstall.bodyLabel"), color: palette.violet, palette: palette)
                    }
                    if item.isShared {
                        OrbitTag(text: model.t("uninstall.sharedBadge"), color: palette.amber, palette: palette)
                    }
                    if item.isDenied {
                        OrbitTag(text: model.t("uninstall.blockedBadge"), color: palette.red, palette: palette)
                    }
                    if item.isReg && !item.isDenied {
                        OrbitTag(text: model.t("uninstall.regBadge"), color: palette.cyan, palette: palette)
                    }
                    if item.requiresAuthorization && !item.isDenied {
                        OrbitTag(text: model.t("uninstall.authBadge"), color: palette.amber, palette: palette)
                    }
                }
                Text(itemSubtitle(item))
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.text3)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Text(item.isMandatory ? model.t("uninstall.bodyLabel") : ByteFormat.size(item.size))
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(palette.text2)
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
            ConfidenceBadge(confidence: item.confidence, palette: palette, lang: model.lang)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(item.isSelected && !item.isDenied ? palette.violet.opacity(0.07) : Color.clear)
        )
    }

    private func itemSubtitle(_ item: ResidueItem) -> String {
        var s = PathUtil.pretty(item.url)
        if case .denied(let reason) = item.guardVerdict {
            s += " · \(model.t("uninstall.blockedBadge"))：\(model.guardReasonText(reason))"
        }
        if let note = item.note, !note.isEmpty {
            s += " · \(noteText(note))"
        }
        return s
    }

    private func noteText(_ key: String) -> String {
        let translated = model.t(key)
        return translated == key ? key : translated
    }

    private var lowZone: some View {
        let selectable = lowItems.contains { !$0.isDenied && !$0.isShared }
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(model.t("uninstall.lowHead"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(palette.amber)
                Spacer(minLength: 6)
                Button {
                    model.selectLowConfidencePlanItems()
                } label: { Text(model.t("uninstall.lowSelectAll")) }
                    .buttonStyle(OrbitButtonStyle(kind: .small, palette: palette))
                    .disabled(!selectable)
                    .opacity(selectable ? 1 : 0.5)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            ForEach(lowItems) { item in
                itemRow(item)
            }
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(palette.amber.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(palette.amber.opacity(0.25), lineWidth: 1))
    }

    private func detailFooter(_ plan: RemovalPlan) -> some View {
        let app = plan.app
        let selected = plan.selectedCount
        let regs = plan.runtimeSelectedCount
        let total = plan.totalSize
        let canExec = model.canExecute
        return HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                (
                    Text(model.t("uninstall.selected") + " ")
                    + Text("\(selected)").foregroundColor(palette.text).fontWeight(.semibold)
                    + Text(" \(model.t("uninstall.itemsUnit"))")
                    + (regs > 0 ? Text(" · \(model.t("uninstall.willUnbind")) \(regs) \(model.t("uninstall.runtimeUnit"))") : Text(""))
                    + Text(" · \(model.t("uninstall.willDelete")) ")
                    + Text(ByteFormat.size(total)).foregroundColor(palette.amber).fontWeight(.semibold)
                    + Text("（\(model.t("uninstall.totalPrefix")) \(ByteFormat.size(app.totalSize))）")
                )
                .font(.system(size: 12))
                .foregroundStyle(palette.text2)
                .monospacedDigit()
                .lineLimit(1)
                Text(model.t("uninstall.footerNote"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.text3)
                    .lineLimit(1)
                    .minimumScaleFactor(0.88)
            }
            Spacer(minLength: 8)
            Button {
                model.requestUninstall()
            } label: {
                Text(canExec ? "\(model.t("uninstall.btn")) · \(ByteFormat.size(total))" : model.t("uninstall.btnBuy"))
            }
            .buttonStyle(OrbitButtonStyle(kind: canExec ? .primary : .secondary, palette: palette))
            .disabled(selected == 0 || model.planLoading)
            .opacity(selected == 0 ? 0.5 : 1)
            .fixedSize()
        }
    }
}
