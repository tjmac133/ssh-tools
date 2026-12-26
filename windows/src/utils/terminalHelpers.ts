import {
  CommandSnippet,
  HighlightRuleKind,
  RemoteFileItem,
  SessionGroup
} from "../../shared/types";

const DANGER_RULES: Array<{ regex: RegExp; warning: string }> = [
  { regex: /\brm\s+-[a-z]*r[a-z]*f[a-z]*\s+(\/(\s|$)|\/\*|\*|\.|~)/i, warning: "高危操作：正在输入递归强制删除命令，请仔细确认目标路径！" },
  { regex: /\brm\s+-[a-z]*f[a-z]*r[a-z]*\s+(\/(\s|$)|\/\*|\*|\.|~)/i, warning: "高危操作：正在输入递归强制删除命令，请仔细确认目标路径！" },
  { regex: /\b(mkfs\.[a-z0-9]+|fdisk|parted|format\s+[a-z]:)\b/i, warning: "高危操作：磁盘格式化/分区命令可能导致数据不可逆丢失！" },
  { regex: /\bdd\s+if=/i, warning: "高危操作：dd 写入目标若填错将直接覆写磁盘数据！" },
  { regex: /\b(shutdown|reboot|poweroff|halt|init\s+0|init\s+6|Stop-Computer|Restart-Computer)\b/i, warning: "高危操作：该命令将重启或关闭主机，请确认业务影响！" },
  { regex: /\bchmod\s+-R\s+777\s+\//i, warning: "高危操作：递归修改根目录权限会破坏系统安全！" },
  { regex: /\b(drop\s+database|drop\s+table|truncate\s+table)\b/i, warning: "高危操作：正在执行破坏性数据库删除语句！" }
];

export function detectDangerWarning(input: string): string | null {
  const trimmed = input.trim();
  if (trimmed.length < 4) return null;
  for (const r of DANGER_RULES) {
    if (r.regex.test(trimmed)) return r.warning;
  }
  return null;
}

export function matchInlineSuggestions(input: string, snippets: CommandSnippet[], limit = 4): CommandSnippet[] {
  const trimmed = input.trim();
  if (trimmed.length < 2) return [];
  const lower = trimmed.toLowerCase();
  const prefix = snippets.filter(
    (s) => s.command.toLowerCase().startsWith(lower) && s.command.toLowerCase() !== lower
  );
  const contains = snippets.filter(
    (s) =>
      !prefix.includes(s) &&
      (s.command.toLowerCase().includes(lower) || s.title.toLowerCase().includes(lower))
  );
  return [...prefix, ...contains].slice(0, limit);
}

const ANSI_ESCAPE_REGEX = /\x1b(?:\[[0-?]*[ -/]*[@-~]|\][^\x07\x1b]*(?:\x07|\x1b\\))/g;

const HIGHLIGHT_RULES: Array<{ kind: HighlightRuleKind; regex: RegExp; prefix: string }> = [
  {
    kind: "errors",
    regex: /\b(FATAL|PANIC|CRITICAL|ERROR|ERR|FAILED|FAILURE|EXCEPTION|TRACEBACK|SEGFAULT)\b|Permission denied|Connection refused|No such file or directory/g,
    prefix: "\x1b[1;91m"
  },
  {
    kind: "warnings",
    regex: /\b(WARNING|WARN|DEPRECATED|TIMEOUT|TIMED OUT)\b/gi,
    prefix: "\x1b[1;93m"
  },
  {
    kind: "success",
    regex: /\b(SUCCESS|SUCCEEDED|PASSED|HEALTHY|CONNECTED|ACTIVE \(running\))\b/g,
    prefix: "\x1b[1;92m"
  },
  {
    kind: "network",
    regex: /(?<=HTTP\/\d(?:\.\d)?\s)(?:4\d{2}|5\d{2})\b/g,
    prefix: "\x1b[1;91m"
  },
  {
    kind: "network",
    regex: /\b(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)\.){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)\b/g,
    prefix: "\x1b[36m"
  }
];

export class OutputHighlighter {
  private inAltScreen = false;

  reset(): void {
    this.inAltScreen = false;
  }

  process(text: string, enabled: boolean, kinds: HighlightRuleKind[]): string {
    if (!enabled || kinds.length === 0 || !text) return text;
    if (text.includes("\x1b[?1049h") || text.includes("\x1b[?47h") || text.includes("\x1b[?1047h")) {
      this.inAltScreen = true;
      return text;
    }
    if (text.includes("\x1b[?1049l") || text.includes("\x1b[?47l") || text.includes("\x1b[?1047l")) {
      this.inAltScreen = false;
      return text;
    }
    if (this.inAltScreen) return text;

    const active = HIGHLIGHT_RULES.filter((r) => kinds.includes(r.kind));
    if (active.length === 0) return text;

    let result = "";
    let lastIndex = 0;
    ANSI_ESCAPE_REGEX.lastIndex = 0;
    let m: RegExpExecArray | null;
    while ((m = ANSI_ESCAPE_REGEX.exec(text)) !== null) {
      if (m.index > lastIndex) {
        result += applyRules(text.slice(lastIndex, m.index), active);
      }
      result += m[0];
      lastIndex = m.index + m[0].length;
    }
    if (lastIndex < text.length) {
      result += applyRules(text.slice(lastIndex), active);
    }
    return result;
  }
}

function applyRules(plain: string, rules: typeof HIGHLIGHT_RULES): string {
  const spans: Array<{ start: number; end: number; prefix: string }> = [];
  for (const rule of rules) {
    rule.regex.lastIndex = 0;
    let match: RegExpExecArray | null;
    while ((match = rule.regex.exec(plain)) !== null) {
      const start = match.index;
      const end = start + match[0].length;
      if (end <= start) continue;
      const overlaps = spans.some((s) => start < s.end && end > s.start);
      if (!overlaps) spans.push({ start, end, prefix: rule.prefix });
    }
  }
  if (spans.length === 0) return plain;
  spans.sort((a, b) => a.start - b.start);

  let out = "";
  let cursor = 0;
  for (const s of spans) {
    if (s.start > cursor) out += plain.slice(cursor, s.start);
    out += `${s.prefix}${plain.slice(s.start, s.end)}\x1b[0m`;
    cursor = s.end;
  }
  if (cursor < plain.length) out += plain.slice(cursor);
  return out;
}

export interface FileColorStyle {
  kind: "folder" | "cert" | "archive" | "log" | "config" | "script" | "code" | "media" | "doc" | "default";
  color: string;
}

export function getFileStyle(item: RemoteFileItem): FileColorStyle {
  if (item.isDirectory) return { kind: "folder", color: "#3b82f6" };
  const name = item.name.toLowerCase();
  const dot = name.lastIndexOf(".");
  const ext = dot > 0 ? name.slice(dot + 1) : "";

  if (
    ["pem", "key", "crt", "cer", "pub", "p12", "pfx", "jks"].includes(ext) ||
    name.startsWith("id_rsa") ||
    name.startsWith("id_ed25519") ||
    name.startsWith("id_ecdsa") ||
    name === "authorized_keys" ||
    name === "known_hosts"
  ) {
    return { kind: "cert", color: "#eab308" };
  }
  if (["zip", "tar", "gz", "tgz", "bz2", "xz", "7z", "rar", "dmg", "pkg", "iso", "jar", "war"].includes(ext)) {
    return { kind: "archive", color: "#a855f7" };
  }
  if (ext === "log" || name.includes(".log.")) {
    return { kind: "log", color: "#ec4899" };
  }
  if (
    ["json", "yaml", "yml", "toml", "ini", "conf", "cfg", "xml", "plist", "env", "properties"].includes(ext) ||
    name === "dockerfile" ||
    name === "makefile" ||
    name.startsWith(".env") ||
    name.endsWith("rc")
  ) {
    return { kind: "config", color: "#f97316" };
  }
  const execBit = ((item.permissions ?? 0) & 0o111) !== 0;
  if (["sh", "zsh", "bash", "ps1", "bat", "cmd", "py", "rb", "pl"].includes(ext) || execBit) {
    return { kind: "script", color: "#22c55e" };
  }
  if (
    ["swift", "go", "rs", "c", "cc", "cpp", "h", "hpp", "java", "kt", "js", "ts", "tsx", "jsx", "php", "sql", "html", "css", "scss", "vue"].includes(ext)
  ) {
    return { kind: "code", color: "#06b6d4" };
  }
  if (["png", "jpg", "jpeg", "gif", "webp", "svg", "ico", "bmp", "mp4", "mov", "mp3", "wav"].includes(ext)) {
    return { kind: "media", color: "#14b8a6" };
  }
  if (["md", "txt", "csv", "pdf", "doc", "docx"].includes(ext)) {
    return { kind: "doc", color: "#38bdf8" };
  }
  return { kind: "default", color: "#94a3b8" };
}

export function flattenGroups(groups: SessionGroup[]): Array<{ group: SessionGroup; depth: number; path: string }> {
  const result: Array<{ group: SessionGroup; depth: number; path: string }> = [];
  const visited = new Set<string>();

  const childrenOf = (parentId: string | null) =>
    groups
      .filter((g) => (g.parentID ?? null) === parentId)
      .sort((a, b) => a.sortOrder - b.sortOrder || a.name.localeCompare(b.name));

  const walk = (parentId: string | null, depth: number, prefix: string) => {
    for (const g of childrenOf(parentId)) {
      if (visited.has(g.id)) continue;
      visited.add(g.id);
      const p = prefix ? `${prefix} / ${g.name}` : g.name;
      result.push({ group: g, depth, path: p });
      walk(g.id, depth + 1, p);
    }
  };

  walk(null, 0, "");
  for (const g of groups) {
    if (!visited.has(g.id)) result.push({ group: g, depth: 0, path: g.name });
  }
  return result;
}

export function formatBytes(bytes?: number | null): string {
  if (bytes == null) return "—";
  if (bytes < 1024) return `${bytes} B`;
  const units = ["KB", "MB", "GB", "TB"];
  let val = bytes / 1024;
  let i = 0;
  while (val >= 1024 && i < units.length - 1) {
    val /= 1024;
    i += 1;
  }
  return `${val.toFixed(1)} ${units[i]}`;
}
