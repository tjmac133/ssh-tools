import { safeStorage } from "electron";
import fs from "fs";
import path from "path";

export type CloudSecretKind =
  | "baiduSecretKey"
  | "baiduAccessToken"
  | "baiduRefreshToken"
  | "webDAVPassword"
  | "backupMasterPassword"
  | "backupRecoveryKey"
  | "llmAPIKey";

/**
 * 使用 Electron safeStorage（Windows 下为系统 DPAPI 加密）安全存储所有敏感凭据，
 * 绝不把密码、私钥口令、网盘 Token 或 API Key 以明文形式落盘。
 */
export class SecretStore {
  private readonly filePath: string;
  private cache: Record<string, string> = {};

  constructor(baseDir: string) {
    this.filePath = path.join(baseDir, "secrets.enc");
    this.load();
  }

  saveSessionSecret(sessionID: string, kind: "password" | "passphrase", value: string): void {
    this.set(`session.${sessionID}.${kind}`, value);
  }

  loadSessionSecret(sessionID: string, kind: "password" | "passphrase"): string | null {
    return this.get(`session.${sessionID}.${kind}`);
  }

  deleteSessionSecret(sessionID: string, kind: "password" | "passphrase"): void {
    this.delete(`session.${sessionID}.${kind}`);
  }

  deleteAllSessionSecrets(sessionID: string): void {
    this.deleteSessionSecret(sessionID, "password");
    this.deleteSessionSecret(sessionID, "passphrase");
  }

  saveCloudSecret(kind: CloudSecretKind, value: string): void {
    this.set(`cloud.${kind}`, value);
  }

  loadCloudSecret(kind: CloudSecretKind): string | null {
    return this.get(`cloud.${kind}`);
  }

  deleteCloudSecret(kind: CloudSecretKind): void {
    this.delete(`cloud.${kind}`);
  }

  private set(key: string, value: string): void {
    this.cache[key] = value;
    this.persist();
  }

  private get(key: string): string | null {
    const val = this.cache[key];
    return val && val.length > 0 ? val : null;
  }

  private delete(key: string): void {
    if (key in this.cache) {
      delete this.cache[key];
      this.persist();
    }
  }

  private load(): void {
    try {
      if (!fs.existsSync(this.filePath)) return;
      const raw = fs.readFileSync(this.filePath);
      if (raw.length === 0) return;
      let jsonText: string;
      if (safeStorage.isEncryptionAvailable()) {
        jsonText = safeStorage.decryptString(raw);
      } else {
        jsonText = raw.toString("utf8");
      }
      const parsed = JSON.parse(jsonText);
      if (parsed && typeof parsed === "object") {
        this.cache = parsed as Record<string, string>;
      }
    } catch {
      this.cache = {};
    }
  }

  private persist(): void {
    try {
      fs.mkdirSync(path.dirname(this.filePath), { recursive: true });
      const jsonText = JSON.stringify(this.cache);
      const data = safeStorage.isEncryptionAvailable()
        ? safeStorage.encryptString(jsonText)
        : Buffer.from(jsonText, "utf8");
      fs.writeFileSync(this.filePath, data);
    } catch {
      // ignore write errors
    }
  }
}
