import Foundation

/// 实时命令参数 / 子命令补全提示项。
struct CommandArgSuggestion: Identifiable, Equatable {
    let id: String
    let token: String
    let description: String
    let appendSpace: Bool

    init(token: String, description: String, appendSpace: Bool = true) {
        self.id = "\(token)|\(description)"
        self.token = token
        self.description = description
        self.appendSpace = appendSpace
    }
}

/// 实时命令写法与参数速查提示。
struct CommandUsageHint: Equatable {
    let command: String
    let syntax: String
    let flagsSummary: String
    let examples: [CommandSnippet]
}

/// 高危命令检测、实时命令写法提示与常用模板联想。
enum CommandSafetyAdvisor {
    private struct DangerRule {
        let regex: NSRegularExpression
        let warning: String
    }

    private static let dangerRules: [DangerRule] = {
        func make(_ pattern: String, _ warning: String) -> DangerRule? {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
            return DangerRule(regex: regex, warning: warning)
        }

        return [
            make(#"\brm\s+-[a-z]*r[a-z]*f[a-z]*\s+(/(\s|$)|/\*|\*|\.|~)"#, "高危操作：正在输入递归强制删除命令，请仔细确认目标路径！"),
            make(#"\brm\s+-[a-z]*f[a-z]*r[a-z]*\s+(/(\s|$)|/\*|\*|\.|~)"#, "高危操作：正在输入递归强制删除命令，请仔细确认目标路径！"),
            make(#"\b(mkfs\.[a-z0-9]+|fdisk|parted)\b"#, "高危操作：磁盘格式化/分区命令可能导致数据不可逆丢失！"),
            make(#"\bdd\s+if="#, "高危操作：dd 写入目标若填错将直接覆写磁盘数据！"),
            make(#"\b(shutdown|reboot|poweroff|halt|init\s+0|init\s+6)\b"#, "高危操作：该命令将重启或关闭主机，请确认业务影响！"),
            make(#"\bchmod\s+-R\s+777\s+/"#, "高危操作：递归修改根目录权限会破坏系统安全与服务运行！"),
            make(#"\b(drop\s+database|drop\s+table|truncate\s+table)\b"#, "高危操作：正在执行破坏性数据库删除语句！"),
            make(#">\s*/dev/sd[a-z]"#, "高危操作：正在直接覆写块设备！")
        ].compactMap { $0 }
    }()

    private static func recipe(_ title: String, _ command: String) -> CommandSnippet {
        CommandSnippet(
            id: UUID(),
            title: title,
            command: command,
            category: "写法推荐",
            isBuiltIn: true
        )
    }

    /// 高频 Linux / macOS / 运维命令语法与写法库。
    private static let usageHints: [CommandUsageHint] = [
        CommandUsageHint(
            command: "tar",
            syntax: "tar -czf 归档.tar.gz 目录/   |   tar -xzf 归档.tar.gz -C 目标目录",
            flagsSummary: "-c 打包  -x 解压  -z gzip  -j bzip2  -v 详情  -f 文件  -t 仅查看  -C 目标目录",
            examples: [
                recipe("打包目录", "tar -czf archive.tar.gz ./dir"),
                recipe("解压到当前目录", "tar -xzf archive.tar.gz"),
                recipe("解压到指定目录", "tar -xzf archive.tar.gz -C /tmp"),
                recipe("查看包内容", "tar -tzf archive.tar.gz")
            ]
        ),
        CommandUsageHint(
            command: "zip",
            syntax: "zip -r 输出.zip 目录/ 文件",
            flagsSummary: "-r 递归目录  -q 静默  -x 排除匹配  -e 加密压缩",
            examples: [
                recipe("递归打包目录", "zip -r archive.zip ./dir"),
                recipe("排除 node_modules", "zip -r app.zip . -x '*/node_modules/*' '*.git*'")
            ]
        ),
        CommandUsageHint(
            command: "unzip",
            syntax: "unzip 压缩包.zip -d 目标目录",
            flagsSummary: "-d 指定解压目录  -l 仅查看列表  -o 直接覆盖",
            examples: [
                recipe("解压到指定目录", "unzip archive.zip -d ./out"),
                recipe("查看压缩包内容", "unzip -l archive.zip")
            ]
        ),
        CommandUsageHint(
            command: "find",
            syntax: "find 路径 -name '模式' -type f|d [-size +100M] [-mtime -7]",
            flagsSummary: "-name 按名  -iname 忽略大小写  -type f/d 文件/目录  -size 大小  -mtime 天数  -maxdepth 深度",
            examples: [
                recipe("按文件名查找", "find . -name '*.log'"),
                recipe("查大于 100M 文件", "find / -type f -size +100M 2>/dev/null"),
                recipe("查 7 天内修改文件", "find . -type f -mtime -7"),
                recipe("查空目录", "find . -type d -empty")
            ]
        ),
        CommandUsageHint(
            command: "grep",
            syntax: "grep -rn '关键词' 路径/",
            flagsSummary: "-r 递归  -n 行号  -i 忽略大小写  -E 正则  -v 反向排除  -C 3 上下文行数",
            examples: [
                recipe("递归搜索并显示行号", "grep -rn 'ERROR' ./logs"),
                recipe("忽略大小写+上下文", "grep -rni -C 3 'timeout' ."),
                recipe("排除注释与空行", "grep -Ev '^#|^$' /etc/nginx/nginx.conf")
            ]
        ),
        CommandUsageHint(
            command: "sed",
            syntax: "sed -i 's/旧内容/新内容/g' 文件",
            flagsSummary: "-i 原地修改（macOS 需 -i ''）  -n 静默配合 p 打印  -E 扩展正则",
            examples: [
                recipe("全局替换文本", "sed -i 's/foo/bar/g' file.txt"),
                recipe("查看第 10~30 行", "sed -n '10,30p' file.log")
            ]
        ),
        CommandUsageHint(
            command: "awk",
            syntax: "awk -F'分隔符' '{print $1, $2}' 文件",
            flagsSummary: "-F 指定分隔符  NR 行号  NF 列数  $0 整行  $1 第一列",
            examples: [
                recipe("按列提取", "awk '{print $1, $NF}' file.txt"),
                recipe("统计求和", "awk '{sum+=$1} END {print sum}' data.txt")
            ]
        ),
        CommandUsageHint(
            command: "rsync",
            syntax: "rsync -avz --progress 源路径/ 目标路径/",
            flagsSummary: "-a 归档保留属性  -v 详情  -z 压缩  --progress 进度  --delete 镜像同步  -n 预演",
            examples: [
                recipe("增量同步目录", "rsync -avz --progress ./src/ user@host:/data/dst/"),
                recipe("先预演再同步", "rsync -avzn --delete ./src/ ./dst/"),
                recipe("指定 SSH 端口", "rsync -avz -e 'ssh -p 2222' ./src/ user@host:/data/")
            ]
        ),
        CommandUsageHint(
            command: "scp",
            syntax: "scp [-P 端口] [-r] 源文件 user@host:/目标路径",
            flagsSummary: "-P 指定端口（大写 P）  -r 递归目录  -i 指定私钥  -C 开启压缩",
            examples: [
                recipe("上传目录到远端", "scp -r ./dist user@host:/var/www/"),
                recipe("从远端下载文件", "scp -P 22 user@host:/path/file ./")
            ]
        ),
        CommandUsageHint(
            command: "ssh",
            syntax: "ssh [-p 端口] [-i 私钥] [-L 本地端口:目标:远端端口] user@host",
            flagsSummary: "-p 端口  -i 私钥  -L 本地端口转发  -R 远程转发  -D SOCKS 代理  -Y X11 转发",
            examples: [
                recipe("本地端口转发", "ssh -N -L 8080:127.0.0.1:80 user@host"),
                recipe("开启 X11 图形转发", "ssh -Y user@host")
            ]
        ),
        CommandUsageHint(
            command: "curl",
            syntax: "curl -X POST -H 'Content-Type: application/json' -d '{}' URL",
            flagsSummary: "-X 方法  -H 请求头  -d 请求体  -I 仅响应头  -L 跟随重定向  -o 保存文件  -k 跳过证书校验",
            examples: [
                recipe("查看响应头与状态", "curl -I -L https://example.com"),
                recipe("发送 JSON POST", "curl -sS -X POST -H 'Content-Type: application/json' -d '{\"key\":\"val\"}' http://127.0.0.1:8080/api"),
                recipe("下载并保留原文件名", "curl -LO https://example.com/file.tar.gz")
            ]
        ),
        CommandUsageHint(
            command: "docker compose",
            syntax: "docker compose up -d   |   docker compose logs -f [服务名]",
            flagsSummary: "up -d 后台启动  down 停止并移除  logs -f 实时日志  ps 状态  restart 重启",
            examples: [
                recipe("后台启动服务", "docker compose up -d"),
                recipe("实时跟踪日志", "docker compose logs -f --tail=100"),
                recipe("重新构建并启动", "docker compose up -d --build")
            ]
        ),
        CommandUsageHint(
            command: "docker",
            syntax: "docker ps -a  |  docker logs -f 容器  |  docker exec -it 容器 sh",
            flagsSummary: "ps 容器列表  logs -f 实时日志  exec -it 交互进入  images 镜像  stats 资源占用",
            examples: [
                recipe("查看所有容器", "docker ps -a"),
                recipe("实时查看容器日志", "docker logs -f --tail=200 <container>"),
                recipe("进入容器交互终端", "docker exec -it <container> /bin/bash"),
                recipe("查看容器资源占用", "docker stats --no-stream")
            ]
        ),
        CommandUsageHint(
            command: "kubectl",
            syntax: "kubectl [-n 命名空间] get|describe|logs|exec 资源",
            flagsSummary: "-n 命名空间  -A 全部命名空间  -o wide/yaml 输出格式  -f 持续跟踪日志",
            examples: [
                recipe("查看全部 Pod", "kubectl get pods -A -o wide"),
                recipe("跟踪 Pod 日志", "kubectl logs -f --tail=100 -n default <pod>"),
                recipe("进入 Pod 终端", "kubectl exec -it -n default <pod> -- /bin/sh"),
                recipe("查看最近事件", "kubectl get events --sort-by=.lastTimestamp -A")
            ]
        ),
        CommandUsageHint(
            command: "git",
            syntax: "git status  |  git log --oneline -n 20  |  git diff",
            flagsSummary: "status 状态  pull --rebase 拉取  checkout -b 新分支  stash 暂存  reset --soft 撤回提交",
            examples: [
                recipe("精简分支日志", "git log --oneline --graph --decorate -n 20"),
                recipe("暂存当前改动", "git stash push -m 'wip'"),
                recipe("拉取最新代码", "git pull --rebase")
            ]
        ),
        CommandUsageHint(
            command: "systemctl",
            syntax: "systemctl status|start|stop|restart|reload 服务名",
            flagsSummary: "status 状态  restart 重启  enable 开机自启  daemon-reload 重载配置",
            examples: [
                recipe("查看服务状态", "systemctl status nginx --no-pager"),
                recipe("重载 systemd 配置", "systemctl daemon-reload"),
                recipe("查看失败服务", "systemctl --failed")
            ]
        ),
        CommandUsageHint(
            command: "journalctl",
            syntax: "journalctl -u 服务名 -n 100 -f",
            flagsSummary: "-u 指定服务  -f 实时跟踪  -n 最近 N 行  --since '1 hour ago' 时间范围  -p err 仅错误",
            examples: [
                recipe("跟踪服务日志", "journalctl -u nginx -n 100 -f"),
                recipe("查看近 1 小时错误", "journalctl --since '1 hour ago' -p err --no-pager")
            ]
        ),
        CommandUsageHint(
            command: "nginx",
            syntax: "nginx -t   |   nginx -s reload",
            flagsSummary: "-t 检查配置语法  -T 输出完整配置  -s reload 平滑重载",
            examples: [
                recipe("检查配置并重载", "nginx -t && nginx -s reload"),
                recipe("导出完整生效配置", "nginx -T")
            ]
        ),
        CommandUsageHint(
            command: "ss",
            syntax: "ss -tulnp [| grep 端口]",
            flagsSummary: "-t TCP  -u UDP  -l 监听中  -n 数字端口  -p 显示进程",
            examples: [
                recipe("查看所有监听端口", "ss -tulnp"),
                recipe("统计连接状态", "ss -s")
            ]
        ),
        CommandUsageHint(
            command: "lsof",
            syntax: "lsof -i :端口号   |   lsof +D 目录",
            flagsSummary: "-i :端口 查占用进程  -P 不解析端口名  -n 不解析域名  -p PID",
            examples: [
                recipe("查端口占用进程", "lsof -i :8080 -P -n"),
                recipe("查已删但未释放文件", "lsof +L1")
            ]
        ),
        CommandUsageHint(
            command: "ps",
            syntax: "ps aux --sort=-%mem | head -n 20",
            flagsSummary: "aux 全部进程  -ef 树形/完整命令  --sort=-%cpu/-%mem 排序",
            examples: [
                recipe("按内存占用排序", "ps aux --sort=-%mem | head -n 20"),
                recipe("按 CPU 占用排序", "ps aux --sort=-%cpu | head -n 20")
            ]
        ),
        CommandUsageHint(
            command: "kill",
            syntax: "kill [-15|-9] PID   |   pkill -f 进程关键词",
            flagsSummary: "-15(默认) 优雅退出  -9 强制杀死  -HUP 重载配置",
            examples: [
                recipe("优雅终止进程", "kill -15 <PID>"),
                recipe("强制终止进程", "kill -9 <PID>")
            ]
        ),
        CommandUsageHint(
            command: "chmod",
            syntax: "chmod [-R] 权限(755/644/600) 文件或目录",
            flagsSummary: "-R 递归  755 目录/脚本  644 普通文件  600 私钥  +x 添加执行权限",
            examples: [
                recipe("脚本添加执行权限", "chmod +x script.sh"),
                recipe("私钥安全权限 600", "chmod 600 ~/.ssh/id_ed25519"),
                recipe("目录标准权限 755", "chmod -R 755 ./web")
            ]
        ),
        CommandUsageHint(
            command: "chown",
            syntax: "chown [-R] 用户:用户组 路径",
            flagsSummary: "-R 递归修改目录及子文件所有者",
            examples: [
                recipe("递归修改所有者", "chown -R www-data:www-data /var/www")
            ]
        ),
        CommandUsageHint(
            command: "ln",
            syntax: "ln -sfn 源目标路径 软链接路径",
            flagsSummary: "-s 软链接  -f 强制覆盖已有链接  -n 目标为目录链接时不穿透",
            examples: [
                recipe("创建/更新软链接", "ln -sfn /opt/app-v2 /opt/app-current")
            ]
        ),
        CommandUsageHint(
            command: "du",
            syntax: "du -sh * | sort -hr | head -n 20",
            flagsSummary: "-s 汇总  -h 人类可读单位  -d 1 / --max-depth=1 限制深度",
            examples: [
                recipe("查看当前目录大文件排行", "du -sh * | sort -hr | head -n 20"),
                recipe("按一层子目录统计", "du -h --max-depth=1 . | sort -hr")
            ]
        ),
        CommandUsageHint(
            command: "df",
            syntax: "df -hT   |   df -i",
            flagsSummary: "-h 人类可读  -T 显示文件系统类型  -i 查看 inode 占用",
            examples: [
                recipe("查看磁盘空间与类型", "df -hT"),
                recipe("查看 inode 使用率", "df -i")
            ]
        ),
        CommandUsageHint(
            command: "tail",
            syntax: "tail -n 200 -f 日志文件",
            flagsSummary: "-n 行数  -f 实时追踪新增内容  -F 文件轮转后自动重连",
            examples: [
                recipe("实时跟踪日志（含轮转）", "tail -n 100 -F /var/log/nginx/error.log")
            ]
        ),
        CommandUsageHint(
            command: "tmux",
            syntax: "tmux new -s 名称  |  tmux ls  |  tmux attach -t 名称",
            flagsSummary: "new -s 新建会话  ls 列表  attach -t 恢复  前缀 Ctrl+B 后按 d 脱离",
            examples: [
                recipe("新建命名会话", "tmux new -s work"),
                recipe("恢复已有会话", "tmux attach -t work"),
                recipe("查看所有会话", "tmux ls")
            ]
        ),
        CommandUsageHint(
            command: "crontab",
            syntax: "crontab -e（编辑） |  crontab -l（查看）   格式：分 时 日 月 周 命令",
            flagsSummary: "*/5 * * * * 每 5 分钟   0 2 * * * 每天 2:00   -u 指定用户",
            examples: [
                recipe("查看当前定时任务", "crontab -l"),
                recipe("编辑定时任务", "crontab -e")
            ]
        ),
        CommandUsageHint(
            command: "jq",
            syntax: "jq '.字段' 文件.json   |   curl -s URL | jq '.'",
            flagsSummary: "-r 去掉字符串引号  -c 紧凑单行  '.items[] | .name' 数组遍历",
            examples: [
                recipe("格式化查看 JSON", "jq '.' data.json"),
                recipe("提取数组字段", "jq -r '.items[] | .name' data.json")
            ]
        )
    ]

    /// 检查当前输入行是否命中高危命令规则。
    static func warning(for input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 4 else { return nil }
        let range = NSRange(location: 0, length: (trimmed as NSString).length)
        for rule in dangerRules {
            if rule.regex.firstMatch(in: trimmed, range: range) != nil {
                return rule.warning
            }
        }
        return nil
    }

    private static let promptRegexes: [NSRegularExpression] = {
        let patterns = [
            // PowerShell: PS C:\Users\name> cmd
            #"^PS\s+[^>]{1,200}>\s?(.*)$"#,
            // Windows CMD: C:\Users\name> cmd
            #"^[A-Za-z]:\\[^>]{0,200}>\s?(.*)$"#,
            // Oh-My-Zsh robbyrussell 等主题: ➜  dir git:(main) ✗ cmd
            #"^➜\s+\S+(?:\s+git:\([^)]+\)(?:\s+[✗✔×])?)?\s+(.*)$"#,
            // 常见 Linux/macOS bash/zsh 提示符（含可选 (venv) 前缀）: user@host:~$ cmd / [root@host dir]# cmd / user@mac dir % cmd
            #"^(?:\([^)]+\)\s*)*[^$#%\r\n]{0,140}[$#%]\s(.*)$"#,
            // Starship / Powerlevel10k / Fish Unicode 箭头提示符: ❯ cmd / λ cmd / » cmd
            #"^[^\r\n]{0,140}[❯λ»]\s+(.*)$"#
        ]
        return patterns.compactMap { try? NSRegularExpression(pattern: $0, options: []) }
    }()

    /// 从终端当前光标所在行的原始文本中，剔除左侧 Shell 提示符，提取用户正在输入的实际命令行（保留末尾空格以便触发参数提示）。
    /// 若当前行不是交互式 Shell 提示符行（如程序输出、密码输入等），返回 nil。
    static func extractCommand(fromTerminalLine rawLine: String) -> String? {
        guard !rawLine.isEmpty else { return nil }
        let nsLine = rawLine as NSString
        let fullRange = NSRange(location: 0, length: nsLine.length)

        // 过滤常见密码提示行，避免把密码当命令分析
        let lowerPrefix = rawLine.prefix(40).lowercased()
        if lowerPrefix.contains("password:") || lowerPrefix.contains("passphrase") || lowerPrefix.contains("[sudo]") {
            return nil
        }

        for regex in promptRegexes {
            if let match = regex.firstMatch(in: rawLine, options: [], range: fullRange),
               match.numberOfRanges >= 2 {
                let cmdRange = match.range(at: 1)
                if cmdRange.location != NSNotFound {
                    let extracted = nsLine.substring(with: cmdRange)
                    // 仅保留末尾最多一个空格（用于感知“刚敲完空格”），去掉多余尾部空白
                    let leadingTrimmed = extracted.drop(while: { $0 == " " || $0 == "\t" })
                    let hadTrailingSpace = leadingTrimmed.last == " "
                    let core = String(leadingTrimmed).trimmingCharacters(in: .whitespaces)
                    if core.isEmpty {
                        return ""
                    }
                    return hadTrailingSpace ? "\(core) " : core
                }
            }
        }
        return nil
    }

    /// 去掉开头的 `sudo ` 等修饰前缀，提取实际主命令字符串用于写法匹配。
    private static func normalizedCommandInput(_ input: String) -> String {
        var trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("sudo ") {
            trimmed = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespaces)
        }
        return trimmed
    }

    /// 根据当前输入的命令，返回对应的语法与参数速查提示。
    static func usageHint(for input: String) -> CommandUsageHint? {
        let normalized = normalizedCommandInput(input).lowercased()
        guard normalized.count >= 2 else { return nil }

        // 优先匹配多词命令（如 `docker compose`）与精确首词匹配
        let tokens = normalized.split(separator: " ", omittingEmptySubsequences: true)
        guard let firstToken = tokens.first else { return nil }

        if tokens.count >= 2 {
            let twoWords = "\(tokens[0]) \(tokens[1])"
            if let exactTwo = usageHints.first(where: { $0.command == twoWords }) {
                return exactTwo
            }
        }

        if let exact = usageHints.first(where: { $0.command == String(firstToken) }) {
            return exact
        }

        // 正在输入第一个单词（尚未按空格）时，支持前缀匹配提示
        if tokens.count == 1 && !normalized.hasSuffix(" ") {
            return usageHints.first { $0.command.hasPrefix(normalized) }
        }
        return nil
    }

    /// 根据当前正在输入的命令前缀，综合返回命令写法推荐、常用片段与本会话历史（最多 6 条）。
    static func suggestions(
        for input: String,
        snippets: [CommandSnippet],
        history: [String] = [],
        limit: Int = 6
    ) -> [CommandSnippet] {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return [] }
        let lower = trimmed.lowercased()
        let normalizedLower = normalizedCommandInput(trimmed).lowercased()

        var results: [CommandSnippet] = []
        var seenCommands = Set<String>()

        func appendIfNew(_ snippet: CommandSnippet) {
            let key = snippet.command.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty, key.lowercased() != lower, key.lowercased() != normalizedLower else { return }
            if seenCommands.insert(key).inserted {
                results.append(snippet)
            }
        }

        // 1. 若命中了命令语法库，优先推荐该命令的实战写法模板
        if let hint = usageHint(for: trimmed) {
            let matchingExamples = hint.examples.filter {
                $0.command.lowercased().hasPrefix(normalizedLower) || normalizedLower.hasPrefix(hint.command)
            }
            for item in (matchingExamples.isEmpty ? hint.examples : matchingExamples) {
                appendIfNew(item)
            }
        }

        // 2. 匹配本会话最近执行过的历史命令
        for cmd in history.reversed() {
            let cmdLower = cmd.lowercased()
            if cmdLower.hasPrefix(lower) || cmdLower.hasPrefix(normalizedLower) {
                appendIfNew(
                    CommandSnippet(
                        id: UUID(),
                        title: "历史",
                        command: cmd,
                        category: "会话历史",
                        isBuiltIn: true
                    )
                )
            }
        }

        // 3. 匹配用户自定义与内置命令片段
        let prefixMatches = snippets.filter { snippet in
            let c = snippet.command.lowercased()
            return c.hasPrefix(lower) || c.hasPrefix(normalizedLower)
        }
        let containsMatches = snippets.filter { snippet in
            !prefixMatches.contains(snippet) && (
                snippet.command.lowercased().contains(lower)
                    || snippet.title.lowercased().contains(lower)
            )
        }
        for item in prefixMatches + containsMatches {
            appendIfNew(item)
        }

        return Array(results.prefix(limit))
    }

    /// 按命令（及子命令）索引的常用参数与子命令补全表。
    private static let argumentCatalog: [String: [CommandArgSuggestion]] = [
        "tar": [
            .init(token: "-czf", description: "打包 gzip"),
            .init(token: "-xzf", description: "解压 gzip"),
            .init(token: "-tzf", description: "仅查看包内容"),
            .init(token: "-C", description: "指定解压目录"),
            .init(token: "-v", description: "显示详细过程"),
            .init(token: "--exclude=", description: "排除路径", appendSpace: false),
            .init(token: "-cjf", description: "打包 bzip2"),
            .init(token: "-xvf", description: "自动识别解压")
        ],
        "zip": [
            .init(token: "-r", description: "递归打包目录"),
            .init(token: "-q", description: "静默模式"),
            .init(token: "-x", description: "排除匹配文件"),
            .init(token: "-e", description: "加密压缩"),
            .init(token: "-9", description: "最高压缩率")
        ],
        "unzip": [
            .init(token: "-d", description: "解压到指定目录"),
            .init(token: "-l", description: "仅列出内容"),
            .init(token: "-o", description: "直接覆盖不询问"),
            .init(token: "-q", description: "静默解压")
        ],
        "find": [
            .init(token: "-name '*.log'", description: "按文件名匹配"),
            .init(token: "-iname", description: "忽略大小写按名"),
            .init(token: "-type f", description: "仅查文件"),
            .init(token: "-type d", description: "仅查目录"),
            .init(token: "-size +100M", description: "大于 100M"),
            .init(token: "-mtime -7", description: "7 天内修改"),
            .init(token: "-maxdepth 2", description: "限制搜索深度"),
            .init(token: "-empty", description: "仅查空项"),
            .init(token: "-exec", description: "对结果执行命令")
        ],
        "grep": [
            .init(token: "-rn", description: "递归+显示行号"),
            .init(token: "-i", description: "忽略大小写"),
            .init(token: "-E", description: "扩展正则"),
            .init(token: "-v", description: "反向排除"),
            .init(token: "-C 3", description: "显示上下 3 行"),
            .init(token: "-l", description: "仅输出文件名"),
            .init(token: "--exclude-dir=node_modules", description: "排除目录"),
            .init(token: "--color=auto", description: "高亮匹配")
        ],
        "sed": [
            .init(token: "-i", description: "原地修改文件"),
            .init(token: "-n", description: "静默配合 p 打印"),
            .init(token: "-E", description: "扩展正则"),
            .init(token: "'s/old/new/g'", description: "全局替换表达式"),
            .init(token: "'1,20p'", description: "打印 1~20 行")
        ],
        "awk": [
            .init(token: "-F','", description: "指定逗号分隔符"),
            .init(token: "-F':'", description: "指定冒号分隔符"),
            .init(token: "'{print $1, $2}'", description: "打印第 1、2 列"),
            .init(token: "'{print $NF}'", description: "打印最后一列")
        ],
        "rsync": [
            .init(token: "-avz", description: "归档+详情+压缩"),
            .init(token: "--progress", description: "显示传输进度"),
            .init(token: "--delete", description: "删除目标多余文件"),
            .init(token: "-n", description: "预演不实际写入"),
            .init(token: "--exclude=", description: "排除路径", appendSpace: false),
            .init(token: "-e 'ssh -p 2222'", description: "指定 SSH 端口")
        ],
        "scp": [
            .init(token: "-r", description: "递归复制目录"),
            .init(token: "-P", description: "指定端口(大写P)"),
            .init(token: "-i", description: "指定私钥文件"),
            .init(token: "-C", description: "启用压缩传输")
        ],
        "ssh": [
            .init(token: "-p", description: "指定端口"),
            .init(token: "-i", description: "指定私钥"),
            .init(token: "-Y", description: "开启 X11 图形转发"),
            .init(token: "-L 8080:127.0.0.1:80", description: "本地端口转发"),
            .init(token: "-N", description: "仅转发不执行命令"),
            .init(token: "-v", description: "输出调试日志")
        ],
        "curl": [
            .init(token: "-X POST", description: "POST 请求"),
            .init(token: "-X GET", description: "GET 请求"),
            .init(token: "-H 'Content-Type: application/json'", description: "JSON 请求头"),
            .init(token: "-d '{}'", description: "请求体数据"),
            .init(token: "-I", description: "仅看响应头"),
            .init(token: "-L", description: "跟随重定向"),
            .init(token: "-sS", description: "静默但显示错误"),
            .init(token: "-o", description: "输出保存到文件"),
            .init(token: "-k", description: "跳过 HTTPS 校验")
        ],
        "docker": [
            .init(token: "ps -a", description: "查看全部容器"),
            .init(token: "logs -f --tail=100", description: "实时查看日志"),
            .init(token: "exec -it", description: "交互进入容器"),
            .init(token: "compose", description: "Compose 编排"),
            .init(token: "images", description: "查看本地镜像"),
            .init(token: "stats --no-stream", description: "查看资源占用"),
            .init(token: "restart", description: "重启容器"),
            .init(token: "inspect", description: "查看详细配置")
        ],
        "docker logs": [
            .init(token: "-f", description: "持续实时跟踪"),
            .init(token: "--tail=100", description: "仅看最后 100 行"),
            .init(token: "--since 10m", description: "最近 10 分钟"),
            .init(token: "-t", description: "显示时间戳")
        ],
        "docker exec": [
            .init(token: "-it", description: "分配交互终端"),
            .init(token: "-u root", description: "以 root 身份进入"),
            .init(token: "/bin/bash", description: "启动 bash"),
            .init(token: "/bin/sh", description: "启动 sh")
        ],
        "docker compose": [
            .init(token: "up -d", description: "后台启动服务"),
            .init(token: "down", description: "停止并移除"),
            .init(token: "logs -f --tail=100", description: "实时跟踪日志"),
            .init(token: "ps", description: "查看服务状态"),
            .init(token: "restart", description: "重启服务"),
            .init(token: "--build", description: "重新构建镜像")
        ],
        "kubectl": [
            .init(token: "get pods", description: "查看 Pod"),
            .init(token: "logs -f", description: "实时看日志"),
            .init(token: "describe", description: "查看资源详情"),
            .init(token: "exec -it", description: "进入容器终端"),
            .init(token: "apply -f", description: "应用 YAML 配置"),
            .init(token: "-n", description: "指定命名空间"),
            .init(token: "-A", description: "全部命名空间"),
            .init(token: "-o wide", description: "宽表输出")
        ],
        "kubectl get": [
            .init(token: "pods", description: "Pod 列表"),
            .init(token: "svc", description: "Service 列表"),
            .init(token: "deploy", description: "Deployment 列表"),
            .init(token: "nodes", description: "节点列表"),
            .init(token: "-A", description: "全部命名空间"),
            .init(token: "-n", description: "指定命名空间"),
            .init(token: "-o wide", description: "宽表显示 IP/节点"),
            .init(token: "-o yaml", description: "输出 YAML"),
            .init(token: "-w", description: "实时监听变化")
        ],
        "kubectl logs": [
            .init(token: "-f", description: "实时跟踪"),
            .init(token: "--tail=100", description: "最近 100 行"),
            .init(token: "--previous", description: "上次崩溃日志"),
            .init(token: "-c", description: "指定容器名"),
            .init(token: "-n", description: "指定命名空间")
        ],
        "git": [
            .init(token: "status", description: "查看工作区状态"),
            .init(token: "log --oneline -n 20", description: "精简提交日志"),
            .init(token: "diff", description: "查看未暂存差异"),
            .init(token: "pull --rebase", description: "变基拉取代码"),
            .init(token: "checkout -b", description: "创建并切换分支"),
            .init(token: "commit -m", description: "提交改动"),
            .init(token: "stash", description: "暂存当前改动"),
            .init(token: "branch -a", description: "查看所有分支")
        ],
        "git log": [
            .init(token: "--oneline", description: "单行精简显示"),
            .init(token: "--graph", description: "显示分支拓扑图"),
            .init(token: "-n 20", description: "限制最近 20 条"),
            .init(token: "--stat", description: "显示改动文件统计"),
            .init(token: "--decorate", description: "显示分支与标签")
        ],
        "git commit": [
            .init(token: "-m ''", description: "填写提交说明", appendSpace: false),
            .init(token: "--amend", description: "修改最近一次提交"),
            .init(token: "--no-edit", description: "沿用原提交说明")
        ],
        "systemctl": [
            .init(token: "status", description: "查看服务状态"),
            .init(token: "restart", description: "重启服务"),
            .init(token: "reload", description: "平滑重载配置"),
            .init(token: "start", description: "启动服务"),
            .init(token: "stop", description: "停止服务"),
            .init(token: "enable", description: "开机自启"),
            .init(token: "daemon-reload", description: "重载 unit 配置"),
            .init(token: "--no-pager", description: "不分页直接输出")
        ],
        "journalctl": [
            .init(token: "-u", description: "指定服务名"),
            .init(token: "-f", description: "实时跟踪日志"),
            .init(token: "-n 100", description: "最近 100 行"),
            .init(token: "--since '1 hour ago'", description: "近 1 小时"),
            .init(token: "-p err", description: "仅错误级别"),
            .init(token: "--no-pager", description: "不分页输出")
        ],
        "nginx": [
            .init(token: "-t", description: "测试配置语法"),
            .init(token: "-s reload", description: "平滑重载配置"),
            .init(token: "-T", description: "输出完整配置"),
            .init(token: "-v", description: "查看版本号")
        ],
        "ss": [
            .init(token: "-tulnp", description: "所有监听 TCP/UDP+进程"),
            .init(token: "-tulpn", description: "监听端口+进程"),
            .init(token: "-s", description: "连接数汇总"),
            .init(token: "-anp", description: "全部连接+进程")
        ],
        "lsof": [
            .init(token: "-i :", description: "按端口查询", appendSpace: false),
            .init(token: "-P", description: "显示数字端口"),
            .init(token: "-n", description: "不解析域名"),
            .init(token: "-p", description: "按 PID 查询"),
            .init(token: "+L1", description: "查已删未释放文件")
        ],
        "ps": [
            .init(token: "aux", description: "查看所有进程"),
            .init(token: "-ef", description: "标准格式全进程"),
            .init(token: "--sort=-%mem", description: "按内存降序"),
            .init(token: "--sort=-%cpu", description: "按 CPU 降序")
        ],
        "kill": [
            .init(token: "-15", description: "优雅退出(SIGTERM)"),
            .init(token: "-9", description: "强制终止(SIGKILL)"),
            .init(token: "-HUP", description: "重载配置(SIGHUP)")
        ],
        "chmod": [
            .init(token: "+x", description: "添加可执行权限"),
            .init(token: "755", description: "目录/脚本常用"),
            .init(token: "644", description: "普通文件常用"),
            .init(token: "600", description: "私钥/敏感文件"),
            .init(token: "-R", description: "递归应用到子目录")
        ],
        "chown": [
            .init(token: "-R", description: "递归修改目录"),
            .init(token: "www-data:www-data", description: "Web 服务用户组"),
            .init(token: "root:root", description: "归属 root")
        ],
        "ln": [
            .init(token: "-sfn", description: "强制安全创建软链"),
            .init(token: "-s", description: "创建软链接")
        ],
        "du": [
            .init(token: "-sh *", description: "当前目录各项大小"),
            .init(token: "-h", description: "可读单位"),
            .init(token: "--max-depth=1", description: "仅统计一级目录")
        ],
        "df": [
            .init(token: "-hT", description: "容量与文件系统类型"),
            .init(token: "-i", description: "查看 inode 占用")
        ],
        "tail": [
            .init(token: "-f", description: "实时跟踪新增"),
            .init(token: "-F", description: "跟踪且支持日志轮转"),
            .init(token: "-n 100", description: "显示最后 100 行")
        ],
        "tmux": [
            .init(token: "new -s", description: "新建命名会话"),
            .init(token: "attach -t", description: "恢复会话"),
            .init(token: "ls", description: "查看所有会话"),
            .init(token: "kill-session -t", description: "结束指定会话")
        ],
        "crontab": [
            .init(token: "-l", description: "查看当前计划任务"),
            .init(token: "-e", description: "编辑计划任务"),
            .init(token: "-u", description: "指定用户")
        ],
        "jq": [
            .init(token: "'.'", description: "格式化整个 JSON"),
            .init(token: "-r", description: "输出纯文本去引号"),
            .init(token: "-c", description: "紧凑单行输出")
        ]
    ]

    /// 根据当前已输入内容，智能推荐命令后面的参数或子命令（自动过滤已使用的参数）。
    static func argumentSuggestions(for input: String, limit: Int = 8) -> [CommandArgSuggestion] {
        let hasTrailingSpace = input.last?.isWhitespace == true
        let normalized = normalizedCommandInput(input)
        guard !normalized.isEmpty else { return [] }

        let rawTokens = normalized.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard let cmd = rawTokens.first?.lowercased() else { return [] }

        // 只有在命令名后面已经敲了空格，或者已经开始敲第 2 个及以后的参数时，才显示参数提示
        guard hasTrailingSpace || rawTokens.count >= 2 else { return [] }

        let partialToken: String
        let committedTokens: [String]
        if hasTrailingSpace {
            partialToken = ""
            committedTokens = rawTokens
        } else {
            partialToken = rawTokens.last ?? ""
            committedTokens = Array(rawTokens.dropLast())
        }

        // 优先匹配「命令 + 子命令」参数表（如 `docker logs`、`kubectl get`、`git log`）
        var candidates: [CommandArgSuggestion] = []
        if committedTokens.count >= 2 {
            let subKey = "\(cmd) \(committedTokens[1].lowercased())"
            if let subArgs = argumentCatalog[subKey] {
                candidates = subArgs
            }
        }
        if candidates.isEmpty, let cmdArgs = argumentCatalog[cmd] {
            candidates = cmdArgs
        }
        guard !candidates.isEmpty else { return [] }

        // 过滤已输入的同款参数（避免重复推荐）
        let usedLower = Set(committedTokens.dropFirst().map { $0.lowercased() })
        let unused = candidates.filter { suggestion in
            let firstPart = suggestion.token.split(separator: " ").first.map { String($0).lowercased() } ?? suggestion.token.lowercased()
            return !usedLower.contains(firstPart) && !usedLower.contains(suggestion.token.lowercased())
        }

        let partialLower = partialToken.lowercased()
        if partialLower.isEmpty {
            return Array(unused.prefix(limit))
        }

        let prefixMatches = unused.filter { $0.token.lowercased().hasPrefix(partialLower) }
        let containsMatches = unused.filter {
            !prefixMatches.contains($0) && (
                $0.token.lowercased().contains(partialLower)
                    || $0.description.lowercased().contains(partialLower)
            )
        }
        return Array((prefixMatches + containsMatches).prefix(limit))
    }
}
