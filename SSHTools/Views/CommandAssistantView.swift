import SwiftUI

/// 控制台右侧常用命令提醒与快捷发送面板。
struct CommandAssistantView: View {
    @ObservedObject var controller: SSHSessionController
    @ObservedObject var preferences: TerminalPreferences

    @State private var searchText = ""
    @State private var selectedCategory = "全部"
    @State private var showAddSheet = false
    @State private var pendingDangerousSnippet: CommandSnippet?

    @State private var draftTitle = ""
    @State private var draftCommand = ""
    @State private var draftCategory = "自定义"
    @State private var draftDetail = ""
    @State private var draftDangerous = false

    private var categories: [String] {
        var seen = Set<String>()
        var result = ["全部"]
        for snippet in preferences.allSnippets {
            if seen.insert(snippet.category).inserted {
                result.append(snippet.category)
            }
        }
        return result
    }

    private var filteredSnippets: [CommandSnippet] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return preferences.allSnippets.filter { snippet in
            let categoryOK = selectedCategory == "全部" || snippet.category == selectedCategory
            guard categoryOK else { return false }
            if query.isEmpty { return true }
            return snippet.title.lowercased().contains(query)
                || snippet.command.lowercased().contains(query)
                || snippet.detail.lowercased().contains(query)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("命令提醒")
                    .font(.headline)
                Spacer()
                Button {
                    showAddSheet = true
                } label: {
                    Image(systemName: "plus")
                }
                .help("添加自定义命令")
                Button {
                    controller.showCommandAssistant = false
                } label: {
                    Image(systemName: "sidebar.right")
                }
                .help("收起命令提醒")
            }
            .padding(8)

            VStack(spacing: 6) {
                TextField("搜索命令或用途…", text: $searchText)
                    .textFieldStyle(.roundedBorder)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(categories, id: \.self) { category in
                            Button(category) {
                                selectedCategory = category
                            }
                            .buttonStyle(.bordered)
                            .tint(selectedCategory == category ? .accentColor : .secondary)
                            .controlSize(.small)
                        }
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 8)

            Divider()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if filteredSnippets.isEmpty {
                        Text("没有匹配的命令，可点击右上角「+」添加自定义命令。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(8)
                    } else {
                        ForEach(filteredSnippets) { snippet in
                            snippetCard(snippet)
                        }
                    }
                }
                .padding(8)
            }
        }
        .sheet(isPresented: $showAddSheet) {
            addSnippetSheet
        }
        .alert("确认执行高危命令？", isPresented: Binding(
            get: { pendingDangerousSnippet != nil },
            set: { if !$0 { pendingDangerousSnippet = nil } }
        )) {
            Button("取消", role: .cancel) {
                pendingDangerousSnippet = nil
            }
            Button("仅填入不执行") {
                if let snippet = pendingDangerousSnippet {
                    controller.insertCommand(snippet.command, execute: false)
                }
                pendingDangerousSnippet = nil
            }
            Button("确认执行", role: .destructive) {
                if let snippet = pendingDangerousSnippet {
                    controller.insertCommand(snippet.command, execute: true)
                }
                pendingDangerousSnippet = nil
            }
        } message: {
            if let snippet = pendingDangerousSnippet {
                Text("即将执行：\(snippet.command)\n\(snippet.detail)")
            }
        }
    }

    private func snippetCard(_ snippet: CommandSnippet) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(snippet.title)
                    .font(.subheadline)
                    .fontWeight(.medium)
                if snippet.isDangerous {
                    Text("高危")
                        .font(.caption2)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.red.opacity(0.16))
                        .foregroundStyle(.red)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }
                Spacer()
                if !snippet.isBuiltIn {
                    Button {
                        preferences.deleteCustomSnippet(id: snippet.id)
                    } label: {
                        Image(systemName: "trash")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("删除自定义命令")
                }
            }

            Text(snippet.command)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(6)
                .background(Color.secondary.opacity(0.1))
                .clipShape(RoundedRectangle(cornerRadius: 5))

            if !snippet.detail.isEmpty {
                Text(snippet.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Button("填入") {
                    controller.insertCommand(snippet.command, execute: false)
                }
                .controlSize(.small)
                .disabled(!controller.isConnected)

                Button("执行") {
                    if snippet.isDangerous || CommandSafetyAdvisor.warning(for: snippet.command) != nil {
                        pendingDangerousSnippet = snippet
                    } else {
                        controller.insertCommand(snippet.command, execute: true)
                    }
                }
                .controlSize(.small)
                .disabled(!controller.isConnected)

                Spacer()
                Text(snippet.category)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(8)
        .background(Color.secondary.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var addSnippetSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("添加常用命令")
                .font(.title3)
            Form {
                TextField("名称", text: $draftTitle)
                TextField("命令内容", text: $draftCommand)
                TextField("分类", text: $draftCategory)
                TextField("用途说明（可选）", text: $draftDetail)
                Toggle("标记为高危命令（执行前二次确认）", isOn: $draftDangerous)
            }
            HStack {
                Spacer()
                Button("取消") {
                    resetDraft()
                    showAddSheet = false
                }
                Button("保存") {
                    preferences.addCustomSnippet(
                        title: draftTitle,
                        command: draftCommand,
                        category: draftCategory,
                        detail: draftDetail,
                        isDangerous: draftDangerous
                    )
                    resetDraft()
                    showAddSheet = false
                }
                .keyboardShortcut(.defaultAction)
                .disabled(draftTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                          || draftCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 440)
    }

    private func resetDraft() {
        draftTitle = ""
        draftCommand = ""
        draftCategory = "自定义"
        draftDetail = ""
        draftDangerous = false
    }
}
