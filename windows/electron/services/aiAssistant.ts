import crypto from "crypto";
import { AICommandSuggestion, LLMAPIProtocol, LLMCommandConfig } from "../../shared/types";

const DANGER_PATTERNS: Array<{ regex: RegExp; warning: string }> = [
  { regex: /\brm\s+-[a-z]*r[a-z]*f[a-z]*\s+(\/(\s|$)|\/\*|\*|\.|~)/i, warning: "高危操作：递归强制删除命令，请仔细核对目标路径！" },
  { regex: /\brm\s+-[a-z]*f[a-z]*r[a-z]*\s+(\/(\s|$)|\/\*|\*|\.|~)/i, warning: "高危操作：递归强制删除命令，请仔细核对目标路径！" },
  { regex: /\b(mkfs\.[a-z0-9]+|fdisk|parted|format\s+[a-z]:)\b/i, warning: "高危操作：磁盘格式化/分区命令可能导致数据不可逆丢失！" },
  { regex: /\bdd\s+if=/i, warning: "高危操作：dd 写入目标若填错将直接覆写磁盘数据！" },
  { regex: /\b(shutdown|reboot|poweroff|halt|init\s+0|init\s+6|Stop-Computer|Restart-Computer)\b/i, warning: "高危操作：该命令将重启或关闭主机，请确认业务影响！" },
  { regex: /\bchmod\s+-R\s+777\s+\//i, warning: "高危操作：递归修改根目录权限会破坏系统安全与服务运行！" },
  { regex: /\b(drop\s+database|drop\s+table|truncate\s+table)\b/i, warning: "高危操作：正在执行破坏性数据库删除语句！" },
  { regex: />\s*\/dev\/sd[a-z]/i, warning: "高危操作：正在直接覆写块设备！" }
];

export function detectDangerousCommand(input: string): string | null {
  const trimmed = input.trim();
  if (trimmed.length < 4) return null;
  for (const rule of DANGER_PATTERNS) {
    if (rule.regex.test(trimmed)) return rule.warning;
  }
  return null;
}

export function resolveLLMEndpoint(raw: string, protocol: LLMAPIProtocol): string {
  let trimmed = raw.trim().replace(/\/+$/, "");
  if (!trimmed) throw new Error("大模型接口地址无效，请检查 Base URL 配置。");

  if (protocol === "openAIChatCompletions") {
    if (!trimmed.endsWith("/chat/completions")) trimmed += "/chat/completions";
  } else if (protocol === "openAIResponses") {
    if (!trimmed.endsWith("/responses")) trimmed += "/responses";
  } else if (protocol === "anthropicMessages") {
    if (!trimmed.endsWith("/messages")) {
      trimmed += trimmed.endsWith("/v1") ? "/messages" : "/v1/messages";
    }
  }

  const parsed = new URL(trimmed);
  if (parsed.protocol !== "http:" && parsed.protocol !== "https:") {
    throw new Error("大模型接口地址必须以 http:// 或 https:// 开头。");
  }
  return parsed.toString();
}

export async function queryAICommands(params: {
  prompt: string;
  osHint: string;
  currentDirectory: string;
  config: LLMCommandConfig;
  apiKey?: string | null;
}): Promise<AICommandSuggestion[]> {
  const { prompt, osHint, currentDirectory, config, apiKey } = params;
  const endpoint = resolveLLMEndpoint(config.baseURL, config.apiProtocol);
  const model = config.model.trim();
  if (!model) throw new Error("请先填写大模型名称。");

  const systemPrompt = [
    "你是一名资深的 Linux、Windows PowerShell 与 macOS 终端运维专家。",
    `请根据用户的自然语言需求，结合当前环境（系统：${osHint}，当前目录：${currentDirectory}），返回 1 到 3 条最准确、可直接运行的单行命令。`,
    "请严格只输出 JSON 数组，不要输出任何额外说明文字，数组元素格式如下：",
    '[{"command":"具体的单行命令","explanation":"简明中文用途与关键参数说明","isDangerous":false,"warning":""}]',
    "如果命令涉及删除、覆盖、格式化、重启、停服或修改系统权限，必须将 isDangerous 设为 true 并在 warning 中说明风险。"
  ].join("\n");

  const headers: Record<string, string> = { "Content-Type": "application/json" };
  const trimmedKey = (apiKey ?? "").trim();
  let body: Record<string, unknown>;

  if (config.apiProtocol === "openAIChatCompletions") {
    if (trimmedKey) headers.Authorization = `Bearer ${trimmedKey}`;
    body = {
      model,
      temperature: 0.2,
      messages: [
        { role: "system", content: systemPrompt },
        { role: "user", content: prompt }
      ]
    };
  } else if (config.apiProtocol === "openAIResponses") {
    if (trimmedKey) headers.Authorization = `Bearer ${trimmedKey}`;
    body = { model, instructions: systemPrompt, input: prompt };
  } else {
    if (trimmedKey) headers["x-api-key"] = trimmedKey;
    headers["anthropic-version"] = "2023-06-01";
    body = {
      model,
      max_tokens: 1024,
      system: systemPrompt,
      messages: [{ role: "user", content: prompt }]
    };
  }

  const resp = await fetch(endpoint, {
    method: "POST",
    headers,
    body: JSON.stringify(body)
  });

  const text = await resp.text();
  if (!resp.ok) {
    let detail = text.slice(0, 200);
    try {
      const json = JSON.parse(text);
      detail = json?.error?.message || json?.message || detail;
    } catch {
      // keep raw snippet
    }
    throw new Error(`模型接口请求失败（HTTP ${resp.status}）：${detail}`);
  }

  let root: any;
  try {
    root = JSON.parse(text);
  } catch {
    throw new Error("模型返回了无法解析的 JSON 响应。");
  }

  let content = "";
  if (config.apiProtocol === "openAIChatCompletions") {
    const msgContent = root?.choices?.[0]?.message?.content;
    if (typeof msgContent === "string") content = msgContent;
    else if (Array.isArray(msgContent)) {
      content = msgContent.map((p: any) => p?.text ?? "").join("\n");
    }
  } else if (config.apiProtocol === "openAIResponses") {
    if (typeof root?.output_text === "string" && root.output_text) {
      content = root.output_text;
    } else if (Array.isArray(root?.output)) {
      const chunks: string[] = [];
      for (const item of root.output) {
        if (Array.isArray(item?.content)) {
          for (const block of item.content) {
            if (typeof block?.text === "string") chunks.push(block.text);
          }
        } else if (typeof item?.text === "string") {
          chunks.push(item.text);
        }
      }
      content = chunks.join("\n");
    }
  } else {
    if (Array.isArray(root?.content)) {
      content = root.content
        .filter((b: any) => !b?.type || b.type === "text")
        .map((b: any) => b?.text ?? "")
        .join("\n");
    }
  }

  if (!content.trim()) throw new Error("模型未返回有效内容。");
  return parseSuggestions(content);
}

function parseSuggestions(rawContent: string): AICommandSuggestion[] {
  let cleaned = rawContent.trim();
  if (cleaned.startsWith("```")) {
    const lines = cleaned.split(/\r?\n/);
    lines.shift();
    if (lines.length && lines[lines.length - 1].trim().startsWith("```")) {
      lines.pop();
    }
    cleaned = lines.join("\n").trim();
  }

  const arrStart = cleaned.indexOf("[");
  const arrEnd = cleaned.lastIndexOf("]");
  let parsedList: any[] | null = null;
  if (arrStart >= 0 && arrEnd > arrStart) {
    try {
      const candidate = JSON.parse(cleaned.slice(arrStart, arrEnd + 1));
      if (Array.isArray(candidate)) parsedList = candidate;
    } catch {
      parsedList = null;
    }
  }

  if (!parsedList) {
    const objStart = cleaned.indexOf("{");
    const objEnd = cleaned.lastIndexOf("}");
    if (objStart >= 0 && objEnd > objStart) {
      try {
        parsedList = [JSON.parse(cleaned.slice(objStart, objEnd + 1))];
      } catch {
        parsedList = null;
      }
    }
  }

  if (!parsedList || parsedList.length === 0) {
    throw new Error(`无法解析模型返回的命令：${cleaned.slice(0, 120)}`);
  }

  const results: AICommandSuggestion[] = [];
  for (const item of parsedList) {
    const command = String(item?.command ?? "").trim();
    if (!command) continue;
    const localWarning = detectDangerousCommand(command);
    const isDangerous = Boolean(item?.isDangerous) || Boolean(localWarning);
    const warning = (String(item?.warning ?? "").trim() || localWarning) ?? null;
    results.push({
      id: crypto.randomUUID(),
      command,
      explanation: String(item?.explanation ?? "").trim(),
      isDangerous,
      warning
    });
  }

  if (results.length === 0) {
    throw new Error("模型未返回有效命令。");
  }
  return results;
}
