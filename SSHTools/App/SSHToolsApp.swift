import SwiftUI

@main
struct SSHToolsApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup("SSH Tools") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 980, minHeight: 640)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("快速连接") {
                    model.openQuickConnect()
                }
                .keyboardShortcut("n", modifiers: [.command])

                Button("关闭标签") {
                    if let id = model.selectedTabID {
                        model.closeTab(id)
                    }
                }
                .keyboardShortcut("w", modifiers: [.command])
            }
        }
    }
}
