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

    final class Coordinator: NSObject, TerminalViewDelegate, TerminalSink {
        var controller: SSHSessionController
        weak var terminal: TerminalView?

        init(controller: SSHSessionController) {
            self.controller = controller
        }

        func feed(_ bytes: [UInt8]) {
            terminal?.feed(byteArray: bytes[...])
        }

        func send(source: TerminalView, data: ArraySlice<UInt8>) {
            controller.sendTerminalInput(data)
        }

        func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
            controller.resizeTerminal(cols: newCols, rows: newRows)
        }

        func setTerminalTitle(source: TerminalView, title: String) {
            if !title.isEmpty {
                controller.tabTitle = title
            }
        }

        func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

        func scrolled(source: TerminalView, position: Double) {}

        func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
            if let url = URL(string: link) {
                NSWorkspace.shared.open(url)
            }
        }

        func bell(source: TerminalView) {
            NSSound.beep()
        }

        func clipboardCopy(source: TerminalView, content: Data) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setData(content, forType: .string)
        }

        func clipboardRead(source: TerminalView) -> Data? {
            nil
        }

        func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}

        func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
    }
}
