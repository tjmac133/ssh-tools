import SwiftUI

/// 控制台右侧命令面板：支持大模型自然语言查命令（授权后自动写入控制台）与常用命令提醒。
struct CommandAssistantView: View {
    @ObservedObject var controller: SSHSessionController
    @ObservedObject var preferences: TerminalPreferences

    @State private var searchText = ""
    @State private var selectedCategory = "全部"
    @State private var showAddSheet = false
    @State private var showLLMConfigSheet = false
    @State private var showAuthorizeAlert = false
    @State private var pendingDangerousCommand: (command: String, detail: String)?

    // AI 查询状态
    @State private var aiPrompt = ""
    @State private var isQueryingAI = false
    @State private var aiSuggestions: [AICommandSuggestion] = []
    @State private var aiStatusMessage: String?
    @State private var isAIError = false

    // 自定义命令草稿
    @State private var draftTitle = ""
    @State private var draftCommand = ""
    @State private var draftCategory = "自定义"
    @State private var draftDetail = ""
    @State private var draftDangerous = false

    private var hasConfiguredLLM: Bool {
        let base = preferences.llmConfig.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = preferences.llmConfig.model.trimmingCharacters(in: .whitespacesAndNewlines)
        return !base.isEmpty && !model.isEmpty
    }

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
                Text("命令助手")
                    .font(.headline)
                Spacer()
                Button {
                    showLLMConfigSheet = true
                } label: {
                    Image(systemName: "sparkles")
                }
                .help("配置大模型与自动写入授权")
                Button {
                    showAddSheet = true
                } label: {
                    Image(systemName: "plus")
                }
                .help("添加自定义命令")
                Button {
                    controller.closePanel()
                } label: {
                    Image(systemName: "sidebar.right")
                }
                .help("收起命令面板")
            }
            .padding(8)

            aiQuerySection
            Divider()

            VStack(spacing: 6) {
                TextField("搜索常用命令或用途…", text: $searchText)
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
            .padding(.vertical, 8)

            Divider()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if !aiSuggestions.isEmpty {
                        HStack {
                            Text("AI 查询结果")
                                .font(.caption)
                                .fontWeight(.semibold)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("清空") {
                                aiSuggestions = []
                                aiStatusMessage = nil
                            }
                            .font(.caption)
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                        }
                        ForEach(aiSuggestions) { suggestion in
                            aiSuggestionCard(suggestion)
                        }
                        Divider()
                            .padding(.vertical, 4)
                    }

                    if filteredSnippets.isEmpty {
                        Text("没有匹配的常用命令，可点击右上角「+」添加。")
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
        .sheet(isPresented: $showLLMConfigSheet) {
            LLMConfigSheet(preferences: preferences) {
                showLLMConfigSheet = false
            }
        }
        .alert("授权 AI 自动写入控制台？", isPresented: $showAuthorizeAlert) {
            Button("取消", role: .cancel) {}
            Button("确认授权") {
                preferences.llmConfig.allowAutoWriteToTerminal = true
            }
        } message: {
            Text("开启后，通过大模型查询到的非高危命令将自动写入当前控制台输入框（默认不自动回车执行，方便你核对；高危命令会被自动拦截）。可随时关闭授权。")
        }
        .alert("确认执行高危命令？", isPresented: Binding(
            get: { pendingDangerousCommand != nil },
            set: { if !$0 { pendingDangerousCommand = nil } }
        )) {
            Button("取消", role: .cancel) {
                pendingDangerousCommand = nil
            }
            Button("仅填入不执行") {
                if let pending = pendingDangerousCommand {
                    controller.insertCommand(pending.command, execute: false)
                }
                pendingDangerousCommand = nil
            }
            Button("确认执行", role: .destructive) {
                if let pending = pendingDangerousCommand {
                    controller.insertCommand(pending.command, execute: true)
                }
                pendingDangerousCommand = nil
            }
        } message: {
            if let pending = pendingDangerousCommand {
                Text("即将执行：\(pending.command)\n\(pending.detail)")
            }
        }
    }

    private var aiQuerySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                TextField("问 AI：如“查找大于100M的日志”", text: $aiPrompt)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        runAIQuery()
                    }
                    .disabled(isQueryingAI)

                Button {
                    runAIQuery()
                } label: {
                    if isQueryingAI {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Text("查命令")
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(isQueryingAI || aiPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            HStack(spacing: 8) {
                Button {
                    if preferences.llmConfig.allowAutoWriteToTerminal {
                        preferences.llmConfig.allowAutoWriteToTerminal = false
                    } else {
                        showAuthorizeAlert = true
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: preferences.llmConfig.allowAutoWriteToTerminal ? "checkmark.shield.fill" : "shield")
                            .foregroundStyle(preferences.llmConfig.allowAutoWriteToTerminal ? Color.green : Color.secondary)
                        Text(preferences.llmConfig.allowAutoWriteToTerminal ? "自动写入：已授权" : "自动写入：未授权")
                            .font(.caption)
                    }
                }
                .buttonStyle(.plain)
                .help("授权后，AI 查到的非高危命令会自动写入当前控制台")

                Spacer()

                Button(hasConfiguredLLM ? preferences.llmConfig.model : "配置大模型…") {
                    showLLMConfigSheet = true
                }
                .font(.caption)
                .buttonStyle(.link)
            }

            if let msg = aiStatusMessage {
                Text(msg)
                    .font(.caption)
                    .foregroundStyle(isAIError ? Color.red : Color.green)
                    .lineLimit(3)
            }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
    }

    private func runAIQuery() {
        let prompt = aiPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }
        guard hasConfiguredLLM else {
            showLLMConfigSheet = true
            return
        }

        isQueryingAI = true
        aiStatusMessage = "正在向大模型查询命令…"
        isAIError = false

        let osHint = controller.isLocal ? "macOS（本地终端）" : (controller.hostMonitor?.osText ?? "Linux / Unix 远端主机")
        let cwd = controller.currentDirectory
        let config = preferences.llmConfig
        let apiKey = KeychainStore.loadCloudSecret(kind: .llmAPIKey)

        Task {
            do {
                let results = try await AICommandAssistantService.query(
                    prompt: prompt,
                    osHint: osHint,
                    currentDirectory: cwd,
                    config: config,
                    apiKey: apiKey
                )
                aiSuggestions = results
                if let first = results.first {
                    if config.allowAutoWriteToTerminal {
                        if first.isDangerous {
                            isAIError = true
                            aiStatusMessage = "检测到高危命令，已阻止自动写入，请核对后手动操作。"
                        } else if controller.isConnected {
                            controller.insertCommand(first.command, execute: config.autoExecuteAfterWrite)
                            isAIError = false
                            aiStatusMessage = config.autoExecuteAfterWrite
                                ? "已自动写入并执行首条命令。"
                                : "已自动写入控制台（未回车，核对后按回车即可执行）。"
                        } else {
                            isAIError = false
                            aiStatusMessage = "已查到 \(results.count) 条命令（当前未连接，未自动写入）。"
                        }
                    } else {
                        isAIError = false
                        aiStatusMessage = "已查到 \(results.count) 条命令，点击「填入」或开启自动写入授权。"
                    }
                } else {
                    isAIError = true
                    aiStatusMessage = "未返回可用命令。"
                }
            } catch {
                isAIError = true
                aiStatusMessage = error.localizedDescription
            }
            isQueryingAI = false
        }
    }

    private func aiSuggestionCard(_ item: AICommandSuggestion) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.caption)
                    .foregroundStyle(Color.accentColor)
                Text("AI 建议")
                    .font(.caption)
                    .fontWeight(.medium)
                if item.isDangerous {
                    Text("高危")
                        .font(.caption2)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.red.opacity(0.16))
                        .foregroundStyle(.red)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }
                Spacer()
            }

            Text(item.command)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(6)
                .background(Color.accentColor.opacity(0.1))
                .clipShape(RoundedRectangle(cornerRadius: 5))

            if !item.explanation.isEmpty {
                Text(item.explanation)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let warning = item.warning, !warning.isEmpty {
                Text(warning)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack(spacing: 8) {
                Button("填入") {
                    controller.insertCommand(item.command, execute: false)
                }
                .controlSize(.small)
                .disabled(!controller.isConnected)

                Button("执行") {
                    if item.isDangerous || CommandSafetyAdvisor.warning(for: item.command) != nil {
                        pendingDangerousCommand = (item.command, item.warning ?? item.explanation)
                    } else {
                        controller.insertCommand(item.command, execute: true)
                    }
                }
                .controlSize(.small)
                .disabled(!controller.isConnected)

                Spacer()

                Button("收藏") {
                    let title = aiPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
                    preferences.addCustomSnippet(
                        title: title.isEmpty ? "AI 命令" : String(title.prefix(24)),
                        command: item.command,
                        category: "AI 收藏",
                        detail: item.explanation,
                        isDangerous: item.isDangerous
                    )
                    aiStatusMessage = "已收藏到常用命令。"
                    isAIError = false
                }
                .controlSize(.small)
            }
        }
        .padding(8)
        .background(Color.accentColor.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 8))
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
                        pendingDangerousCommand = (snippet.command, snippet.detail)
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

/// 大模型接口与自动写入授权配置弹窗。
private struct LLMConfigSheet: View {
    @ObservedObject var preferences: TerminalPreferences
    let onClose: () -> Void

    @State private var providerID = "openai"
    @State private var apiProtocol: LLMAPIProtocol = .openAIChatCompletions
    @State private var baseURL = ""
    @State private var model = ""
    @State private var apiKey = ""
    @State private var allowAutoWrite = false
    @State private var autoExecute = false
    @State private var hasSavedKey = false
    @State private var testStatus: String?
    @State private var isTesting = false
    @State private var testSucceeded = false

    private var currentPreset: AICommandAssistantService.ProviderPreset? {
        AICommandAssistantService.preset(for: providerID)
    }

    private var resolvedEndpointPreview: String {
        if let url = try? AICommandAssistantService.resolveEndpointURL(from: baseURL, protocolKind: apiProtocol) {
            return url.absoluteString
        }
        return "请输入有效的 http:// 或 https:// 地址"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("大模型命令查询配置")
                    .font(.title2)
                    .fontWeight(.semibold)
                Text("选择内置模型供应商或完全自定义接口地址与协议，API Key 仅保存在本机 Keychain。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 12) {
                formRow("模型供应商") {
                    Picker("", selection: $providerID) {
                        ForEach(AICommandAssistantService.providerPresets) { preset in
                            Text(preset.name).tag(preset.id)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onChange(of: providerID) { _, newID in
                        guard newID != "custom",
                              let preset = AICommandAssistantService.preset(for: newID) else {
                            return
                        }
                        apiProtocol = preset.apiProtocol
                        baseURL = preset.baseURL
                        model = preset.defaultModel
                    }
                }

                formRow("接口协议") {
                    Picker("", selection: $apiProtocol) {
                        ForEach(LLMAPIProtocol.allCases) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                formRow("接口地址") {
                    VStack(alignment: .leading, spacing: 4) {
                        TextField("https://api.openai.com/v1", text: $baseURL)
                            .textFieldStyle(.roundedBorder)
                        Text("请求地址：\(resolvedEndpointPreview)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .textSelection(.enabled)
                    }
                }

                formRow("模型名称") {
                    HStack(spacing: 6) {
                        TextField("如 gpt-4o-mini、claude-sonnet-4-20250514", text: $model)
                            .textFieldStyle(.roundedBorder)

                        if let suggested = currentPreset?.suggestedModels, !suggested.isEmpty {
                            Menu {
                                ForEach(suggested, id: \.self) { name in
                                    Button(name) {
                                        model = name
                                    }
                                }
                            } label: {
                                Text("常用")
                            }
                            .menuStyle(.borderedButton)
                            .fixedSize()
                        }
                    }
                }

                formRow("API Key") {
                    VStack(alignment: .leading, spacing: 6) {
                        SecureField(
                            hasSavedKey
                                ? "已保存（留空沿用，或输入新 Key 覆盖）"
                                : "输入 API Key（本机 Ollama 可留空）",
                            text: $apiKey
                        )
                        .textFieldStyle(.roundedBorder)

                        if hasSavedKey {
                            HStack(spacing: 8) {
                                Label("已保存在本机 Keychain", systemImage: "checkmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.green)
                                Spacer()
                                Button("清除 Key", role: .destructive) {
                                    KeychainStore.deleteCloudSecret(kind: .llmAPIKey)
                                    hasSavedKey = false
                                }
                                .controlSize(.small)
                            }
                        }
                    }
                }
            }
            .padding(14)
            .background(Color.secondary.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 10))

            VStack(alignment: .leading, spacing: 8) {
                Text("控制台自动写入授权")
                    .font(.headline)

                Toggle("授权：查询到非高危命令后自动写入控制台", isOn: $allowAutoWrite)
                Toggle("写入后自动回车执行（高危命令始终拦截）", isOn: $autoExecute)
                    .disabled(!allowAutoWrite)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.secondary.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 10))

            if let status = testStatus {
                Text(status)
                    .font(.callout)
                    .foregroundStyle(testSucceeded ? Color.green : Color.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Button("测试模型") {
                    runTest()
                }
                .disabled(isTesting
                          || baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                          || model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                if isTesting {
                    ProgressView()
                        .controlSize(.small)
                }

                Spacer()

                Button("取消", action: onClose)
                Button("保存") {
                    save()
                    onClose()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 560)
        .onAppear {
            providerID = preferences.llmConfig.providerID
            if AICommandAssistantService.preset(for: providerID) == nil {
                providerID = "custom"
            }
            apiProtocol = preferences.llmConfig.apiProtocol
            baseURL = preferences.llmConfig.baseURL
            model = preferences.llmConfig.model
            allowAutoWrite = preferences.llmConfig.allowAutoWriteToTerminal
            autoExecute = preferences.llmConfig.autoExecuteAfterWrite
            hasSavedKey = !(KeychainStore.loadCloudSecret(kind: .llmAPIKey) ?? "").isEmpty
        }
    }

    @ViewBuilder
    private func formRow<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(width: 78, alignment: .trailing)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func save() {
        preferences.llmConfig = LLMCommandConfig(
            providerID: providerID,
            apiProtocol: apiProtocol,
            baseURL: baseURL.trimmingCharacters(in: .whitespacesAndNewlines),
            model: model.trimmingCharacters(in: .whitespacesAndNewlines),
            allowAutoWriteToTerminal: allowAutoWrite,
            autoExecuteAfterWrite: allowAutoWrite ? autoExecute : false
        )
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedKey.isEmpty {
            try? KeychainStore.saveCloudSecret(trimmedKey, kind: .llmAPIKey)
            hasSavedKey = true
            apiKey = ""
        }
    }

    private func runTest() {
        isTesting = true
        testStatus = "正在测试模型连接…"
        testSucceeded = false

        let draftConfig = LLMCommandConfig(
            providerID: providerID,
            apiProtocol: apiProtocol,
            baseURL: baseURL.trimmingCharacters(in: .whitespacesAndNewlines),
            model: model.trimmingCharacters(in: .whitespacesAndNewlines),
            allowAutoWriteToTerminal: allowAutoWrite,
            autoExecuteAfterWrite: autoExecute
        )
        let effectiveKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? KeychainStore.loadCloudSecret(kind: .llmAPIKey)
            : apiKey.trimmingCharacters(in: .whitespacesAndNewlines)

        Task {
            do {
                let items = try await AICommandAssistantService.query(
                    prompt: "查看当前目录文件列表",
                    osHint: "macOS",
                    currentDirectory: "~",
                    config: draftConfig,
                    apiKey: effectiveKey
                )
                testSucceeded = true
                testStatus = "模型连接成功（示例返回：\(items.first?.command ?? "ls -la")）。"
            } catch {
                testSucceeded = false
                testStatus = "测试失败：\(error.localizedDescription)"
            }
            isTesting = false
        }
    }
}
