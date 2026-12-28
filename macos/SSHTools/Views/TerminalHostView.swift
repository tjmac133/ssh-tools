import AppKit
import SwiftTerm
import SwiftUI

/// 把 SwiftTerm 的 AppKit 终端嵌进 SwiftUI，并把输入输出接到当前 SSH 会话。
struct TerminalHostView: NSViewRepresentable {
    @ObservedObject var controller: SSHSessionController
    var theme: TerminalTheme
    var fontSize: Double

    func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller)
    }

    func makeNSView(context: Context) -> TerminalView {
        let terminal = ContextMenuTerminalView(frame: .zero)
        terminal.terminalDelegate = context.coordinator
        context.coordinator.terminal = terminal
        controller.terminalSink = context.coordinator
        applyAppearance(to: terminal, coordinator: context.coordinator)
        DispatchQueue.main.async {
            terminal.window?.makeFirstResponder(terminal)
        }
        return terminal
    }

    func updateNSView(_ nsView: TerminalView, context: Context) {
        if context.coordinator.controller !== controller {
            context.coordinator.controller?.terminalSink = nil
            context.coordinator.controller = controller
        }
        controller.terminalSink = context.coordinator
        applyAppearance(to: nsView, coordinator: context.coordinator)
    }

    private func applyAppearance(to terminal: TerminalView, coordinator: Coordinator) {
        if coordinator.appliedThemeID != theme.id {
            terminal.nativeBackgroundColor = theme.backgroundColor
            terminal.nativeForegroundColor = theme.foregroundColor
            terminal.caretColor = theme.cursorColor
            terminal.selectedTextBackgroundColor = theme.selectionColor
            let ansiColors = theme.ansiRGB16.map { SwiftTerm.Color(red: $0.r, green: $0.g, blue: $0.b) }
            terminal.installColors(ansiColors)
            coordinator.appliedThemeID = theme.id
        }
        if coordinator.appliedFontSize != fontSize {
            terminal.font = NSFont.monospacedSystemFont(ofSize: CGFloat(fontSize), weight: .regular)
            coordinator.appliedFontSize = fontSize
        }
    }

    /// SwiftTerm 的 `TerminalViewDelegate` 不是 MainActor 隔离的。
    /// 协调器保持非隔离，所有会话状态改动都显式跳回 MainActor。
    final class Coordinator: NSObject, TerminalViewDelegate, TerminalSink, @unchecked Sendable {
        weak var controller: SSHSessionController?
        weak var terminal: TerminalView?
        var appliedThemeID: TerminalThemeID?
        var appliedFontSize: Double?

        init(controller: SSHSessionController) {
            self.controller = controller
        }

        func feed(_ bytes: [UInt8]) {
            Task { @MainActor [weak self] in
                self?.terminal?.feed(byteArray: bytes[...])
            }
        }

        func send(source: TerminalView, data: ArraySlice<UInt8>) {
            // ArraySlice 不能跨隔离域传递，先拷成独立数组。
            let bytes = Array(data)
            let controller = self.controller
            Task { @MainActor in
                controller?.sendTerminalInput(bytes[...])
            }
        }

        func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
            let controller = self.controller
            Task { @MainActor in
                controller?.resizeTerminal(cols: newCols, rows: newRows)
            }
        }

        func setTerminalTitle(source: TerminalView, title: String) {
            guard !title.isEmpty else { return }
            let controller = self.controller
            Task { @MainActor in
                controller?.tabTitle = title
                controller?.handleTerminalTitle(title)
            }
        }

        func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
            let controller = self.controller
            let reported = directory
            Task { @MainActor in
                controller?.handleTerminalDirectoryUpdate(reported)
            }
        }

        func scrolled(source: TerminalView, position: Double) {}

        func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
            guard let url = URL(string: link),
                  let scheme = url.scheme?.lowercased(),
                  ["http", "https", "mailto"].contains(scheme) else {
                return
            }
            Task { @MainActor in
                NSWorkspace.shared.open(url)
            }
        }

        func bell(source: TerminalView) {
            Task { @MainActor in
                NSSound.beep()
            }
        }

        func clipboardCopy(source: TerminalView, content: Data) {
            Task { @MainActor in
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setData(content, forType: .string)
            }
        }

        func clipboardRead(source: TerminalView) -> Data? {
            nil
        }

        func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}

        func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
    }
}

/// 为 SwiftTerm 终端提供右键菜单：复制选中内容、粘贴、全选、清屏。
private final class ContextMenuTerminalView: TerminalView {
    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu(title: "终端")
        menu.autoenablesItems = false

        let hasSelection = selection?.active == true && !(selection?.getSelectedText().isEmpty ?? true)
        let copyItem = NSMenuItem(title: "复制", action: #selector(handleCopy(_:)), keyEquivalent: "c")
        copyItem.target = self
        copyItem.isEnabled = hasSelection
        menu.addItem(copyItem)

        let hasClipboardText = !(NSPasteboard.general.string(forType: .string)?.isEmpty ?? true)
        let pasteItem = NSMenuItem(title: "粘贴", action: #selector(handlePaste(_:)), keyEquivalent: "v")
        pasteItem.target = self
        pasteItem.isEnabled = hasClipboardText
        menu.addItem(pasteItem)

        menu.addItem(.separator())

        let selectAllItem = NSMenuItem(title: "全选", action: #selector(handleSelectAll(_:)), keyEquivalent: "a")
        selectAllItem.target = self
        menu.addItem(selectAllItem)

        let clearItem = NSMenuItem(title: "清屏", action: #selector(handleClear(_:)), keyEquivalent: "k")
        clearItem.target = self
        menu.addItem(clearItem)

        return menu
    }

    @objc private func handleCopy(_ sender: Any?) {
        copy(self)
    }

    @objc private func handlePaste(_ sender: Any?) {
        window?.makeFirstResponder(self)
        paste(self)
    }

    @objc private func handleSelectAll(_ sender: Any?) {
        selectAll(self)
    }

    @objc private func handleClear(_ sender: Any?) {
        let bytes: [UInt8] = [0x0C] // Ctrl+L
        terminalDelegate?.send(source: self, data: bytes[...])
    }
}
