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

const PROMPT_REGEXES: RegExp[] = [
  // PowerShell: PS C:\Users\name> cmd
  /^PS\s+[^>]{1,200}>\s?(.*)$/,
  // Windows CMD: C:\Users\name> cmd
  /^[A-Za-z]:\\[^>]{0,200}>\s?(.*)$/,
  // Oh-My-Zsh: ➜  dir git:(main) ✗ cmd
  /^➜\s+\S+(?:\s+git:\([^)]+\)(?:\s+[✗✔×])?)?\s+(.*)$/,
  // 常见 Linux/macOS bash/zsh 提示符（含可选 (venv) 前缀）: user@host:~$ cmd / [root@host dir]# cmd / user@mac dir % cmd
  /^(?:\([^)]+\)\s*)*[^$#%\r\n]{0,140}[$#%]\s(.*)$/,
  // Starship / Powerlevel10k / Fish Unicode 箭头提示符: ❯ cmd / λ cmd / » cmd
  /^[^\r\n]{0,140}[❯λ»]\s+(.*)$/
];

/**
 * 从终端当前光标所在行的原始文本中，剔除左侧 Shell 提示符，提取用户正在输入的实际命令行（保留末尾空格以触发参数提示）。
 * 若当前行不是交互式 Shell 提示符行（如程序输出、密码输入等），返回 null。
 */
export function extractCommandFromTerminalLine(rawLine: string): string | null {
  if (!rawLine) return null;
  const lowerPrefix = rawLine.slice(0, 40).toLowerCase();
  if (lowerPrefix.includes("password:") || lowerPrefix.includes("passphrase") || lowerPrefix.includes("[sudo]")) {
    return null;
  }
  for (const re of PROMPT_REGEXES) {
    const m = re.exec(rawLine);
    if (m && m[1] !== undefined) {
      const leadingTrimmed = m[1].replace(/^[ \t]+/, "");
      const hadTrailingSpace = leadingTrimmed.endsWith(" ");
      const core = leadingTrimmed.trim();
      if (!core) return "";
      return hadTrailingSpace ? `${core} ` : core;
    }
  }
  return null;
}

export interface CommandUsageHint {
  command: string;
  syntax: string;
  flagsSummary: string;
  examples: CommandSnippet[];
}

const makeRecipe = (id: string, title: string, command: string): CommandSnippet => ({
  id: `hint-${id}`,
  title,
  command,
  detail: title,
  category: "写法推荐",
  isDangerous: false,
  isBuiltIn: true
});

const COMMAND_USAGE_HINTS: CommandUsageHint[] = [
  {
    command: "tar",
    syntax: "tar -czf 归档.tar.gz 目录/   |   tar -xzf 归档.tar.gz -C 目标目录",
    flagsSummary: "-c 打包  -x 解压  -z gzip  -j bzip2  -v 详情  -f 文件  -t 仅查看  -C 目标目录",
    examples: [
      makeRecipe("tar-pack", "打包目录", "tar -czf archive.tar.gz ./dir"),
      makeRecipe("tar-unpack", "解压到当前目录", "tar -xzf archive.tar.gz"),
      makeRecipe("tar-unpack-c", "解压到指定目录", "tar -xzf archive.tar.gz -C /tmp"),
      makeRecipe("tar-list", "查看包内容", "tar -tzf archive.tar.gz")
    ]
  },
  {
    command: "zip",
    syntax: "zip -r 输出.zip 目录/ 文件",
    flagsSummary: "-r 递归目录  -q 静默  -x 排除匹配  -e 加密压缩",
    examples: [
      makeRecipe("zip-pack", "递归打包目录", "zip -r archive.zip ./dir"),
      makeRecipe("zip-exclude", "排除 node_modules", "zip -r app.zip . -x '*/node_modules/*' '*.git*'")
    ]
  },
  {
    command: "unzip",
    syntax: "unzip 压缩包.zip -d 目标目录",
    flagsSummary: "-d 指定解压目录  -l 仅查看列表  -o 直接覆盖",
    examples: [
      makeRecipe("unzip-d", "解压到指定目录", "unzip archive.zip -d ./out"),
      makeRecipe("unzip-l", "查看压缩包内容", "unzip -l archive.zip")
    ]
  },
  {
    command: "find",
    syntax: "find 路径 -name '模式' -type f|d [-size +100M] [-mtime -7]",
    flagsSummary: "-name 按名  -iname 忽略大小写  -type f/d 文件/目录  -size 大小  -mtime 天数  -maxdepth 深度",
    examples: [
      makeRecipe("find-name", "按文件名查找", "find . -name '*.log'"),
      makeRecipe("find-size", "查大于 100M 文件", "find / -type f -size +100M 2>/dev/null"),
      makeRecipe("find-mtime", "查 7 天内修改文件", "find . -type f -mtime -7"),
      makeRecipe("find-empty", "查空目录", "find . -type d -empty")
    ]
  },
  {
    command: "grep",
    syntax: "grep -rn '关键词' 路径/",
    flagsSummary: "-r 递归  -n 行号  -i 忽略大小写  -E 正则  -v 反向排除  -C 3 上下文行数",
    examples: [
      makeRecipe("grep-rn", "递归搜索并显示行号", "grep -rn 'ERROR' ./logs"),
      makeRecipe("grep-ctx", "忽略大小写+上下文", "grep -rni -C 3 'timeout' ."),
      makeRecipe("grep-clean", "排除注释与空行", "grep -Ev '^#|^$' /etc/nginx/nginx.conf")
    ]
  },
  {
    command: "sed",
    syntax: "sed -i 's/旧内容/新内容/g' 文件",
    flagsSummary: "-i 原地修改  -n 静默配合 p 打印  -E 扩展正则",
    examples: [
      makeRecipe("sed-sub", "全局替换文本", "sed -i 's/foo/bar/g' file.txt"),
      makeRecipe("sed-range", "查看第 10~30 行", "sed -n '10,30p' file.log")
    ]
  },
  {
    command: "awk",
    syntax: "awk -F'分隔符' '{print $1, $2}' 文件",
    flagsSummary: "-F 指定分隔符  NR 行号  NF 列数  $0 整行  $1 第一列",
    examples: [
      makeRecipe("awk-col", "按列提取", "awk '{print $1, $NF}' file.txt"),
      makeRecipe("awk-sum", "统计求和", "awk '{sum+=$1} END {print sum}' data.txt")
    ]
  },
  {
    command: "rsync",
    syntax: "rsync -avz --progress 源路径/ 目标路径/",
    flagsSummary: "-a 归档保留属性  -v 详情  -z 压缩  --progress 进度  --delete 镜像同步  -n 预演",
    examples: [
      makeRecipe("rsync-sync", "增量同步目录", "rsync -avz --progress ./src/ user@host:/data/dst/"),
      makeRecipe("rsync-dry", "先预演再同步", "rsync -avzn --delete ./src/ ./dst/"),
      makeRecipe("rsync-port", "指定 SSH 端口", "rsync -avz -e 'ssh -p 2222' ./src/ user@host:/data/")
    ]
  },
  {
    command: "scp",
    syntax: "scp [-P 端口] [-r] 源文件 user@host:/目标路径",
    flagsSummary: "-P 指定端口（大写 P）  -r 递归目录  -i 指定私钥  -C 开启压缩",
    examples: [
      makeRecipe("scp-up", "上传目录到远端", "scp -r ./dist user@host:/var/www/"),
      makeRecipe("scp-down", "从远端下载文件", "scp -P 22 user@host:/path/file ./")
    ]
  },
  {
    command: "ssh",
    syntax: "ssh [-p 端口] [-i 私钥] [-L 本地端口:目标:远端端口] user@host",
    flagsSummary: "-p 端口  -i 私钥  -L 本地端口转发  -R 远程转发  -D SOCKS 代理  -Y X11 转发",
    examples: [
      makeRecipe("ssh-fwd", "本地端口转发", "ssh -N -L 8080:127.0.0.1:80 user@host"),
      makeRecipe("ssh-x11", "开启 X11 图形转发", "ssh -Y user@host")
    ]
  },
  {
    command: "curl",
    syntax: "curl -X POST -H 'Content-Type: application/json' -d '{}' URL",
    flagsSummary: "-X 方法  -H 请求头  -d 请求体  -I 仅响应头  -L 跟随重定向  -o 保存文件  -k 跳过证书校验",
    examples: [
      makeRecipe("curl-head", "查看响应头与状态", "curl -I -L https://example.com"),
      makeRecipe("curl-post", "发送 JSON POST", "curl -sS -X POST -H 'Content-Type: application/json' -d '{\"key\":\"val\"}' http://127.0.0.1:8080/api"),
      makeRecipe("curl-dl", "下载并保留原文件名", "curl -LO https://example.com/file.tar.gz")
    ]
  },
  {
    command: "docker compose",
    syntax: "docker compose up -d   |   docker compose logs -f [服务名]",
    flagsSummary: "up -d 后台启动  down 停止并移除  logs -f 实时日志  ps 状态  restart 重启",
    examples: [
      makeRecipe("dc-up", "后台启动服务", "docker compose up -d"),
      makeRecipe("dc-logs", "实时跟踪日志", "docker compose logs -f --tail=100"),
      makeRecipe("dc-build", "重新构建并启动", "docker compose up -d --build")
    ]
  },
  {
    command: "docker",
    syntax: "docker ps -a  |  docker logs -f 容器  |  docker exec -it 容器 sh",
    flagsSummary: "ps 容器列表  logs -f 实时日志  exec -it 交互进入  images 镜像  stats 资源占用",
    examples: [
      makeRecipe("dk-ps", "查看所有容器", "docker ps -a"),
      makeRecipe("dk-logs", "实时查看容器日志", "docker logs -f --tail=200 <container>"),
      makeRecipe("dk-exec", "进入容器交互终端", "docker exec -it <container> /bin/bash"),
      makeRecipe("dk-stats", "查看容器资源占用", "docker stats --no-stream")
    ]
  },
  {
    command: "kubectl",
    syntax: "kubectl [-n 命名空间] get|describe|logs|exec 资源",
    flagsSummary: "-n 命名空间  -A 全部命名空间  -o wide/yaml 输出格式  -f 持续跟踪日志",
    examples: [
      makeRecipe("k8s-pods", "查看全部 Pod", "kubectl get pods -A -o wide"),
      makeRecipe("k8s-logs", "跟踪 Pod 日志", "kubectl logs -f --tail=100 -n default <pod>"),
      makeRecipe("k8s-exec", "进入 Pod 终端", "kubectl exec -it -n default <pod> -- /bin/sh"),
      makeRecipe("k8s-events", "查看最近事件", "kubectl get events --sort-by=.lastTimestamp -A")
    ]
  },
  {
    command: "git",
    syntax: "git status  |  git log --oneline -n 20  |  git diff",
    flagsSummary: "status 状态  pull --rebase 拉取  checkout -b 新分支  stash 暂存  reset --soft 撤回提交",
    examples: [
      makeRecipe("git-log", "精简分支日志", "git log --oneline --graph --decorate -n 20"),
      makeRecipe("git-stash", "暂存当前改动", "git stash push -m 'wip'"),
      makeRecipe("git-pull", "拉取最新代码", "git pull --rebase")
    ]
  },
  {
    command: "systemctl",
    syntax: "systemctl status|start|stop|restart|reload 服务名",
    flagsSummary: "status 状态  restart 重启  enable 开机自启  daemon-reload 重载配置",
    examples: [
      makeRecipe("sc-status", "查看服务状态", "systemctl status nginx --no-pager"),
      makeRecipe("sc-reload", "重载 systemd 配置", "systemctl daemon-reload"),
      makeRecipe("sc-failed", "查看失败服务", "systemctl --failed")
    ]
  },
  {
    command: "journalctl",
    syntax: "journalctl -u 服务名 -n 100 -f",
    flagsSummary: "-u 指定服务  -f 实时跟踪  -n 最近 N 行  --since '1 hour ago' 时间范围  -p err 仅错误",
    examples: [
      makeRecipe("jc-follow", "跟踪服务日志", "journalctl -u nginx -n 100 -f"),
      makeRecipe("jc-err", "查看近 1 小时错误", "journalctl --since '1 hour ago' -p err --no-pager")
    ]
  },
  {
    command: "nginx",
    syntax: "nginx -t   |   nginx -s reload",
    flagsSummary: "-t 检查配置语法  -T 输出完整配置  -s reload 平滑重载",
    examples: [
      makeRecipe("ng-reload", "检查配置并重载", "nginx -t && nginx -s reload"),
      makeRecipe("ng-dump", "导出完整生效配置", "nginx -T")
    ]
  },
  {
    command: "ss",
    syntax: "ss -tulnp [| grep 端口]",
    flagsSummary: "-t TCP  -u UDP  -l 监听中  -n 数字端口  -p 显示进程",
    examples: [
      makeRecipe("ss-listen", "查看所有监听端口", "ss -tulnp"),
      makeRecipe("ss-summary", "统计连接状态", "ss -s")
    ]
  },
  {
    command: "lsof",
    syntax: "lsof -i :端口号   |   lsof +D 目录",
    flagsSummary: "-i :端口 查占用进程  -P 不解析端口名  -n 不解析域名  -p PID",
    examples: [
      makeRecipe("lsof-port", "查端口占用进程", "lsof -i :8080 -P -n"),
      makeRecipe("lsof-del", "查已删但未释放文件", "lsof +L1")
    ]
  },
  {
    command: "ps",
    syntax: "ps aux --sort=-%mem | head -n 20",
    flagsSummary: "aux 全部进程  -ef 树形/完整命令  --sort=-%cpu/-%mem 排序",
    examples: [
      makeRecipe("ps-mem", "按内存占用排序", "ps aux --sort=-%mem | head -n 20"),
      makeRecipe("ps-cpu", "按 CPU 占用排序", "ps aux --sort=-%cpu | head -n 20")
    ]
  },
  {
    command: "kill",
    syntax: "kill [-15|-9] PID   |   pkill -f 进程关键词",
    flagsSummary: "-15(默认) 优雅退出  -9 强制杀死  -HUP 重载配置",
    examples: [
      makeRecipe("kill-15", "优雅终止进程", "kill -15 <PID>"),
      makeRecipe("kill-9", "强制终止进程", "kill -9 <PID>")
    ]
  },
  {
    command: "chmod",
    syntax: "chmod [-R] 权限(755/644/600) 文件或目录",
    flagsSummary: "-R 递归  755 目录/脚本  644 普通文件  600 私钥  +x 添加执行权限",
    examples: [
      makeRecipe("chmod-x", "脚本添加执行权限", "chmod +x script.sh"),
      makeRecipe("chmod-600", "私钥安全权限 600", "chmod 600 ~/.ssh/id_ed25519"),
      makeRecipe("chmod-755", "目录标准权限 755", "chmod -R 755 ./web")
    ]
  },
  {
    command: "chown",
    syntax: "chown [-R] 用户:用户组 路径",
    flagsSummary: "-R 递归修改目录及子文件所有者",
    examples: [makeRecipe("chown-r", "递归修改所有者", "chown -R www-data:www-data /var/www")]
  },
  {
    command: "ln",
    syntax: "ln -sfn 源目标路径 软链接路径",
    flagsSummary: "-s 软链接  -f 强制覆盖已有链接  -n 目标为目录链接时不穿透",
    examples: [makeRecipe("ln-sfn", "创建/更新软链接", "ln -sfn /opt/app-v2 /opt/app-current")]
  },
  {
    command: "du",
    syntax: "du -sh * | sort -hr | head -n 20",
    flagsSummary: "-s 汇总  -h 人类可读单位  -d 1 / --max-depth=1 限制深度",
    examples: [
      makeRecipe("du-top", "查看当前目录大文件排行", "du -sh * | sort -hr | head -n 20"),
      makeRecipe("du-depth", "按一层子目录统计", "du -h --max-depth=1 . | sort -hr")
    ]
  },
  {
    command: "df",
    syntax: "df -hT   |   df -i",
    flagsSummary: "-h 人类可读  -T 显示文件系统类型  -i 查看 inode 占用",
    examples: [
      makeRecipe("df-ht", "查看磁盘空间与类型", "df -hT"),
      makeRecipe("df-i", "查看 inode 使用率", "df -i")
    ]
  },
  {
    command: "tail",
    syntax: "tail -n 200 -f 日志文件",
    flagsSummary: "-n 行数  -f 实时追踪新增内容  -F 文件轮转后自动重连",
    examples: [makeRecipe("tail-f", "实时跟踪日志（含轮转）", "tail -n 100 -F /var/log/nginx/error.log")]
  },
  {
    command: "tmux",
    syntax: "tmux new -s 名称  |  tmux ls  |  tmux attach -t 名称",
    flagsSummary: "new -s 新建会话  ls 列表  attach -t 恢复  前缀 Ctrl+B 后按 d 脱离",
    examples: [
      makeRecipe("tmux-new", "新建命名会话", "tmux new -s work"),
      makeRecipe("tmux-att", "恢复已有会话", "tmux attach -t work"),
      makeRecipe("tmux-ls", "查看所有会话", "tmux ls")
    ]
  },
  {
    command: "crontab",
    syntax: "crontab -e（编辑） |  crontab -l（查看）   格式：分 时 日 月 周 命令",
    flagsSummary: "*/5 * * * * 每 5 分钟   0 2 * * * 每天 2:00   -u 指定用户",
    examples: [
      makeRecipe("cron-l", "查看当前定时任务", "crontab -l"),
      makeRecipe("cron-e", "编辑定时任务", "crontab -e")
    ]
  },
  {
    command: "jq",
    syntax: "jq '.字段' 文件.json   |   curl -s URL | jq '.'",
    flagsSummary: "-r 去掉字符串引号  -c 紧凑单行  '.items[] | .name' 数组遍历",
    examples: [
      makeRecipe("jq-fmt", "格式化查看 JSON", "jq '.' data.json"),
      makeRecipe("jq-arr", "提取数组字段", "jq -r '.items[] | .name' data.json")
    ]
  }
];

function stripSudoPrefix(input: string): string {
  const trimmed = input.trim();
  if (trimmed.toLowerCase().startsWith("sudo ")) {
    return trimmed.slice(5).trimStart();
  }
  return trimmed;
}

export function matchCommandUsageHint(input: string): CommandUsageHint | null {
  const normalized = stripSudoPrefix(input).toLowerCase();
  if (normalized.length < 2) return null;
  const tokens = normalized.split(/\s+/).filter(Boolean);
  if (tokens.length === 0) return null;

  if (tokens.length >= 2) {
    const twoWords = `${tokens[0]} ${tokens[1]}`;
    const exactTwo = COMMAND_USAGE_HINTS.find((h) => h.command === twoWords);
    if (exactTwo) return exactTwo;
  }

  const exact = COMMAND_USAGE_HINTS.find((h) => h.command === tokens[0]);
  if (exact) return exact;

  if (tokens.length === 1 && !normalized.endsWith(" ")) {
    return COMMAND_USAGE_HINTS.find((h) => h.command.startsWith(normalized)) ?? null;
  }
  return null;
}

export function matchInlineSuggestions(
  input: string,
  snippets: CommandSnippet[],
  history: string[] = [],
  limit = 6
): CommandSnippet[] {
  const trimmed = input.trim();
  if (trimmed.length < 2) return [];
  const lower = trimmed.toLowerCase();
  const normalizedLower = stripSudoPrefix(trimmed).toLowerCase();

  const results: CommandSnippet[] = [];
  const seen = new Set<string>();
  const pushIfNew = (s: CommandSnippet) => {
    const key = s.command.trim();
    if (!key || key.toLowerCase() === lower || key.toLowerCase() === normalizedLower) return;
    if (seen.has(key)) return;
    seen.add(key);
    results.push(s);
  };

  const hint = matchCommandUsageHint(trimmed);
  if (hint) {
    const matching = hint.examples.filter(
      (ex) => ex.command.toLowerCase().startsWith(normalizedLower) || normalizedLower.startsWith(hint.command)
    );
    for (const ex of matching.length > 0 ? matching : hint.examples) {
      pushIfNew(ex);
    }
  }

  for (let i = history.length - 1; i >= 0; i--) {
    const cmd = history[i];
    const cLower = cmd.toLowerCase();
    if (cLower.startsWith(lower) || cLower.startsWith(normalizedLower)) {
      pushIfNew({
        id: `hist-${i}-${cmd}`,
        title: "历史",
        command: cmd,
        detail: "本会话近期执行过的历史命令",
        category: "会话历史",
        isDangerous: false,
        isBuiltIn: true
      });
    }
  }

  const prefix = snippets.filter((s) => {
    const c = s.command.toLowerCase();
    return c.startsWith(lower) || c.startsWith(normalizedLower);
  });
  const contains = snippets.filter(
    (s) =>
      !prefix.includes(s) &&
      (s.command.toLowerCase().includes(lower) || s.title.toLowerCase().includes(lower))
  );
  for (const item of [...prefix, ...contains]) {
    pushIfNew(item);
  }
  return results.slice(0, limit);
}

export interface CommandArgSuggestion {
  id: string;
  token: string;
  description: string;
  appendSpace: boolean;
}

const arg = (token: string, description: string, appendSpace = true): CommandArgSuggestion => ({
  id: `${token}|${description}`,
  token,
  description,
  appendSpace
});

const ARGUMENT_CATALOG: Record<string, CommandArgSuggestion[]> = {
  tar: [
    arg("-czf", "打包 gzip"),
    arg("-xzf", "解压 gzip"),
    arg("-tzf", "仅查看包内容"),
    arg("-C", "指定解压目录"),
    arg("-v", "显示详细过程"),
    arg("--exclude=", "排除路径", false),
    arg("-cjf", "打包 bzip2"),
    arg("-xvf", "自动识别解压")
  ],
  zip: [
    arg("-r", "递归打包目录"),
    arg("-q", "静默模式"),
    arg("-x", "排除匹配文件"),
    arg("-e", "加密压缩"),
    arg("-9", "最高压缩率")
  ],
  unzip: [
    arg("-d", "解压到指定目录"),
    arg("-l", "仅列出内容"),
    arg("-o", "直接覆盖不询问"),
    arg("-q", "静默解压")
  ],
  find: [
    arg("-name '*.log'", "按文件名匹配"),
    arg("-iname", "忽略大小写按名"),
    arg("-type f", "仅查文件"),
    arg("-type d", "仅查目录"),
    arg("-size +100M", "大于 100M"),
    arg("-mtime -7", "7 天内修改"),
    arg("-maxdepth 2", "限制搜索深度"),
    arg("-empty", "仅查空项"),
    arg("-exec", "对结果执行命令")
  ],
  grep: [
    arg("-rn", "递归+显示行号"),
    arg("-i", "忽略大小写"),
    arg("-E", "扩展正则"),
    arg("-v", "反向排除"),
    arg("-C 3", "显示上下 3 行"),
    arg("-l", "仅输出文件名"),
    arg("--exclude-dir=node_modules", "排除目录"),
    arg("--color=auto", "高亮匹配")
  ],
  sed: [
    arg("-i", "原地修改文件"),
    arg("-n", "静默配合 p 打印"),
    arg("-E", "扩展正则"),
    arg("'s/old/new/g'", "全局替换表达式"),
    arg("'1,20p'", "打印 1~20 行")
  ],
  awk: [
    arg("-F','", "指定逗号分隔符"),
    arg("-F':'", "指定冒号分隔符"),
    arg("'{print $1, $2}'", "打印第 1、2 列"),
    arg("'{print $NF}'", "打印最后一列")
  ],
  rsync: [
    arg("-avz", "归档+详情+压缩"),
    arg("--progress", "显示传输进度"),
    arg("--delete", "删除目标多余文件"),
    arg("-n", "预演不实际写入"),
    arg("--exclude=", "排除路径", false),
    arg("-e 'ssh -p 2222'", "指定 SSH 端口")
  ],
  scp: [
    arg("-r", "递归复制目录"),
    arg("-P", "指定端口(大写P)"),
    arg("-i", "指定私钥文件"),
    arg("-C", "启用压缩传输")
  ],
  ssh: [
    arg("-p", "指定端口"),
    arg("-i", "指定私钥"),
    arg("-Y", "开启 X11 图形转发"),
    arg("-L 8080:127.0.0.1:80", "本地端口转发"),
    arg("-N", "仅转发不执行命令"),
    arg("-v", "输出调试日志")
  ],
  curl: [
    arg("-X POST", "POST 请求"),
    arg("-X GET", "GET 请求"),
    arg("-H 'Content-Type: application/json'", "JSON 请求头"),
    arg("-d '{}'", "请求体数据"),
    arg("-I", "仅看响应头"),
    arg("-L", "跟随重定向"),
    arg("-sS", "静默但显示错误"),
    arg("-o", "输出保存到文件"),
    arg("-k", "跳过 HTTPS 校验")
  ],
  docker: [
    arg("ps -a", "查看全部容器"),
    arg("logs -f --tail=100", "实时查看日志"),
    arg("exec -it", "交互进入容器"),
    arg("compose", "Compose 编排"),
    arg("images", "查看本地镜像"),
    arg("stats --no-stream", "查看资源占用"),
    arg("restart", "重启容器"),
    arg("inspect", "查看详细配置")
  ],
  "docker logs": [
    arg("-f", "持续实时跟踪"),
    arg("--tail=100", "仅看最后 100 行"),
    arg("--since 10m", "最近 10 分钟"),
    arg("-t", "显示时间戳")
  ],
  "docker exec": [
    arg("-it", "分配交互终端"),
    arg("-u root", "以 root 身份进入"),
    arg("/bin/bash", "启动 bash"),
    arg("/bin/sh", "启动 sh")
  ],
  "docker compose": [
    arg("up -d", "后台启动服务"),
    arg("down", "停止并移除"),
    arg("logs -f --tail=100", "实时跟踪日志"),
    arg("ps", "查看服务状态"),
    arg("restart", "重启服务"),
    arg("--build", "重新构建镜像")
  ],
  kubectl: [
    arg("get pods", "查看 Pod"),
    arg("logs -f", "实时看日志"),
    arg("describe", "查看资源详情"),
    arg("exec -it", "进入容器终端"),
    arg("apply -f", "应用 YAML 配置"),
    arg("-n", "指定命名空间"),
    arg("-A", "全部命名空间"),
    arg("-o wide", "宽表输出")
  ],
  "kubectl get": [
    arg("pods", "Pod 列表"),
    arg("svc", "Service 列表"),
    arg("deploy", "Deployment 列表"),
    arg("nodes", "节点列表"),
    arg("-A", "全部命名空间"),
    arg("-n", "指定命名空间"),
    arg("-o wide", "宽表显示 IP/节点"),
    arg("-o yaml", "输出 YAML"),
    arg("-w", "实时监听变化")
  ],
  "kubectl logs": [
    arg("-f", "实时跟踪"),
    arg("--tail=100", "最近 100 行"),
    arg("--previous", "上次崩溃日志"),
    arg("-c", "指定容器名"),
    arg("-n", "指定命名空间")
  ],
  git: [
    arg("status", "查看工作区状态"),
    arg("log --oneline -n 20", "精简提交日志"),
    arg("diff", "查看未暂存差异"),
    arg("pull --rebase", "变基拉取代码"),
    arg("checkout -b", "创建并切换分支"),
    arg("commit -m", "提交改动"),
    arg("stash", "暂存当前改动"),
    arg("branch -a", "查看所有分支")
  ],
  "git log": [
    arg("--oneline", "单行精简显示"),
    arg("--graph", "显示分支拓扑图"),
    arg("-n 20", "限制最近 20 条"),
    arg("--stat", "显示改动文件统计"),
    arg("--decorate", "显示分支与标签")
  ],
  "git commit": [
    arg("-m ''", "填写提交说明", false),
    arg("--amend", "修改最近一次提交"),
    arg("--no-edit", "沿用原提交说明")
  ],
  systemctl: [
    arg("status", "查看服务状态"),
    arg("restart", "重启服务"),
    arg("reload", "平滑重载配置"),
    arg("start", "启动服务"),
    arg("stop", "停止服务"),
    arg("enable", "开机自启"),
    arg("daemon-reload", "重载 unit 配置"),
    arg("--no-pager", "不分页直接输出")
  ],
  journalctl: [
    arg("-u", "指定服务名"),
    arg("-f", "实时跟踪日志"),
    arg("-n 100", "最近 100 行"),
    arg("--since '1 hour ago'", "近 1 小时"),
    arg("-p err", "仅错误级别"),
    arg("--no-pager", "不分页输出")
  ],
  nginx: [
    arg("-t", "测试配置语法"),
    arg("-s reload", "平滑重载配置"),
    arg("-T", "输出完整配置"),
    arg("-v", "查看版本号")
  ],
  ss: [
    arg("-tulnp", "所有监听 TCP/UDP+进程"),
    arg("-tulpn", "监听端口+进程"),
    arg("-s", "连接数汇总"),
    arg("-anp", "全部连接+进程")
  ],
  lsof: [
    arg("-i :", "按端口查询", false),
    arg("-P", "显示数字端口"),
    arg("-n", "不解析域名"),
    arg("-p", "按 PID 查询"),
    arg("+L1", "查已删未释放文件")
  ],
  ps: [
    arg("aux", "查看所有进程"),
    arg("-ef", "标准格式全进程"),
    arg("--sort=-%mem", "按内存降序"),
    arg("--sort=-%cpu", "按 CPU 降序")
  ],
  kill: [
    arg("-15", "优雅退出(SIGTERM)"),
    arg("-9", "强制终止(SIGKILL)"),
    arg("-HUP", "重载配置(SIGHUP)")
  ],
  chmod: [
    arg("+x", "添加可执行权限"),
    arg("755", "目录/脚本常用"),
    arg("644", "普通文件常用"),
    arg("600", "私钥/敏感文件"),
    arg("-R", "递归应用到子目录")
  ],
  chown: [
    arg("-R", "递归修改目录"),
    arg("www-data:www-data", "Web 服务用户组"),
    arg("root:root", "归属 root")
  ],
  ln: [
    arg("-sfn", "强制安全创建软链"),
    arg("-s", "创建软链接")
  ],
  du: [
    arg("-sh *", "当前目录各项大小"),
    arg("-h", "可读单位"),
    arg("--max-depth=1", "仅统计一级目录")
  ],
  df: [
    arg("-hT", "容量与文件系统类型"),
    arg("-i", "查看 inode 占用")
  ],
  tail: [
    arg("-f", "实时跟踪新增"),
    arg("-F", "跟踪且支持日志轮转"),
    arg("-n 100", "显示最后 100 行")
  ],
  tmux: [
    arg("new -s", "新建命名会话"),
    arg("attach -t", "恢复会话"),
    arg("ls", "查看所有会话"),
    arg("kill-session -t", "结束指定会话")
  ],
  crontab: [
    arg("-l", "查看当前计划任务"),
    arg("-e", "编辑计划任务"),
    arg("-u", "指定用户")
  ],
  jq: [
    arg("'.'", "格式化整个 JSON"),
    arg("-r", "输出纯文本去引号"),
    arg("-c", "紧凑单行输出")
  ]
};

export function matchArgumentSuggestions(input: string, limit = 8): CommandArgSuggestion[] {
  const hasTrailingSpace = /\s$/.test(input);
  const normalized = stripSudoPrefix(input);
  if (!normalized) return [];

  const rawTokens = normalized.split(/\s+/).filter(Boolean);
  if (rawTokens.length === 0) return [];
  const cmd = rawTokens[0].toLowerCase();

  if (!hasTrailingSpace && rawTokens.length < 2) return [];

  const partialToken = hasTrailingSpace ? "" : rawTokens[rawTokens.length - 1];
  const committedTokens = hasTrailingSpace ? rawTokens : rawTokens.slice(0, -1);

  let candidates: CommandArgSuggestion[] = [];
  if (committedTokens.length >= 2) {
    const subKey = `${cmd} ${committedTokens[1].toLowerCase()}`;
    if (ARGUMENT_CATALOG[subKey]) {
      candidates = ARGUMENT_CATALOG[subKey];
    }
  }
  if (candidates.length === 0 && ARGUMENT_CATALOG[cmd]) {
    candidates = ARGUMENT_CATALOG[cmd];
  }
  if (candidates.length === 0) return [];

  const usedLower = new Set(committedTokens.slice(1).map((t) => t.toLowerCase()));
  const unused = candidates.filter((c) => {
    const firstPart = c.token.split(/\s+/)[0].toLowerCase();
    return !usedLower.has(firstPart) && !usedLower.has(c.token.toLowerCase());
  });

  const partialLower = partialToken.toLowerCase();
  if (!partialLower) return unused.slice(0, limit);

  const prefix = unused.filter((c) => c.token.toLowerCase().startsWith(partialLower));
  const contains = unused.filter(
    (c) =>
      !prefix.includes(c) &&
      (c.token.toLowerCase().includes(partialLower) || c.description.toLowerCase().includes(partialLower))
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
