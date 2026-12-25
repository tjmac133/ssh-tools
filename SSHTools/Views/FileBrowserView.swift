import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// SSH 连上后的远端目录浏览、打开文本、上传下载。
struct FileBrowserView: View {
    @ObservedObject var controller: SSHSessionController
    @State private var pathDraft = ""
    @State private var selectedItem: RemoteFileItem?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button {
                    controller.goParent()
                } label: {
                    Image(systemName: "arrow.up")
                }
                .help("上级目录")

                TextField("远端路径", text: $pathDraft)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        controller.openDirectory(pathDraft)
                    }

                Button("刷新") { controller.refreshDirectory() }
                Button("上传…") { pickUpload() }
                Toggle("跟随终端", isOn: Binding(
                    get: { controller.followTerminalDirectory },
                    set: { controller.setFollowTerminalDirectory($0) }
                ))
                .toggleStyle(.button)
                .help("打开后，目录面板跟着控制台当前目录走")
                Button {
                    controller.collapseFileBrowser()
                } label: {
                    Image(systemName: "sidebar.right")
                }
                .help("收起目录")
            }
            .padding(8)

            if let fileError = controller.fileError {
                Text(fileError)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
            }

            if controller.isBrowsing {
                ProgressView("正在读取目录…")
                    .padding()
            }

            Table(controller.files, selection: Binding(
                get: { selectedItem?.id },
                set: { id in selectedItem = controller.files.first { $0.id == id } }
            )) {
                TableColumn("名称") { item in
                    Label(item.name, systemImage: item.isDirectory ? "folder" : "doc")
                }
                TableColumn("大小", value: \.sizeText)
                TableColumn("修改时间", value: \.modifiedText)
            }
            .contextMenu(forSelectionType: RemoteFileItem.ID.self) { ids in
                if let item = controller.files.first(where: { ids.contains($0.id) }) {
                    Button(item.isDirectory ? "打开目录" : "打开文本") {
                        controller.openItem(item)
                    }
                    if !item.isDirectory {
                        Button("下载…") { pickDownload(item) }
                    }
                }
            } primaryAction: { ids in
                if let item = controller.files.first(where: { ids.contains($0.id) }) {
                    controller.openItem(item)
                }
            }
            .onDrop(of: [UTType.fileURL], isTargeted: nil) { providers in
                handleDrop(providers)
            }

            if let status = controller.transferStatus {
                Text(status)
                    .font(.caption)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
            }
        }
        .onAppear { pathDraft = controller.currentDirectory }
        .onChange(of: controller.currentDirectory) { _, newValue in
            pathDraft = newValue
        }
    }

    private func pickUpload() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "选择要上传到当前远端目录的文件"
        if panel.runModal() == .OK, let url = panel.url {
            controller.upload(localURL: url)
        }
    }

    private func pickDownload(_ item: RemoteFileItem) {
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = item.name
        panel.message = "选择下载保存位置"
        if panel.runModal() == .OK, let url = panel.url {
            controller.download(item: item, to: url)
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            let url: URL?
            if let data = item as? Data {
                url = URL(dataRepresentation: data, relativeTo: nil)
            } else {
                url = item as? URL
            }
            guard let url else { return }
            Task { @MainActor in
                controller.upload(localURL: url)
            }
        }
        return true
    }
}
