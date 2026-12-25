import AppKit
import SwiftTerm
import SwiftUI

/// 把 SwiftTerm 的 AppKit 终端嵌进 SwiftUI，并把输入输出接到当前 SSH 会话。
struct TerminalHostView: NSViewRepresentable {
    @ObservedObject var controller: SSHSessionController

    func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller)
    }

    func makeNSView(context: Context) -> TerminalView {
        let terminal = TerminalView(frame: .zero)
        terminal.terminalDelegate = context.coordinator
        context.coordinator.terminal = terminal
        controller.terminalSink = context.coordinator
        DispatchQueue.main.async {
            terminal.window?.makeFirstResponder(terminal)
        }
        return terminal
    }

    func updateNSView(_ nsView: TerminalView, context: Context) {
        context.coordinator.controller = controller
        controller.terminalSink = context.coordinator
    }

    /// SwiftTerm 的 `TerminalViewDelegate` 不是 MainActor 隔离的。
    /// 协调器保持非隔离，所有会话状态改动都显式跳回 MainActor。
    final class Coordinator: NSObject, TerminalViewDelegate, TerminalSink, @unchecked Sendable {
        var controller: SSHSessionController
        weak var terminal: TerminalView?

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
                controller.sendTerminalInput(bytes[...])
            }
        }

        func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
            let controller = self.controller
            Task { @MainActor in
                controller.resizeTerminal(cols: newCols, rows: newRows)
            }
        }

        func setTerminalTitle(source: TerminalView, title: String) {
            guard !title.isEmpty else { return }
            let controller = self.controller
            Task { @MainActor in
                controller.tabTitle = title
                controller.handleTerminalTitle(title)
            }
        }

        func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
            let controller = self.controller
            let reported = directory
            Task { @MainActor in
                controller.handleTerminalDirectoryUpdate(reported)
            }
        }

        func scrolled(source: TerminalView, position: Double) {}

        func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
            guard let url = URL(string: link) else { return }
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
