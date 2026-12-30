import React, { useState } from "react";
import type { CloudStatusPayload } from "../../electron/preload";
import {
  CloudSyncConfig,
  SessionLibrarySnapshot,
  TerminalPreferencesSnapshot
} from "../../shared/types";

interface CloudSyncModalProps {
  cloudStatus: CloudStatusPayload;
  library: SessionLibrarySnapshot;
  reminderReason: string | null;
  onStatusChange: (status: CloudStatusPayload) => void;
  onRestored: (library: SessionLibrarySnapshot, preferences: TerminalPreferencesSnapshot) => void;
  onClose: () => void;
}

export const CloudSyncModal: React.FC<CloudSyncModalProps> = ({
  cloudStatus,
  library,
  reminderReason,
  onStatusChange,
  onRestored,
  onClose
}) => {
  const [config, setConfig] = useState<CloudSyncConfig>(cloudStatus.config);
  const [baiduSecret, setBaiduSecret] = useState("");
  const [baiduCode, setBaiduCode] = useState("");
  const [baiduToken, setBaiduToken] = useState("");
  const [webDAVPassword, setWebDAVPassword] = useState("");
  const [masterPassword, setMasterPassword] = useState("");
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<string | null>(null);
  const [isErr, setIsErr] = useState(false);
  const [revealed, setRevealed] = useState<{ masterPassword: string | null; recoveryKey: string | null } | null>(null);

  const isProviderReady =
    config.provider === "baiduNetdisk" ? cloudStatus.isBaiduBound : Boolean(config.webDAVBaseURL.trim());
  const hasEffectivePassword = Boolean(masterPassword || cloudStatus.hasSavedMasterPassword);

  const persistConfig = async (next: CloudSyncConfig) => {
    setConfig(next);
    const updated = await window.sshTools.cloudSaveConfig(next);
    onStatusChange(updated);
  };

  const runAction = async (fn: () => Promise<void>) => {
    setBusy(true);
    setIsErr(false);
    try {
      await fn();
    } catch (e: any) {
      setIsErr(true);
      setMsg(e?.message || String(e));
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="modal-backdrop">
      <div className="modal-card" style={{ width: 620 }}>
        <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between" }}>
          <h2 style={{ fontSize: 18 }}>网盘备份与同步（与 macOS 版互通）</h2>
          {busy && <span style={{ fontSize: 12, color: "var(--text-secondary)" }}>处理中…</span>}
        </div>

        {reminderReason && (
          <div style={{ padding: "8px 10px", background: "rgba(239,68,68,0.14)", borderRadius: 8, fontSize: 12, color: "#fca5a5" }}>
            ⚠ {reminderReason}
          </div>
        )}

        {/* 1. 绑定网盘 */}
        <div className="form-card">
          <div style={{ fontWeight: 600 }}>1. 绑定网盘账号</div>
          <div style={{ display: "flex", gap: 6 }}>
            <button
              className={config.provider === "baiduNetdisk" ? "active" : ""}
              onClick={() => persistConfig({ ...config, provider: "baiduNetdisk" })}
            >
              百度网盘
            </button>
            <button
              className={config.provider === "webDAV" ? "active" : ""}
              onClick={() => persistConfig({ ...config, provider: "webDAV" })}
            >
              WebDAV
            </button>
          </div>

          {config.provider === "baiduNetdisk" ? (
            <>
              <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", fontSize: 12, gap: 8 }}>
                <span>
                  <span
                    className={`dot ${cloudStatus.baiduAuthExpiredReason ? "red" : cloudStatus.isBaiduBound ? "green" : "gray"}`}
                    style={{ marginRight: 6 }}
                  />
                  {cloudStatus.isBaiduBound ? `已绑定：${config.baiduAccountName || "百度网盘账号"}` : "未绑定百度网盘账号"}
                </span>
                {cloudStatus.isBaiduBound && (
                  <div style={{ display: "flex", gap: 6 }}>
                    <button
                      disabled={busy}
                      onClick={() =>
                        runAction(async () => {
                          const res = await window.sshTools.cloudRefreshBaiduToken();
                          onStatusChange(res.status);
                          setConfig(res.status.config);
                          setMsg(res.message);
                        })
                      }
                    >
                      {cloudStatus.hasBaiduRefreshToken ? "立即续期" : "验证 Token"}
                    </button>
                    <button
                      className="danger"
                      disabled={busy}
                      onClick={() =>
                        runAction(async () => {
                          const s = await window.sshTools.cloudUnbindBaidu();
                          onStatusChange(s);
                          setConfig(s.config);
                          setMsg("已解除百度网盘绑定。");
                        })
                      }
                    >
                      解除绑定
                    </button>
                  </div>
                )}
              </div>
              {cloudStatus.isBaiduBound && (
                <div style={{ fontSize: 11, color: cloudStatus.baiduAuthExpiredReason ? "#f87171" : "var(--text-secondary)" }}>
                  {cloudStatus.baiduAuthExpiredReason
                    ? cloudStatus.baiduAuthExpiredReason
                    : !cloudStatus.hasBaiduRefreshToken
                    ? "当前为手动 Access Token（无自动续期，建议改用 OAuth 授权以支持长期自动续期）"
                    : config.baiduTokenExpiresAt
                    ? `Token 有效期至 ${config.baiduTokenExpiresAt.slice(0, 10)}（临近 7 天及每次启动将自动静默续期）`
                    : "已启用 OAuth 自动续期（启动及每 12 小时自动检查）"}
                </div>
              )}

              <div className="form-row">
                <span className="form-label">授权方式</span>
                <select
                  className="form-control"
                  value={config.baiduAuthMode}
                  onChange={(e) => persistConfig({ ...config, baiduAuthMode: e.target.value as any })}
                >
                  <option value="oauth">OAuth 授权</option>
                  <option value="accessToken">手动 Access Token</option>
                </select>
              </div>

              {config.baiduAuthMode === "oauth" ? (
                <>
                  <div className="form-row">
                    <span className="form-label">AppKey</span>
                    <input className="form-control" value={config.baiduAppKey} onChange={(e) => setConfig({ ...config, baiduAppKey: e.target.value })} />
                  </div>
                  <div className="form-row">
                    <span className="form-label">SecretKey</span>
                    <input className="form-control" type="password" value={baiduSecret} onChange={(e) => setBaiduSecret(e.target.value)} />
                  </div>
                  <div className="form-row">
                    <span className="form-label">授权码</span>
                    <input className="form-control" value={baiduCode} onChange={(e) => setBaiduCode(e.target.value)} placeholder="浏览器授权后粘贴" />
                  </div>
                  <div className="form-row">
                    <span className="form-label">网盘目录</span>
                    <input className="form-control" value={config.baiduRemoteDirectory} onChange={(e) => setConfig({ ...config, baiduRemoteDirectory: e.target.value })} />
                  </div>
                  <div style={{ display: "flex", gap: 8, marginLeft: 94 }}>
                    <button onClick={() => window.sshTools.cloudOpenBaiduAuth(config.baiduAppKey)} disabled={!config.baiduAppKey.trim()}>
                      打开浏览器授权
                    </button>
                    <button
                      className="primary"
                      disabled={busy || !baiduCode.trim()}
                      onClick={() =>
                        runAction(async () => {
                          await persistConfig(config);
                          const res = await window.sshTools.cloudCompleteBaiduOAuth({
                            code: baiduCode,
                            appKey: config.baiduAppKey,
                            secretKey: baiduSecret
                          });
                          onStatusChange(res.status);
                          setConfig(res.status.config);
                          setBaiduCode("");
                          setMsg(`已绑定百度网盘账号：${res.accountName}`);
                        })
                      }
                    >
                      完成绑定
                    </button>
                  </div>
                </>
              ) : (
                <>
                  <div className="form-row">
                    <span className="form-label">Access Token</span>
                    <input className="form-control" type="password" value={baiduToken} onChange={(e) => setBaiduToken(e.target.value)} />
                  </div>
                  <div className="form-row">
                    <span className="form-label">网盘目录</span>
                    <input className="form-control" value={config.baiduRemoteDirectory} onChange={(e) => setConfig({ ...config, baiduRemoteDirectory: e.target.value })} />
                  </div>
                  <div style={{ marginLeft: 94 }}>
                    <button
                      className="primary"
                      disabled={busy || !baiduToken.trim()}
                      onClick={() =>
                        runAction(async () => {
                          await persistConfig(config);
                          const res = await window.sshTools.cloudBindBaiduToken(baiduToken);
                          onStatusChange(res.status);
                          setConfig(res.status.config);
                          setBaiduToken("");
                          setMsg(`已验证并绑定百度网盘账号：${res.accountName}`);
                        })
                      }
                    >
                      验证并绑定
                    </button>
                  </div>
                </>
              )}
            </>
          ) : (
            <>
              <div className="form-row">
                <span className="form-label">服务器地址</span>
                <input className="form-control" value={config.webDAVBaseURL} onChange={(e) => setConfig({ ...config, webDAVBaseURL: e.target.value })} placeholder="https://dav.example.com/dav" />
              </div>
              <div className="form-row">
                <span className="form-label">账号</span>
                <input className="form-control" value={config.webDAVUsername} onChange={(e) => setConfig({ ...config, webDAVUsername: e.target.value })} />
              </div>
              <div className="form-row">
                <span className="form-label">应用密码</span>
                <input className="form-control" type="password" value={webDAVPassword} onChange={(e) => setWebDAVPassword(e.target.value)} placeholder="留空沿用已保存密码" />
              </div>
              <div className="form-row">
                <span className="form-label">远端目录</span>
                <input className="form-control" value={config.webDAVRemoteDirectory} onChange={(e) => setConfig({ ...config, webDAVRemoteDirectory: e.target.value })} />
              </div>
              <div style={{ display: "flex", gap: 8, marginLeft: 94 }}>
                <button
                  className="primary"
                  disabled={busy || !config.webDAVBaseURL.trim()}
                  onClick={() =>
                    runAction(async () => {
                      const s = await window.sshTools.cloudSaveWebDAV({
                        baseURL: config.webDAVBaseURL,
                        username: config.webDAVUsername,
                        password: webDAVPassword,
                        remoteDirectory: config.webDAVRemoteDirectory
                      });
                      onStatusChange(s);
                      setConfig(s.config);
                      setWebDAVPassword("");
                      setMsg("WebDAV 连接测试通过，账号配置已保存。");
                    })
                  }
                >
                  测试并保存账号
                </button>
                {cloudStatus.isWebDAVBound && (
                  <button
                    className="danger"
                    onClick={() =>
                      runAction(async () => {
                        const s = await window.sshTools.cloudUnbindWebDAV();
                        onStatusChange(s);
                        setConfig(s.config);
                        setMsg("已清除 WebDAV 配置。");
                      })
                    }
                  >
                    清除账号
                  </button>
                )}
              </div>
            </>
          )}
        </div>

        {/* 2. 同步内容 */}
        <div className="form-card">
          <div style={{ fontWeight: 600 }}>2. 同步内容（当前共 {library.sessions.length} 台主机、{library.groups.length} 个分组）</div>
          <label style={{ display: "flex", gap: 8, alignItems: "center" }}>
            <input type="checkbox" checked={config.includeKnownHosts} onChange={(e) => persistConfig({ ...config, includeKnownHosts: e.target.checked })} />
            包含已信任的主机指纹（known_hosts）
          </label>
          <label style={{ display: "flex", gap: 8, alignItems: "center" }}>
            <input type="checkbox" checked={config.includeCertificateFiles} onChange={(e) => persistConfig({ ...config, includeCertificateFiles: e.target.checked })} />
            包含主机关联的私钥 / 证书文件
          </label>
          <label style={{ display: "flex", gap: 8, alignItems: "center" }}>
            <input type="checkbox" checked={config.includeCredentials} onChange={(e) => persistConfig({ ...config, includeCredentials: e.target.checked })} />
            包含已保存的主机密码、私钥口令与大模型 API Key（加密同步）
          </label>
          <label style={{ display: "flex", gap: 8, alignItems: "center" }}>
            <input type="checkbox" checked={config.includeTerminalPreferences} onChange={(e) => persistConfig({ ...config, includeTerminalPreferences: e.target.checked })} />
            包含控制台主题、分栏布局、自定义命令与大模型配置
          </label>
        </div>

        {/* 3. 主密码、恢复密钥与操作 */}
        <div className="form-card">
          <div style={{ fontWeight: 600 }}>3. 本地加密主密码、恢复密钥与自动备份</div>
          <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", fontSize: 12 }}>
            <span>
              <span className={`dot ${cloudStatus.hasSavedMasterPassword ? "green" : "orange"}`} style={{ marginRight: 6 }} />
              {cloudStatus.hasSavedMasterPassword ? "已在本机安全保存主密码与恢复密钥" : "尚未保存本地加密主密码"}
            </span>
            {cloudStatus.hasSavedMasterPassword && (
              <div style={{ display: "flex", gap: 6 }}>
                <button
                  onClick={async () => {
                    const s = await window.sshTools.cloudRevealSecrets();
                    setRevealed(s);
                  }}
                >
                  查看主密码 / 恢复密钥
                </button>
                <button
                  onClick={() =>
                    runAction(async () => {
                      const res = await window.sshTools.cloudRegenerateRecoveryKey();
                      onStatusChange(res.status);
                      setRevealed({ masterPassword: null, recoveryKey: res.recoveryKey });
                      setMsg("已生成新恢复密钥，请妥善复制保存。");
                    })
                  }
                >
                  重新生成恢复密钥
                </button>
                <button
                  className="danger"
                  onClick={() =>
                    runAction(async () => {
                      const s = await window.sshTools.cloudClearMasterPassword();
                      onStatusChange(s);
                      setMsg("已清除主密码。");
                    })
                  }
                >
                  清除
                </button>
              </div>
            )}
          </div>

          <div style={{ display: "flex", gap: 8 }}>
            <input
              style={{ flex: 1 }}
              type="password"
              value={masterPassword}
              onChange={(e) => setMasterPassword(e.target.value)}
              placeholder={cloudStatus.hasSavedMasterPassword ? "留空沿用已保存主密码，或输入新主密码 / 恢复密钥" : "设置主密码（或粘贴恢复密钥用于新机解密）"}
            />
            <button
              disabled={busy || !masterPassword}
              onClick={() =>
                runAction(async () => {
                  const entered = masterPassword;
                  const res = await window.sshTools.cloudSaveMasterPassword(entered);
                  onStatusChange(res.status);
                  setMasterPassword("");
                  if (res.newlyGeneratedRecoveryKey) {
                    setRevealed({ masterPassword: entered, recoveryKey: res.newlyGeneratedRecoveryKey });
                  }
                  setMsg("主密码已加密保存到本机。");
                })
              }
            >
              保存主密码
            </button>
          </div>

          <label style={{ display: "flex", gap: 8, alignItems: "center" }}>
            <input type="checkbox" checked={config.autoBackupEnabled} onChange={(e) => persistConfig({ ...config, autoBackupEnabled: e.target.checked })} />
            主机配置或偏好变更时自动加密备份到云端（3 秒防抖）
          </label>

          <div style={{ display: "flex", flexWrap: "wrap", gap: 8, marginTop: 4 }}>
            <button
              className="primary"
              disabled={busy || !hasEffectivePassword || !isProviderReady}
              onClick={() =>
                runAction(async () => {
                  await persistConfig(config);
                  const res = await window.sshTools.cloudUpload(masterPassword || null);
                  onStatusChange(res.status);
                  setConfig(res.status.config);
                  setMasterPassword("");
                  setMsg(res.summary);
                })
              }
            >
              立即加密上传
            </button>
            <button
              disabled={busy || !hasEffectivePassword || !isProviderReady}
              onClick={() =>
                runAction(async () => {
                  await persistConfig(config);
                  const res = await window.sshTools.cloudRestore(masterPassword || null);
                  onStatusChange(res.status);
                  setConfig(res.status.config);
                  onRestored(res.library, res.preferences);
                  setMasterPassword("");
                  setMsg(res.summary);
                })
              }
            >
              从网盘下载恢复
            </button>
            <div style={{ flex: 1 }} />
            <button
              disabled={busy || !hasEffectivePassword}
              onClick={() =>
                runAction(async () => {
                  const target = await window.sshTools.saveFile({ title: "导出本地加密备份", defaultName: "sshtools-backup.enc" });
                  if (!target) return;
                  const res = await window.sshTools.cloudExportLocal({ targetPath: target, masterPassword: masterPassword || null });
                  onStatusChange(res.status);
                  setConfig(res.status.config);
                  setMsg(res.summary);
                })
              }
            >
              导出本地加密文件…
            </button>
            <button
              disabled={busy || !hasEffectivePassword}
              onClick={() =>
                runAction(async () => {
                  const files = await window.sshTools.pickFiles({ title: "选择加密备份文件（sshtools-backup.enc）", multi: false });
                  if (!files[0]) return;
                  const res = await window.sshTools.cloudImportLocal({ sourcePath: files[0], masterPassword: masterPassword || null });
                  onStatusChange(res.status);
                  setConfig(res.status.config);
                  onRestored(res.library, res.preferences);
                  setMsg(res.summary);
                })
              }
            >
              从本地文件恢复…
            </button>
          </div>
        </div>

        {revealed && (
          <div className="form-card" style={{ borderColor: "rgba(245,158,11,0.5)" }}>
            <div style={{ fontWeight: 600 }}>本机主密码与一次性恢复密钥（请妥善保存）</div>
            {revealed.masterPassword && (
              <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", gap: 8 }}>
                <span className="mono" style={{ fontSize: 12 }}>主密码：{revealed.masterPassword}</span>
                <button onClick={() => navigator.clipboard.writeText(revealed.masterPassword!)}>复制</button>
              </div>
            )}
            {revealed.recoveryKey && (
              <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", gap: 8 }}>
                <span className="mono" style={{ fontSize: 12, color: "#fbbf24" }}>恢复密钥：{revealed.recoveryKey}</span>
                <button onClick={() => navigator.clipboard.writeText(revealed.recoveryKey!)}>复制</button>
              </div>
            )}
            <div style={{ display: "flex", justifyContent: "flex-end" }}>
              <button onClick={() => setRevealed(null)}>隐藏</button>
            </div>
          </div>
        )}

        {msg && <div style={{ fontSize: 12, color: isErr ? "#f87171" : "#4ade80" }}>{msg}</div>}

        <div style={{ display: "flex", justifyContent: "space-between", alignItems: "center" }}>
          <span style={{ fontSize: 11, color: "var(--text-secondary)" }}>
            {config.lastBackupAt ? `上次同步：${new Date(config.lastBackupAt).toLocaleString()}` : "尚未执行备份"}
          </span>
          <button onClick={onClose}>完成</button>
        </div>
      </div>
    </div>
  );
};
