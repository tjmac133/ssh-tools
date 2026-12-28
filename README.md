# SSH Tools

> 面向开发者与运维工程师的现代跨平台 **SSH / SFTP / 本地终端** 桌面客户端。
> 原生级体验、内置 AI 命令助手、SFTP 断点续传与全功能文件管理、X11 图形转发，以及 **macOS ↔ Windows 100% 字节级互通的端到端加密云备份**。

[![Release](https://img.shields.io/github/v/release/tjmac133/ssh-tools?style=flat-square&color=blue)](https://github.com/tjmac133/ssh-tools/releases)
[![Platform](https://img.shields.io/badge/platform-macOS%2015%2B%20%7C%20Windows%20x64-lightgrey?style=flat-square)](#安装与下载)
[![License](https://img.shields.io/badge/license-MIT-green?style=flat-square)](LICENSE)

---

## 为什么选择 SSH Tools？

| 痛点 | SSH Tools 的解决方案 |
| :--- | :--- |
| **换机或跨平台重配繁琐** | 主机、多级分组、私钥证书、`known_hosts`、凭据、主题与 AI 配置一键端到端加密同步至**百度网盘 / WebDAV / 本地 `.enc`**，macOS 与 Windows 100% 互通，换机自动落盘证书（`0600`）并重映射路径。 |
| **忘记加密密码导致备份作废** | 采用 **PBKDF2-HMAC-SHA256（200,000 次）+ AES-256-GCM 双密钥信封**：同时支持**主密码**与 **128-bit 恢复密钥（`SSH-XXXX-...`）**解锁，后台 3 秒防抖自动备份，未完成配置自动红点提醒。 |
| **大文件传输中断重来、文件操作受限** | SFTP 内置 **256KB 分块断点续传**（`.sshtools.part`）与实时进度条，支持新建文件夹/文件、重命名、递归删除、修改 `chmod` 权限、复制完整路径、文件类型分色显示及内置文本编辑写回。 |
| **记不住复杂运维命令、担心误敲高危操作** | 内置 **AI 命令助手**（支持 OpenAI Chat / Responses、Anthropic Messages 三大协议与主流国内外模型预设），支持授权后自动写入控制台；同时具备**高危命令双保险拦截**与终端关键词自动高亮。 |
| **长时间空闲断连、远端 GUI 无法显示** | 内置 **SSH 自动保活心跳**（防止防火墙/服务端超时断连），并原生支持 **X11 图形界面转发**，可直接将远端 Linux 图形程序显示在本机桌面。 |

---

## 核心功能一览（macOS & Windows 双端对齐）

### 1. 主机管理与多会话工作区
- **无限层级子分组**：支持树形多级分组管理，可直接在分组下新建子分组或主机；删除分组时子项自动上移至上级目录，防止误删主机。
- **单主机多会话与双向联动**：**单击主机**高亮并自动切换到该主机已打开的会话（同主机多会话时再次单击可循环切换）；**双击主机**新建独立会话；切换右侧控制台标签时左侧自动联动高亮对应主机并展开折叠分组，状态圆点实时反映连接中/已连接/已断开状态。
- **SSH + 本地终端同屏**：除 SSH 外支持打开本地控制台标签（macOS 登录 Shell / Windows PowerShell），便于对照操作。
- **灵活分栏与互斥辅助面板**：8px 宽热区拖拽分割条（双击恢复默认比例），一键切换**左右分栏 / 上下分栏**；**命令 / 系统信息 / 文件** 三个辅助面板互斥单选显示，保持视野清爽。

### 2. 终端体验与连接增强
- **认证与安全**：支持密码、OpenSSH 私钥（Ed25519 / RSA，含加密私钥口令）与「私钥 + 密码」组合认证；支持 `known_hosts` 主机指纹首次确认与变更告警。
- **连接保活（Keepalive）**：自动发送应用层/传输层保活心跳，避免长时间无操作被服务端或中间 NAT 断开。
- **X11 图形界面转发**：单主机独立开关，勾选即可将远端 Linux GUI 程序画面转发至本地（macOS 自动探测 XQuartz `DISPLAY`，Windows 自动桥接本地 `127.0.0.1:6000` X Server）。
- **主题与可读性**：内置 6 套精选配色主题（One Dark Pro、Tokyo Night、Dracula、Solarized Dark、Nord、GitHub Light）与字号调节；自动高亮错误、警告、成功、IP 及 HTTP 4xx/5xx 状态码（进入 `vim`/`htop` 等全屏 TUI 时自动暂停防花屏）。
- **实时命令写法与参数补全**：直接定位终端当前光标所在行读取真实输入（完美兼容 Tab 补全、上下键历史、左右编辑与粘贴），自动展示**语法模板 + 高频参数速查条**、**上下文感知参数/子命令原地补全胶囊**以及**写法推荐与会话历史**；进入 Git 仓库目录时顶部状态栏自动显示当前 **Git 分支徽章**；同时支持终端右键复制/粘贴/全选/清屏与高危命令警示条。

### 3. SFTP 与本地文件浏览器
- **全功能文件管理**：支持**新建文件夹**、**新建空文件**、**重命名**、**删除（支持非空目录递归删除）**、**修改权限（chmod 八进制及 755/644/600 快捷预设）**、**复制完整路径**、**文件夹递归下载**，以及**多选与跨目录打包压缩（`.tar.gz` / `.zip`）**。
- **断点续传传输**：上传与下载均采用 256KB 分块传输与 `.sshtools.part` 临时文件校验，网络抖动中断后再次触发同文件传输可自动续传，并实时展示百分比进度。
- **开发友好体验**：按文件夹与文件类型（代码、配置、日志、压缩包、图片等）分色展示，支持 OSC 7 目录跟随、拖拽多文件上传、以及小文本文件内置编辑器直接修改写回。

### 4. 系统状态监控
- 实时采集远端主机 **CPU、内存、磁盘、网络与负载** 概况（每 5 秒自动刷新）。
- 切换离系统信息面板或收起侧栏时自动停止轮询，零额外服务器开销。

### 5. AI 命令助手
- **多供应商预设 & 完全自定义**：内置 OpenAI、Anthropic Claude、DeepSeek、通义千问、Kimi、智谱 GLM、Google Gemini、本机 Ollama 等快捷预设，支持任意自定义中转 Base URL。
- **三协议全兼容**：完整支持 **OpenAI Chat Completions**、**OpenAI Responses API** 与 **Anthropic Messages** 接口格式。
- **安全自动写入**：支持显式授权后将查询到的非高危命令自动写入当前控制台；任何破坏性命令（如 `rm -rf`、`mkfs`、`dd` 等）均由模型提示词 + 本地规则双保险强制拦截。

### 6. 端到端加密云备份与跨机同步
- **多存储后端**：支持 **百度网盘**（OAuth 授权 / 手动 Access Token）、**WebDAV**（Alist / 坚果云 / Nextcloud 等），以及离线导出/导入本地 `sshtools-backup.enc` 文件。
- **全量配置同步**：自动打包主机、多级子分组、私钥证书文件、`known_hosts`、凭据、控制台主题、布局偏好、常用命令库、AI 模型配置与 API Key。
- **零信任加密设计**：所有加密与解密均在本地完成，明文密码与恢复密钥永不上传；凭据在本地分别由 **macOS Keychain** 与 **Windows DPAPI (`safeStorage`)** 托管。

---

## 安装与下载

前往 [GitHub Releases](https://github.com/tjmac133/ssh-tools/releases) 下载最新正式版本（当前最新：`v1.0.4`）：

- **macOS（Apple Silicon / macOS 15+）**：下载 `SSHTools-1.0.4-macOS-arm64.dmg`，打开后将 `SSHTools.app` 拖入 `Applications`。
  > **提示**：由于安装包采用本地 ad-hoc 签名，首次打开如提示“无法验证开发者”，请打开「系统设置 → 隐私与安全性」点击「仍要打开」，或在终端执行 `xattr -dr com.apple.quarantine /Applications/SSHTools.app`。
- **Windows（64 位）**：下载 `SSH Tools Setup 1.0.4.exe`（标准安装版）或 `SSH Tools 1.0.4.exe`（免安装绿色便携版）。

### X11 图形界面转发前置准备（可选）
如需在 SSH 会话中运行远端 Linux 图形界面应用并在本机显示：
1. **macOS**：安装 [XQuartz](https://www.xquartz.org/)（`brew install --cask xquartz`），在 XQuartz 偏好设置 → 安全性中勾选「允许从网络客户端连接」，重启 XQuartz 后在主机配置中开启「启用 X11 图形界面转发」。
2. **Windows**：安装并启动 [VcXsrv](https://sourceforge.net/projects/vcxsrv/)（或 Xming / X410），监听 `127.0.0.1:6000` 并勾选 `Disable access control`，随后在主机配置中开启 X11 转发。
3. **远端 Linux**：确保 `/etc/ssh/sshd_config` 中包含 `X11Forwarding yes` 且已安装 `xauth`。

---

## 常用功能使用指南

### 1. 主机列表与多会话操作
- **新建 / 分组**：点击左下角「添加主机」或「新建分组」；右键任意分组可继续创建**多级子分组**或直接在该分组下添加主机。
- **打开与切换会话**：
  - **双击主机**：为该主机开启一个新的控制台标签（支持同一台服务器并发打开多个独立会话）。
  - **单击主机**：若该主机已有活跃会话，直接切换到对应标签；同主机多会话时，再次单击可在该主机的多个标签间循环切换。
  - **本地终端**：单击左侧「本地终端」切换或打开本地 Shell（macOS 登录 Shell / Windows PowerShell），双击新开一个本地终端标签。
- **分栏与辅助面板**：点击顶部状态栏的**命令 / 系统信息 / 文件**按钮可互斥切换辅助面板；拖动 8px 中间分割条调整尺寸，**双击分割条**恢复默认比例，支持一键切换左右分栏 / 上下分栏。

### 2. 控制台实时命令写法与参数补全
在控制台直接敲命令时，无需离开终端即可获得三层实时辅助（按下回车或 `Ctrl+C` / `Ctrl+U` 自动隐藏）：
1. **语法与参数速查条**：输入 `tar`、`find`、`grep`、`docker`、`kubectl`、`rsync`、`curl`、`git`、`systemctl`、`journalctl`、`nginx`、`ss`、`lsof` 等 30+ 常见命令（含 `sudo ` 前缀）时，自动显示标准写法与核心参数含义。
2. **参数 / 子命令原地补全**：
   - 输入命令加空格（如 `tar `、`docker `、`kubectl `、`find . `）或参数前缀（如 `find . -na`、`grep -`、`docker logs `），绿色「参数补全」条会自动过滤并列出后续参数。
   - **点击胶囊原地补全**：只补全末尾这一项参数（不会清空前面已敲好的内容），且自动附带空格，可连续点选多个参数快速拼出完整命令（不自动回车）。
3. **写法推荐与历史复用**：蓝色「写法推荐」条汇总当前命令的实战模板、本会话近期执行过的历史命令以及自定义命令片段，点击即可填入控制台。
4. **鼠标右键**：在控制台区域右键可直接**复制选中文本**、**粘贴剪贴板**、**全选**或**清屏**。

### 3. 文件浏览：增删改查、递归下载与跨目录打包
- **基础操作**：工具栏或右键菜单支持**新建文件夹**、**新建空文件**、**重命名**、**修改权限（chmod）**、**复制完整路径**、**删除**（删除文件夹时会弹出确认并递归删除子目录，遇到软链接不穿透保护目标目录）。
- **上传与断点续传下载**：
  - 支持直接拖拽本地文件到文件列表上传，或点击「上传…」选择文件。
  - 单个大文件上传/下载均采用 256KB 分块传输与 `.sshtools.part` 断点保护，中断后再次传输同一文件会自动续传。
- **递归下载文件夹**：
  - macOS 右键文件夹选择**「下载文件夹…」**，Windows 点击文件夹行内**下载图标**，选择本地保存父目录即可递归还原整个目录树（自动跳过软链接防循环，逐文件支持断点续传）。
- **多选与跨目录快速打包压缩（`.tar.gz` / `.zip`）**：
  - **同目录快速打包**：macOS 使用 `⌘+点击` / `⇧+点击` 多选，Windows 勾选复选框或 `Ctrl+点击` 多选，右键或点击工具栏打包图标即可一键压缩到当前目录。
  - **跨目录打包**：在目录 A 选中文件/文件夹点击**「加入跨目录打包清单」**，切换到目录 B、C 继续加入；底部出现**跨目录打包清单栏**（可查看/移出单项或清空），点击**「打包压缩…」**选择 `.tar.gz` 或 `.zip` 即可自动按最长公共父目录保留相对层级生成压缩包。

### 4. AI 命令助手
- 切换到右侧「命令」面板，点击右上角「配置大模型」，选择内置供应商（OpenAI、Anthropic Claude、DeepSeek、通义千问、Kimi、智谱 GLM、Google Gemini、本机 Ollama）或填写自定义 Base URL 与协议（Chat Completions / Responses API / Anthropic Messages）。
- 用自然语言描述需求（如“查找 `/var/log` 下大于 100M 的日志并按大小排序”），点击候选命令即可写入控制台；如需自动填入，可在模型配置中显式勾选「授权自动写入」（高危命令始终拦截）。

### 5. 换机 / 跨平台同步步骤
1. **旧设备（macOS 或 Windows）**：
   - 打开「网盘备份与同步」（macOS 快捷键 `Cmd + Shift + S`），绑定百度网盘或 WebDAV；
   - 设置本地加密主密码，并**妥善复制保存自动生成的恢复密钥（`SSH-XXXX-...`）**；
   - 点击「立即加密上传」（也可导出离线 `sshtools-backup.enc`），此后变更配置会自动 3 秒防抖同步。
2. **新设备（支持 macOS ↔ Windows 互迁）**：
   - 绑定同一网盘账号（或选择本地 `.enc` 文件）；
   - 输入主密码（若遗忘主密码，可直接粘贴恢复密钥解锁）；
   - 点击「从网盘下载恢复」，即可一键还原全部主机、分组、私钥文件与工作区配置。

---

## 项目结构

```text
ssh-tools/
├── macos/                        # macOS 原生客户端（SwiftUI + Citadel + SwiftTerm）
│   ├── SSHTools/                 # 源码、多分辨率 AppIcon 与资源
│   ├── SSHTools.xcodeproj/       # Xcode 工程
│   ├── Package.swift             # SwiftPM 构建清单（仅有 Command Line Tools 也可编译）
│   ├── scripts/                  # 工程生成、静态检查、.app / .dmg 打包脚本
│   └── README.md                 # macOS 构建与开发说明
├── windows/                      # Windows 桌面客户端（Electron + React + xterm.js + ssh2 + node-pty）
│   ├── electron/                 # 主进程服务（SSH / SFTP / PTY / DPAPI / 网盘 / AI）
│   ├── src/                      # React 前端界面
│   ├── shared/                   # 共享数据模型与预设
│   ├── build/                    # Windows 多分辨率图标（icon.ico / icon.png）
│   └── README.md                 # Windows 构建与打包说明
└── .github/workflows/
    ├── build-windows.yml         # Push 到 main 时自动构建 Windows 测试包
    └── release.yml               # Push v* 标签时自动构建双端安装包并发布 GitHub Release
```

## 源码构建与打包

### macOS
详见 [macos/README.md](macos/README.md)。可直接用 Xcode 打开 `macos/SSHTools.xcodeproj`，或在终端一键编译打包：

```bash
cd macos
swift build -c release
./scripts/package-mac.sh
# 产物：macos/dist/SSHTools.app 与 macos/dist/SSHTools.dmg
```

### Windows
详见 [windows/README.md](windows/README.md)。在 Windows 环境下（需 Node.js 22+、Python 3.11、VS 2022 C++ Build Tools）执行：

```powershell
cd windows
npm install
npm run pack:win
# 产物：windows/release/ 下的 NSIS 安装程序与绿色便携版 .exe
```

---

## 开源协议

本项目基于 [MIT License](LICENSE) 开源，你可以自由使用、修改和分发本软件，但需保留原始版权与许可声明。

## 免责声明

1. **按现状提供**：本软件依据 MIT 协议按“现状”（AS IS）提供，不作任何明示或暗示的担保（包括但不限于适销性、特定用途适用性及不侵权担保）。
2. **远程运维与命令执行风险**：SSH 连接、SFTP 文件传输/覆盖/删除、权限修改以及本地或远端控制台命令均具有直接修改或删除系统数据的能力。请务必在执行前核对目标主机与操作内容，因误操作、配置错误或权限管理不当导致的服务器故障、服务中断或数据丢失，作者与贡献者不承担任何责任。
3. **AI 命令助手风险**：大模型生成的命令仅供参考，可能存在幻觉、参数不适用当前系统环境或潜在破坏性。即使开启了「自动写入控制台」授权，用户仍应对最终执行的每一条命令承担全部审核与执行责任。
4. **凭据与加密备份安全**：本软件采用本地端到端加密（PBKDF2-HMAC-SHA256 + AES-256-GCM），主密码与恢复密钥不上传任何服务器。请妥善保管本机系统安全、私钥文件、加密主密码与恢复密钥；因遗忘主密码与恢复密钥、设备丢失、网盘账号泄露或第三方网盘/模型服务商故障导致的数据无法恢复或泄露，均由使用者自行承担。
5. **合规使用**：请仅将本软件用于合法授权的服务器管理与运维用途，严禁用于任何未经授权的访问、渗透或其他违法违规行为。
