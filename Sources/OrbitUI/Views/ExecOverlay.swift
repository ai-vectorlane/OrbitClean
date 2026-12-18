import SwiftUI
import OrbitKit
import OrbitCore

// MARK: - Execution overlay

public struct ExecOverlay: View {
    public var model: AppModel
    public var palette: OrbitPalette
    @State private var spin = false

    public init(model: AppModel, palette: OrbitPalette) {
        self.model = model
        self.palette = palette
    }

    private var dayCount: Int {
        switch model.license.state {
        case .trial(let d, _): return d
        default: return 0
        }
    }

    private var stageMessage: String {
        if !model.execMessage.isEmpty { return model.execMessage }
        switch model.execStage {
        case .gate:
            return model.tf("exec.gate", dayCount)
        case .preflight:
            return model.t("exec.preflight")
        case .quitApp:
            return model.tf("exec.quitApp", model.execTargetName ?? model.execTitle)
        case .unbind:
            return model.t("exec.unbind")
        case .stage:
            return model.t("exec.stage")
        case .postActions:
            return model.t("exec.postActions")
        case .verify:
            return model.t("exec.verify")
        case .commit:
            return model.t("exec.commit")
        case .done:
            return model.t("exec.done")
        case .rollback:
            return model.t("exec.rollback")
        }
    }

    private var progress: Double {
        let mapped: [ExecutionStage: Double] = [
            .gate: 0.06, .preflight: 0.14, .quitApp: 0.22, .unbind: 0.34,
            .stage: 0.58, .postActions: 0.68, .verify: 0.80, .commit: 0.92, .done: 1.0
        ]
        return mapped[model.execStage] ?? 0.3
    }

    public var body: some View {
        ZStack {
            Color.black.opacity(palette.isDark ? 0.78 : 0.55).ignoresSafeArea()
            VStack(spacing: 16) {
                ZStack {
                    Circle()
                        .stroke(palette.stroke, lineWidth: 7)
                        .frame(width: 118, height: 118)
                    Circle()
                        .trim(from: 0, to: 0.32)
                        .stroke(
                            AngularGradient(colors: [palette.cyan.opacity(0.0), palette.cyan, palette.violet, palette.magenta], center: .center),
                            style: StrokeStyle(lineWidth: 7, lineCap: .round)
                        )
                        .frame(width: 118, height: 118)
                        .rotationEffect(.degrees(spin ? 360 : 0))
                    if model.execStage == .rollback {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.system(size: 26, weight: .semibold))
                            .foregroundStyle(palette.red)
                    } else if model.execStage == .done {
                        Image(systemName: "checkmark")
                            .font(.system(size: 28, weight: .bold))
                            .foregroundStyle(palette.green)
                    } else {
                        Image(systemName: "trash")
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundStyle(palette.text)
                    }
                }
                .onAppear {
                    guard !model.settings.reduceMotion else { return }
                    withAnimation(.linear(duration: 1.15).repeatForever(autoreverses: false)) { spin = true }
                }

                Text(model.tf("exec.title", model.execTitle))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(palette.text)
                    .lineLimit(1)
                    .padding(.horizontal, 24)

                Text(stageMessage)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(model.execStage == .rollback ? palette.red : palette.text2)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .frame(maxWidth: 520)
                    .padding(.horizontal, 20)

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(palette.stroke)
                        Capsule()
                            .fill(LinearGradient(colors: model.execStage == .rollback ? [palette.red, palette.red.opacity(0.7)] : [palette.cyan, palette.violet, palette.magenta], startPoint: .leading, endPoint: .trailing))
                            .frame(width: max(8, geo.size.width * CGFloat(progress)))
                    }
                }
                .frame(width: 320, height: 4)
                .animation(.easeInOut(duration: 0.3), value: progress)

                stepsCard

                Text(model.t("exec.waiting"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.text3)
            }
            .padding(28)
            .frame(width: 480)
            .background(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(palette.modalBg)
            )
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(palette.stroke2, lineWidth: 1))
            .shadow(color: Color.black.opacity(0.5), radius: 40, y: 18)
        }
        .transition(.opacity)
    }

    private var stepsCard: some View {
        VStack(spacing: 0) {
            ForEach(model.execSteps) { step in
                HStack(spacing: 10) {
                    stepIcon(step.state)
                        .frame(width: 16, height: 16)
                    Text(model.t(step.titleKey))
                        .font(.system(size: 12, weight: step.state == .running ? .semibold : .regular))
                        .foregroundStyle(textColor(step.state))
                    Spacer(minLength: 6)
                    if step.state == .done {
                        Text("✓")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(palette.green)
                    } else if step.state == .failed {
                        Text("✕")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(palette.red)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(step.state == .running ? palette.violet.opacity(0.10) : Color.clear)
            }
        }
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(palette.raised.opacity(0.6)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(palette.stroke, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder
    private func stepIcon(_ state: StepState) -> some View {
        switch state {
        case .pending:
            Circle().stroke(palette.text3, lineWidth: 1.2)
        case .running:
            ProgressView().controlSize(.mini)
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 13))
                .foregroundStyle(palette.green)
        case .failed:
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 13))
                .foregroundStyle(palette.red)
        }
    }

    private func textColor(_ state: StepState) -> Color {
        switch state {
        case .pending: return palette.text3
        case .running: return palette.text
        case .done: return palette.text2
        case .failed: return palette.red
        }
    }
}
