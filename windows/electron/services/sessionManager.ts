import { execFile } from "child_process";
import crypto from "crypto";
import fs from "fs";
import net from "net";
import os from "os";
import path from "path";
import { Client, ClientChannel, SFTPWrapper } from "ssh2";
import * as pty from "node-pty";
import {
  HostKeyPrompt,
  HostMonitorSnapshot,
  KnownHostRecord,
  RemoteFileItem,
  SSHSession
} from "../../shared/types";
import { SecretStore } from "./secretStore";
import { AppStorage } from "./storage";

interface LiveSession {
  tabId: string;
  isLocal: boolean;
  sshClient?: Client;
  sshShell?: ClientChannel;
  sftp?: SFTPWrapper;
  localPty?: pty.IPty;
  hostSession?: SSHSession;
}

export type SessionEventEmitter = (channel: string, payload: unknown) => void;

const REMOTE_MONITOR_SCRIPT = `
if [ "$(uname -s)" = "Darwin" ]; then
  echo '##OS##'; uname -srm
  echo '##UPTIME##'; uptime
  echo '##LOAD##'; sysctl -n vm.loadavg
  echo '##CPU##'; sysctl -n hw.ncpu
  echo '##MEM##'; sysctl -n hw.memsize; vm_stat
  echo '##DISK##'; df -hP /
  echo '##NET##'; ifconfig
else
  echo '##OS##'; uname -srm
  echo '##UPTIME##'; (uptime -p 2>/dev/null || uptime)
  echo '##LOAD##'; cat /proc/loadavg 2>/dev/null || true
  echo '##CPU##'; (nproc 2>/dev/null || grep -c ^processor /proc/cpuinfo)
  echo '##MEM##'; (free -m 2>/dev/null || awk '/MemTotal|MemAvailable/ {print}' /proc/meminfo)
  echo '##DISK##'; df -hP / 2>/dev/null
  echo '##NET##'; (ip -br addr 2>/dev/null || ifconfig 2>/dev/null || true)
fi
`;

function expandHome(rawPath: string): string {
  if (rawPath === "~") return os.homedir();
  if (rawPath.startsWith("~/") || rawPath.startsWith("~\\")) {
    return path.join(os.homedir(), rawPath.slice(2));
  }
  return rawPath;
}

function parseMonitorOutput(output: string): HostMonitorSnapshot {
  const sections: Record<string, string> = {};
  let current: string | null = null;
  let lines: string[] = [];
  for (const line of output.split(/\r?\n/)) {
    if (line.startsWith("##") && line.endsWith("##") && line.length > 4) {
      if (current) sections[current] = lines.join("\n").trim();
      current = line.slice(2, -2);
      lines = [];
    } else if (current) {
      lines.push(line);
    }
  }
  if (current) sections[current] = lines.join("\n").trim();
  return {
    collectedAt: new Date().toISOString(),
    osText: sections.OS || "—",
    uptimeText: sections.UPTIME || "—",
    loadText: sections.LOAD || "—",
    cpuText: sections.CPU ? `逻辑核心 ${sections.CPU}` : "—",
    memoryText: sections.MEM || "—",
    diskText: sections.DISK || "—",
    networkText: sections.NET || "—"
  };
}

export class SessionManager {
  private sessions = new Map<string, LiveSession>();
  private hostKeyWaiters = new Map<string, (accepted: boolean) => void>();

  constructor(
    private readonly storage: AppStorage,
    private readonly secrets: SecretStore,
    private readonly emit: SessionEventEmitter
  ) {}

  resolveHostKey(requestId: string, accepted: boolean): void {
    const waiter = this.hostKeyWaiters.get(requestId);
    if (waiter) {
      this.hostKeyWaiters.delete(requestId);
      waiter(accepted);
    }
  }

  async connectLocal(tabId: string, workingDirectory?: string, cols = 100, rows = 28): Promise<{ shell: string; cwd: string }> {
    this.disconnect(tabId);
    const isWin = process.platform === "win32";
    const shell = isWin
      ? (fs.existsSync("C:\\Program Files\\PowerShell\\7\\pwsh.exe") ? "pwsh.exe" : "powershell.exe")
      : (process.env.SHELL || "/bin/zsh");
    const cwd = workingDirectory && fs.existsSync(workingDirectory) ? workingDirectory : os.homedir();

    const term = pty.spawn(shell, [], {
      name: "xterm-256color",
      cols: Math.max(cols, 20),
      rows: Math.max(rows, 8),
      cwd,
      env: {
        ...process.env,
        TERM: "xterm-256color",
        COLORTERM: "truecolor"
      } as Record<string, string>
    });

    const live: LiveSession = { tabId, isLocal: true, localPty: term };
    this.sessions.set(tabId, live);

    term.onData((data) => {
      this.emit("session:data", { tabId, data });
    });

    term.onExit(({ exitCode }) => {
      if (this.sessions.get(tabId) === live) {
        this.sessions.delete(tabId);
        this.emit("session:state", {
          tabId,
          state: "disconnected",
          reason: `本地终端已退出（退出码 ${exitCode}）。`
        });
      }
    });

    this.emit("session:state", { tabId, state: "connected", cwd });
    return { shell, cwd };
  }

  async connectSSH(params: {
    tabId: string;
    session: SSHSession;
    password?: string | null;
    passphrase?: string | null;
    cols?: number;
    rows?: number;
  }): Promise<{ cwd: string }> {
    const { tabId, session, cols = 100, rows = 28 } = params;
    this.disconnect(tabId);

    const effectivePassword =
      params.password ||
      (session.rememberPassword ? this.secrets.loadSessionSecret(session.id, "password") : null);
    const effectivePassphrase =
      params.passphrase ||
      (session.rememberPassphrase ? this.secrets.loadSessionSecret(session.id, "passphrase") : null);

    const client = await this.dialSSH(tabId, session, effectivePassword, effectivePassphrase);

    // 打开 SFTP
    const sftp = await new Promise<SFTPWrapper>((resolve, reject) => {
      client.sftp((err, wrapper) => {
        if (err) reject(err);
        else resolve(wrapper);
      });
    });

    const cwd = await new Promise<string>((resolve) => {
      sftp.realpath(".", (err, absPath) => resolve(err || !absPath ? "." : absPath));
    });

    // 若开启 X11 图形转发，监听远端 x11 通道并转发到本机 X11 Server（如 VcXsrv / Xming / WSLg）
    if (session.enableX11Forwarding) {
      const target = this.resolveWindowsX11Target();
      client.on("x11", (_info, accept, reject) => {
        const x11Socket = net.connect(target.port, target.host);
        x11Socket.on("connect", () => {
          const channel = accept();
          channel.pipe(x11Socket).pipe(channel);
          channel.on("close", () => x11Socket.destroy());
          x11Socket.on("close", () => channel.close());
        });
        x11Socket.on("error", () => {
          try { reject(); } catch { /* ignore */ }
        });
      });
    }

    // 打开 PTY Shell（按配置请求 x11 转发）
    const shell = await new Promise<ClientChannel>((resolve, reject) => {
      client.shell(
        {
          term: "xterm-256color",
          cols: Math.max(cols, 20),
          rows: Math.max(rows, 8),
          ...(session.enableX11Forwarding ? { x11: true } : {})
        } as any,
        (err, stream) => {
          if (err) reject(err);
          else resolve(stream);
        }
      );
    });

    const live: LiveSession = {
      tabId,
      isLocal: false,
      sshClient: client,
      sshShell: shell,
      sftp,
      hostSession: session
    };
    this.sessions.set(tabId, live);

    shell.on("data", (chunk: Buffer) => {
      this.emit("session:data", { tabId, data: chunk.toString("utf8") });
    });
    shell.stderr?.on("data", (chunk: Buffer) => {
      this.emit("session:data", { tabId, data: chunk.toString("utf8") });
    });
    shell.on("close", () => {
      if (this.sessions.get(tabId) === live) {
        this.disconnect(tabId);
        this.emit("session:state", {
          tabId,
          state: "disconnected",
          reason: "与远端的连接已断开。"
        });
      }
    });
    client.on("close", () => {
      if (this.sessions.get(tabId) === live) {
        this.sessions.delete(tabId);
        this.emit("session:state", {
          tabId,
          state: "disconnected",
          reason: "与远端的连接已断开。"
        });
      }
    });

    this.emit("session:state", { tabId, state: "connected", cwd });
    return { cwd };
  }

  async testConnection(params: {
    session: SSHSession;
    password?: string | null;
    passphrase?: string | null;
  }): Promise<string> {
    const { session } = params;
    const effectivePassword =
      params.password ||
      (session.rememberPassword ? this.secrets.loadSessionSecret(session.id, "password") : null);
    const effectivePassphrase =
      params.passphrase ||
      (session.rememberPassphrase ? this.secrets.loadSessionSecret(session.id, "passphrase") : null);

    const client = await this.dialSSH("probe", session, effectivePassword, effectivePassphrase);
    try {
      const banner = await this.execSSH(client, "/bin/sh -c 'uname -srm'").catch(() => "");
      return banner.trim() ? `连接成功：${banner.trim()}` : "连接成功，认证已通过。";
    } finally {
      client.end();
    }
  }

  write(tabId: string, data: string): void {
    const live = this.sessions.get(tabId);
    if (!live) return;
    if (live.localPty) live.localPty.write(data);
    else if (live.sshShell) live.sshShell.write(data);
  }

  resize(tabId: string, cols: number, rows: number): void {
    const live = this.sessions.get(tabId);
    if (!live) return;
    const c = Math.max(cols, 20);
    const r = Math.max(rows, 8);
    if (live.localPty) live.localPty.resize(c, r);
    else if (live.sshShell) live.sshShell.setWindow(r, c, 0, 0);
  }

  disconnect(tabId: string): void {
    const live = this.sessions.get(tabId);
    if (!live) return;
    this.sessions.delete(tabId);
    try { live.localPty?.kill(); } catch { /* ignore */ }
    try { live.sshShell?.close(); } catch { /* ignore */ }
    try { live.sftp?.end(); } catch { /* ignore */ }
    try { live.sshClient?.end(); } catch { /* ignore */ }
  }

  disconnectAll(): void {
    for (const id of Array.from(this.sessions.keys())) {
      this.disconnect(id);
    }
  }

  async listDirectory(tabId: string, targetPath: string): Promise<{ resolvedPath: string; items: RemoteFileItem[] }> {
    const live = this.sessions.get(tabId);
    if (!live) throw new Error("当前会话尚未连接。");

    if (live.isLocal) {
      const resolved = path.resolve(expandHome(targetPath || os.homedir()));
      const entries = fs.readdirSync(resolved, { withFileTypes: true });
      const items: RemoteFileItem[] = [];
      for (const entry of entries) {
        const full = path.join(resolved, entry.name);
        let stat: fs.Stats | null = null;
        try { stat = fs.statSync(full); } catch { /* ignore */ }
        const isDir = entry.isDirectory() || Boolean(stat?.isDirectory());
        items.push({
          id: full,
          name: entry.name,
          path: full,
          isDirectory: isDir,
          size: isDir ? null : (stat?.size ?? null),
          permissions: stat?.mode ?? null,
          modifiedAt: stat?.mtime ? stat.mtime.toISOString() : null
        });
      }
      return { resolvedPath: resolved, items: this.sortItems(items) };
    }

    const sftp = live.sftp!;
    const resolved = await new Promise<string>((resolve, reject) => {
      sftp.realpath(targetPath || ".", (err, abs) => {
        if (err) reject(err);
        else resolve(abs);
      });
    });
    const list = await new Promise<any[]>((resolve, reject) => {
      sftp.readdir(resolved, (err, entries) => {
        if (err) reject(err);
        else resolve(entries);
      });
    });

    const items: RemoteFileItem[] = [];
    for (const entry of list) {
      if (entry.filename === "." || entry.filename === "..") continue;
      const fullPath = resolved === "/" ? `/${entry.filename}` : `${resolved}/${entry.filename}`;
      let isDir = entry.longname?.startsWith("d") || ((entry.attrs?.mode ?? 0) & 0o170000) === 0o040000;
      if (!isDir && (entry.longname?.startsWith("l") || ((entry.attrs?.mode ?? 0) & 0o170000) === 0o120000)) {
        isDir = await new Promise<boolean>((res) => {
          sftp.stat(fullPath, (e, st) => res(!e && Boolean(st?.isDirectory())));
        });
      }
      items.push({
        id: fullPath,
        name: entry.filename,
        path: fullPath,
        isDirectory: isDir,
        size: isDir ? null : (entry.attrs?.size ?? null),
        permissions: entry.attrs?.mode ?? null,
        modifiedAt: entry.attrs?.mtime ? new Date(entry.attrs.mtime * 1000).toISOString() : null
      });
    }
    return { resolvedPath: resolved, items: this.sortItems(items) };
  }

  async readTextFile(tabId: string, filePath: string, maxBytes = 1_500_000): Promise<string> {
    const live = this.sessions.get(tabId);
    if (!live) throw new Error("当前会话尚未连接。");
    let raw: Buffer;

    if (live.isLocal) {
      const stat = fs.statSync(filePath);
      if (stat.size > maxBytes) throw new Error(`文件超过 ${maxBytes} 字节，无法在内置编辑器打开。`);
      raw = fs.readFileSync(filePath);
    } else {
      const sftp = live.sftp!;
      const stat = await new Promise<any>((resolve, reject) => {
        sftp.stat(filePath, (e, st) => (e ? reject(e) : resolve(st)));
      });
      if (stat.size > maxBytes) throw new Error(`文件超过 ${maxBytes} 字节，无法在内置编辑器打开。`);
      raw = await new Promise<Buffer>((resolve, reject) => {
        const chunks: Buffer[] = [];
        const rs = sftp.createReadStream(filePath);
        rs.on("data", (c: Buffer) => chunks.push(c));
        rs.on("error", reject);
        rs.on("end", () => resolve(Buffer.concat(chunks)));
      });
    }

    if (raw.includes(0)) throw new Error("这个文件看起来不是文本文件，无法在编辑器中打开。");
    return raw.toString("utf8");
  }

  async writeTextFile(tabId: string, filePath: string, text: string): Promise<void> {
    const live = this.sessions.get(tabId);
    if (!live) throw new Error("当前会话尚未连接。");
    const data = Buffer.from(text, "utf8");
    if (live.isLocal) {
      fs.writeFileSync(filePath, data);
      return;
    }
    const sftp = live.sftp!;
    await new Promise<void>((resolve, reject) => {
      const ws = sftp.createWriteStream(filePath);
      ws.on("error", reject);
      ws.on("close", () => resolve());
      ws.end(data);
    });
  }

  async uploadFile(tabId: string, localPath: string, remoteDir: string): Promise<void> {
    const live = this.sessions.get(tabId);
    if (!live) throw new Error("当前会话尚未连接。");
    const fileName = path.basename(localPath);
    if (live.isLocal) {
      fs.copyFileSync(localPath, path.join(remoteDir, fileName));
      return;
    }

    const sftp = live.sftp!;
    const remotePath = remoteDir === "/" ? `/${fileName}` : `${remoteDir}/${fileName}`;
    const partPath = `${remotePath}.sshtools.part`;
    const totalSize = fs.statSync(localPath).size;
    const chunkSize = 256 * 1024;

    // 检查远端 .part 文件实现断点续传
    let offset = 0;
    let resumed = false;
    if (totalSize > 0) {
      const partStat = await new Promise<any | null>((resolve) => {
        sftp.stat(partPath, (err, st) => resolve(err ? null : st));
      });
      if (partStat && partStat.size > 0 && partStat.size < totalSize) {
        offset = partStat.size;
        resumed = true;
      }
    }

    const flags = resumed ? "r+" : "w";
    const remoteHandle = await new Promise<Buffer>((resolve, reject) => {
      sftp.open(partPath, flags, (err, handle) => (err ? reject(err) : resolve(handle)));
    });
    const localFD = fs.openSync(localPath, "r");

    try {
      const buf = Buffer.allocUnsafe(chunkSize);
      this.emit("session:transferProgress", { tabId, action: resumed ? "续传上传" : "正在上传", fileName, done: offset, total: totalSize });
      while (offset < totalSize) {
        const bytesRead = fs.readSync(localFD, buf, 0, Math.min(chunkSize, totalSize - offset), offset);
        if (bytesRead <= 0) break;
        await new Promise<void>((resolve, reject) => {
          sftp.write(remoteHandle, buf, 0, bytesRead, offset, (err) => (err ? reject(err) : resolve()));
        });
        offset += bytesRead;
        this.emit("session:transferProgress", { tabId, action: resumed ? "续传上传" : "正在上传", fileName, done: offset, total: totalSize });
      }
    } finally {
      fs.closeSync(localFD);
      await new Promise<void>((resolve) => sftp.close(remoteHandle, () => resolve()));
    }

    await new Promise<void>((resolve) => sftp.unlink(remotePath, () => resolve()));
    await new Promise<void>((resolve, reject) => {
      sftp.rename(partPath, remotePath, (err) => (err ? reject(err) : resolve()));
    });
  }

  async downloadFile(tabId: string, remotePath: string, localPath: string): Promise<void> {
    const live = this.sessions.get(tabId);
    if (!live) throw new Error("当前会话尚未连接。");
    const fileName = path.basename(remotePath);
    if (live.isLocal) {
      fs.copyFileSync(remotePath, localPath);
      return;
    }

    const sftp = live.sftp!;
    const remoteStat = await new Promise<any>((resolve, reject) => {
      sftp.stat(remotePath, (err, st) => (err ? reject(err) : resolve(st)));
    });
    const totalSize: number = remoteStat?.size ?? 0;
    const partPath = `${localPath}.sshtools.part`;
    const chunkSize = 256 * 1024;

    let offset = 0;
    let resumed = false;
    if (totalSize > 0 && fs.existsSync(partPath)) {
      const localSize = fs.statSync(partPath).size;
      if (localSize > 0 && localSize < totalSize) {
        offset = localSize;
        resumed = true;
      }
    }

    const remoteHandle = await new Promise<Buffer>((resolve, reject) => {
      sftp.open(remotePath, "r", (err, handle) => (err ? reject(err) : resolve(handle)));
    });
    const localFD = fs.openSync(partPath, resumed ? "r+" : "w");

    try {
      const buf = Buffer.allocUnsafe(chunkSize);
      this.emit("session:transferProgress", { tabId, action: resumed ? "续传下载" : "正在下载", fileName, done: offset, total: totalSize });
      while (true) {
        const bytesRead = await new Promise<number>((resolve, reject) => {
          sftp.read(remoteHandle, buf, 0, chunkSize, offset, (err, n) => (err ? reject(err) : resolve(n)));
        });
        if (bytesRead <= 0) break;
        fs.writeSync(localFD, buf, 0, bytesRead, offset);
        offset += bytesRead;
        this.emit("session:transferProgress", { tabId, action: resumed ? "续传下载" : "正在下载", fileName, done: offset, total: Math.max(totalSize, offset) });
        if (totalSize > 0 && offset >= totalSize) break;
      }
    } finally {
      fs.closeSync(localFD);
      await new Promise<void>((resolve) => sftp.close(remoteHandle, () => resolve()));
    }

    if (fs.existsSync(localPath)) {
      fs.unlinkSync(localPath);
    }
    fs.renameSync(partPath, localPath);
  }

  async downloadDirectory(
    tabId: string,
    remoteDir: string,
    localParentDir: string
  ): Promise<{ files: number; targetDir: string }> {
    const live = this.sessions.get(tabId);
    if (!live) throw new Error("当前会话尚未连接。");
    const cleanRemote = remoteDir.replace(/[\\/]+$/, "");
    const dirName = (live.isLocal ? path.basename(cleanRemote) : path.posix.basename(cleanRemote)) || "folder";
    const targetDir = path.join(localParentDir, dirName);

    if (live.isLocal) {
      const resolvedSrc = path.resolve(remoteDir);
      const resolvedDst = path.resolve(targetDir);
      if (resolvedDst === resolvedSrc || resolvedDst.startsWith(resolvedSrc + path.sep)) {
        throw new Error("不能将文件夹复制到其自身目录内部。");
      }
      fs.cpSync(resolvedSrc, resolvedDst, { recursive: true, force: true });
      const countLocalFiles = (dir: string): number => {
        let count = 0;
        for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
          if (entry.isSymbolicLink()) continue;
          const full = path.join(dir, entry.name);
          if (entry.isDirectory()) count += countLocalFiles(full);
          else count += 1;
        }
        return count;
      };
      return { files: countLocalFiles(resolvedDst), targetDir: resolvedDst };
    }

    const sftp = live.sftp!;
    const subdirs: string[] = [];
    const files: Array<{ remotePath: string; relPath: string }> = [];

    const walk = async (curRemote: string, relPrefix: string): Promise<void> => {
      const list = await new Promise<any[]>((resolve, reject) => {
        sftp.readdir(curRemote, (err, entries) => (err ? reject(err) : resolve(entries || [])));
      });
      for (const entry of list) {
        const name = entry.filename;
        if (!name || name === "." || name === "..") continue;
        const mode = (entry.attrs?.mode ?? 0) & 0o170000;
        const isSymlink = entry.longname?.startsWith("l") || mode === 0o120000;
        if (isSymlink) continue;

        const childRemote = curRemote === "/" ? `/${name}` : `${curRemote}/${name}`;
        const childRel = relPrefix ? `${relPrefix}/${name}` : name;
        const isDir = entry.longname?.startsWith("d") || mode === 0o040000;
        if (isDir) {
          subdirs.push(childRel);
          await walk(childRemote, childRel);
        } else {
          files.push({ remotePath: childRemote, relPath: childRel });
        }
      }
    };

    await walk(cleanRemote || "/", "");

    fs.mkdirSync(targetDir, { recursive: true });
    for (const relDir of subdirs) {
      fs.mkdirSync(path.join(targetDir, ...relDir.split("/")), { recursive: true });
    }

    for (let i = 0; i < files.length; i++) {
      const f = files[i];
      const localFile = path.join(targetDir, ...f.relPath.split("/"));
      fs.mkdirSync(path.dirname(localFile), { recursive: true });
      this.emit("session:transferProgress", {
        tabId,
        action: `目录下载 (${i + 1}/${files.length})`,
        fileName: f.relPath,
        done: i,
        total: files.length
      });
      await this.downloadFile(tabId, f.remotePath, localFile);
    }

    return { files: files.length, targetDir };
  }

  async createDirectory(tabId: string, parentDir: string, name: string): Promise<void> {
    const live = this.sessions.get(tabId);
    if (!live) throw new Error("当前会话尚未连接。");
    const clean = name.trim();
    if (!clean || clean.includes("/") || clean.includes("\\")) throw new Error("文件夹名称无效。");
    if (live.isLocal) {
      fs.mkdirSync(path.join(parentDir, clean), { recursive: true });
      return;
    }
    const target = parentDir === "/" ? `/${clean}` : `${parentDir}/${clean}`;
    await new Promise<void>((resolve, reject) => {
      live.sftp!.mkdir(target, (err) => (err ? reject(err) : resolve()));
    });
  }

  async createFile(tabId: string, parentDir: string, name: string): Promise<void> {
    const live = this.sessions.get(tabId);
    if (!live) throw new Error("当前会话尚未连接。");
    const clean = name.trim();
    if (!clean || clean.includes("/") || clean.includes("\\")) throw new Error("文件名无效。");
    if (live.isLocal) {
      fs.writeFileSync(path.join(parentDir, clean), "");
      return;
    }
    const target = parentDir === "/" ? `/${clean}` : `${parentDir}/${clean}`;
    await this.writeTextFile(tabId, target, "");
  }

  async renameEntry(tabId: string, oldPath: string, newName: string): Promise<string> {
    const live = this.sessions.get(tabId);
    if (!live) throw new Error("当前会话尚未连接。");
    const clean = newName.trim();
    if (!clean || clean.includes("/") || clean.includes("\\")) throw new Error("新名称无效。");
    if (live.isLocal) {
      const target = path.join(path.dirname(oldPath), clean);
      fs.renameSync(oldPath, target);
      return target;
    }
    const idx = oldPath.lastIndexOf("/");
    const parent = idx <= 0 ? "/" : oldPath.slice(0, idx);
    const target = parent === "/" ? `/${clean}` : `${parent}/${clean}`;
    await new Promise<void>((resolve, reject) => {
      live.sftp!.rename(oldPath, target, (err) => (err ? reject(err) : resolve()));
    });
    return target;
  }

  async deleteEntry(tabId: string, targetPath: string, isDirectory: boolean): Promise<void> {
    const live = this.sessions.get(tabId);
    if (!live) throw new Error("当前会话尚未连接。");
    if (live.isLocal) {
      fs.rmSync(targetPath, { recursive: true, force: true });
      return;
    }
    const sftp = live.sftp!;
    if (!isDirectory) {
      await new Promise<void>((resolve, reject) => {
        sftp.unlink(targetPath, (err) => (err ? reject(err) : resolve()));
      });
      return;
    }
    await this.removeSftpDirRecursive(sftp, targetPath);
  }

  async chmodEntry(tabId: string, targetPath: string, octalString: string): Promise<void> {
    const live = this.sessions.get(tabId);
    if (!live) throw new Error("当前会话尚未连接。");
    const mode = parseInt(octalString.trim(), 8);
    if (Number.isNaN(mode) || mode < 0 || mode > 0o7777) {
      throw new Error("权限格式无效，请输入八进制数字（如 755、644、600）。");
    }
    if (live.isLocal) {
      fs.chmodSync(targetPath, mode);
      return;
    }
    await new Promise<void>((resolve, reject) => {
      live.sftp!.chmod(targetPath, mode, (err) => (err ? reject(err) : resolve()));
    });
  }

  private async removeSftpDirRecursive(sftp: SFTPWrapper, dirPath: string): Promise<void> {
    const entries = await new Promise<any[]>((resolve, reject) => {
      sftp.readdir(dirPath, (err, list) => (err ? reject(err) : resolve(list)));
    });
    for (const entry of entries) {
      if (entry.filename === "." || entry.filename === "..") continue;
      const childPath = dirPath === "/" ? `/${entry.filename}` : `${dirPath}/${entry.filename}`;
      const isRealDir = entry.longname?.startsWith("d") || ((entry.attrs?.mode ?? 0) & 0o170000) === 0o040000;
      if (isRealDir) {
        await this.removeSftpDirRecursive(sftp, childPath);
      } else {
        await new Promise<void>((resolve, reject) => {
          sftp.unlink(childPath, (err) => (err ? reject(err) : resolve()));
        });
      }
    }
    await new Promise<void>((resolve, reject) => {
      sftp.rmdir(dirPath, (err) => (err ? reject(err) : resolve()));
    });
  }

  async createArchive(
    tabId: string,
    paths: string[],
    outputDir: string,
    archiveName: string,
    format: "tar.gz" | "zip"
  ): Promise<string> {
    const live = this.sessions.get(tabId);
    if (!live) throw new Error("当前会话尚未连接。");
    if (!paths.length) throw new Error("请先选择至少一个文件或文件夹。");
    const trimmed = archiveName.trim();
    if (!trimmed || trimmed.includes("/") || trimmed.includes("\\")) {
      throw new Error("压缩包文件名无效。");
    }
    const ext = `.${format}`;
    const finalName = trimmed.toLowerCase().endsWith(ext) ? trimmed : `${trimmed}${ext}`;

    if (live.isLocal) {
      const resolved = paths.map((p) => path.resolve(p));
      const parents = resolved.map((p) => path.dirname(p));
      let baseDir = parents[0];
      for (const p of parents.slice(1)) {
        const a = baseDir.split(path.sep);
        const b = p.split(path.sep);
        let idx = 0;
        while (idx < a.length && idx < b.length && a[idx].toLowerCase() === b[idx].toLowerCase()) {
          idx += 1;
        }
        baseDir = idx === 0 ? path.parse(baseDir).root : a.slice(0, idx).join(path.sep) || path.parse(baseDir).root;
      }
      const relPaths = resolved.map((p) => path.relative(baseDir, p) || ".");
      const outputPath = path.join(outputDir, finalName);
      const args = format === "tar.gz" ? ["-czf", outputPath, ...relPaths] : ["-a", "-cf", outputPath, ...relPaths];
      await new Promise<void>((resolve, reject) => {
        execFile("tar", args, { cwd: baseDir }, (err, _stdout, stderr) => {
          if (err) reject(new Error(stderr?.trim() || err.message));
          else resolve();
        });
      });
      return outputPath;
    }

    const normalized = paths.map((p) => (p.length > 1 ? p.replace(/\/+$/, "") : p));
    const parentPartsList = normalized.map((p) => {
      const parent = path.posix.dirname(p);
      return parent.split("/").filter(Boolean);
    });
    let common = parentPartsList[0] ?? [];
    for (const parts of parentPartsList.slice(1)) {
      let idx = 0;
      while (idx < common.length && idx < parts.length && common[idx] === parts[idx]) {
        idx += 1;
      }
      common = common.slice(0, idx);
    }
    const baseDir = common.length === 0 ? "/" : `/${common.join("/")}`;
    const prefix = baseDir === "/" ? "/" : `${baseDir}/`;
    const relPaths = normalized.map((p) => (p.startsWith(prefix) ? p.slice(prefix.length) || "." : p.replace(/^\/+/, "")));
    const outputPath = outputDir === "/" ? `/${finalName}` : `${outputDir.replace(/\/+$/, "")}/${finalName}`;

    const q = (s: string) => `'${s.replace(/'/g, "'\\''")}'`;
    const quotedRels = relPaths.map(q).join(" ");
    const core =
      format === "tar.gz"
        ? `cd ${q(baseDir)} && tar -czf ${q(outputPath)} -- ${quotedRels}`
        : `cd ${q(baseDir)} && (command -v zip >/dev/null 2>&1 || { echo '远端主机未安装 zip 命令，请改用 .tar.gz 格式。'; exit 127; }) && zip -r ${q(outputPath)} ${quotedRels}`;
    const wrapped = `(${core}) 2>&1 || { echo '__SSHTOOLS_ARCHIVE_ERR__'; }`;
    const out = await this.execSSH(live.sshClient!, `/bin/sh -c ${q(wrapped)}`);
    if (out.includes("__SSHTOOLS_ARCHIVE_ERR__")) {
      const detail = out.replace(/__SSHTOOLS_ARCHIVE_ERR__/g, "").trim();
      throw new Error(detail || "远端打包命令执行失败。");
    }
    return outputPath;
  }

  async getGitBranch(tabId: string, dirPath: string): Promise<string | null> {
    const live = this.sessions.get(tabId);
    if (!live || !dirPath) return null;

    if (live.isLocal) {
      let current = path.resolve(dirPath);
      for (let i = 0; i < 64; i++) {
        const dotGit = path.join(current, ".git");
        if (fs.existsSync(dotGit)) {
          try {
            const stat = fs.statSync(dotGit);
            let headPath: string;
            if (stat.isDirectory()) {
              headPath = path.join(dotGit, "HEAD");
            } else {
              const content = fs.readFileSync(dotGit, "utf8");
              const firstLine = content.split(/\r?\n/)[0]?.trim() || "";
              if (!firstLine.startsWith("gitdir:")) return null;
              const rawDir = firstLine.slice("gitdir:".length).trim();
              headPath = path.join(path.isAbsolute(rawDir) ? rawDir : path.resolve(current, rawDir), "HEAD");
            }
            const head = fs.readFileSync(headPath, "utf8").trim();
            if (!head) return null;
            if (head.startsWith("ref: refs/heads/")) return head.slice("ref: refs/heads/".length);
            if (head.startsWith("ref: ")) return path.posix.basename(head.slice("ref: ".length));
            return head.slice(0, 7);
          } catch {
            return null;
          }
        }
        const parent = path.dirname(current);
        if (parent === current) break;
        current = parent;
      }
      return null;
    }

    if (!live.sshClient) return null;
    const q = (s: string) => `'${s.replace(/'/g, "'\\''")}'`;
    const inner = `cd ${q(dirPath)} 2>/dev/null && (git symbolic-ref --short HEAD 2>/dev/null || git rev-parse --short HEAD 2>/dev/null)`;
    try {
      const out = await this.execSSH(live.sshClient, `/bin/sh -c ${q(inner)}`);
      const branch = (out.split(/\r?\n/)[0] || "").trim();
      return branch || null;
    } catch {
      return null;
    }
  }

  async collectHostMonitor(tabId: string): Promise<HostMonitorSnapshot> {
    const live = this.sessions.get(tabId);
    if (!live) throw new Error("当前会话尚未连接。");

    if (live.isLocal) {
      const totalMem = (os.totalmem() / 1024 / 1024 / 1024).toFixed(1);
      const freeMem = (os.freemem() / 1024 / 1024 / 1024).toFixed(1);
      const usedMem = ((os.totalmem() - os.freemem()) / 1024 / 1024 / 1024).toFixed(1);
      const netLines: string[] = [];
      for (const [name, addrs] of Object.entries(os.networkInterfaces())) {
        const ipv4 = (addrs || []).filter((a) => a.family === "IPv4" && !a.internal).map((a) => a.address);
        if (ipv4.length) netLines.push(`${name}: ${ipv4.join(", ")}`);
      }
      const hours = Math.floor(os.uptime() / 3600);
      const mins = Math.floor((os.uptime() % 3600) / 60);
      return {
        collectedAt: new Date().toISOString(),
        osText: `${os.type()} ${os.release()} (${os.arch()})`,
        uptimeText: `已运行 ${hours} 小时 ${mins} 分钟`,
        loadText: os.loadavg().map((n) => n.toFixed(2)).join(" "),
        cpuText: `逻辑核心 ${os.cpus().length} (${os.cpus()[0]?.model ?? ""})`,
        memoryText: `已用 ${usedMem} GB / 共 ${totalMem} GB（可用 ${freeMem} GB）`,
        diskText: `用户目录：${os.homedir()}`,
        networkText: netLines.join("\n") || "—"
      };
    }

    const escaped = REMOTE_MONITOR_SCRIPT.replace(/'/g, "'\\''");
    const out = await this.execSSH(live.sshClient!, `/bin/sh -c '${escaped}'`);
    return parseMonitorOutput(out);
  }

  private resolveWindowsX11Target(): { host: string; port: number } {
    const raw = (process.env.DISPLAY || "").trim();
    if (raw) {
      const m = raw.match(/^(?:([^:]*)):(\d+)(?:\.\d+)?$/);
      if (m) {
        const host = m[1] && m[1] !== "localhost" ? m[1] : "127.0.0.1";
        const displayNum = parseInt(m[2], 10);
        if (!Number.isNaN(displayNum)) {
          return { host, port: 6000 + displayNum };
        }
      }
    }
    return { host: "127.0.0.1", port: 6000 };
  }

  private execSSH(client: Client, command: string): Promise<string> {
    return new Promise((resolve, reject) => {
      client.exec(command, (err, stream) => {
        if (err) return reject(err);
        let output = "";
        stream.on("data", (chunk: Buffer) => { output += chunk.toString("utf8"); });
        stream.stderr?.on("data", () => { /* ignore stderr */ });
        stream.on("close", () => resolve(output));
      });
    });
  }

  private sortItems(items: RemoteFileItem[]): RemoteFileItem[] {
    return items.sort((a, b) => {
      if (a.isDirectory !== b.isDirectory) return a.isDirectory ? -1 : 1;
      return a.name.localeCompare(b.name, undefined, { numeric: true, sensitivity: "base" });
    });
  }

  private dialSSH(
    tabId: string,
    session: SSHSession,
    password: string | null,
    passphrase: string | null
  ): Promise<Client> {
    return new Promise((resolve, reject) => {
      const client = new Client();
      const config: any = {
        host: session.host.trim(),
        port: session.port || 22,
        username: session.username.trim(),
        readyTimeout: 20_000,
        keepaliveInterval: 15_000,
        keepaliveCountMax: 6,
        hostVerifier: (keyBuffer: Buffer, verify: (valid: boolean) => void) => {
          this.verifyHostKey(tabId, session.host.trim(), session.port || 22, keyBuffer)
            .then((ok) => verify(ok))
            .catch(() => verify(false));
        }
      };

      if (session.authMethod === "password") {
        config.password = password ?? "";
      } else if (session.authMethod === "privateKey") {
        const keyPath = expandHome(session.privateKeyPath?.trim() || "");
        if (!keyPath || !fs.existsSync(keyPath)) {
          return reject(new Error("私钥文件不存在，请检查路径。"));
        }
        config.privateKey = fs.readFileSync(keyPath);
        if (passphrase) config.passphrase = passphrase;
      } else {
        const keyPath = expandHome(session.privateKeyPath?.trim() || "");
        if (!keyPath || !fs.existsSync(keyPath)) {
          return reject(new Error("私钥文件不存在，请检查路径。"));
        }
        config.privateKey = fs.readFileSync(keyPath);
        if (passphrase) config.passphrase = passphrase;
        config.password = password ?? "";
      }

      client.on("ready", () => resolve(client));
      client.on("error", (err) => reject(err));
      client.connect(config);
    });
  }

  private async verifyHostKey(tabId: string, host: string, port: number, keyBuffer: Buffer): Promise<boolean> {
    const hash = crypto.createHash("sha256").update(keyBuffer).digest("base64").replace(/=+$/, "");
    const fingerprint = `SHA256:${hash}`;
    const openSSHKey = `ssh-key ${keyBuffer.toString("base64")}`;

    const known = this.storage.loadKnownHosts();
    const id = `${host.toLowerCase()}:${port}`;
    const existing = known.find((r) => `${r.host.toLowerCase()}:${r.port}` === id);

    if (existing && existing.fingerprintSHA256 === fingerprint) {
      return true;
    }

    const requestId = crypto.randomUUID();
    const prompt: HostKeyPrompt = {
      requestId,
      kind: existing ? "changed" : "firstSeen",
      host,
      port,
      fingerprint,
      algorithm: "SSH Host Key",
      previousFingerprint: existing?.fingerprintSHA256 ?? null
    };

    const accepted = await new Promise<boolean>((resolve) => {
      this.hostKeyWaiters.set(requestId, resolve);
      this.emit("session:hostKeyPrompt", { tabId, prompt });
    });

    if (accepted) {
      const updated = known.filter((r) => `${r.host.toLowerCase()}:${r.port}` !== id);
      const record: KnownHostRecord = {
        host,
        port,
        openSSHPublicKey: openSSHKey,
        fingerprintSHA256: fingerprint,
        trustedAt: new Date().toISOString()
      };
      updated.push(record);
      this.storage.saveKnownHosts(updated);
    }
    return accepted;
  }
}
