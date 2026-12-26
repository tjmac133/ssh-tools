# SSH Tools

跨平台 SSH / SFTP / 本地终端客户端，仓库按平台划分为 **macOS 原生版** 与 **Windows 桌面版**，两端共享一致的视觉图标、功能体验与 **100% 互通的端到端加密备份格式（`sshtools-backup.enc`）**。

## 目录结构

```text
ssh-tools/
├── macos/                        # macOS 原生客户端（SwiftUI + Citadel + SwiftTerm）
│   ├── SSHTools/                 # 源码与资源（含 AppIcon.icns）
│   ├── SSHTools.xcodeproj/       # Xcode 工程
│   ├── Package.swift             # SwiftPM 构建清单
│   ├── scripts/                  # 工程生成、静态检查、.app / .dmg 打包脚本
│   └── README.md                 # macOS 构建与使用说明
├── windows/                      # Windows 桌面客户端（Electron + React + xterm.js + ssh2 + node-pty）
│   ├── electron/                 # Electron 主进程服务（SSH/SFTP/PTY/DPAPI/网盘/AI）
│   ├── src/                      # React 前端界面
│   ├── shared/                   # 共享数据模型与预设
│   ├── build/                    # Windows 图标（icon.ico / icon.png）
│   └── README.md                 # Windows 构建与打包说明
└── .github/workflows/
    └── build-windows.yml         # GitHub Actions 自动打包 Windows .exe
```

## 核心能力（macOS & Windows 双端对齐）

- **主机管理**：多级子分组树、双击主机新建独立会话（单主机支持多会话标签与数量徽章）、凭据系统级加密保存（macOS Keychain / Windows DPAPI）。
- **SSH 与本地控制台**：密码 / 私钥 / 私钥+密码、主机指纹首次信任与变更告警、本地终端（macOS zsh / Windows PowerShell）、6 套预设主题、字号调节、关键词输出高亮、高危命令警示与实时联想。
- **工作区布局**：宽热区拖拽分割条、左右/上下分栏一键切换、互斥单选「命令 / 系统信息 / 文件」面板、自动记住布局尺寸。
- **文件浏览与编辑**：SFTP 与本地目录浏览、按文件夹与文件类型分色显示、拖拽多文件上传、下载及内置文本编辑器。
- **AI 命令助手**：支持自定义模型供应商（OpenAI / Anthropic Claude / DeepSeek / 通义千问 / Kimi / 智谱 / Gemini / Ollama / 自定义中转），适配 **OpenAI Chat Completions**、**OpenAI Responses API**、**Anthropic Messages** 3 种协议，授权后可自动写入控制台（高危命令自动拦截）。
- **云端加密备份与换机同步**：支持百度网盘（OAuth / Token）、WebDAV 与本地 `.enc` 导入导出；采用 PBKDF2-HMAC-SHA256 + AES-256-GCM 双密钥信封（主密码 + 恢复密钥），支持自动同步与未备份红点感叹号提醒，macOS 与 Windows 之间可直接互导恢复。

## 快速构建

- **macOS**：进入 `macos/` 目录，参考 [macos/README.md](macos/README.md)，或直接运行 `cd macos && ./scripts/package-mac.sh` 打包 `macos/dist/SSHTools.dmg`。
- **Windows**：进入 `windows/` 目录，参考 [windows/README.md](windows/README.md)，执行 `cd windows && npm install && npm run pack:win`，或通过 GitHub Actions 自动构建。
