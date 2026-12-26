# SSH Tools

跨平台 SSH、SFTP 与本地控制台桌面客户端，提供 **macOS 原生版**（SwiftUI）与 **Windows 桌面版**（Electron + React + xterm.js）。双端共享一致的应用图标、核心交互与 **100% 字节级互通的端到端加密备份格式（`sshtools-backup.enc`）**。

## 目录结构

```text
ssh-tools/
├── macos/                        # macOS 原生客户端（SwiftUI + Citadel + SwiftTerm）
│   ├── SSHTools/                 # 源码、多分辨率 AppIcon 与资源
│   ├── SSHTools.xcodeproj/       # Xcode 工程
│   ├── Package.swift             # SwiftPM 构建清单（无需完整 Xcode 也可编译）
│   ├── scripts/                  # 工程生成、静态检查、.app / .dmg 打包脚本
│   └── README.md                 # macOS 构建与使用说明
├── windows/                      # Windows 桌面客户端（Electron + React + xterm.js + ssh2 + node-pty）
│   ├── electron/                 # 主进程服务（SSH / SFTP / PTY / DPAPI / 网盘 / AI）
│   ├── src/                      # React 前端界面
│   ├── shared/                   # 共享数据模型与预设
│   ├── build/                    # Windows 多分辨率图标（icon.ico / icon.png）
│   └── README.md                 # Windows 构建与打包说明
└── .github/workflows/
    └── build-windows.yml         # GitHub Actions 自动构建 Windows .exe 安装包
```

## 核心功能（macOS & Windows 双端对齐）

- **主机与多级分组管理**
  - 支持任意层级的子分组树（新建子分组、在分组下直接添加主机、重命名、删除时子项自动上移防误删）。
  - **单击选中、双击新建会话**；同一台主机可同时开启多个独立会话标签，侧边栏实时显示活跃会话数徽章。
  - 凭据使用系统级安全存储（macOS Keychain / Windows DPAPI），不写入明文配置文件。
- **SSH 与本地控制台**
  - 支持密码、OpenSSH 私钥（Ed25519 / RSA，含加密私钥口令）与「私钥 + 密码」组合认证，内置主机指纹首次确认与变更告警。
  - 支持本地控制台标签（macOS 登录 Shell / Windows PowerShell），可与 SSH 标签并排多开。
  - 内置 6 套配色主题（One Dark Pro、Tokyo Night、Dracula、Solarized Dark、Nord、GitHub Light）与字号调节。
  - 自动关键词输出高亮（错误/警告/成功/IP 与 HTTP 4xx/5xx，全屏 TUI 程序自动暂停防花屏）、高危命令输入警示条与实时联想补全。
- **工作区与辅助面板**
  - 8px 宽热区自定义拖拽分割条（双击恢复默认比例），支持一键切换**左右分栏 / 上下分栏**并自动记忆尺寸。
  - **命令 / 系统信息 / 文件** 三个辅助面板互斥单选显示，空间清爽。
  - SFTP 与本地文件浏览器支持按文件夹与文件类型分色显示、OSC 7 路径跟随、拖拽多文件上传、下载及内置文本编辑写回。
  - 系统信息面板支持 5 秒定时采集 CPU、内存、磁盘、网络概况（切离或收起时自动停止轮询）。
- **AI 命令助手**
  - 支持选择内置模型供应商（OpenAI、Anthropic Claude、DeepSeek、通义千问、Kimi、智谱 GLM、Google Gemini、Ollama 本机）或完全自定义中转地址。
  - 适配 **OpenAI Chat Completions**、**OpenAI Responses API**、**Anthropic Messages** 3 种接口协议。
  - 支持显式授权后将非高危命令自动写入控制台（高危命令由模型 + 本地规则双保险拦截）。
- **端到端加密云备份与跨机恢复**
  - 支持绑定 **百度网盘**（OAuth 授权 / 手动 Access Token）、**WebDAV**（兼容 Alist / 坚果云 / Nextcloud 等），以及离线导出/导入本地 `.enc` 加密文件。
  - 默认完整同步：主机列表、多级子分组、私钥/证书文件（换机自动落盘 `0600` 并重映射路径）、`known_hosts`、主机密码/私钥口令、控制台主题/布局/自定义命令与大模型配置及 API Key。
  - 采用 **PBKDF2-HMAC-SHA256（200,000 次）+ AES-256-GCM 双密钥信封**：同时支持**主密码**与 **128-bit 一次性恢复密钥（`SSH-XXXX-...`）**解锁，支持 3 秒防抖后台自动备份与未配置/未备份红点感叹号提醒。

## 快速构建与打包

### macOS
详见 [macos/README.md](macos/README.md)。可直接用 Xcode 打开 `macos/SSHTools.xcodeproj`，或在仅有 Command Line Tools 的 Mac 上一键编译打包：

```bash
cd macos
swift build -c release
./scripts/package-mac.sh
# 产物：macos/dist/SSHTools.app 与 macos/dist/SSHTools.dmg
```

### Windows
详见 [windows/README.md](windows/README.md)。推送到 GitHub 后 `.github/workflows/build-windows.yml` 会自动产出 `SSHTools-Windows-x64` 安装包，也可在 Windows 电脑本地执行：

```powershell
cd windows
npm install
npm run pack:win
# 产物：windows/release/ 下的 NSIS 安装程序与绿色便携版 .exe
```

## 换机 / 跨平台同步步骤

1. **旧设备**：打开「网盘备份与同步」（macOS 快捷键 `Cmd + Shift + S`），绑定百度网盘或 WebDAV，设置加密主密码并**妥善复制保存自动生成的恢复密钥**，点击「立即加密上传」（或导出本地 `sshtools-backup.enc`）。
2. **新设备（macOS 或 Windows 均可）**：绑定同一网盘账号（或选择本地 `.enc` 文件），输入同一主密码（忘记时可直接粘贴恢复密钥），点击「从网盘下载恢复」即可一键还原全部主机、分组、证书与配置。

## 开源协议

本项目基于 [MIT License](LICENSE) 开源，你可以自由使用、修改和分发本软件，但需保留原始版权与许可声明。

## 免责声明

1. **按现状提供**：本软件依据 MIT 协议按“现状”（AS IS）提供，不作任何明示或暗示的担保（包括但不限于适销性、特定用途适用性及不侵权担保）。
2. **远程运维与命令执行风险**：SSH 连接、SFTP 文件传输/覆盖、以及本地或远端控制台命令均具有直接修改或删除系统数据的能力。请务必在执行前核对目标主机与命令内容，因误操作、配置错误或权限管理不当导致的服务器故障、服务中断或数据丢失，作者与贡献者不承担任何责任。
3. **AI 命令助手风险**：大模型生成的命令仅供参考，可能存在幻觉、参数不适用当前系统环境或潜在破坏性。即使开启了「自动写入控制台」授权，用户仍应对最终执行的每一条命令承担全部审核与执行责任。
4. **凭据与加密备份安全**：本软件采用本地端到端加密（PBKDF2-HMAC-SHA256 + AES-256-GCM），主密码与恢复密钥不上传任何服务器。请妥善保管本机系统安全、私钥文件、加密主密码与恢复密钥；因遗忘主密码与恢复密钥、设备丢失、网盘账号泄露或第三方网盘/模型服务商故障导致的数据无法恢复或泄露，均由使用者自行承担。
5. **合规使用**：请仅将本软件用于合法授权的服务器管理与运维用途，严禁用于任何未经授权的访问、渗透或其他违法违规行为。

