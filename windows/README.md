# SSH Tools (Windows)

基于 **Electron + TypeScript + React + xterm.js + ssh2 + node-pty** 实现的 Windows 桌面版 SSH Tools，功能与 macOS 原生版 1:1 对齐，且**云端/本地加密备份包（`sshtools-backup.enc`）与 macOS 版 100% 互通**。

## 功能概览

- **主机管理**：多级子分组树、双击主机新建独立会话（同一主机可同时开启多个会话）、编辑/测试连接/仅保存、DPAPI 加密保存凭据。
- **SSH 与本地终端**：支持密码 / 私钥 / 私钥+密码、主机指纹首次信任与变更告警、PowerShell / CMD 本地终端、6 套预设主题、关键词输出高亮、高危命令警示与实时联想。
- **工作区布局**：8px 宽热区拖拽分割条、左右/上下分栏一键切换、互斥单选「命令 / 系统信息 / 文件」三面板、自动记住尺寸。
- **文件浏览与编辑**：SFTP 与本地目录浏览、按文件夹与文件类型分色显示、拖拽多文件上传、下载与内置文本编辑写回。
- **AI 命令助手**：支持 OpenAI / Anthropic Claude / DeepSeek / 通义千问 / Kimi / 智谱 / Gemini / Ollama / 自定义中转，适配 **OpenAI Chat Completions**、**OpenAI Responses API**、**Anthropic Messages** 三种协议，授权后可自动写入控制台（高危命令自动拦截）。
- **加密备份与换机同步**：支持百度网盘（OAuth / Token）、WebDAV 与本地 `.enc` 文件导出/恢复；采用与 macOS 版一致的 PBKDF2-HMAC-SHA256 + AES-256-GCM 双密钥信封（主密码 + 一次性恢复密钥），支持配置变更 3 秒防抖自动同步与红点感叹号提醒。

## 在 Windows 上本地构建与打包

环境要求：Node.js 20+、Windows 10/11（`node-pty` 需要 Visual Studio C++ 构建工具，GitHub Actions `windows-latest` 已预装）。

```powershell
cd windows
npm install
npm run typecheck
npm run pack:win
```

打包完成后，安装包（NSIS 安装程序与绿色便携版 `.exe`）输出在 `windows/release/` 目录。

也可以直接推送到 GitHub，通过 `.github/workflows/build-windows.yml` 在云端自动构建并下载 `SSHTools-Windows-x64` 安装包。
