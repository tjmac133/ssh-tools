import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// SSH 连上后的远端目录浏览、打开文本、上传下载。
struct FileBrowserView: View {
    @ObservedObject var controller: SSHSessionController
    @State private var pathDraft = ""
    @State private var selectedItem: RemoteFileItem?
    @State private var showNewFolderSheet = false
    @State private var showNewFileSheet = false
    @State private var nameInput = ""
    @State private var renamingItem: RemoteFileItem?
    @State private var chmodTargetItem: RemoteFileItem?
    @State private var chmodInput = "755"
    @State private var deletingItem: RemoteFileItem?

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

                Button {
                    controller.refreshDirectory()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help("刷新目录")

                Button {
                    nameInput = ""
                    showNewFolderSheet = true
                } label: {
                    Image(systemName: "folder.badge.plus")
                }
                .disabled(!controller.isConnected)
                .help("新建文件夹")

                Button {
                    nameInput = ""
                    showNewFileSheet = true
                } label: {
                    Image(systemName: "doc.badge.plus")
                }
                .disabled(!controller.isConnected)
                .help("新建文件")

                Button("上传…") { pickUpload() }
                    .disabled(!controller.isConnected)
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
                    Divider()
                    Button("重命名…") {
                        nameInput = item.name
                        renamingItem = item
                    }
                    Button("修改权限 (chmod)…") {
                        if let perm = item.permissions {
                            chmodInput = String(perm & 0o777, radix: 8)
                        } else {
                            chmodInput = item.isDirectory ? "755" : "644"
                        }
                        chmodTargetItem = item
                    }
                    Button("复制完整路径") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(item.path, forType: .string)
                        controller.transferStatus = "已复制路径：\(item.path)"
                    }
                    Divider()
                    Button("删除…", role: .destructive) {
                        deletingItem = item
                    }
                } else {
                    Button("新建文件夹…") {
                        nameInput = ""
                        showNewFolderSheet = true
                    }
                    Button("新建文件…") {
                        nameInput = ""
                        showNewFileSheet = true
                    }
                    Button("刷新目录") {
                        controller.refreshDirectory()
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
        .sheet(isPresented: $showNewFolderSheet) {
            singleInputSheet(title: "新建文件夹", placeholder: "输入文件夹名称", buttonTitle: "创建") {
                controller.createDirectory(named: nameInput)
                showNewFolderSheet = false
            } onCancel: {
                showNewFolderSheet = false
            }
        }
        .sheet(isPresented: $showNewFileSheet) {
            singleInputSheet(title: "新建空白文件", placeholder: "输入文件名（如 config.yaml）", buttonTitle: "创建") {
                controller.createFile(named: nameInput)
                showNewFileSheet = false
            } onCancel: {
                showNewFileSheet = false
            }
        }
        .sheet(item: $renamingItem) { item in
            singleInputSheet(title: "重命名 \(item.name)", placeholder: "输入新名称", buttonTitle: "重命名") {
                controller.renameItem(item, to: nameInput)
                renamingItem = nil
            } onCancel: {
                renamingItem = nil
            }
        }
        .sheet(item: $chmodTargetItem) { item in
            VStack(alignment: .leading, spacing: 12) {
                Text("修改权限：\(item.name)")
                    .font(.title3)
                TextField("八进制权限（如 755、644、600）", text: $chmodInput)
                    .textFieldStyle(.roundedBorder)
                HStack(spacing: 8) {
                    ForEach(["755", "644", "600"], id: \.self) { preset in
                        Button(preset) { chmodInput = preset }
                            .controlSize(.small)
                    }
                }
                HStack {
                    Spacer()
                    Button("取消") { chmodTargetItem = nil }
                    Button("应用") {
                        controller.chmodItem(item, octalString: chmodInput)
                        chmodTargetItem = nil
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(24)
            .frame(width: 360)
        }
        .alert("确认删除？", isPresented: Binding(
            get: { deletingItem != nil },
            set: { if !$0 { deletingItem = nil } }
        )) {
            Button("取消", role: .cancel) { deletingItem = nil }
            Button("删除", role: .destructive) {
                if let target = deletingItem {
                    controller.deleteItem(target)
                }
                deletingItem = nil
            }
        } message: {
            if let target = deletingItem {
                Text(target.isDirectory
                     ? "确定要递归删除文件夹「\(target.name)」及其内部全部内容吗？此操作不可撤销。"
                     : "确定要永久删除文件「\(target.name)」吗？此操作不可撤销。")
            }
        }
    }

    private func singleInputSheet(
        title: String,
        placeholder: String,
        buttonTitle: String,
        onConfirm: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.title3)
            TextField(placeholder, text: $nameInput)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("取消", action: onCancel)
                Button(buttonTitle, action: onConfirm)
                    .keyboardShortcut(.defaultAction)
                    .disabled(nameInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 360)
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
