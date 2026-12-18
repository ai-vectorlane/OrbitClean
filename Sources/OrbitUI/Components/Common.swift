import SwiftUI
import OrbitKit

// MARK: - Background

public struct OrbitBackground: View {
    public var palette: OrbitPalette
    public init(palette: OrbitPalette) { self.palette = palette }

    public var body: some View {
        ZStack {
            palette.bg
            if palette.isDark {
                GeometryReader { geo in
                    ZStack {
                        RadialGradient(colors: [palette.violet.opacity(0.22), .clear], center: UnitPoint(x: 0.78, y: -0.08), startRadius: 10, endRadius: 520)
                        RadialGradient(colors: [palette.cyan.opacity(0.13), .clear], center: UnitPoint(x: 0.12, y: 1.08), startRadius: 10, endRadius: 460)
                        RadialGradient(colors: [palette.magenta.opacity(0.10), .clear], center: UnitPoint(x: 0.96, y: 0.86), startRadius: 10, endRadius: 380)
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                }
            } else {
                LinearGradient(colors: [Color(hex: "#F8FAFF"), Color(hex: "#EEF2FA")], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
        .ignoresSafeArea()
    }
}

// MARK: - Glass card

public struct GlassCardModifier: ViewModifier {
    var radius: CGFloat = OrbitMetrics.cardRadius
    var padding: CGFloat = 18
    var palette: OrbitPalette
    var hoverable: Bool = false
    @State private var hovering = false

    public func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(palette.raised)
                    .background(
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .fill(LinearGradient(colors: [Color.white.opacity(palette.isDark ? 0.055 : 0.55), Color.white.opacity(palette.isDark ? 0.012 : 0.25)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .stroke(palette.stroke, lineWidth: 1)
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .stroke(LinearGradient(colors: [Color.white.opacity(palette.isDark ? 0.10 : 0.7), Color.clear], startPoint: .top, endPoint: .bottom), lineWidth: 1)
                    .allowsHitTesting(false)
            )
            .shadow(color: Color.black.opacity(palette.isDark ? 0.25 : 0.06), radius: hovering ? 14 : 0, y: hovering ? 6 : 0)
            .offset(y: hoverable && hovering ? -2 : 0)
            .animation(.easeOut(duration: 0.18), value: hovering)
            .onHover { h in if hoverable { hovering = h } }
    }
}

extension View {
    public func glassCard(palette: OrbitPalette, radius: CGFloat = OrbitMetrics.cardRadius, padding: CGFloat = 18, hoverable: Bool = false) -> some View {
        modifier(GlassCardModifier(radius: radius, padding: padding, palette: palette, hoverable: hoverable))
    }
}

// MARK: - Buttons

public enum OrbitButtonKind {
    case primary, danger, secondary, ghost, dangerOutline, small, smallGhost
}

public struct OrbitButtonStyle: ButtonStyle {
    public var kind: OrbitButtonKind
    public var palette: OrbitPalette
    @Environment(\.isEnabled) private var isEnabled

    public init(kind: OrbitButtonKind, palette: OrbitPalette) {
        self.kind = kind; self.palette = palette
    }

    public func makeBody(configuration: Configuration) -> some View {
        let isSmall = kind == .small || kind == .smallGhost || kind == .small
        let isGhost = kind == .ghost || kind == .smallGhost
        let isDanger = kind == .danger || kind == .dangerOutline || kind == .small && false
        let isPrimary = kind == .primary
        let fontSize: CGFloat = isSmall ? 12 : 13
        let hPad: CGFloat = isSmall ? 12 : 18
        let vPad: CGFloat = isSmall ? 7 : 10

        configuration.label
            .font(.system(size: fontSize, weight: isPrimary || isDanger ? .semibold : .medium))
            .foregroundStyle(foreground(isPrimary: isPrimary, isDanger: isDanger, isGhost: isGhost))
            .padding(.horizontal, hPad)
            .padding(.vertical, vPad)
            .background(
                RoundedRectangle(cornerRadius: OrbitMetrics.controlRadius, style: .continuous)
                    .fill(fill(isPrimary: isPrimary, isDanger: isDanger, isGhost: isGhost))
            )
            .overlay(
                RoundedRectangle(cornerRadius: OrbitMetrics.controlRadius, style: .continuous)
                    .stroke(border(isPrimary: isPrimary, isDanger: isDanger, isGhost: isGhost), lineWidth: 1)
            )
            .shadow(color: isPrimary ? palette.violet.opacity(isEnabled ? 0.35 : 0) : (isDanger ? palette.red.opacity(isEnabled ? 0.25 : 0) : .clear), radius: 14, y: 2)
            .opacity(isEnabled ? 1 : 0.45)
            .scaleEffect(configuration.isPressed && isEnabled ? 0.98 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.8), value: configuration.isPressed)
            .contentShape(Rectangle())
    }

    private func foreground(isPrimary: Bool, isDanger: Bool, isGhost: Bool) -> Color {
        if isPrimary { return palette.isDark ? .white : .white }
        if isDanger { return palette.isDark ? Color(hex: "#FFD6DC") : .white }
        if isGhost { return palette.text2 }
        return palette.text
    }
    private func fill(isPrimary: Bool, isDanger: Bool, isGhost: Bool) -> AnyShapeStyle {
        if isPrimary {
            return AnyShapeStyle(LinearGradient(colors: [palette.cyan.opacity(0.22), palette.violet.opacity(0.30), palette.magenta.opacity(0.22)], startPoint: .leading, endPoint: .trailing))
        }
        if isDanger {
            return AnyShapeStyle(palette.red.opacity(palette.isDark ? 0.22 : 0.92))
        }
        if isGhost { return AnyShapeStyle(Color.clear) }
        return AnyShapeStyle(palette.raised2)
    }
    private func border(isPrimary: Bool, isDanger: Bool, isGhost: Bool) -> AnyShapeStyle {
        if isPrimary {
            return AnyShapeStyle(LinearGradient(colors: [palette.cyan.opacity(0.8), palette.violet.opacity(0.85), palette.magenta.opacity(0.8)], startPoint: .leading, endPoint: .trailing))
        }
        if isDanger { return AnyShapeStyle(palette.red.opacity(0.75)) }
        if isGhost { return AnyShapeStyle(palette.stroke) }
        return AnyShapeStyle(palette.stroke2)
    }
}

// MARK: - Tags / chips / badges

public struct OrbitTag: View {
    public var text: String
    public var color: Color
    public var palette: OrbitPalette
    public var filled: Bool = false
    public init(text: String, color: Color, palette: OrbitPalette, filled: Bool = false) {
        self.text = text; self.color = color; self.palette = palette; self.filled = filled
    }
    public var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .lineLimit(1)
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(Capsule().fill(color.opacity(filled ? 0.22 : 0.10)))
            .overlay(Capsule().stroke(color.opacity(0.28), lineWidth: 0.8))
    }
}

public struct OrbitChip: View {
    public var text: String
    public var active: Bool
    public var palette: OrbitPalette
    public var action: () -> Void
    @State private var hovering = false

    public init(text: String, active: Bool, palette: OrbitPalette, action: @escaping () -> Void) {
        self.text = text; self.active = active; self.palette = palette; self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Text(text)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(active ? palette.text : palette.text2)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(
                    Capsule().fill(active ? AnyShapeStyle(LinearGradient(colors: [palette.cyan.opacity(0.20), palette.violet.opacity(0.26)], startPoint: .leading, endPoint: .trailing)) : AnyShapeStyle(palette.raised))
                )
                .overlay(
                    Capsule().stroke(active ? AnyShapeStyle(LinearGradient(colors: [palette.cyan.opacity(0.65), palette.violet.opacity(0.65)], startPoint: .leading, endPoint: .trailing)) : AnyShapeStyle(palette.stroke), lineWidth: 1)
                )
                .overlay(Capsule().stroke(hovering ? palette.stroke2 : Color.clear, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

public struct ConfidenceBadge: View {
    public var confidence: Confidence
    public var palette: OrbitPalette
    public var lang: AppLanguage
    public init(confidence: Confidence, palette: OrbitPalette, lang: AppLanguage) {
        self.confidence = confidence; self.palette = palette; self.lang = lang
    }
    private var color: Color {
        switch confidence {
        case .high: return palette.green
        case .medium: return palette.amber
        case .low: return palette.text3
        }
    }
    public var body: some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 5, height: 5)
            Text(L10n.confidence(confidence, lang)).font(.system(size: 10.5, weight: .medium)).foregroundStyle(color)
        }
        .fixedSize()
    }
}

public struct OrbitToggle: View {
    @Binding public var isOn: Bool
    public var palette: OrbitPalette
    public init(isOn: Binding<Bool>, palette: OrbitPalette) {
        self._isOn = isOn; self.palette = palette
    }
    public var body: some View {
        Button {
            withAnimation(.easeOut(duration: 0.18)) { isOn.toggle() }
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule().fill(isOn ? AnyShapeStyle(LinearGradient(colors: [palette.cyan.opacity(0.8), palette.violet.opacity(0.9)], startPoint: .leading, endPoint: .trailing)) : AnyShapeStyle(palette.raised2))
                    .overlay(Capsule().stroke(isOn ? palette.violet.opacity(0.5) : palette.stroke, lineWidth: 1))
                    .frame(width: 38, height: 22)
                Circle().fill(Color.white.opacity(isOn ? 0.98 : 0.75)).frame(width: 16, height: 16).padding(3)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Toggle")
        .accessibilityValue(isOn ? "on" : "off")
    }
}

public struct OrbitSegmented<T: Hashable>: View {
    public var options: [(value: T, label: String)]
    @Binding public var selection: T
    public var palette: OrbitPalette

    public init(options: [(T, String)], selection: Binding<T>, palette: OrbitPalette) {
        self.options = options.map { (value: $0.0, label: $0.1) }
        self._selection = selection
        self.palette = palette
    }
    public var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, opt in
                Button {
                    withAnimation(.easeOut(duration: 0.16)) { selection = opt.value }
                } label: {
                    Text(opt.label)
                        .font(.system(size: 11.5, weight: selection == opt.value ? .semibold : .regular))
                        .foregroundStyle(selection == opt.value ? palette.text : palette.text2)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(selection == opt.value ? palette.raised2 : Color.clear)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .stroke(selection == opt.value ? palette.stroke2 : Color.clear, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.raised))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(palette.stroke, lineWidth: 1))
    }
}

// MARK: - Search field

public struct OrbitSearchField: View {
    public var placeholder: String
    @Binding public var text: String
    public var palette: OrbitPalette
    public var onSubmit: (() -> Void)? = nil
    public var showShortcut: Bool = false
    @FocusState private var focused: Bool
    @State private var hovering = false

    public init(placeholder: String, text: Binding<String>, palette: OrbitPalette, showShortcut: Bool = false, onSubmit: (() -> Void)? = nil) {
        self.placeholder = placeholder; self._text = text; self.palette = palette
        self.showShortcut = showShortcut; self.onSubmit = onSubmit
    }

    public var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 11.5)).foregroundStyle(palette.text3)
            TextField("", text: $text, prompt: Text(placeholder).foregroundColor(palette.text3))
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(palette.text)
                .focused($focused)
                .onSubmit { onSubmit?() }
            if showShortcut && !focused && text.isEmpty {
                Text("⌘K")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(palette.text3)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4).fill(palette.raised2))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: OrbitMetrics.controlRadius, style: .continuous).fill(palette.inputBg))
        .overlay(RoundedRectangle(cornerRadius: OrbitMetrics.controlRadius, style: .continuous).stroke(focused ? palette.violet.opacity(0.65) : (hovering ? palette.stroke2 : palette.stroke), lineWidth: focused ? 1.5 : 1))
        .onHover { hovering = $0 }
        .onReceive(NotificationCenter.default.publisher(for: .orbitFocusSearch)) { _ in focused = true }
    }
}

public extension Notification.Name {
    static let orbitFocusSearch = Notification.Name("orbit.focusSearch")
}

// MARK: - Modal container & toast

public struct ModalContainer<Content: View>: View {
    public var palette: OrbitPalette
    public var width: CGFloat = 460
    public var content: () -> Content
    public init(palette: OrbitPalette, width: CGFloat = 460, @ViewBuilder content: @escaping () -> Content) {
        self.palette = palette; self.width = width; self.content = content
    }
    public var body: some View {
        content()
            .padding(22)
            .frame(width: width, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(palette.modalBg)
                    .background(.ultraThinMaterial.opacity(palette.isDark ? 0.6 : 0.3))
            )
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(palette.stroke2, lineWidth: 1))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(LinearGradient(colors: [Color.white.opacity(palette.isDark ? 0.16 : 0.6), .clear], startPoint: .top, endPoint: .bottom), lineWidth: 1).allowsHitTesting(false))
            .shadow(color: Color.black.opacity(palette.isDark ? 0.55 : 0.16), radius: 40, y: 20)
    }
}

public struct OrbitToastView: View {
    public var message: ToastMessage
    public var palette: OrbitPalette
    public var body: some View {
        HStack(spacing: 8) {
            Circle().fill(palette.green).frame(width: 7, height: 7)
            Text(message.text).font(.system(size: 12.5, weight: .medium)).foregroundStyle(palette.text)
                .lineLimit(2)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(Capsule().fill(palette.modalBg))
        .overlay(Capsule().stroke(palette.stroke2, lineWidth: 1))
        .shadow(color: Color.black.opacity(palette.isDark ? 0.4 : 0.12), radius: 18, y: 8)
    }
}

// MARK: - Small layout helpers

public struct PageHeader<Trailing: View>: View {
    public var title: String
    public var subtitle: String
    public var palette: OrbitPalette
    @ViewBuilder public var trailing: () -> Trailing
    public init(title: String, subtitle: String, palette: OrbitPalette, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.title = title; self.subtitle = subtitle; self.palette = palette; self.trailing = trailing
    }
    public var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.system(size: 26, weight: .semibold)).foregroundStyle(palette.text)
                Text(subtitle).font(.system(size: 12.5)).foregroundStyle(palette.text2).lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            trailing()
        }
    }
}

public extension PageHeader where Trailing == EmptyView {
    init(title: String, subtitle: String, palette: OrbitPalette) {
        self.init(title: title, subtitle: subtitle, palette: palette) { EmptyView() }
    }
}

public struct KeyValueRow: View {
    public var label: String
    public var value: String
    public var valueColor: Color
    public var palette: OrbitPalette
    public init(label: String, value: String, valueColor: Color? = nil, palette: OrbitPalette) {
        self.label = label; self.value = value; self.valueColor = valueColor ?? palette.text; self.palette = palette
    }
    public var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(.system(size: 12)).foregroundStyle(palette.text2)
            Spacer(minLength: 12)
            Text(value).font(.system(size: 12, weight: .medium)).foregroundStyle(valueColor)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }
}

public struct BulletRow: View {
    public var text: String
    public var palette: OrbitPalette
    public var color: Color? = nil
    public init(text: String, palette: OrbitPalette, color: Color? = nil) {
        self.text = text; self.palette = palette; self.color = color
    }
    public var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 11)).foregroundStyle(color ?? palette.cyan).padding(.top, 1.5)
            Text(text).font(.system(size: 12)).foregroundStyle(palette.text2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}

public struct AppIconBadge: View {
    public var app: AppRecord
    public var size: CGFloat = 32
    public init(app: AppRecord, size: CGFloat = 32) { self.app = app; self.size = size }
    public var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(LinearGradient(colors: [Color(hex: app.colorHex), Color(hex: app.colorHex).opacity(0.62)], startPoint: .topLeading, endPoint: .bottomTrailing))
            Text(app.shortName)
                .font(.system(size: size * (app.shortName.count > 1 ? 0.34 : 0.44), weight: .bold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .overlay(RoundedRectangle(cornerRadius: size * 0.28).stroke(Color.white.opacity(0.18), lineWidth: 1))
        .shadow(color: Color(hex: app.colorHex).opacity(0.35), radius: 8, y: 2)
    }
}

public struct KindTile: View {
    public var kind: FileKind
    public var size: CGFloat = 30
    public var palette: OrbitPalette
    public init(kind: FileKind, size: CGFloat = 30, palette: OrbitPalette) {
        self.kind = kind; self.size = size; self.palette = palette
    }
    private var colors: [Color] {
        switch kind {
        case .video: return [Color(hex: "#0E7490"), palette.cyan]
        case .image: return [Color(hex: "#065F46"), palette.green]
        case .audio: return [Color(hex: "#7C2D12"), palette.amber]
        case .archive: return [Color(hex: "#831843"), palette.magenta]
        case .installer, .diskImage: return [Color(hex: "#4C1D95"), palette.violet]
        case .document: return [Color(hex: "#1E3A8A"), Color(hex: "#60A5FA")]
        default: return [Color(hex: "#92400E"), palette.amber]
        }
    }
    public var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            Text(kind == .all ? "ALL" : kind.shortCode)
                .font(.system(size: size * 0.28, weight: .heavy, design: .rounded))
                .foregroundStyle(.white.opacity(0.92))
        }
        .frame(width: size, height: size)
    }
}

public struct OrbitCheckbox: View {
    public var isOn: Bool
    public var disabled: Bool
    public var palette: OrbitPalette
    public var action: () -> Void
    public init(isOn: Bool, disabled: Bool = false, palette: OrbitPalette, action: @escaping () -> Void) {
        self.isOn = isOn; self.disabled = disabled; self.palette = palette; self.action = action
    }
    public var body: some View {
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(isOn ? AnyShapeStyle(LinearGradient(colors: [palette.cyan, palette.violet], startPoint: .topLeading, endPoint: .bottomTrailing)) : AnyShapeStyle(Color.clear))
                    .frame(width: 16, height: 16)
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .stroke(isOn ? Color.clear : (disabled ? palette.stroke : palette.stroke2), lineWidth: 1.2)
                    .frame(width: 16, height: 16)
                if isOn {
                    Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                } else if disabled {
                    Image(systemName: "lock.fill").font(.system(size: 7)).foregroundStyle(palette.text3)
                }
            }
            .frame(width: 18, height: 18)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(disabled ? 0.55 : 1)
    }
}

// MARK: - Trial card (sidebar footer)

public struct TrialCardView: View {
    public var model: AppModel
    public var palette: OrbitPalette
    public init(model: AppModel, palette: OrbitPalette) {
        self.model = model; self.palette = palette
    }
    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(model.t("trialcard.title")).font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.text)
            switch model.license.state {
            case .trial(let days, let expires):
                let urgent = days <= 3
                Text(urgent ? model.tf("trialcard.trialUrgent", days) : model.tf("trialcard.trialLine", days))
                    .font(.system(size: 11)).foregroundStyle(urgent ? palette.amber : palette.text2)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(palette.raised2).frame(height: 4)
                        Capsule().fill(LinearGradient(colors: [palette.cyan, palette.violet, palette.magenta], startPoint: .leading, endPoint: .trailing))
                            .frame(width: max(6, geo.size.width * CGFloat(max(1, days)) / 15.0), height: 4)
                    }
                }.frame(height: 4).padding(.vertical, 2)
                Button {
                    model.sheet = .paywall
                } label: {
                    Text(model.t("trialcard.buy")).font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.text)
                        .frame(maxWidth: .infinity).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 8).fill(LinearGradient(colors: [palette.cyan.opacity(0.22), palette.violet.opacity(0.3), palette.magenta.opacity(0.22)], startPoint: .leading, endPoint: .trailing)))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(LinearGradient(colors: [palette.cyan.opacity(0.6), palette.magenta.opacity(0.6)], startPoint: .leading, endPoint: .trailing), lineWidth: 1))
                }.buttonStyle(.plain)
                Text("\(model.t("trialcard.expiry")) · \(DateText.timestamp(expires, language: model.lang))")
                    .font(.system(size: 9.5)).foregroundStyle(palette.text3).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                if model.license.clockAnomaly {
                    Text(model.t("trialcard.clockAnomaly")).font(.system(size: 9.5)).foregroundStyle(palette.red)
                }
            case .licensed(let plan):
                Text(model.t("trialcard.licensedLine")).font(.system(size: 11)).foregroundStyle(palette.green)
                Button {
                    model.sheet = .licensedInfo
                } label: {
                    Text(plan.uppercased()).font(.system(size: 10, weight: .bold)).tracking(1.2).foregroundStyle(palette.green)
                        .frame(maxWidth: .infinity).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 8).fill(palette.green.opacity(0.12)))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.green.opacity(0.35), lineWidth: 1))
                }.buttonStyle(.plain)
            case .expired(let expiredAt):
                Text(model.t("trialcard.expiredLine")).font(.system(size: 11)).foregroundStyle(palette.amber)
                Button {
                    model.sheet = .paywall
                } label: {
                    Text(model.t("trialcard.expiredBuy")).font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.text)
                        .frame(maxWidth: .infinity).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 8).fill(palette.amber.opacity(0.18)))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.amber.opacity(0.5), lineWidth: 1))
                }.buttonStyle(.plain)
                Text("\(model.t("trialcard.expiry")) \(DateText.timestamp(expiredAt, language: model.lang))")
                    .font(.system(size: 9.5)).foregroundStyle(palette.text3).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(palette.raised))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(palette.stroke, lineWidth: 1))
    }
}
