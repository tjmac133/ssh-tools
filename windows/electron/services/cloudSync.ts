import crypto from "crypto";
import fs from "fs";
import os from "os";
import path from "path";
import {
  CloudBackupBundle,
  CloudCertificateItem,
  CloudSessionCredential,
  CloudSyncConfig,
  KnownHostRecord,
  SessionLibrarySnapshot,
  TerminalPreferencesSnapshot
} from "../../shared/types";
import {
  decryptBackupBundle,
  encryptBackupBundle,
  generateRecoveryKey
} from "./cloudCrypto";
import { SecretStore } from "./secretStore";
import { AppStorage } from "./storage";

const BACKUP_FILE_NAME = "sshtools-backup.enc";

function expandHome(rawPath: string): string {
  if (rawPath === "~") return os.homedir();
  if (rawPath.startsWith("~/") || rawPath.startsWith("~\\")) {
    return path.join(os.homedir(), rawPath.slice(2));
  }
  return rawPath;
}

export class CloudSyncManager {
  private autoBackupTimer: NodeJS.Timeout | null = null;
  private tokenKeepAliveTimer: NodeJS.Timeout | null = null;
  private lastAutoBackupError: string | null = null;
  private baiduAuthExpiredReason: string | null = null;
  private isApplyingRestore = false;

  constructor(
    private readonly storage: AppStorage,
    private readonly secrets: SecretStore
  ) {}

  startTokenKeepAliveLoop(onStatusChanged: () => void): void {
    if (this.tokenKeepAliveTimer) clearInterval(this.tokenKeepAliveTimer);
    setTimeout(() => {
      this.refreshBaiduTokenIfNeeded(false)
        .then(() => onStatusChanged())
        .catch(() => onStatusChanged());
    }, 2000);
    this.tokenKeepAliveTimer = setInterval(() => {
      this.refreshBaiduTokenIfNeeded(false)
        .then(() => onStatusChanged())
        .catch(() => onStatusChanged());
    }, 12 * 3600 * 1000);
  }

  getStatus(): {
    config: CloudSyncConfig;
    isBaiduBound: boolean;
    hasBaiduRefreshToken: boolean;
    isWebDAVBound: boolean;
    hasSavedMasterPassword: boolean;
    hasRecoveryKey: boolean;
    lastAutoBackupError: string | null;
    baiduAuthExpiredReason: string | null;
  } {
    const config = this.storage.loadCloudSyncConfig();
    return {
      config,
      isBaiduBound: Boolean(this.secrets.loadCloudSecret("baiduAccessToken")),
      hasBaiduRefreshToken: Boolean(this.secrets.loadCloudSecret("baiduRefreshToken")),
      isWebDAVBound: Boolean(config.webDAVBaseURL.trim() && this.secrets.loadCloudSecret("webDAVPassword")),
      hasSavedMasterPassword: Boolean(this.secrets.loadCloudSecret("backupMasterPassword")),
      hasRecoveryKey: Boolean(this.secrets.loadCloudSecret("backupRecoveryKey")),
      lastAutoBackupError: this.lastAutoBackupError,
      baiduAuthExpiredReason: this.baiduAuthExpiredReason
    };
  }

  async refreshBaiduTokenIfNeeded(force = false): Promise<string> {
    const config = this.storage.loadCloudSyncConfig();
    const accessToken = this.secrets.loadCloudSecret("baiduAccessToken");
    if (config.provider !== "baiduNetdisk" || !accessToken) {
      return "尚未绑定百度网盘账号。";
    }

    const expiresAtMs = config.baiduTokenExpiresAt ? Date.parse(config.baiduTokenExpiresAt) : NaN;
    const withinSevenDays = Number.isNaN(expiresAtMs) || Date.now() + 7 * 86_400_000 >= expiresAtMs;
    if (!force && !withinSevenDays) {
      return "Token 仍在有效期内。";
    }

    const refresh = this.secrets.loadCloudSecret("baiduRefreshToken");
    const secretKey = this.secrets.loadCloudSecret("baiduSecretKey");
    if (refresh && secretKey && config.baiduAppKey.trim()) {
      try {
        const url = new URL("https://openapi.baidu.com/oauth/2.0/token");
        url.searchParams.set("grant_type", "refresh_token");
        url.searchParams.set("refresh_token", refresh);
        url.searchParams.set("client_id", config.baiduAppKey.trim());
        url.searchParams.set("client_secret", secretKey);
        const resp = await fetch(url.toString());
        const json: any = await resp.json();
        if (!resp.ok || json.error || !json.access_token) {
          throw new Error(json.error_description || json.error || `HTTP ${resp.status}`);
        }
        this.secrets.saveCloudSecret("baiduAccessToken", json.access_token);
        if (json.refresh_token) this.secrets.saveCloudSecret("baiduRefreshToken", json.refresh_token);
        const ttlSec = typeof json.expires_in === "number" ? json.expires_in : 2_592_000;
        config.baiduTokenExpiresAt = new Date(Date.now() + ttlSec * 1000).toISOString();
        this.storage.saveCloudSyncConfig(config);
        this.baiduAuthExpiredReason = null;
        return "百度网盘 Token 续期成功，已延长有效期。";
      } catch (err: any) {
        this.baiduAuthExpiredReason = `百度网盘自动续期失败，请重新授权：${err?.message || err}`;
        if (force) throw new Error(this.baiduAuthExpiredReason);
        return this.baiduAuthExpiredReason;
      }
    }

    try {
      const accountName = await this.fetchBaiduUserInfo(accessToken);
      config.baiduAccountName = accountName;
      this.storage.saveCloudSyncConfig(config);
      this.baiduAuthExpiredReason = null;
      return `Access Token 验证有效（账号：${accountName}）。`;
    } catch {
      this.baiduAuthExpiredReason = "百度网盘 Access Token 已失效，请重新获取或改用 OAuth 授权";
      if (force) throw new Error(this.baiduAuthExpiredReason);
      return this.baiduAuthExpiredReason;
    }
  }

  saveConfig(config: CloudSyncConfig): CloudSyncConfig {
    this.storage.saveCloudSyncConfig(config);
    return config;
  }

  getBaiduAuthorizationURL(appKey: string): string {
    const url = new URL("https://openapi.baidu.com/oauth/2.0/authorize");
    url.searchParams.set("response_type", "code");
    url.searchParams.set("client_id", appKey.trim());
    url.searchParams.set("redirect_uri", "oob");
    url.searchParams.set("scope", "basic,netdisk");
    return url.toString();
  }

  async completeBaiduOAuth(code: string, appKey: string, secretKey: string): Promise<string> {
    const effectiveSecret = secretKey.trim() || this.secrets.loadCloudSecret("baiduSecretKey") || "";
    if (!appKey.trim() || !effectiveSecret) {
      throw new Error("请填写完整的 AppKey 和 SecretKey。");
    }
    const tokenURL = new URL("https://openapi.baidu.com/oauth/2.0/token");
    tokenURL.searchParams.set("grant_type", "authorization_code");
    tokenURL.searchParams.set("code", code.trim());
    tokenURL.searchParams.set("client_id", appKey.trim());
    tokenURL.searchParams.set("client_secret", effectiveSecret);
    tokenURL.searchParams.set("redirect_uri", "oob");

    const resp = await fetch(tokenURL.toString());
    const json: any = await resp.json();
    if (!resp.ok || json.error || !json.access_token) {
      throw new Error(json.error_description || json.error || `授权失败（HTTP ${resp.status}）`);
    }

    const accountName = await this.fetchBaiduUserInfo(json.access_token);
    this.secrets.saveCloudSecret("baiduSecretKey", effectiveSecret);
    this.secrets.saveCloudSecret("baiduAccessToken", json.access_token);
    if (json.refresh_token) {
      this.secrets.saveCloudSecret("baiduRefreshToken", json.refresh_token);
    }

    const config = this.storage.loadCloudSyncConfig();
    config.baiduAppKey = appKey.trim();
    config.baiduAccountName = accountName;
    const ttlSec = typeof json.expires_in === "number" ? json.expires_in : 2_592_000;
    config.baiduTokenExpiresAt = new Date(Date.now() + ttlSec * 1000).toISOString();
    this.baiduAuthExpiredReason = null;
    this.storage.saveCloudSyncConfig(config);
    return accountName;
  }

  async bindBaiduWithToken(token: string): Promise<string> {
    const trimmed = token.trim();
    if (!trimmed) throw new Error("请输入有效的 Access Token。");
    const accountName = await this.fetchBaiduUserInfo(trimmed);
    this.secrets.saveCloudSecret("baiduAccessToken", trimmed);
    this.secrets.deleteCloudSecret("baiduRefreshToken");
    const config = this.storage.loadCloudSyncConfig();
    config.baiduAccountName = accountName;
    config.baiduTokenExpiresAt = new Date(Date.now() + 2_592_000 * 1000).toISOString();
    this.baiduAuthExpiredReason = null;
    this.storage.saveCloudSyncConfig(config);
    return accountName;
  }

  unbindBaidu(): void {
    this.secrets.deleteCloudSecret("baiduAccessToken");
    this.secrets.deleteCloudSecret("baiduRefreshToken");
    this.secrets.deleteCloudSecret("baiduSecretKey");
    const config = this.storage.loadCloudSyncConfig();
    config.baiduAccountName = null;
    config.baiduTokenExpiresAt = null;
    this.baiduAuthExpiredReason = null;
    this.storage.saveCloudSyncConfig(config);
  }

  async saveAndTestWebDAV(baseURL: string, username: string, password: string, remoteDirectory: string): Promise<void> {
    const trimmedURL = baseURL.trim();
    if (!trimmedURL) throw new Error("请填写 WebDAV 服务器地址。");
    const effectivePassword = password || this.secrets.loadCloudSecret("webDAVPassword") || "";

    const rootURL = this.resolveWebDAVURL(trimmedURL, "");
    const headers = this.makeBasicAuthHeaders(username, effectivePassword);
    let resp = await fetch(rootURL, { method: "PROPFIND", headers: { ...headers, Depth: "0" } });
    if (resp.status === 405) {
      resp = await fetch(rootURL, { method: "OPTIONS", headers });
    }
    if (!resp.ok && resp.status !== 207) {
      throw new Error(`WebDAV 测试失败（HTTP ${resp.status}）`);
    }

    if (effectivePassword) {
      this.secrets.saveCloudSecret("webDAVPassword", effectivePassword);
    }
    const config = this.storage.loadCloudSyncConfig();
    config.webDAVBaseURL = trimmedURL;
    config.webDAVUsername = username;
    config.webDAVRemoteDirectory = remoteDirectory || "/SSHTools";
    this.storage.saveCloudSyncConfig(config);
  }

  unbindWebDAV(): void {
    this.secrets.deleteCloudSecret("webDAVPassword");
    const config = this.storage.loadCloudSyncConfig();
    config.webDAVBaseURL = "";
    config.webDAVUsername = "";
    this.storage.saveCloudSyncConfig(config);
  }

  saveMasterPassword(password: string): { newlyGeneratedRecoveryKey: string | null } {
    if (!password) throw new Error("请先输入加密主密码。");
    this.secrets.saveCloudSecret("backupMasterPassword", password);
    let newlyGeneratedRecoveryKey: string | null = null;
    if (!this.secrets.loadCloudSecret("backupRecoveryKey")) {
      newlyGeneratedRecoveryKey = generateRecoveryKey();
      this.secrets.saveCloudSecret("backupRecoveryKey", newlyGeneratedRecoveryKey);
    }
    return { newlyGeneratedRecoveryKey };
  }

  regenerateRecoveryKey(): string {
    const key = generateRecoveryKey();
    this.secrets.saveCloudSecret("backupRecoveryKey", key);
    return key;
  }

  clearMasterPassword(): void {
    if (this.autoBackupTimer) {
      clearTimeout(this.autoBackupTimer);
      this.autoBackupTimer = null;
    }
    this.secrets.deleteCloudSecret("backupMasterPassword");
  }

  revealSavedSecrets(): { masterPassword: string | null; recoveryKey: string | null } {
    return {
      masterPassword: this.secrets.loadCloudSecret("backupMasterPassword"),
      recoveryKey: this.secrets.loadCloudSecret("backupRecoveryKey")
    };
  }

  scheduleAutoBackup(onDone?: () => void): void {
    const status = this.getStatus();
    const providerReady =
      status.config.provider === "baiduNetdisk"
        ? status.isBaiduBound
        : Boolean(status.config.webDAVBaseURL.trim());
    if (
      this.isApplyingRestore ||
      !status.config.autoBackupEnabled ||
      !providerReady ||
      !status.hasSavedMasterPassword
    ) {
      return;
    }

    if (this.autoBackupTimer) clearTimeout(this.autoBackupTimer);
    this.autoBackupTimer = setTimeout(() => {
      this.autoBackupTimer = null;
      this.uploadBackup(null, true)
        .catch(() => {
          // error recorded in lastAutoBackupError
        })
        .finally(() => onDone?.());
    }, 3000);
  }

  async uploadBackup(masterPassword: string | null, isAutomatic = false): Promise<string> {
    const effectivePassword = masterPassword || this.secrets.loadCloudSecret("backupMasterPassword");
    if (!effectivePassword) {
      throw new Error("请先输入或保存本地加密主密码。");
    }
    if (masterPassword) {
      this.secrets.saveCloudSecret("backupMasterPassword", masterPassword);
    }

    try {
      const config = this.storage.loadCloudSyncConfig();
      const { bundle, skippedCount } = this.buildBackupBundle(config);
      const recoveryKey = this.ensureRecoveryKey();
      const encrypted = encryptBackupBundle(bundle, effectivePassword, recoveryKey);

      if (config.provider === "baiduNetdisk") {
        await this.uploadToBaidu(config, encrypted);
      } else {
        await this.uploadToWebDAV(config, encrypted);
      }

      config.lastBackupAt = new Date().toISOString();
      this.storage.saveCloudSyncConfig(config);
      this.lastAutoBackupError = null;
      return this.formatSummary(isAutomatic ? "已自动加密同步" : "已加密上传备份", bundle, skippedCount);
    } catch (err: any) {
      if (isAutomatic) {
        this.lastAutoBackupError = err?.message || String(err);
      }
      throw err;
    }
  }

  exportLocalBackup(targetPath: string, masterPassword: string | null): string {
    const effectivePassword = masterPassword || this.secrets.loadCloudSecret("backupMasterPassword");
    if (!effectivePassword) throw new Error("请先输入或保存本地加密主密码。");
    if (masterPassword) {
      this.secrets.saveCloudSecret("backupMasterPassword", masterPassword);
    }

    const config = this.storage.loadCloudSyncConfig();
    const { bundle, skippedCount } = this.buildBackupBundle(config);
    const recoveryKey = this.ensureRecoveryKey();
    const encrypted = encryptBackupBundle(bundle, effectivePassword, recoveryKey);
    fs.writeFileSync(targetPath, encrypted);

    config.lastBackupAt = new Date().toISOString();
    this.storage.saveCloudSyncConfig(config);
    this.lastAutoBackupError = null;
    return this.formatSummary("已导出本地加密备份", bundle, skippedCount);
  }

  async restoreFromCloud(masterPassword: string | null): Promise<{
    summary: string;
    library: SessionLibrarySnapshot;
    preferences: TerminalPreferencesSnapshot;
  }> {
    const effectivePassword = masterPassword || this.secrets.loadCloudSecret("backupMasterPassword");
    if (!effectivePassword) throw new Error("请先输入主密码或恢复密钥。");

    const config = this.storage.loadCloudSyncConfig();
    const encrypted =
      config.provider === "baiduNetdisk"
        ? await this.downloadFromBaidu(config)
        : await this.downloadFromWebDAV(config);

    const result = this.applyEncryptedBackup(encrypted, effectivePassword, config);
    if (masterPassword) {
      this.secrets.saveCloudSecret("backupMasterPassword", masterPassword);
    }
    const now = new Date().toISOString();
    config.lastRestoreAt = now;
    config.lastBackupAt = now;
    this.storage.saveCloudSyncConfig(config);
    this.lastAutoBackupError = null;
    return { ...result, summary: `已从网盘恢复：${result.summary}` };
  }

  importLocalBackup(sourcePath: string, masterPassword: string | null): {
    summary: string;
    library: SessionLibrarySnapshot;
    preferences: TerminalPreferencesSnapshot;
  } {
    const effectivePassword = masterPassword || this.secrets.loadCloudSecret("backupMasterPassword");
    if (!effectivePassword) throw new Error("请先输入主密码或恢复密钥。");

    const config = this.storage.loadCloudSyncConfig();
    const encrypted = fs.readFileSync(sourcePath);
    const result = this.applyEncryptedBackup(encrypted, effectivePassword, config);
    if (masterPassword) {
      this.secrets.saveCloudSecret("backupMasterPassword", masterPassword);
    }
    const now = new Date().toISOString();
    config.lastRestoreAt = now;
    config.lastBackupAt = now;
    this.storage.saveCloudSyncConfig(config);
    this.lastAutoBackupError = null;
    return { ...result, summary: `已从本地备份恢复：${result.summary}` };
  }

  private ensureRecoveryKey(): string {
    const existing = this.secrets.loadCloudSecret("backupRecoveryKey");
    if (existing) return existing;
    const key = generateRecoveryKey();
    this.secrets.saveCloudSecret("backupRecoveryKey", key);
    return key;
  }

  private buildBackupBundle(config: CloudSyncConfig): { bundle: CloudBackupBundle; skippedCount: number } {
    const library = this.storage.loadLibrary();
    const knownHosts = config.includeKnownHosts ? this.storage.loadKnownHosts() : [];
    const preferences = this.storage.loadPreferences();

    const certificates: CloudCertificateItem[] = [];
    const sessionCertificateMap: Record<string, string> = {};
    const pathToStoredName = new Map<string, string>();
    const usedNames = new Set<string>();
    let skippedCount = 0;

    const includeFile = (rawPath: string): string | null => {
      const expanded = expandHome(rawPath.trim());
      if (pathToStoredName.has(expanded)) return pathToStoredName.get(expanded)!;
      if (!fs.existsSync(expanded)) {
        skippedCount += 1;
        return null;
      }
      const data = fs.readFileSync(expanded);
      const baseName = path.basename(expanded) || "certificate.key";
      let safeName = baseName;
      let idx = 2;
      while (usedNames.has(safeName)) {
        safeName = `${idx}-${baseName}`;
        idx += 1;
      }
      usedNames.add(safeName);
      certificates.push({
        id: crypto.randomUUID(),
        storedFileName: safeName,
        originalPath: rawPath,
        content: data.toString("base64")
      });
      pathToStoredName.set(expanded, safeName);
      return safeName;
    };

    if (config.includeCertificateFiles) {
      for (const s of library.sessions) {
        if ((s.authMethod === "privateKey" || s.authMethod === "privateKeyAndPassword") && s.privateKeyPath?.trim()) {
          const stored = includeFile(s.privateKeyPath);
          if (stored) sessionCertificateMap[s.id] = stored;
        }
      }
      for (const extra of config.extraCertificatePaths) {
        if (extra.trim()) includeFile(extra);
      }
    }

    let credentials: CloudSessionCredential[] | undefined;
    if (config.includeCredentials) {
      credentials = [];
      for (const s of library.sessions) {
        const pw = this.secrets.loadSessionSecret(s.id, "password");
        const pp = this.secrets.loadSessionSecret(s.id, "passphrase");
        if (pw || pp) {
          credentials.push({ sessionID: s.id, password: pw, passphrase: pp });
        }
      }
    }

    const llmAPIKey =
      config.includeTerminalPreferences && config.includeCredentials
        ? this.secrets.loadCloudSecret("llmAPIKey")
        : null;

    const bundle: CloudBackupBundle = {
      version: 2,
      createdAt: new Date().toISOString(),
      library,
      knownHosts,
      certificates,
      sessionCertificateMap,
      credentials,
      terminalPreferences: config.includeTerminalPreferences ? preferences : null,
      llmAPIKey
    };

    return { bundle, skippedCount };
  }

  private applyEncryptedBackup(
    encrypted: Buffer,
    secret: string,
    config: CloudSyncConfig
  ): {
    summary: string;
    library: SessionLibrarySnapshot;
    preferences: TerminalPreferencesSnapshot;
  } {
    this.isApplyingRestore = true;
    try {
      const bundle = decryptBackupBundle(encrypted, secret);

      // 恢复证书文件到本机 Certificates 目录
      const restoredCertPaths = new Map<string, string>();
      for (const cert of bundle.certificates ?? []) {
        const safeName = path.basename(cert.storedFileName);
        if (!safeName || safeName === "." || safeName === "..") continue;
        const target = path.join(this.storage.certificatesDir, safeName);
        fs.writeFileSync(target, Buffer.from(cert.content, "base64"));
        try {
          fs.chmodSync(target, 0o600);
        } catch {
          // Windows NTFS ignores POSIX mode
        }
        restoredCertPaths.set(cert.storedFileName, target);
      }

      // 合并主机与多级分组
      const currentLib = this.storage.loadLibrary();
      const groupMap = new Map(currentLib.groups.map((g) => [g.id, g]));
      for (const g of bundle.library.groups ?? []) {
        groupMap.set(g.id, g);
      }

      const sessionMap = new Map(currentLib.sessions.map((s) => [s.id, s]));
      for (const incoming of bundle.library.sessions ?? []) {
        const mapped = { ...incoming };
        const certFileName = bundle.sessionCertificateMap?.[incoming.id];
        if (certFileName && restoredCertPaths.has(certFileName)) {
          mapped.privateKeyPath = restoredCertPaths.get(certFileName)!;
        }
        const existing = sessionMap.get(mapped.id);
        if (!existing || new Date(mapped.updatedAt).getTime() >= new Date(existing.updatedAt).getTime()) {
          sessionMap.set(mapped.id, mapped);
        }
      }

      const mergedLibrary: SessionLibrarySnapshot = {
        groups: Array.from(groupMap.values()).sort((a, b) => a.sortOrder - b.sortOrder),
        sessions: Array.from(sessionMap.values())
      };
      this.storage.saveLibrary(mergedLibrary);

      // 合并 known_hosts
      if (config.includeKnownHosts && Array.isArray(bundle.knownHosts)) {
        const currentHosts = this.storage.loadKnownHosts();
        const hostMap = new Map<string, KnownHostRecord>(
          currentHosts.map((h) => [`${h.host.toLowerCase()}:${h.port}`, h])
        );
        for (const h of bundle.knownHosts) {
          const key = `${h.host.toLowerCase()}:${h.port}`;
          const prev = hostMap.get(key);
          if (!prev || new Date(h.trustedAt).getTime() >= new Date(prev.trustedAt).getTime()) {
            hostMap.set(key, h);
          }
        }
        this.storage.saveKnownHosts(Array.from(hostMap.values()));
      }

      // 恢复主机凭据到大模型 API Key
      let credCount = 0;
      for (const cred of bundle.credentials ?? []) {
        let any = false;
        if (cred.password) {
          this.secrets.saveSessionSecret(cred.sessionID, "password", cred.password);
          any = true;
        }
        if (cred.passphrase) {
          this.secrets.saveSessionSecret(cred.sessionID, "passphrase", cred.passphrase);
          any = true;
        }
        if (any) credCount += 1;
      }

      let finalPrefs = this.storage.loadPreferences();
      if (config.includeTerminalPreferences && bundle.terminalPreferences) {
        const existingIds = new Set(finalPrefs.customSnippets.map((s) => s.id));
        const mergedSnippets = [
          ...finalPrefs.customSnippets,
          ...(bundle.terminalPreferences.customSnippets ?? []).filter((s) => !existingIds.has(s.id))
        ];
        finalPrefs = {
          ...finalPrefs,
          ...bundle.terminalPreferences,
          customSnippets: mergedSnippets
        };
        this.storage.savePreferences(finalPrefs);
      }

      if (bundle.llmAPIKey) {
        this.secrets.saveCloudSecret("llmAPIKey", bundle.llmAPIKey);
      }

      const parts = [
        `${bundle.library.groups.length} 个分组`,
        `${bundle.library.sessions.length} 台主机`,
        `${(bundle.certificates ?? []).length} 个证书/私钥文件`
      ];
      if (credCount > 0) parts.push(`${credCount} 组主机凭据`);
      return { summary: parts.join("，"), library: mergedLibrary, preferences: finalPrefs };
    } finally {
      this.isApplyingRestore = false;
    }
  }

  private formatSummary(prefix: string, bundle: CloudBackupBundle, skippedCount: number): string {
    const parts = [
      `${bundle.library.groups.length} 个分组`,
      `${bundle.library.sessions.length} 台主机`,
      `${bundle.certificates.length} 个证书/私钥文件`
    ];
    if (bundle.credentials && bundle.credentials.length > 0) {
      parts.push(`${bundle.credentials.length} 组主机凭据`);
    }
    let text = `${prefix}（${parts.join("，")}）。`;
    if (skippedCount > 0) text += ` 已跳过 ${skippedCount} 个不存在的本地文件。`;
    return text;
  }

  private async fetchBaiduUserInfo(accessToken: string): Promise<string> {
    const url = `https://pan.baidu.com/rest/2.0/xpan/nas?method=uinfo&access_token=${encodeURIComponent(accessToken)}`;
    const resp = await fetch(url);
    const json: any = await resp.json();
    if (!resp.ok || (json.errno && json.errno !== 0)) {
      throw new Error(json.errmsg || `百度网盘授权校验失败（errno ${json.errno}）`);
    }
    return json.netdisk_name || json.baidu_name || "百度网盘用户";
  }

  private async withBaiduToken<T>(config: CloudSyncConfig, op: (token: string) => Promise<T>): Promise<T> {
    const token = this.secrets.loadCloudSecret("baiduAccessToken");
    if (!token) throw new Error("尚未绑定百度网盘账号。");
    try {
      return await op(token);
    } catch (err) {
      const refresh = this.secrets.loadCloudSecret("baiduRefreshToken");
      const secretKey = this.secrets.loadCloudSecret("baiduSecretKey");
      if (!refresh || !secretKey || !config.baiduAppKey.trim()) throw err;

      const url = new URL("https://openapi.baidu.com/oauth/2.0/token");
      url.searchParams.set("grant_type", "refresh_token");
      url.searchParams.set("refresh_token", refresh);
      url.searchParams.set("client_id", config.baiduAppKey.trim());
      url.searchParams.set("client_secret", secretKey);
      const resp = await fetch(url.toString());
      const json: any = await resp.json();
      if (!resp.ok || !json.access_token) {
        this.baiduAuthExpiredReason = `百度网盘自动续期失败，请重新授权：${json.error_description || json.error || `HTTP ${resp.status}`}`;
        throw err;
      }
      this.secrets.saveCloudSecret("baiduAccessToken", json.access_token);
      if (json.refresh_token) this.secrets.saveCloudSecret("baiduRefreshToken", json.refresh_token);
      const ttlSec = typeof json.expires_in === "number" ? json.expires_in : 2_592_000;
      const latestCfg = this.storage.loadCloudSyncConfig();
      latestCfg.baiduTokenExpiresAt = new Date(Date.now() + ttlSec * 1000).toISOString();
      this.storage.saveCloudSyncConfig(latestCfg);
      this.baiduAuthExpiredReason = null;
      return await op(json.access_token);
    }
  }

  private async uploadToBaidu(config: CloudSyncConfig, data: Buffer): Promise<void> {
    const dir = (config.baiduRemoteDirectory || "/apps/SSHTools").replace(/\/+$/, "");
    const remotePath = `${dir.startsWith("/") ? dir : `/${dir}`}/${BACKUP_FILE_NAME}`;
    const md5 = crypto.createHash("md5").update(data).digest("hex");
    const blockList = JSON.stringify([md5]);

    await this.withBaiduToken(config, async (token) => {
      // 1. precreate
      const preBody = new URLSearchParams({
        path: remotePath,
        size: String(data.length),
        isdir: "0",
        autoinit: "1",
        rtype: "3",
        block_list: blockList
      });
      const preResp = await fetch(
        `https://pan.baidu.com/rest/2.0/xpan/file?method=precreate&access_token=${encodeURIComponent(token)}`,
        { method: "POST", body: preBody }
      );
      const preJson: any = await preResp.json();
      if (preJson.errno !== 0 || !preJson.uploadid) {
        throw new Error(preJson.errmsg || `百度网盘预上传失败（errno ${preJson.errno}）`);
      }

      // 2. superfile2
      const form = new FormData();
      form.append("file", new Blob([new Uint8Array(data)]), BACKUP_FILE_NAME);
      const upURL = new URL("https://d.pcs.baidu.com/rest/2.0/pcs/superfile2");
      upURL.searchParams.set("method", "upload");
      upURL.searchParams.set("access_token", token);
      upURL.searchParams.set("type", "tmpfile");
      upURL.searchParams.set("path", remotePath);
      upURL.searchParams.set("uploadid", preJson.uploadid);
      upURL.searchParams.set("partseq", "0");
      const upResp = await fetch(upURL.toString(), { method: "POST", body: form });
      const upJson: any = await upResp.json();
      if (upJson.error_code) {
        throw new Error(upJson.error_msg || `分片上传失败（${upJson.error_code}）`);
      }

      // 3. create
      const createBody = new URLSearchParams({
        path: remotePath,
        size: String(data.length),
        isdir: "0",
        rtype: "3",
        uploadid: preJson.uploadid,
        block_list: JSON.stringify([upJson.md5 || md5])
      });
      const createResp = await fetch(
        `https://pan.baidu.com/rest/2.0/xpan/file?method=create&access_token=${encodeURIComponent(token)}`,
        { method: "POST", body: createBody }
      );
      const createJson: any = await createResp.json();
      if (createJson.errno !== 0) {
        throw new Error(createJson.errmsg || `创建文件失败（errno ${createJson.errno}）`);
      }
    });
  }

  private async downloadFromBaidu(config: CloudSyncConfig): Promise<Buffer> {
    const dir = (config.baiduRemoteDirectory || "/apps/SSHTools").replace(/\/+$/, "");
    const normalizedDir = dir.startsWith("/") ? dir : `/${dir}`;

    return await this.withBaiduToken(config, async (token) => {
      const listURL = new URL("https://pan.baidu.com/rest/2.0/xpan/file");
      listURL.searchParams.set("method", "list");
      listURL.searchParams.set("dir", normalizedDir);
      listURL.searchParams.set("access_token", token);
      const listResp = await fetch(listURL.toString());
      const listJson: any = await listResp.json();
      if (listJson.errno === -9) throw new Error("网盘上未找到备份文件（sshtools-backup.enc）。");
      if (listJson.errno !== 0) throw new Error(listJson.errmsg || `列目录失败（errno ${listJson.errno}）`);

      const entry = (listJson.list || []).find((f: any) => f.server_filename === BACKUP_FILE_NAME);
      if (!entry?.fs_id) throw new Error("网盘上未找到备份文件（sshtools-backup.enc）。");

      const metaURL = new URL("https://pan.baidu.com/rest/2.0/xpan/multimedia");
      metaURL.searchParams.set("method", "filemetas");
      metaURL.searchParams.set("fsids", `[${entry.fs_id}]`);
      metaURL.searchParams.set("dlink", "1");
      metaURL.searchParams.set("access_token", token);
      const metaResp = await fetch(metaURL.toString());
      const metaJson: any = await metaResp.json();
      const dlink = metaJson?.list?.[0]?.dlink;
      if (!dlink) throw new Error("未获取到百度网盘下载链接。");

      const dlURL = new URL(dlink);
      dlURL.searchParams.set("access_token", token);
      const dlResp = await fetch(dlURL.toString(), { headers: { "User-Agent": "pan.baidu.com" } });
      if (!dlResp.ok) throw new Error(`下载备份失败（HTTP ${dlResp.status}）`);
      return Buffer.from(await dlResp.arrayBuffer());
    });
  }

  private async uploadToWebDAV(config: CloudSyncConfig, data: Buffer): Promise<void> {
    const baseURL = config.webDAVBaseURL.trim();
    if (!baseURL) throw new Error("尚未填写 WebDAV 服务器地址。");
    const password = this.secrets.loadCloudSecret("webDAVPassword") || "";
    const headers = this.makeBasicAuthHeaders(config.webDAVUsername, password);
    const trimmedDir = config.webDAVRemoteDirectory.replace(/^\/+|\/+$/g, "");

    if (trimmedDir) {
      let cur = "";
      for (const seg of trimmedDir.split("/")) {
        cur = cur ? `${cur}/${seg}` : seg;
        const dirURL = this.resolveWebDAVURL(baseURL, cur);
        await fetch(dirURL, { method: "MKCOL", headers });
      }
    }

    const rel = trimmedDir ? `${trimmedDir}/${BACKUP_FILE_NAME}` : BACKUP_FILE_NAME;
    const fileURL = this.resolveWebDAVURL(baseURL, rel);
    const resp = await fetch(fileURL, {
      method: "PUT",
      headers: { ...headers, "Content-Type": "application/octet-stream" },
      body: new Uint8Array(data)
    });
    if (!resp.ok) throw new Error(`WebDAV 上传失败（HTTP ${resp.status}）`);
  }

  private async downloadFromWebDAV(config: CloudSyncConfig): Promise<Buffer> {
    const baseURL = config.webDAVBaseURL.trim();
    if (!baseURL) throw new Error("尚未填写 WebDAV 服务器地址。");
    const password = this.secrets.loadCloudSecret("webDAVPassword") || "";
    const headers = this.makeBasicAuthHeaders(config.webDAVUsername, password);
    const trimmedDir = config.webDAVRemoteDirectory.replace(/^\/+|\/+$/g, "");
    const rel = trimmedDir ? `${trimmedDir}/${BACKUP_FILE_NAME}` : BACKUP_FILE_NAME;
    const fileURL = this.resolveWebDAVURL(baseURL, rel);
    const resp = await fetch(fileURL, { method: "GET", headers });
    if (resp.status === 404) throw new Error("网盘上未找到备份文件（sshtools-backup.enc）。");
    if (!resp.ok) throw new Error(`WebDAV 下载失败（HTTP ${resp.status}）`);
    return Buffer.from(await resp.arrayBuffer());
  }

  private resolveWebDAVURL(baseURL: string, rel: string): string {
    const base = baseURL.endsWith("/") ? baseURL : `${baseURL}/`;
    return rel ? new URL(rel, base).toString() : baseURL;
  }

  private makeBasicAuthHeaders(username: string, password: string): Record<string, string> {
    if (!username && !password) return {};
    const token = Buffer.from(`${username}:${password}`, "utf8").toString("base64");
    return { Authorization: `Basic ${token}` };
  }
}
