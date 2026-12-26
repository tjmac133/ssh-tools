import SwiftUI

/// 打开远端文本，保存时通过 SFTP 写回。
struct RemoteEditorView: View {
    @ObservedObject var controller: SSHSessionController

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(controller.editorPath ?? "")
                    .font(.headline)
                    .lineLimit(1)
                if controller.editorDirty {
                    Text("未保存")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                Spacer()
                Button("保存到远端") {
                    controller.saveEditor()
                }
                .disabled(!controller.editorDirty)
                Button("关闭") {
                    controller.closeEditor()
                }
            }
            .padding(8)

            TextEditor(text: Binding(
                get: { controller.editorText },
                set: { newValue in
                    controller.editorText = newValue
                    controller.editorDirty = true
                }
            ))
            .font(.system(.body, design: .monospaced))
        }
    }
}
