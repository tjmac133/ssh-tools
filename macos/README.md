# SSH Tools (macOS)

原生 macOS SSH、SFTP 与本地控制台客户端，基于 **SwiftUI + Citadel + SwiftTerm** 构建，支持 macOS 15 及以上系统。

## 功能概览

- **主机与多级子分组管理**：支持任意层级子分组嵌套，单击选中主机、双击新建独立会话（同一主机支持多标签并排，侧边栏显示活跃会话数量徽章），编辑主机支持连接测试、仅保存或保存并新建会话。
- **SSH 与本地终端**：
  - 支持密码、OpenSSH 私钥（Ed25519 / RSA，自动解析加密私钥并弹窗输口令）与「私钥 + 密码」组合认证，内置主机指纹首次确认与变更告警。
  - 支持本地终端会话（`Cmd + T`，自动启动 `$SHELL` 登录 Shell 并启用彩色 `ls`）。
  - 内置 6 套主题（One Dark Pro、Tokyo Night、Dracula、Solarized Dark、Nord、GitHub Light）、`10pt ~ 24pt` 字号调节、关键词输出高亮（全屏 TUI 自动暂停）、高危命令警示条与实时命令联想。
- **灵活工作区**：
  - 8px 宽热区可拖拽分割条（双击恢复默认比例），支持一键切换左右分栏 / 上下分栏并持久化尺寸。
  - **命令 / 系统信息 / 文件** 三个面板互斥单选显示。
  - SFTP 与本地目录浏览器支持按文件夹与文件类型分色显示、OSC 7 路径跟随、拖拽多文件上传、下载与内置文本编辑写回（最大 1.5 MB）。
- **AI 命令助手**：支持选择内置模型供应商或自定义中转地址，适配 OpenAI Chat Completions、OpenAI Responses API 与 Anthropic Messages 三种协议，授权后可将非高危命令自动写入控制台。
- **加密网盘备份与换机恢复**：支持百度网盘（OAuth / Access Token）、WebDAV 与本地 `.enc` 导入导出；采用 PBKDF2-HMAC-SHA256 + AES-256-GCM 双密钥信封（主密码 + 恢复密钥），支持触控 ID / 开机密码验证查看主密码与恢复密钥、配置变更 3 秒防抖自动备份及未备份红点感叹号提醒，且与 Windows 版备份包 100% 互通。

## 常用快捷键

- `Cmd + N`：添加主机
- `Cmd + T`：新建本地终端
- `Cmd + Shift + D`：复制当前会话（同主机再开一个独立标签）
- `Cmd + W`：关闭当前会话标签
- `Cmd + Shift + S`：打开网盘备份与同步

## 构建与打包

### 方式 1：使用 Xcode 打开工程
1. 打开 `SSHTools.xcodeproj`
2. 等待 Swift Package Manager 解析依赖（`Citadel 0.12.1`、`SwiftTerm 1.18.0`）
3. 选择 scheme `SSHTools` 运行，或命令行编译：

```bash
xcodebuild -project SSHTools.xcodeproj -scheme SSHTools -configuration Debug -destination 'platform=macOS' build
```

### 方式 2：使用 SwiftPM + 打包脚本（无需完整 Xcode）
在装有 Apple Command Line Tools 的 Mac 上直接构建并生成带自定义图标的 `.app` 与 `.dmg`：

```bash
cd macos
swift build -c release
./scripts/package-mac.sh
```

打包产物位于 `macos/dist/SSHTools.app` 与 `macos/dist/SSHTools.dmg`。

> 如果在 macOS Command Line Tools 环境下编译 `swift-crypto` 遇到 C++ 头文件提示，可附加：
> `-Xcxx -isystem -Xcxx /Library/Developer/CommandLineTools/SDKs/MacOSX.sdk/usr/include/c++/v1`

### 静态检查与工程维护
新增 Swift 源文件后，运行以下脚本重新生成 `SSHTools.xcodeproj` 并做静态检查：

```bash
python3 scripts/generate-xcodeproj.py
python3 scripts/static-check.py
```

## 本地数据位置

- 主机与分组库：`~/Library/Application Support/SSHTools/sessions.json`
- 已信任主机指纹：`~/Library/Application Support/SSHTools/known_hosts.json`
- 终端主题与偏好：`~/Library/Application Support/SSHTools/terminal_preferences.json`
- 网盘同步配置：`~/Library/Application Support/SSHTools/cloud_sync.json`
- 从备份恢复的证书/私钥：`~/Library/Application Support/SSHTools/Certificates/`（目录 `0700`，文件 `0600`）
- 密码、私钥口令、网盘 Token、加密主密码、恢复密钥与大模型 API Key：全部存储在 macOS 系统 Keychain（服务名 `com.shtools.ssh-tools.credentials`），不写入明文 JSON。
