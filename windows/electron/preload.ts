import { contextBridge, ipcRenderer } from "electron";
import {
  AICommandSuggestion,
  CloudSyncConfig,
  HostKeyPrompt,
  HostMonitorSnapshot,
  LLMCommandConfig,
  RemoteFileItem,
  SessionLibrarySnapshot,
  SSHSession,
  TerminalPreferencesSnapshot
} from "../shared/types";

export interface CloudStatusPayload {
  config: CloudSyncConfig;
  isBaiduBound: boolean;
  hasBaiduRefreshToken: boolean;
  isWebDAVBound: boolean;
  hasSavedMasterPassword: boolean;
  hasRecoveryKey: boolean;
  lastAutoBackupError: string | null;
  baiduAuthExpiredReason: string | null;
}

const api = {
  loadInitial: () =>
    ipcRenderer.invoke("library:load") as Promise<{
      library: SessionLibrarySnapshot;
      preferences: TerminalPreferencesSnapshot;
      cloudStatus: CloudStatusPayload;
      defaultUsername: string;
    }>,
  saveLibrary: (snapshot: SessionLibrarySnapshot) => ipcRenderer.invoke("library:save", snapshot),
  saveSessionSecrets: (payload: {
    sessionID: string;
    password?: string | null;
    passphrase?: string | null;
    rememberPassword: boolean;
    rememberPassphrase: boolean;
  }) => ipcRenderer.invoke("secrets:saveSession", payload),
  deleteSessionSecrets: (sessionID: string) => ipcRenderer.invoke("secrets:deleteSession", sessionID),
  copySessionSecrets: (sourceID: string, targetID: string) =>
    ipcRenderer.invoke("secrets:copySession", { sourceID, targetID }),
  savePreferences: (prefs: TerminalPreferencesSnapshot) => ipcRenderer.invoke("preferences:save", prefs),

  connectLocal: (payload: { tabId: string; cwd?: string; cols?: number; rows?: number }) =>
    ipcRenderer.invoke("session:connectLocal", payload) as Promise<{ shell: string; cwd: string }>,
  connectSSH: (payload: {
    tabId: string;
    session: SSHSession;
    password?: string | null;
    passphrase?: string | null;
    cols?: number;
    rows?: number;
  }) => ipcRenderer.invoke("session:connectSSH", payload) as Promise<{ cwd: string }>,
  testSSH: (payload: { session: SSHSession; password?: string | null; passphrase?: string | null }) =>
    ipcRenderer.invoke("session:testSSH", payload) as Promise<string>,
  writeTerminal: (tabId: string, data: string) => ipcRenderer.send("session:write", { tabId, data }),
  resizeTerminal: (tabId: string, cols: number, rows: number) => ipcRenderer.send("session:resize", { tabId, cols, rows }),
  disconnectSession: (tabId: string) => ipcRenderer.invoke("session:disconnect", tabId),
  resolveHostKey: (requestId: string, accepted: boolean) =>
    ipcRenderer.invoke("session:resolveHostKey", { requestId, accepted }),

  listDirectory: (tabId: string, path: string) =>
    ipcRenderer.invoke("fs:list", { tabId, path }) as Promise<{ resolvedPath: string; items: RemoteFileItem[] }>,
  readTextFile: (tabId: string, path: string) =>
    ipcRenderer.invoke("fs:readText", { tabId, path }) as Promise<string>,
  writeTextFile: (tabId: string, path: string, text: string) =>
    ipcRenderer.invoke("fs:writeText", { tabId, path, text }) as Promise<void>,
  uploadFile: (tabId: string, localPath: string, remoteDir: string) =>
    ipcRenderer.invoke("fs:upload", { tabId, localPath, remoteDir }) as Promise<void>,
  downloadFile: (tabId: string, remotePath: string, localPath: string) =>
    ipcRenderer.invoke("fs:download", { tabId, remotePath, localPath }) as Promise<void>,
  downloadDirectory: (tabId: string, remoteDir: string, localParentDir: string) =>
    ipcRenderer.invoke("fs:downloadDir", { tabId, remoteDir, localParentDir }) as Promise<{ files: number; targetDir: string }>,
  createDirectory: (tabId: string, parentDir: string, name: string) =>
    ipcRenderer.invoke("fs:mkdir", { tabId, parentDir, name }) as Promise<void>,
  createFile: (tabId: string, parentDir: string, name: string) =>
    ipcRenderer.invoke("fs:createFile", { tabId, parentDir, name }) as Promise<void>,
  renameEntry: (tabId: string, oldPath: string, newName: string) =>
    ipcRenderer.invoke("fs:rename", { tabId, oldPath, newName }) as Promise<string>,
  deleteEntry: (tabId: string, path: string, isDirectory: boolean) =>
    ipcRenderer.invoke("fs:delete", { tabId, path, isDirectory }) as Promise<void>,
  chmodEntry: (tabId: string, path: string, octal: string) =>
    ipcRenderer.invoke("fs:chmod", { tabId, path, octal }) as Promise<void>,
  createArchive: (
    tabId: string,
    paths: string[],
    outputDir: string,
    archiveName: string,
    format: "tar.gz" | "zip"
  ) => ipcRenderer.invoke("fs:archive", { tabId, paths, outputDir, archiveName, format }) as Promise<string>,
  getGitBranch: (tabId: string, dirPath: string) =>
    ipcRenderer.invoke("fs:gitBranch", { tabId, dirPath }) as Promise<string | null>,
  collectHostMonitor: (tabId: string) =>
    ipcRenderer.invoke("monitor:collect", tabId) as Promise<HostMonitorSnapshot>,

  pickFiles: (options?: { title?: string; multi?: boolean; defaultPath?: string }) =>
    ipcRenderer.invoke("dialog:pickFiles", options) as Promise<string[]>,
  saveFile: (options?: { title?: string; defaultName?: string }) =>
    ipcRenderer.invoke("dialog:saveFile", options) as Promise<string | null>,
  pickDirectory: (options?: { title?: string }) =>
    ipcRenderer.invoke("dialog:pickDirectory", options) as Promise<string | null>,
  openExternal: (url: string) => ipcRenderer.invoke("shell:openExternal", url),
  fileExists: (p: string) => ipcRenderer.invoke("fs:exists", p) as Promise<boolean>,

  aiHasApiKey: () => ipcRenderer.invoke("ai:hasApiKey") as Promise<boolean>,
  aiSaveApiKey: (apiKey: string) => ipcRenderer.invoke("ai:saveApiKey", apiKey),
  aiClearApiKey: () => ipcRenderer.invoke("ai:clearApiKey"),
  aiQuery: (payload: {
    prompt: string;
    osHint: string;
    currentDirectory: string;
    config: LLMCommandConfig;
    apiKey?: string | null;
  }) => ipcRenderer.invoke("ai:query", payload) as Promise<AICommandSuggestion[]>,

  cloudStatus: () => ipcRenderer.invoke("cloud:status") as Promise<CloudStatusPayload>,
  cloudSaveConfig: (config: CloudSyncConfig) =>
    ipcRenderer.invoke("cloud:saveConfig", config) as Promise<CloudStatusPayload>,
  cloudOpenBaiduAuth: (appKey: string) => ipcRenderer.invoke("cloud:openBaiduAuth", appKey),
  cloudCompleteBaiduOAuth: (payload: { code: string; appKey: string; secretKey: string }) =>
    ipcRenderer.invoke("cloud:completeBaiduOAuth", payload) as Promise<{ accountName: string; status: CloudStatusPayload }>,
  cloudBindBaiduToken: (token: string) =>
    ipcRenderer.invoke("cloud:bindBaiduToken", token) as Promise<{ accountName: string; status: CloudStatusPayload }>,
  cloudRefreshBaiduToken: () =>
    ipcRenderer.invoke("cloud:refreshBaiduToken") as Promise<{ message: string; status: CloudStatusPayload }>,
  cloudUnbindBaidu: () => ipcRenderer.invoke("cloud:unbindBaidu") as Promise<CloudStatusPayload>,
  cloudSaveWebDAV: (payload: { baseURL: string; username: string; password: string; remoteDirectory: string }) =>
    ipcRenderer.invoke("cloud:saveWebDAV", payload) as Promise<CloudStatusPayload>,
  cloudUnbindWebDAV: () => ipcRenderer.invoke("cloud:unbindWebDAV") as Promise<CloudStatusPayload>,
  cloudSaveMasterPassword: (password: string) =>
    ipcRenderer.invoke("cloud:saveMasterPassword", password) as Promise<{
      newlyGeneratedRecoveryKey: string | null;
      status: CloudStatusPayload;
    }>,
  cloudRegenerateRecoveryKey: () =>
    ipcRenderer.invoke("cloud:regenerateRecoveryKey") as Promise<{
      recoveryKey: string;
      status: CloudStatusPayload;
    }>,
  cloudClearMasterPassword: () => ipcRenderer.invoke("cloud:clearMasterPassword") as Promise<CloudStatusPayload>,
  cloudRevealSecrets: () =>
    ipcRenderer.invoke("cloud:revealSecrets") as Promise<{
      masterPassword: string | null;
      recoveryKey: string | null;
    }>,
  cloudUpload: (masterPassword: string | null) =>
    ipcRenderer.invoke("cloud:upload", masterPassword) as Promise<{ summary: string; status: CloudStatusPayload }>,
  cloudRestore: (masterPassword: string | null) =>
    ipcRenderer.invoke("cloud:restore", masterPassword) as Promise<{
      summary: string;
      library: SessionLibrarySnapshot;
      preferences: TerminalPreferencesSnapshot;
      status: CloudStatusPayload;
    }>,
  cloudExportLocal: (payload: { targetPath: string; masterPassword: string | null }) =>
    ipcRenderer.invoke("cloud:exportLocal", payload) as Promise<{ summary: string; status: CloudStatusPayload }>,
  cloudImportLocal: (payload: { sourcePath: string; masterPassword: string | null }) =>
    ipcRenderer.invoke("cloud:importLocal", payload) as Promise<{
      summary: string;
      library: SessionLibrarySnapshot;
      preferences: TerminalPreferencesSnapshot;
      status: CloudStatusPayload;
    }>,

  onSessionData: (cb: (payload: { tabId: string; data: string }) => void) => {
    const listener = (_: unknown, payload: { tabId: string; data: string }) => cb(payload);
    ipcRenderer.on("session:data", listener);
    return (): void => {
      ipcRenderer.removeListener("session:data", listener);
    };
  },
  onSessionState: (cb: (payload: { tabId: string; state: string; reason?: string; cwd?: string }) => void) => {
    const listener = (_: unknown, payload: { tabId: string; state: string; reason?: string; cwd?: string }) => cb(payload);
    ipcRenderer.on("session:state", listener);
    return (): void => {
      ipcRenderer.removeListener("session:state", listener);
    };
  },
  onHostKeyPrompt: (cb: (payload: { tabId: string; prompt: HostKeyPrompt }) => void) => {
    const listener = (_: unknown, payload: { tabId: string; prompt: HostKeyPrompt }) => cb(payload);
    ipcRenderer.on("session:hostKeyPrompt", listener);
    return (): void => {
      ipcRenderer.removeListener("session:hostKeyPrompt", listener);
    };
  },
  onCloudStatusChanged: (cb: (status: CloudStatusPayload) => void) => {
    const listener = (_: unknown, status: CloudStatusPayload) => cb(status);
    ipcRenderer.on("cloud:statusChanged", listener);
    return (): void => {
      ipcRenderer.removeListener("cloud:statusChanged", listener);
    };
  },
  onTransferProgress: (
    cb: (payload: { tabId: string; action: string; fileName: string; done: number; total: number }) => void
  ) => {
    const listener = (
      _: unknown,
      payload: { tabId: string; action: string; fileName: string; done: number; total: number }
    ) => cb(payload);
    ipcRenderer.on("session:transferProgress", listener);
    return (): void => {
      ipcRenderer.removeListener("session:transferProgress", listener);
    };
  }
};

contextBridge.exposeInMainWorld("sshTools", api);

export type SSHToolsAPI = typeof api;
