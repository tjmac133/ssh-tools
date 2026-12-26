import Foundation

/// 大模型返回的命令建议条目。
struct AICommandSuggestion: Identifiable, Equatable, Sendable {
    let id = UUID()
    let command: String
    let explanation: String
    let isDangerous: Bool
    let warning: String?
}

/// 大模型命令查询错误文案。
enum AICommandError: LocalizedError {
    case invalidEndpoint
    case missingModel
    case httpError(Int, String)
    case emptyResponse
    case parseFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidEndpoint:
            return "大模型接口地址无效，请检查 Base URL 配置。"
        case .missingModel:
            return "请先填写大模型名称（例如 gpt-4o-mini、claude-sonnet-4-20250514、deepseek-chat）。"
        case .httpError(let code, let detail):
            return detail.isEmpty ? "模型接口请求失败（HTTP \(code)）。" : "模型接口请求失败（HTTP \(code)）：\(detail)"
        case .emptyResponse:
            return "模型未返回有效内容。"
        case .parseFailed(let raw):
            return "无法解析模型返回的命令：\(raw.prefix(120))"
        }
    }
}

/// 支持自定义大模型配置及 3 种主流协议：
/// 1. OpenAI Chat Completions 格式
/// 2. OpenAI Responses API 格式
/// 3. Anthropic Messages 格式
enum AICommandAssistantService {
    struct ProviderPreset: Identifiable, Hashable, Sendable {
        let id: String
        let name: String
        let apiProtocol: LLMAPIProtocol
        let baseURL: String
        let defaultModel: String
        let suggestedModels: [String]
    }

    static let providerPresets: [ProviderPreset] = [
        ProviderPreset(
            id: "openai",
            name: "OpenAI",
            apiProtocol: .openAIChatCompletions,
            baseURL: "https://api.openai.com/v1",
            defaultModel: "gpt-4o-mini",
            suggestedModels: ["gpt-4o-mini", "gpt-4.1-mini", "gpt-4.1", "o4-mini"]
        ),
        ProviderPreset(
            id: "anthropic",
            name: "Anthropic（Claude）",
            apiProtocol: .anthropicMessages,
            baseURL: "https://api.anthropic.com/v1",
            defaultModel: "claude-sonnet-4-20250514",
            suggestedModels: ["claude-sonnet-4-20250514", "claude-3-7-sonnet-latest", "claude-3-5-haiku-latest"]
        ),
        ProviderPreset(
            id: "deepseek",
            name: "DeepSeek",
            apiProtocol: .openAIChatCompletions,
            baseURL: "https://api.deepseek.com/v1",
            defaultModel: "deepseek-chat",
            suggestedModels: ["deepseek-chat", "deepseek-reasoner"]
        ),
        ProviderPreset(
            id: "qwen",
            name: "通义千问（阿里云）",
            apiProtocol: .openAIChatCompletions,
            baseURL: "https://dashscope.aliyuncs.com/compatible-mode/v1",
            defaultModel: "qwen-plus",
            suggestedModels: ["qwen-plus", "qwen-turbo", "qwen-max", "qwen2.5-coder-32b-instruct"]
        ),
        ProviderPreset(
            id: "moonshot",
            name: "Kimi（月之暗面）",
            apiProtocol: .openAIChatCompletions,
            baseURL: "https://api.moonshot.cn/v1",
            defaultModel: "moonshot-v1-8k",
            suggestedModels: ["moonshot-v1-8k", "moonshot-v1-32k", "kimi-k2-0711-preview"]
        ),
        ProviderPreset(
            id: "zhipu",
            name: "智谱 GLM",
            apiProtocol: .openAIChatCompletions,
            baseURL: "https://open.bigmodel.cn/api/paas/v4",
            defaultModel: "glm-4-flash",
            suggestedModels: ["glm-4-flash", "glm-4-plus", "glm-4-air"]
        ),
        ProviderPreset(
            id: "gemini",
            name: "Google Gemini",
            apiProtocol: .openAIChatCompletions,
            baseURL: "https://generativelanguage.googleapis.com/v1beta/openai",
            defaultModel: "gemini-2.5-flash",
            suggestedModels: ["gemini-2.5-flash", "gemini-2.5-pro"]
        ),
        ProviderPreset(
            id: "ollama",
            name: "Ollama（本机）",
            apiProtocol: .openAIChatCompletions,
            baseURL: "http://127.0.0.1:11434/v1",
            defaultModel: "qwen2.5-coder:7b",
            suggestedModels: ["qwen2.5-coder:7b", "deepseek-r1:8b", "llama3.2:latest"]
        ),
        ProviderPreset(
            id: "custom",
            name: "自定义中转 / 私有部署",
            apiProtocol: .openAIChatCompletions,
            baseURL: "",
            defaultModel: "",
            suggestedModels: []
        )
    ]

    static func preset(for id: String) -> ProviderPreset? {
        providerPresets.first { $0.id == id }
    }

    static func query(
        prompt: String,
        osHint: String,
        currentDirectory: String,
        config: LLMCommandConfig,
        apiKey: String?
    ) async throws -> [AICommandSuggestion] {
        let endpoint = try resolveEndpointURL(from: config.baseURL, protocolKind: config.apiProtocol)
        let modelName = config.model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !modelName.isEmpty else {
            throw AICommandError.missingModel
        }

        let systemPrompt = """
        你是一名资深的 Linux 与 macOS 终端运维专家。
        请根据用户的自然语言需求，结合当前环境（系统：\(osHint)，当前目录：\(currentDirectory)），返回 1 到 3 条最准确、可直接运行的单行 Shell 命令。
        请严格只输出 JSON 数组，不要输出任何额外说明文字，数组元素格式如下：
        [
          {
            "command": "具体的单行 shell 命令",
            "explanation": "简明中文用途与关键参数说明",
            "isDangerous": false,
            "warning": ""
          }
        ]
        如果命令涉及删除、覆盖、格式化、重启、停服或修改系统权限，必须将 isDangerous 设为 true 并在 warning 中说明风险。
        """

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 45
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let trimmedKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let payload: [String: Any]

        switch config.apiProtocol {
        case .openAIChatCompletions:
            if !trimmedKey.isEmpty {
                request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
            }
            payload = [
                "model": modelName,
                "temperature": 0.2,
                "messages": [
                    ["role": "system", "content": systemPrompt],
                    ["role": "user", "content": prompt]
                ]
            ]

        case .openAIResponses:
            if !trimmedKey.isEmpty {
                request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
            }
            payload = [
                "model": modelName,
                "instructions": systemPrompt,
                "input": prompt
            ]

        case .anthropicMessages:
            if !trimmedKey.isEmpty {
                request.setValue(trimmedKey, forHTTPHeaderField: "x-api-key")
            }
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            payload = [
                "model": modelName,
                "max_tokens": 1024,
                "system": systemPrompt,
                "messages": [
                    ["role": "user", "content": prompt]
                ]
            ]
        }

        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let detail = extractErrorMessage(from: data)
            throw AICommandError.httpError(http.statusCode, detail)
        }

        let content = try extractTextContent(from: data, protocolKind: config.apiProtocol)
        return try parseSuggestions(from: content)
    }

    static func resolveEndpointURL(from raw: String, protocolKind: LLMAPIProtocol) throws -> URL {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        guard !trimmed.isEmpty else { throw AICommandError.invalidEndpoint }

        switch protocolKind {
        case .openAIChatCompletions:
            if !trimmed.hasSuffix("/chat/completions") {
                trimmed += "/chat/completions"
            }
        case .openAIResponses:
            if !trimmed.hasSuffix("/responses") {
                trimmed += "/responses"
            }
        case .anthropicMessages:
            if !trimmed.hasSuffix("/messages") {
                if trimmed.hasSuffix("/v1") {
                    trimmed += "/messages"
                } else {
                    trimmed += "/v1/messages"
                }
            }
        }

        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            throw AICommandError.invalidEndpoint
        }
        return url
    }

    private static func extractTextContent(from data: Data, protocolKind: LLMAPIProtocol) throws -> String {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AICommandError.emptyResponse
        }

        switch protocolKind {
        case .openAIChatCompletions:
            guard let choices = root["choices"] as? [[String: Any]],
                  let message = choices.first?["message"] as? [String: Any] else {
                throw AICommandError.emptyResponse
            }
            if let text = message["content"] as? String, !text.isEmpty {
                return text
            }
            if let parts = message["content"] as? [[String: Any]] {
                let joined = parts.compactMap { $0["text"] as? String }.joined(separator: "\n")
                if !joined.isEmpty { return joined }
            }
            throw AICommandError.emptyResponse

        case .openAIResponses:
            if let outputText = root["output_text"] as? String, !outputText.isEmpty {
                return outputText
            }
            if let output = root["output"] as? [[String: Any]] {
                var chunks: [String] = []
                for item in output {
                    if let contentList = item["content"] as? [[String: Any]] {
                        for block in contentList {
                            if let text = block["text"] as? String, !text.isEmpty {
                                chunks.append(text)
                            }
                        }
                    } else if let text = item["text"] as? String, !text.isEmpty {
                        chunks.append(text)
                    }
                }
                if !chunks.isEmpty {
                    return chunks.joined(separator: "\n")
                }
            }
            throw AICommandError.emptyResponse

        case .anthropicMessages:
            if let contentList = root["content"] as? [[String: Any]] {
                let texts = contentList.compactMap { block -> String? in
                    if let type = block["type"] as? String, type != "text" { return nil }
                    return block["text"] as? String
                }
                let joined = texts.joined(separator: "\n")
                if !joined.isEmpty { return joined }
            }
            throw AICommandError.emptyResponse
        }
    }

    private struct RawItem: Decodable {
        let command: String
        let explanation: String?
        let isDangerous: Bool?
        let warning: String?
    }

    private static func parseSuggestions(from content: String) throws -> [AICommandSuggestion] {
        let cleaned = stripCodeFence(content)
        if let jsonSlice = extractJSONArray(from: cleaned),
           let data = jsonSlice.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([RawItem].self, from: data),
           !decoded.isEmpty {
            return decoded.compactMap { item -> AICommandSuggestion? in
                let cmd = item.command.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cmd.isEmpty else { return nil }
                let localWarning = CommandSafetyAdvisor.warning(for: cmd)
                let dangerous = (item.isDangerous ?? false) || (localWarning != nil)
                let warningText = [item.warning?.trimmingCharacters(in: .whitespacesAndNewlines), localWarning]
                    .compactMap { $0 }
                    .first { !$0.isEmpty }
                return AICommandSuggestion(
                    command: cmd,
                    explanation: item.explanation?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
                    isDangerous: dangerous,
                    warning: warningText
                )
            }
        }

        if let objSlice = extractJSONObject(from: cleaned),
           let data = objSlice.data(using: .utf8),
           let single = try? JSONDecoder().decode(RawItem.self, from: data) {
            let cmd = single.command.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cmd.isEmpty {
                let localWarning = CommandSafetyAdvisor.warning(for: cmd)
                let dangerous = (single.isDangerous ?? false) || (localWarning != nil)
                return [
                    AICommandSuggestion(
                        command: cmd,
                        explanation: single.explanation ?? "",
                        isDangerous: dangerous,
                        warning: single.warning ?? localWarning
                    )
                ]
            }
        }

        throw AICommandError.parseFailed(cleaned)
    }

    private static func stripCodeFence(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("```") else { return trimmed }
        var lines = trimmed.components(separatedBy: .newlines)
        if !lines.isEmpty { lines.removeFirst() }
        if let last = lines.last, last.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
            lines.removeLast()
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func extractJSONArray(from text: String) -> String? {
        guard let start = text.firstIndex(of: "["),
              let end = text.lastIndex(of: "]"),
              start <= end else {
            return nil
        }
        return String(text[start...end])
    }

    private static func extractJSONObject(from text: String) -> String? {
        guard let start = text.firstIndex(of: "{"),
              let end = text.lastIndex(of: "}"),
              start <= end else {
            return nil
        }
        return String(text[start...end])
    }

    private static func extractErrorMessage(from data: Data) -> String {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let err = json["error"] as? [String: Any], let msg = err["message"] as? String {
                return msg
            }
            if let msg = json["message"] as? String {
                return msg
            }
        }
        return String(data: data.prefix(200), encoding: .utf8) ?? ""
    }
}
