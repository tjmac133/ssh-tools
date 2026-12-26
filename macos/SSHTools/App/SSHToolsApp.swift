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
                Button("添加主机") {
                    model.openQuickConnect()
                }
                .keyboardShortcut("n", modifiers: [.command])

                Button("新建本地终端") {
                    model.openLocalTerminal()
                }
                .keyboardShortcut("t", modifiers: [.command])

                Button("复制当前会话") {
                    if let tab = model.selectedTab {
                        model.duplicateTab(tab)
                    }
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])

                Button("关闭会话标签") {
                    if let id = model.selectedTabID {
                        model.closeTab(id)
                    }
                }
                .keyboardShortcut("w", modifiers: [.command])

                Divider()

                Button("网盘备份与同步…") {
                    model.showCloudSyncSheet = true
                }
                .keyboardShortcut("s", modifiers: [.command, .shift])
            }
        }
    }
}
