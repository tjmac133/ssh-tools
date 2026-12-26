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
                    let style = FileVisualStyle.resolve(for: item)
                    HStack(spacing: 6) {
                        Image(systemName: style.icon)
                            .foregroundStyle(style.color)
                            .frame(width: 16)
                        Text(item.name)
                            .foregroundStyle(style.textColor)
                    }
                    .opacity(item.name.hasPrefix(".") ? 0.72 : 1.0)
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
        let validProviders = providers.filter {
            $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        }
        guard !validProviders.isEmpty else { return false }
        for provider in validProviders {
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
        }
        return true
    }
}

/// 根据文件夹与文件类型映射图标与显示颜色。
private struct FileVisualStyle {
    let icon: String
    let color: Color
    let textColor: Color

    static func resolve(for item: RemoteFileItem) -> FileVisualStyle {
        if item.isDirectory {
            return FileVisualStyle(icon: "folder.fill", color: .blue, textColor: .blue)
        }

        let name = item.name.lowercased()
        let ext = (name as NSString).pathExtension

        // 证书与密钥
        if ["pem", "key", "crt", "cer", "pub", "p12", "pfx", "jks"].contains(ext)
            || name.hasPrefix("id_rsa")
            || name.hasPrefix("id_ed25519")
            || name.hasPrefix("id_ecdsa")
            || name == "authorized_keys"
            || name == "known_hosts" {
            return FileVisualStyle(icon: "key.fill", color: .yellow, textColor: .yellow)
        }

        // 压缩包与镜像
        if ["zip", "tar", "gz", "tgz", "bz2", "xz", "7z", "rar", "dmg", "pkg", "iso", "jar", "war"].contains(ext) {
            return FileVisualStyle(icon: "doc.zipper", color: .purple, textColor: .purple)
        }

        // 日志文件
        if ext == "log" || name.hasSuffix(".log.1") || name.contains(".log.") {
            return FileVisualStyle(icon: "doc.text.magnifyingglass", color: .pink, textColor: .pink)
        }

        // 配置文件
        if ["json", "yaml", "yml", "toml", "ini", "conf", "cfg", "xml", "plist", "env", "properties"].contains(ext)
            || name == "dockerfile"
            || name == "makefile"
            || name.hasPrefix(".env")
            || name.hasSuffix("rc") {
            return FileVisualStyle(icon: "gearshape.fill", color: .orange, textColor: .orange)
        }

        // 脚本或带可执行权限的文件
        let isExecutableByMode = (item.permissions ?? 0) & 0o111 != 0
        if ["sh", "zsh", "bash", "fish", "command", "py", "rb", "pl"].contains(ext) || isExecutableByMode {
            return FileVisualStyle(icon: "terminal.fill", color: .green, textColor: .green)
        }

        // 源代码文件
        if ["swift", "go", "rs", "c", "cc", "cpp", "h", "hpp", "m", "mm", "java", "kt", "js", "mjs", "cjs", "ts", "tsx", "jsx", "php", "sql", "html", "htm", "css", "scss", "vue", "svelte"].contains(ext) {
            return FileVisualStyle(icon: "chevron.left.forwardslash.chevron.right", color: .cyan, textColor: .cyan)
        }

        // 图片与媒体
        if ["png", "jpg", "jpeg", "gif", "webp", "svg", "ico", "icns", "bmp", "heic", "mp4", "mov", "mkv", "mp3", "wav", "flac"].contains(ext) {
            return FileVisualStyle(icon: "photo.fill", color: .mint, textColor: .mint)
        }

        // 文档与文本
        if ["md", "markdown", "txt", "rst", "csv", "pdf", "doc", "docx", "rtf"].contains(ext) {
            return FileVisualStyle(icon: "doc.text.fill", color: .teal, textColor: .primary)
        }

        return FileVisualStyle(icon: "doc", color: .secondary, textColor: .primary)
    }
}
