import SwiftUI
import AppKit
import OrbitKit
import OrbitCore
import OrbitUI

@main
struct OrbitCleanApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup("OrbitClean") {
            RootView(model: model)
                .frame(minWidth: 980, minHeight: 660)
        }
        .defaultSize(width: 1180, height: 760)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) { }
            CommandGroup(replacing: .help) {
                Button(model.t("settings.privacyPolicy")) {
                    if let url = URL(string: "https://orbitclean.app/privacy") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
            CommandMenu(model.t("nav.workbench")) {
                Button(model.t("nav.dashboard")) { model.navigate(.dashboard) }
                    .keyboardShortcut("1", modifiers: .command)
                Button(model.t("nav.uninstall")) { model.navigate(.uninstall) }
                    .keyboardShortcut("2", modifiers: .command)
                Button(model.t("nav.files")) { model.navigate(.files) }
                    .keyboardShortcut("3", modifiers: .command)
                Button(model.t("nav.orphans")) { model.navigate(.orphans) }
                    .keyboardShortcut("4", modifiers: .command)
                Button(model.t("nav.history")) { model.navigate(.history) }
                    .keyboardShortcut("5", modifiers: .command)
                Button(model.t("nav.settings")) { model.navigate(.settings) }
                    .keyboardShortcut(",", modifiers: .command)
                Divider()
                Button(model.t("top.search")) {
                    NotificationCenter.default.post(name: .orbitFocusSearch, object: nil)
                }
                .keyboardShortcut("k", modifiers: .command)
                Button(model.t("top.search")) {
                    NotificationCenter.default.post(name: .orbitFocusSearch, object: nil)
                }
                .keyboardShortcut("f", modifiers: .command)
                Divider()
                Button(model.t("dash.reanalyze")) {
                    model.startAnalysis(auto: false)
                }
                .keyboardShortcut("r", modifiers: .command)
                Button(model.t("history.export")) { model.exportAuditInteractive() }
                    .keyboardShortcut("e", modifiers: .command)
            }
        }
    }
}
