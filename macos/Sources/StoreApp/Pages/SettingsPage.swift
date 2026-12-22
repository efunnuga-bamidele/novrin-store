import NovrinKit
import NovrinUI
import StoreCore
import SwiftUI

struct SettingsPage: View {
    @Environment(StoreModel.self) private var model
    @State private var needsApproval = false
    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                PageHead("Settings").padding(.bottom, 10)
                Card("Updates") {
                    SettingRow("Install updates automatically", note: "Only for apps the store installed, and only while they are closed.") { toggle("Install updates automatically", \.autoUpdate) }
                    SettingRow("Check for updates when I log in", note: "The store looks once in the background, then quits.") { toggle("Check for updates when I log in", \.checkAtLogin) }
                    if needsApproval, model.settings.checkAtLogin {
                        SettingRow("macOS has this switched off", note: "Allow Novrin Store in System Settings › General › Login Items.") { Button("Open Login Items") { LoginItem.openSettings() }.buttonStyle(QuietButton()) }
                    }
                    SettingRow("Check now") { Button(model.isChecking ? "Checking…" : "Check") { Task { await model.check(asked: true) } }.buttonStyle(QuietButton()).disabled(model.isChecking) }
                }
                .fixedSize(horizontal: false, vertical: true)
                Card("How it works") {
                    VStack(alignment: .leading, spacing: 10) {
                        line("New apps go in Applications › Novrin in your home folder. Apps you put in Applications yourself are updated where they are.")
                        line("Each download comes from GitHub or Google Drive, and is installed only when it matches the store's checksum.")
                        line("Uninstalling moves the app to the Trash. Its own settings stay.")
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                Text("Novrin Store \(model.version)").font(.system(size: 12)).foregroundStyle(Tone.tertiary)
            }
            .frame(maxWidth: 640).padding(30).frame(maxWidth: .infinity)
        }
        .onAppear { needsApproval = LoginItem.needsApproval }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in needsApproval = LoginItem.needsApproval }
    }
    private func toggle(_ name: String, _ key: WritableKeyPath<StoreCore.Settings, Bool>) -> some View {
        Toggle(name, isOn: Binding { model.settings[keyPath: key] } set: { on in Task { await model.set { $0[keyPath: key] = on } } }).toggleStyle(.switch).labelsHidden()
    }
    private func line(_ text: String) -> some View { Text(text).font(.system(size: 13)).foregroundStyle(Tone.secondary).fixedSize(horizontal: false, vertical: true) }
}
