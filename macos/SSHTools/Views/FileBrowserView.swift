import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// SSH 连上后的远端目录浏览、多选、跨目录打包压缩、打开文本、上传下载。
struct FileBrowserView: View {
    @ObservedObject var controller: SSHSessionController
    @State private var pathDraft = ""
    @State private var selectedIDs: Set<String> = []
    @State private var showNewFolderSheet = false
    @State private var showNewFileSheet = false
    @State private var nameInput = ""
    @State private var renamingItem: RemoteFileItem?
    @State private var chmodTargetItem: RemoteFileItem?
    @State private var chmodInput = "755"
    @State private var deletingItem: RemoteFileItem?
    @State private var showStagingPopover = false
    @State private var archiveTargets: [RemoteFileItem] = []
    @State private var archiveClearStaging = false
    @State private var showArchiveSheet = false
    @State private var archiveNameInput = ""
    @State private var archiveFormat: SSHSessionController.ArchiveFormat = .tarGz

    private var selectedItems: [RemoteFileItem] {
        controller.files.filter { selectedIDs.contains($0.id) }
    }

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

                Button {
                    if !selectedItems.isEmpty {
                        openArchiveSheet(for: selectedItems, clearStaging: false)
                    } else if !controller.archiveStagingItems.isEmpty {
                        openArchiveSheet(for: controller.archiveStagingItems, clearStaging: true)
                    }
                } label: {
                    Image(systemName: "archivebox")
                }
                .disabled(!controller.isConnected || (selectedItems.isEmpty && controller.archiveStagingItems.isEmpty))
                .help("快速压缩所选项目或打包清单")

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

            Table(controller.files, selection: $selectedIDs) {
                TableColumn("名称") { item in
                    let style = FileVisualStyle.resolve(for: item)
                    let isStaged = controller.archiveStagingItems.contains { $0.path == item.path }
                    HStack(spacing: 6) {
                        Image(systemName: style.icon)
                            .foregroundStyle(style.color)
                            .frame(width: 16)
                        Text(item.name)
                            .foregroundStyle(style.textColor)
                        if isStaged {
                            Image(systemName: "archivebox.fill")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                                .help("已在跨目录打包清单中")
                        }
                    }
                    .opacity(item.name.hasPrefix(".") ? 0.72 : 1.0)
                }
                TableColumn("大小", value: \.sizeText)
                TableColumn("修改时间", value: \.modifiedText)
            }
            .contextMenu(forSelectionType: RemoteFileItem.ID.self) { ids in
                let picked = controller.files.filter { ids.contains($0.id) }
                if picked.count > 1 {
                    Button("加入跨目录打包清单（\(picked.count) 项）") {
                        controller.stageForArchive(picked)
                    }
                    Button("快速压缩所选 \(picked.count) 项…") {
                        openArchiveSheet(for: picked, clearStaging: false)
                    }
                    Divider()
                    Button("复制所有路径") {
                        let text = picked.map(\.path).joined(separator: "\n")
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(text, forType: .string)
                        controller.transferStatus = "已复制 \(picked.count) 条路径"
                    }
                } else if let item = picked.first {
                    Button(item.isDirectory ? "打开目录" : "打开文本") {
                        controller.openItem(item)
                    }
                    Button(item.isDirectory ? "下载文件夹…" : "下载…") {
                        pickDownload(item)
                    }
                    Divider()
                    Button("加入跨目录打包清单") {
                        controller.stageForArchive([item])
                    }
                    Button("快速压缩…") {
                        openArchiveSheet(for: [item], clearStaging: false)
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
                if ids.count == 1, let item = controller.files.first(where: { ids.contains($0.id) }) {
                    controller.openItem(item)
                }
            }
            .onDrop(of: [UTType.fileURL], isTargeted: nil) { providers in
                handleDrop(providers)
            }

            if !controller.archiveStagingItems.isEmpty {
                archiveStagingBar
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
            selectedIDs.removeAll()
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
        .sheet(isPresented: $showArchiveSheet) {
            archiveSheet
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

    private var archiveStagingBar: some View {
        let dirCount = Set(controller.archiveStagingItems.map { ($0.path as NSString).deletingLastPathComponent }).count
        return HStack(spacing: 8) {
            Image(systemName: "archivebox.fill")
                .foregroundStyle(.orange)
            Text("跨目录打包清单：\(controller.archiveStagingItems.count) 项（\(dirCount) 个目录）")
                .font(.caption)
                .lineLimit(1)
            Spacer()
            Button("查看清单") {
                showStagingPopover.toggle()
            }
            .controlSize(.small)
            .popover(isPresented: $showStagingPopover) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("待打包项目（\(controller.archiveStagingItems.count)）")
                            .font(.headline)
                        Spacer()
                        Button("清空") {
                            controller.clearArchiveStaging()
                            showStagingPopover = false
                        }
                        .controlSize(.small)
                    }
                    Divider()
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(controller.archiveStagingItems) { item in
                                HStack(spacing: 6) {
                                    Image(systemName: item.isDirectory ? "folder.fill" : "doc")
                                        .foregroundStyle(item.isDirectory ? .blue : .secondary)
                                    Text(item.path)
                                        .font(.caption.monospaced())
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer()
                                    Button {
                                        controller.unstageForArchive(path: item.path)
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 220)
                }
                .padding(12)
                .frame(width: 380)
            }
            Button("清空") {
                controller.clearArchiveStaging()
            }
            .controlSize(.small)
            Button("打包压缩…") {
                openArchiveSheet(for: controller.archiveStagingItems, clearStaging: true)
            }
            .controlSize(.small)
            .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(0.10))
        .overlay(alignment: .top) { Divider() }
    }

    private var archiveSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("创建压缩包")
                .font(.title3)
            Text("输出目录：\(controller.currentDirectory)")
                .font(.caption)
                .foregroundStyle(.secondary)

            Picker("压缩格式", selection: $archiveFormat) {
                ForEach(SSHSessionController.ArchiveFormat.allCases) { fmt in
                    Text(fmt.title).tag(fmt)
                }
            }
            .pickerStyle(.segmented)
            .onChange(of: archiveFormat) { _, newFmt in
                let stripped = archiveNameInput
                    .replacingOccurrences(of: ".tar.gz", with: "", options: [.caseInsensitive, .anchored, .backwards])
                    .replacingOccurrences(of: ".zip", with: "", options: [.caseInsensitive, .anchored, .backwards])
                archiveNameInput = "\(stripped).\(newFmt.rawValue)"
            }

            TextField("压缩包文件名", text: $archiveNameInput)
                .textFieldStyle(.roundedBorder)

            Text("包含项目（\(archiveTargets.count) 项，自动保留跨目录相对层级）：")
                .font(.caption)
                .foregroundStyle(.secondary)

            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(archiveTargets) { item in
                        HStack(spacing: 6) {
                            Image(systemName: item.isDirectory ? "folder.fill" : "doc")
                                .font(.caption)
                                .foregroundStyle(item.isDirectory ? .blue : .secondary)
                            Text(item.path)
                                .font(.caption.monospaced())
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 140)
            .padding(8)
            .background(Color.secondary.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 6))

            HStack {
                Spacer()
                Button("取消") { showArchiveSheet = false }
                Button("开始打包") {
                    controller.createArchive(
                        items: archiveTargets,
                        archiveName: archiveNameInput,
                        format: archiveFormat,
                        clearStagingAfter: archiveClearStaging
                    )
                    showArchiveSheet = false
                }
                .keyboardShortcut(.defaultAction)
                .disabled(archiveNameInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 440)
    }

    private func openArchiveSheet(for items: [RemoteFileItem], clearStaging: Bool) {
        archiveTargets = items
        archiveClearStaging = clearStaging
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: Date())
        let baseName = items.count == 1 ? items[0].name : "archive-\(stamp)"
        archiveNameInput = "\(baseName).\(archiveFormat.rawValue)"
        showArchiveSheet = true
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
        if item.isDirectory {
            let panel = NSOpenPanel()
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.canCreateDirectories = true
            panel.allowsMultipleSelection = false
            panel.prompt = "下载到此目录"
            panel.message = "选择保存位置（将在所选目录内创建「\(item.name)」文件夹并递归下载）"
            if panel.runModal() == .OK, let dirURL = panel.url {
                let targetURL = dirURL.appendingPathComponent(item.name, isDirectory: true)
                controller.download(item: item, to: targetURL)
            }
            return
        }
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
