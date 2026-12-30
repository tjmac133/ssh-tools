export type AuthMethod = "password" | "privateKey" | "privateKeyAndPassword";

export interface SSHSession {
  id: string;
  name: string;
  groupID?: string | null;
  host: string;
  port: number;
  username: string;
  authMethod: AuthMethod;
  privateKeyPath?: string | null;
  rememberPassword: boolean;
  rememberPassphrase: boolean;
  enableX11Forwarding?: boolean;
  updatedAt: string;
}

export interface SessionGroup {
  id: string;
  name: string;
  sortOrder: number;
  parentID?: string | null;
}

export interface SessionLibrarySnapshot {
  groups: SessionGroup[];
  sessions: SSHSession[];
}

export interface KnownHostRecord {
  host: string;
  port: number;
  openSSHPublicKey: string;
  fingerprintSHA256: string;
  trustedAt: string;
}

export interface RemoteFileItem {
  id: string;
  name: string;
  path: string;
  isDirectory: boolean;
  size?: number | null;
  permissions?: number | null;
  modifiedAt?: string | null;
}

export interface HostMonitorSnapshot {
  collectedAt: string;
  osText: string;
  uptimeText: string;
  loadText: string;
  cpuText: string;
  memoryText: string;
  diskText: string;
  networkText: string;
}

export interface HostKeyPrompt {
  requestId: string;
  kind: "firstSeen" | "changed";
  host: string;
  port: number;
  fingerprint: string;
  algorithm: string;
  previousFingerprint?: string | null;
}

export interface CredentialPrompt {
  requestId: string;
  kind: "password" | "passphrase";
  sessionName: string;
  allowsRemember: boolean;
}

export type TerminalThemeID =
  | "oneDark"
  | "tokyoNight"
  | "dracula"
  | "solarizedDark"
  | "nord"
  | "githubLight";

export interface TerminalTheme {
  id: TerminalThemeID;
  name: string;
  background: string;
  foreground: string;
  cursor: string;
  selectionBackground: string;
  ansi: string[];
}

export type HighlightRuleKind = "errors" | "warnings" | "success" | "network";
export type WorkspaceLayoutMode = "horizontal" | "vertical";
export type AuxiliaryPanel = "files" | "hostMonitor" | "commands";

export type LLMAPIProtocol =
  | "openAIChatCompletions"
  | "openAIResponses"
  | "anthropicMessages";

export interface LLMCommandConfig {
  providerID: string;
  apiProtocol: LLMAPIProtocol;
  baseURL: string;
  model: string;
  allowAutoWriteToTerminal: boolean;
  autoExecuteAfterWrite: boolean;
}

export interface CommandSnippet {
  id: string;
  title: string;
  command: string;
  category: string;
  detail: string;
  isDangerous: boolean;
  isBuiltIn: boolean;
}

export interface TerminalPreferencesSnapshot {
  selectedThemeID: TerminalThemeID;
  fontSize: number;
  highlightingEnabled: boolean;
  enabledHighlightKinds: HighlightRuleKind[];
  dangerousCommandWarningEnabled: boolean;
  customSnippets: CommandSnippet[];
  workspaceLayout: WorkspaceLayoutMode;
  sidePanelWidth: number;
  bottomPanelHeight: number;
  llmConfig?: LLMCommandConfig;
}

export type CloudSyncProvider = "baiduNetdisk" | "webDAV";
export type BaiduAuthMode = "oauth" | "accessToken";

export interface CloudSyncConfig {
  provider: CloudSyncProvider;
  baiduAuthMode: BaiduAuthMode;
  baiduAppKey: string;
  baiduRemoteDirectory: string;
  baiduAccountName?: string | null;
  baiduTokenExpiresAt?: string | null;
  webDAVBaseURL: string;
  webDAVUsername: string;
  webDAVRemoteDirectory: string;
  includeKnownHosts: boolean;
  includeCertificateFiles: boolean;
  includeCredentials: boolean;
  includeTerminalPreferences: boolean;
  autoBackupEnabled: boolean;
  extraCertificatePaths: string[];
  lastBackupAt?: string | null;
  lastRestoreAt?: string | null;
}

export interface CloudCertificateItem {
  id: string;
  storedFileName: string;
  originalPath: string;
  /** Base64 编码，与 Swift Codable Data 序列化 100% 互通 */
  content: string;
}

export interface CloudSessionCredential {
  sessionID: string;
  password?: string | null;
  passphrase?: string | null;
}

export interface CloudBackupBundle {
  version: number;
  createdAt: string;
  library: SessionLibrarySnapshot;
  knownHosts: KnownHostRecord[];
  certificates: CloudCertificateItem[];
  sessionCertificateMap: Record<string, string>;
  credentials?: CloudSessionCredential[] | null;
  terminalPreferences?: TerminalPreferencesSnapshot | null;
  llmAPIKey?: string | null;
}

export interface CloudEncryptedEnvelope {
  version: number;
  algorithm: string;
  iterations: number;
  salt: string;
  ciphertext: string;
  wrappedDEK?: string | null;
  recoverySalt?: string | null;
  recoveryWrappedDEK?: string | null;
}

export interface AICommandSuggestion {
  id: string;
  command: string;
  explanation: string;
  isDangerous: boolean;
  warning?: string | null;
}

export interface LLMProviderPreset {
  id: string;
  name: string;
  apiProtocol: LLMAPIProtocol;
  baseURL: string;
  defaultModel: string;
  suggestedModels: string[];
}

export const TERMINAL_THEMES: TerminalTheme[] = [
  {
    id: "oneDark",
    name: "One Dark Pro",
    background: "#1E222A",
    foreground: "#ABB2BF",
    cursor: "#528BFF",
    selectionBackground: "#3E4451",
    ansi: [
      "#282C34", "#E06C75", "#98C379", "#E5C07B",
      "#61AFEF", "#C678DD", "#56B6C2", "#ABB2BF",
      "#5C6370", "#F47067", "#A7DA8C", "#F0C674",
      "#7CC4FA", "#D68CEB", "#6CD4E0", "#FFFFFF"
    ]
  },
  {
    id: "tokyoNight",
    name: "Tokyo Night",
    background: "#1A1B26",
    foreground: "#C0CAF5",
    cursor: "#7AA2F7",
    selectionBackground: "#33467C",
    ansi: [
      "#15161E", "#F7768E", "#9ECE6A", "#E0AF68",
      "#7AA2F7", "#BB9AF7", "#7DCFFF", "#A9B1D6",
      "#414868", "#FF899D", "#B9F27C", "#FF9E64",
      "#8DB0FF", "#C7A9FF", "#97E2FF", "#C0CAF5"
    ]
  },
  {
    id: "dracula",
    name: "Dracula",
    background: "#282A36",
    foreground: "#F8F8F2",
    cursor: "#FF79C6",
    selectionBackground: "#44475A",
    ansi: [
      "#21222C", "#FF5555", "#50FA7B", "#F1FA8C",
      "#BD93F9", "#FF79C6", "#8BE9FD", "#F8F8F2",
      "#6272A4", "#FF6E6E", "#69FF94", "#FFFFA5",
      "#D6ACFF", "#FF92DF", "#A4FFFF", "#FFFFFF"
    ]
  },
  {
    id: "solarizedDark",
    name: "Solarized Dark",
    background: "#002B36",
    foreground: "#93A1A1",
    cursor: "#2AA198",
    selectionBackground: "#073642",
    ansi: [
      "#073642", "#DC322F", "#859900", "#B58900",
      "#268BD2", "#D33682", "#2AA198", "#EEE8D5",
      "#586E75", "#CB4B16", "#657B83", "#839496",
      "#93A1A1", "#6C71C4", "#2AA198", "#FDF6E3"
    ]
  },
  {
    id: "nord",
    name: "Nord",
    background: "#2E3440",
    foreground: "#D8DEE9",
    cursor: "#88C0D0",
    selectionBackground: "#434C5E",
    ansi: [
      "#3B4252", "#BF616A", "#A3BE8C", "#EBCB8B",
      "#81A1C1", "#B48EAD", "#88C0D0", "#E5E9F0",
      "#4C566A", "#D06F79", "#B1D196", "#F0D399",
      "#88C0D0", "#C895BF", "#8FBCBB", "#ECEFF4"
    ]
  },
  {
    id: "githubLight",
    name: "GitHub Light",
    background: "#FFFFFF",
    foreground: "#24292F",
    cursor: "#0969DA",
    selectionBackground: "#DDF4FF",
    ansi: [
      "#24292F", "#CF222E", "#1A7F37", "#9A6700",
      "#0969DA", "#8250DF", "#1B7C83", "#6E7781",
      "#57606A", "#A40E26", "#2DA44E", "#BF8700",
      "#218BFF", "#A475F9", "#3192AA", "#8C959F"
    ]
  }
];

export const BUILTIN_SNIPPETS: CommandSnippet[] = [
  { id: "builtin-1", title: "查看磁盘占用", command: "df -h", category: "系统与磁盘", detail: "按人类可读格式展示各挂载点剩余空间", isDangerous: false, isBuiltIn: true },
  { id: "builtin-2", title: "统计当前目录大小", command: "du -sh * | sort -hr | head -n 20", category: "系统与磁盘", detail: "找出当前目录下占用空间最大的前 20 项", isDangerous: false, isBuiltIn: true },
  { id: "builtin-3", title: "查看内存占用", command: "free -h", category: "系统与磁盘", detail: "查看 Linux 总内存、可用内存与 Swap", isDangerous: false, isBuiltIn: true },
  { id: "builtin-4", title: "按 CPU 排序进程", command: "ps aux --sort=-%cpu | head -n 15", category: "进程与服务", detail: "排查 CPU 占用最高的进程", isDangerous: false, isBuiltIn: true },
  { id: "builtin-5", title: "按内存排序进程", command: "ps aux --sort=-%mem | head -n 15", category: "进程与服务", detail: "排查内存占用最高的进程", isDangerous: false, isBuiltIn: true },
  { id: "builtin-6", title: "查看 systemd 服务状态", command: "systemctl status ", category: "进程与服务", detail: "填入服务名查看运行状态与最近日志", isDangerous: false, isBuiltIn: true },
  { id: "builtin-7", title: "实时追踪 systemd 日志", command: "journalctl -f -n 100 -u ", category: "日志排查", detail: "填入服务名实时跟踪最近 100 行日志", isDangerous: false, isBuiltIn: true },
  { id: "builtin-8", title: "实时追踪日志文件", command: "tail -f -n 200 ", category: "日志排查", detail: "持续输出文件末尾新增日志", isDangerous: false, isBuiltIn: true },
  { id: "builtin-9", title: "检索错误日志", command: "grep -rnE \"ERROR|WARN|Exception|FATAL\" .", category: "日志排查", detail: "在当前目录递归搜索常见错误关键字", isDangerous: false, isBuiltIn: true },
  { id: "builtin-10", title: "查看监听端口", command: "ss -tulnp || netstat -ano", category: "网络诊断", detail: "列出本机所有正在监听的 TCP/UDP 端口及进程", isDangerous: false, isBuiltIn: true },
  { id: "builtin-11", title: "测试接口响应与耗时", command: "curl -i -w \"\\n耗时: %{time_total}s\\n\" ", category: "网络诊断", detail: "打印响应头与总请求耗时", isDangerous: false, isBuiltIn: true },
  { id: "builtin-12", title: "查看网卡与 IP", command: "ip -br addr || ipconfig", category: "网络诊断", detail: "快速查看主机网卡状态与 IP 地址", isDangerous: false, isBuiltIn: true },
  { id: "builtin-13", title: "查看运行中容器", command: "docker ps --format \"table {{.Names}}\\t{{.Status}}\\t{{.Ports}}\"", category: "Docker", detail: "简洁展示容器名、状态与端口映射", isDangerous: false, isBuiltIn: true },
  { id: "builtin-14", title: "查看容器实时日志", command: "docker logs -f --tail 100 ", category: "Docker", detail: "填入容器名追踪最新日志", isDangerous: false, isBuiltIn: true },
  { id: "builtin-15", title: "查看容器资源占用", command: "docker stats --no-stream", category: "Docker", detail: "一次性输出所有容器 CPU 与内存占用", isDangerous: false, isBuiltIn: true },
  { id: "builtin-16", title: "按文件名查找", command: "find . -maxdepth 4 -iname \"*关键词*\"", category: "文件操作", detail: "在当前目录 4 层以内忽略大小写搜索文件", isDangerous: false, isBuiltIn: true },
  { id: "builtin-17", title: "打包压缩目录", command: "tar -czvf archive.tar.gz ", category: "文件操作", detail: "将目标目录打包为 gzip 压缩包", isDangerous: false, isBuiltIn: true },
  { id: "builtin-18", title: "重启服务（注意影响）", command: "sudo systemctl restart ", category: "进程与服务", detail: "会短暂中断目标服务连接", isDangerous: true, isBuiltIn: true }
];

export const LLM_PROVIDER_PRESETS: LLMProviderPreset[] = [
  { id: "openai", name: "OpenAI", apiProtocol: "openAIChatCompletions", baseURL: "https://api.openai.com/v1", defaultModel: "gpt-4o-mini", suggestedModels: ["gpt-4o-mini", "gpt-4.1-mini", "gpt-4.1", "o4-mini"] },
  { id: "anthropic", name: "Anthropic（Claude）", apiProtocol: "anthropicMessages", baseURL: "https://api.anthropic.com/v1", defaultModel: "claude-sonnet-4-20250514", suggestedModels: ["claude-sonnet-4-20250514", "claude-3-7-sonnet-latest", "claude-3-5-haiku-latest"] },
  { id: "deepseek", name: "DeepSeek", apiProtocol: "openAIChatCompletions", baseURL: "https://api.deepseek.com/v1", defaultModel: "deepseek-chat", suggestedModels: ["deepseek-chat", "deepseek-reasoner"] },
  { id: "qwen", name: "通义千问（阿里云）", apiProtocol: "openAIChatCompletions", baseURL: "https://dashscope.aliyuncs.com/compatible-mode/v1", defaultModel: "qwen-plus", suggestedModels: ["qwen-plus", "qwen-turbo", "qwen-max", "qwen2.5-coder-32b-instruct"] },
  { id: "moonshot", name: "Kimi（月之暗面）", apiProtocol: "openAIChatCompletions", baseURL: "https://api.moonshot.cn/v1", defaultModel: "moonshot-v1-8k", suggestedModels: ["moonshot-v1-8k", "moonshot-v1-32k", "kimi-k2-0711-preview"] },
  { id: "zhipu", name: "智谱 GLM", apiProtocol: "openAIChatCompletions", baseURL: "https://open.bigmodel.cn/api/paas/v4", defaultModel: "glm-4-flash", suggestedModels: ["glm-4-flash", "glm-4-plus", "glm-4-air"] },
  { id: "gemini", name: "Google Gemini", apiProtocol: "openAIChatCompletions", baseURL: "https://generativelanguage.googleapis.com/v1beta/openai", defaultModel: "gemini-2.5-flash", suggestedModels: ["gemini-2.5-flash", "gemini-2.5-pro"] },
  { id: "ollama", name: "Ollama（本机）", apiProtocol: "openAIChatCompletions", baseURL: "http://127.0.0.1:11434/v1", defaultModel: "qwen2.5-coder:7b", suggestedModels: ["qwen2.5-coder:7b", "deepseek-r1:8b", "llama3.2:latest"] },
  { id: "custom", name: "自定义中转 / 私有部署", apiProtocol: "openAIChatCompletions", baseURL: "", defaultModel: "", suggestedModels: [] }
];

export const DEFAULT_PREFERENCES: TerminalPreferencesSnapshot = {
  selectedThemeID: "oneDark",
  fontSize: 13,
  highlightingEnabled: true,
  enabledHighlightKinds: ["errors", "warnings", "success", "network"],
  dangerousCommandWarningEnabled: true,
  customSnippets: [],
  workspaceLayout: "horizontal",
  sidePanelWidth: 360,
  bottomPanelHeight: 260,
  llmConfig: {
    providerID: "openai",
    apiProtocol: "openAIChatCompletions",
    baseURL: "https://api.openai.com/v1",
    model: "gpt-4o-mini",
    allowAutoWriteToTerminal: false,
    autoExecuteAfterWrite: false
  }
};

export const DEFAULT_CLOUD_SYNC_CONFIG: CloudSyncConfig = {
  provider: "baiduNetdisk",
  baiduAuthMode: "oauth",
  baiduAppKey: "",
  baiduRemoteDirectory: "/apps/SSHTools",
  baiduAccountName: null,
  webDAVBaseURL: "",
  webDAVUsername: "",
  webDAVRemoteDirectory: "/SSHTools",
  includeKnownHosts: true,
  includeCertificateFiles: true,
  includeCredentials: true,
  includeTerminalPreferences: true,
  autoBackupEnabled: true,
  extraCertificatePaths: [],
  lastBackupAt: null,
  lastRestoreAt: null
};
