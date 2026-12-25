# SSH Tools

原生 macOS SSH 客户端，第一期只做日常运维闭环里的五块能力：

1. SSH 远程连接：密码或私钥登录、主机指纹校验、断线提示、交互终端
2. 会话管理：保存、分组、编辑、删除、快速重开
3. 多标签同时打开多个会话
4. 连上后浏览远端目录，打开文本并在保存时写回
5. 通过 SFTP 在本机和远端之间上传、下载

jump host、隧道、RDP、VNC、X11、宏、插件、多执行、内置服务不在第一期范围内。

## 环境

- macOS 15 或更高
- Xcode 16 或更高（已在 Xcode 27.3 的严格并发要求下修正隔离）
- 本仓库是 Swift + SwiftUI 工程，需要在 Mac 上编译和运行

这台开发用的云电脑是 Linux，编不了、也跑不了这个应用。

## 在 Mac 上编译

1. 打开 `SSHTools.xcodeproj`
2. 等待 Swift Package Manager 解析依赖：
   - [Citadel](https://github.com/orlandos-nl/Citadel) 0.12.1：SSH 与 SFTP
   - [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) 1.18.0：交互终端。锁定这一版是因为它还不带 `SwiftTermBuildInfoPlugin`，干净机器上的默认 `xcodebuild` 不必跳过插件校验。
3. 选择 scheme `SSHTools`，运行

命令行：

```bash
xcodebuild -project SSHTools.xcodeproj -scheme SSHTools -configuration Debug -destination 'platform=macOS' build
```

## 建议验证

1. 快速连接一台测试主机，分别试密码和 Ed25519 / RSA 私钥。
2. 首次连接时应弹出主机指纹；拒绝后不应进入终端。再次连接同一主机且指纹不变时，不应重复询问。
3. 改掉测试主机指纹后重连，应提示指纹变化。
4. 保存会话、分组、编辑、删除，退出再打开后会话仍在；检查 `~/Library/Application Support/SSHTools/sessions.json`，其中不应出现密码或私钥内容。
5. 同时打开两个标签，确认互不影响。
6. 连接成功后浏览远端目录，打开文本、修改并保存，确认远端内容已更新。
7. 上传一个本地文件，再下载回来，核对内容。
8. 断开网络或在远端 `exit`，界面应提示断线，并可重新连接。

## 本地数据

- 会话库：`~/Library/Application Support/SSHTools/sessions.json`
- 主机指纹：`~/Library/Application Support/SSHTools/known_hosts.json`
- 密码和私钥口令：系统 Keychain，服务名 `com.shtools.ssh-tools.credentials`
- 私钥只保存路径，不复制文件内容

## 已知限制

- 第一期只有多标签，没有分屏和拆窗。
- 私钥支持 OpenSSH 格式的 Ed25519 和 RSA；ECDSA、PuTTY `.ppk`、ssh-agent 尚未接入。
- 部分只接受 `rsa-sha2-256` / `rsa-sha2-512` 的服务器，RSA 登录可能失败。
- 远端文本编辑上限约 1.5 MB，且不打开含 NUL 的二进制文件。
- 上传下载会整文件读入内存，不适合特别大的文件。
- 没有导入导出、Master password、键盘交互认证。
- 未启用 App Sandbox，以便直接读取用户选择的私钥路径。
