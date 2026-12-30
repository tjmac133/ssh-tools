import { app, BrowserWindow, dialog, ipcMain, shell } from "electron";
import fs from "fs";
import os from "os";
import path from "path";
import {
  CloudSyncConfig,
  LLMCommandConfig,
  SessionLibrarySnapshot,
  SSHSession,
  TerminalPreferencesSnapshot
} from "../shared/types";
import { queryAICommands } from "./services/aiAssistant";
import { CloudSyncManager } from "./services/cloudSync";
import { SecretStore } from "./services/secretStore";
import { SessionManager } from "./services/sessionManager";
import { AppStorage } from "./services/storage";

let mainWindow: BrowserWindow | null = null;
let storage: AppStorage;
let secrets: SecretStore;
let cloudSync: CloudSyncManager;
let sessionManager: SessionManager;

function sendToRenderer(channel: string, payload: unknown): void {
  if (mainWindow && !mainWindow.isDestroyed()) {
    mainWindow.webContents.send(channel, payload);
  }
}

function createWindow(): void {
  const iconPath = path.join(__dirname, "../../build/icon.png");
  mainWindow = new BrowserWindow({
    width: 1260,
    height: 800,
    minWidth: 980,
    minHeight: 640,
    title: "SSH Tools",
    icon: fs.existsSync(iconPath) ? iconPath : undefined,
    webPreferences: {
      preload: path.join(__dirname, "preload.js"),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: false
    }
  });

  const devURL = process.env.VITE_DEV_SERVER_URL;
  if (devURL) {
    mainWindow.loadURL(devURL);
  } else {
    mainWindow.loadFile(path.join(__dirname, "../../dist/index.html"));
  }

  mainWindow.on("closed", () => {
    mainWindow = null;
  });
}

function registerIPC(): void {
  // 主机库与凭据
  ipcMain.handle("library:load", () => ({
    library: storage.loadLibrary(),
    preferences: storage.loadPreferences(),
    cloudStatus: cloudSync.getStatus(),
    defaultUsername: os.userInfo().username
  }));

  ipcMain.handle(
    "library:save",
    (_evt, snapshot: SessionLibrarySnapshot) => {
      storage.saveLibrary(snapshot);
      cloudSync.scheduleAutoBackup(() => {
        sendToRenderer("cloud:statusChanged", cloudSync.getStatus());
      });
      return true;
    }
  );

  ipcMain.handle(
    "secrets:saveSession",
    (_evt, payload: { sessionID: string; password?: string | null; passphrase?: string | null; rememberPassword: boolean; rememberPassphrase: boolean }) => {
      if (payload.rememberPassword && payload.password) {
        secrets.saveSessionSecret(payload.sessionID, "password", payload.password);
      } else if (!payload.rememberPassword) {
        secrets.deleteSessionSecret(payload.sessionID, "password");
      }
      if (payload.rememberPassphrase && payload.passphrase) {
        secrets.saveSessionSecret(payload.sessionID, "passphrase", payload.passphrase);
      } else if (!payload.rememberPassphrase) {
        secrets.deleteSessionSecret(payload.sessionID, "passphrase");
      }
      return true;
    }
  );

  ipcMain.handle("secrets:deleteSession", (_evt, sessionID: string) => {
    secrets.deleteAllSessionSecrets(sessionID);
    return true;
  });

  ipcMain.handle("secrets:copySession", (_evt, payload: { sourceID: string; targetID: string }) => {
    const pwd = secrets.loadSessionSecret(payload.sourceID, "password");
    if (pwd) secrets.saveSessionSecret(payload.targetID, "password", pwd);
    const pass = secrets.loadSessionSecret(payload.sourceID, "passphrase");
    if (pass) secrets.saveSessionSecret(payload.targetID, "passphrase", pass);
    return true;
  });

  ipcMain.handle("preferences:save", (_evt, prefs: TerminalPreferencesSnapshot) => {
    storage.savePreferences(prefs);
    if (storage.loadCloudSyncConfig().includeTerminalPreferences) {
      cloudSync.scheduleAutoBackup(() => {
        sendToRenderer("cloud:statusChanged", cloudSync.getStatus());
      });
    }
    return true;
  });

  // SSH & 本地终端
  ipcMain.handle("session:connectLocal", (_evt, payload: { tabId: string; cwd?: string; cols?: number; rows?: number }) =>
    sessionManager.connectLocal(payload.tabId, payload.cwd, payload.cols, payload.rows)
  );

  ipcMain.handle(
    "session:connectSSH",
    (_evt, payload: { tabId: string; session: SSHSession; password?: string | null; passphrase?: string | null; cols?: number; rows?: number }) =>
      sessionManager.connectSSH(payload)
  );

  ipcMain.handle(
    "session:testSSH",
    (_evt, payload: { session: SSHSession; password?: string | null; passphrase?: string | null }) =>
      sessionManager.testConnection(payload)
  );

  ipcMain.on("session:write", (_evt, payload: { tabId: string; data: string }) => {
    sessionManager.write(payload.tabId, payload.data);
  });

  ipcMain.on("session:resize", (_evt, payload: { tabId: string; cols: number; rows: number }) => {
    sessionManager.resize(payload.tabId, payload.cols, payload.rows);
  });

  ipcMain.handle("session:disconnect", (_evt, tabId: string) => {
    sessionManager.disconnect(tabId);
    return true;
  });

  ipcMain.handle("session:resolveHostKey", (_evt, payload: { requestId: string; accepted: boolean }) => {
    sessionManager.resolveHostKey(payload.requestId, payload.accepted);
    return true;
  });

  // 文件浏览器与系统信息
  ipcMain.handle("fs:list", (_evt, payload: { tabId: string; path: string }) =>
    sessionManager.listDirectory(payload.tabId, payload.path)
  );
  ipcMain.handle("fs:readText", (_evt, payload: { tabId: string; path: string }) =>
    sessionManager.readTextFile(payload.tabId, payload.path)
  );
  ipcMain.handle("fs:writeText", (_evt, payload: { tabId: string; path: string; text: string }) =>
    sessionManager.writeTextFile(payload.tabId, payload.path, payload.text)
  );
  ipcMain.handle("fs:upload", (_evt, payload: { tabId: string; localPath: string; remoteDir: string }) =>
    sessionManager.uploadFile(payload.tabId, payload.localPath, payload.remoteDir)
  );
  ipcMain.handle("fs:download", (_evt, payload: { tabId: string; remotePath: string; localPath: string }) =>
    sessionManager.downloadFile(payload.tabId, payload.remotePath, payload.localPath)
  );
  ipcMain.handle("fs:downloadDir", (_evt, payload: { tabId: string; remoteDir: string; localParentDir: string }) =>
    sessionManager.downloadDirectory(payload.tabId, payload.remoteDir, payload.localParentDir)
  );
  ipcMain.handle("fs:mkdir", (_evt, payload: { tabId: string; parentDir: string; name: string }) =>
    sessionManager.createDirectory(payload.tabId, payload.parentDir, payload.name)
  );
  ipcMain.handle("fs:createFile", (_evt, payload: { tabId: string; parentDir: string; name: string }) =>
    sessionManager.createFile(payload.tabId, payload.parentDir, payload.name)
  );
  ipcMain.handle("fs:rename", (_evt, payload: { tabId: string; oldPath: string; newName: string }) =>
    sessionManager.renameEntry(payload.tabId, payload.oldPath, payload.newName)
  );
  ipcMain.handle("fs:delete", (_evt, payload: { tabId: string; path: string; isDirectory: boolean }) =>
    sessionManager.deleteEntry(payload.tabId, payload.path, payload.isDirectory)
  );
  ipcMain.handle("fs:chmod", (_evt, payload: { tabId: string; path: string; octal: string }) =>
    sessionManager.chmodEntry(payload.tabId, payload.path, payload.octal)
  );
  ipcMain.handle(
    "fs:archive",
    (
      _evt,
      payload: {
        tabId: string;
        paths: string[];
        outputDir: string;
        archiveName: string;
        format: "tar.gz" | "zip";
      }
    ) => sessionManager.createArchive(payload.tabId, payload.paths, payload.outputDir, payload.archiveName, payload.format)
  );
  ipcMain.handle("fs:gitBranch", (_evt, payload: { tabId: string; dirPath: string }) =>
    sessionManager.getGitBranch(payload.tabId, payload.dirPath)
  );
  ipcMain.handle("monitor:collect", (_evt, tabId: string) =>
    sessionManager.collectHostMonitor(tabId)
  );

  // 文件选择对话框与外链
  ipcMain.handle("dialog:pickFiles", async (_evt, options?: { title?: string; multi?: boolean; defaultPath?: string }) => {
    const res = await dialog.showOpenDialog(mainWindow!, {
      title: options?.title || "选择文件",
      defaultPath: options?.defaultPath || path.join(os.homedir(), ".ssh"),
      properties: options?.multi ? ["openFile", "multiSelections"] : ["openFile"]
    });
    return res.canceled ? [] : res.filePaths;
  });

  ipcMain.handle("dialog:saveFile", async (_evt, options?: { title?: string; defaultName?: string }) => {
    const res = await dialog.showSaveDialog(mainWindow!, {
      title: options?.title || "保存文件",
      defaultPath: options?.defaultName
    });
    return res.canceled ? null : res.filePath ?? null;
  });

  ipcMain.handle("dialog:pickDirectory", async (_evt, options?: { title?: string }) => {
    const res = await dialog.showOpenDialog(mainWindow!, {
      title: options?.title || "选择保存目录",
      properties: ["openDirectory", "createDirectory"]
    });
    return res.canceled ? null : res.filePaths[0] ?? null;
  });

  ipcMain.handle("shell:openExternal", async (_evt, rawURL: string) => {
    try {
      const parsed = new URL(rawURL);
      if (["http:", "https:", "mailto:"].includes(parsed.protocol)) {
        await shell.openExternal(parsed.toString());
      }
    } catch {
      // ignore invalid url
    }
    return true;
  });

  ipcMain.handle("fs:exists", (_evt, rawPath: string) => {
    const expanded = rawPath.startsWith("~/") || rawPath.startsWith("~\\")
      ? path.join(os.homedir(), rawPath.slice(2))
      : rawPath;
    return fs.existsSync(expanded);
  });

  // 大模型查询命令
  ipcMain.handle("ai:hasApiKey", () => Boolean(secrets.loadCloudSecret("llmAPIKey")));
  ipcMain.handle("ai:saveApiKey", (_evt, apiKey: string) => {
    if (apiKey.trim()) secrets.saveCloudSecret("llmAPIKey", apiKey.trim());
    return true;
  });
  ipcMain.handle("ai:clearApiKey", () => {
    secrets.deleteCloudSecret("llmAPIKey");
    return true;
  });
  ipcMain.handle(
    "ai:query",
    (_evt, payload: { prompt: string; osHint: string; currentDirectory: string; config: LLMCommandConfig; apiKey?: string | null }) =>
      queryAICommands({
        ...payload,
        apiKey: payload.apiKey?.trim() || secrets.loadCloudSecret("llmAPIKey")
      })
  );

  // 网盘同步与双密钥加密备份
  ipcMain.handle("cloud:status", () => cloudSync.getStatus());
  ipcMain.handle("cloud:saveConfig", (_evt, config: CloudSyncConfig) => {
    cloudSync.saveConfig(config);
    return cloudSync.getStatus();
  });
  ipcMain.handle("cloud:openBaiduAuth", async (_evt, appKey: string) => {
    const url = cloudSync.getBaiduAuthorizationURL(appKey);
    await shell.openExternal(url);
    return true;
  });
  ipcMain.handle("cloud:completeBaiduOAuth", async (_evt, payload: { code: string; appKey: string; secretKey: string }) => {
    const accountName = await cloudSync.completeBaiduOAuth(payload.code, payload.appKey, payload.secretKey);
    return { accountName, status: cloudSync.getStatus() };
  });
  ipcMain.handle("cloud:bindBaiduToken", async (_evt, token: string) => {
    const accountName = await cloudSync.bindBaiduWithToken(token);
    return { accountName, status: cloudSync.getStatus() };
  });
  ipcMain.handle("cloud:refreshBaiduToken", async () => {
    const message = await cloudSync.refreshBaiduTokenIfNeeded(true);
    return { message, status: cloudSync.getStatus() };
  });
  ipcMain.handle("cloud:unbindBaidu", () => {
    cloudSync.unbindBaidu();
    return cloudSync.getStatus();
  });
  ipcMain.handle(
    "cloud:saveWebDAV",
    async (_evt, payload: { baseURL: string; username: string; password: string; remoteDirectory: string }) => {
      await cloudSync.saveAndTestWebDAV(payload.baseURL, payload.username, payload.password, payload.remoteDirectory);
      return cloudSync.getStatus();
    }
  );
  ipcMain.handle("cloud:unbindWebDAV", () => {
    cloudSync.unbindWebDAV();
    return cloudSync.getStatus();
  });
  ipcMain.handle("cloud:saveMasterPassword", (_evt, password: string) => {
    const result = cloudSync.saveMasterPassword(password);
    cloudSync.scheduleAutoBackup(() => sendToRenderer("cloud:statusChanged", cloudSync.getStatus()));
    return { ...result, status: cloudSync.getStatus() };
  });
  ipcMain.handle("cloud:regenerateRecoveryKey", () => {
    const recoveryKey = cloudSync.regenerateRecoveryKey();
    cloudSync.scheduleAutoBackup(() => sendToRenderer("cloud:statusChanged", cloudSync.getStatus()));
    return { recoveryKey, status: cloudSync.getStatus() };
  });
  ipcMain.handle("cloud:clearMasterPassword", () => {
    cloudSync.clearMasterPassword();
    return cloudSync.getStatus();
  });
  ipcMain.handle("cloud:revealSecrets", () => cloudSync.revealSavedSecrets());
  ipcMain.handle("cloud:upload", async (_evt, masterPassword: string | null) => {
    const summary = await cloudSync.uploadBackup(masterPassword, false);
    return { summary, status: cloudSync.getStatus() };
  });
  ipcMain.handle("cloud:restore", async (_evt, masterPassword: string | null) => {
    const result = await cloudSync.restoreFromCloud(masterPassword);
    return { ...result, status: cloudSync.getStatus() };
  });
  ipcMain.handle("cloud:exportLocal", (_evt, payload: { targetPath: string; masterPassword: string | null }) => {
    const summary = cloudSync.exportLocalBackup(payload.targetPath, payload.masterPassword);
    return { summary, status: cloudSync.getStatus() };
  });
  ipcMain.handle("cloud:importLocal", (_evt, payload: { sourcePath: string; masterPassword: string | null }) => {
    const result = cloudSync.importLocalBackup(payload.sourcePath, payload.masterPassword);
    return { ...result, status: cloudSync.getStatus() };
  });
}

app.whenReady().then(() => {
  storage = new AppStorage(app.getPath("userData"));
  secrets = new SecretStore(storage.baseDir);
  cloudSync = new CloudSyncManager(storage, secrets);
  sessionManager = new SessionManager(storage, secrets, sendToRenderer);

  registerIPC();
  createWindow();
  cloudSync.startTokenKeepAliveLoop(() => {
    sendToRenderer("cloud:statusChanged", cloudSync.getStatus());
  });

  app.on("activate", () => {
    if (BrowserWindow.getAllWindows().length === 0) createWindow();
  });
});

app.on("before-quit", () => {
  sessionManager?.disconnectAll();
});

app.on("window-all-closed", () => {
  if (process.platform !== "darwin") {
    app.quit();
  }
});
