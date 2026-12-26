import fs from "fs";
import path from "path";
import {
  CloudSyncConfig,
  DEFAULT_CLOUD_SYNC_CONFIG,
  DEFAULT_PREFERENCES,
  KnownHostRecord,
  SessionLibrarySnapshot,
  TerminalPreferencesSnapshot
} from "../../shared/types";

export class AppStorage {
  readonly baseDir: string;
  readonly certificatesDir: string;

  constructor(userDataDir: string) {
    this.baseDir = path.join(userDataDir, "SSHTools");
    this.certificatesDir = path.join(this.baseDir, "Certificates");
    fs.mkdirSync(this.baseDir, { recursive: true });
    fs.mkdirSync(this.certificatesDir, { recursive: true });
  }

  loadLibrary(): SessionLibrarySnapshot {
    const data = this.readJSON<SessionLibrarySnapshot>("sessions.json");
    return {
      groups: data?.groups ?? [],
      sessions: data?.sessions ?? []
    };
  }

  saveLibrary(snapshot: SessionLibrarySnapshot): void {
    this.writeJSON("sessions.json", snapshot);
  }

  loadKnownHosts(): KnownHostRecord[] {
    return this.readJSON<KnownHostRecord[]>("known_hosts.json") ?? [];
  }

  saveKnownHosts(records: KnownHostRecord[]): void {
    this.writeJSON("known_hosts.json", records);
  }

  loadPreferences(): TerminalPreferencesSnapshot {
    const data = this.readJSON<Partial<TerminalPreferencesSnapshot>>("terminal_preferences.json");
    return {
      ...DEFAULT_PREFERENCES,
      ...data,
      llmConfig: {
        ...DEFAULT_PREFERENCES.llmConfig!,
        ...(data?.llmConfig ?? {})
      }
    };
  }

  savePreferences(prefs: TerminalPreferencesSnapshot): void {
    this.writeJSON("terminal_preferences.json", prefs);
  }

  loadCloudSyncConfig(): CloudSyncConfig {
    const data = this.readJSON<Partial<CloudSyncConfig>>("cloud_sync.json");
    return {
      ...DEFAULT_CLOUD_SYNC_CONFIG,
      ...data
    };
  }

  saveCloudSyncConfig(config: CloudSyncConfig): void {
    this.writeJSON("cloud_sync.json", config);
  }

  private readJSON<T>(fileName: string): T | null {
    try {
      const fullPath = path.join(this.baseDir, fileName);
      if (!fs.existsSync(fullPath)) return null;
      return JSON.parse(fs.readFileSync(fullPath, "utf8")) as T;
    } catch {
      return null;
    }
  }

  private writeJSON(fileName: string, value: unknown): void {
    const fullPath = path.join(this.baseDir, fileName);
    const tmpPath = `${fullPath}.tmp`;
    fs.writeFileSync(tmpPath, JSON.stringify(value, null, 2), "utf8");
    fs.renameSync(tmpPath, fullPath);
  }
}
