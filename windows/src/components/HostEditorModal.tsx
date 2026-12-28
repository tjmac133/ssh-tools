import React, { useState } from "react";
import { AuthMethod, SessionGroup, SSHSession } from "../../shared/types";
import { flattenGroups } from "../utils/terminalHelpers";

interface HostEditorModalProps {
  session: SSHSession;
  isCreating: boolean;
  groups: SessionGroup[];
  onCancel: () => void;
  onSave: (draft: SSHSession, password: string | null, passphrase: string | null, connectNow: boolean) => void;
}

export const HostEditorModal: React.FC<HostEditorModalProps> = ({
  session,
  isCreating,
  groups,
  onCancel,
  onSave
}) => {
  const [draft, setDraft] = useState<SSHSession>({ ...session });
  const [password, setPassword] = useState("");
  const [passphrase, setPassphrase] = useState("");
  const [testing, setTesting] = useState(false);
  const [testResult, setTestResult] = useState<{ ok: boolean; msg: string } | null>(null);

  const flatGroups = flattenGroups(groups);
  const usesPassword = draft.authMethod === "password" || draft.authMethod === "privateKeyAndPassword";
  const usesPrivateKey = draft.authMethod === "privateKey" || draft.authMethod === "privateKeyAndPassword";
  const valid = Boolean(draft.host.trim() && draft.username.trim());

  const handlePickKey = async () => {
    const files = await window.sshTools.pickFiles({ title: "选择 SSH 私钥文件", multi: false });
    if (files[0]) setDraft({ ...draft, privateKeyPath: files[0] });
  };

  const handleTest = async () => {
    setTesting(true);
    setTestResult({ ok: true, msg: "正在测试连接…" });
    try {
      const msg = await window.sshTools.testSSH({
        session: draft,
        password: password || null,
        passphrase: passphrase || null
      });
      setTestResult({ ok: true, msg });
    } catch (e: any) {
      setTestResult({ ok: false, msg: `连接失败：${e?.message || e}` });
    } finally {
      setTesting(false);
    }
  };

  return (
    <div className="modal-backdrop">
      <div className="modal-card">
        <h2 style={{ fontSize: 18 }}>{isCreating ? "添加主机" : "编辑主机"}</h2>
        <div className="form-card">
          <div className="form-row">
            <span className="form-label">名称</span>
            <input className="form-control" value={draft.name} onChange={(e) => setDraft({ ...draft, name: e.target.value })} />
          </div>
          <div className="form-row">
            <span className="form-label">主机</span>
            <input className="form-control" value={draft.host} onChange={(e) => setDraft({ ...draft, host: e.target.value })} placeholder="IP 或域名" />
          </div>
          <div className="form-row">
            <span className="form-label">端口</span>
            <input
              className="form-control"
              type="number"
              value={draft.port}
              onChange={(e) => setDraft({ ...draft, port: Number(e.target.value) || 22 })}
            />
          </div>
          <div className="form-row">
            <span className="form-label">用户名</span>
            <input className="form-control" value={draft.username} onChange={(e) => setDraft({ ...draft, username: e.target.value })} />
          </div>
          <div className="form-row">
            <span className="form-label">分组</span>
            <select
              className="form-control"
              value={draft.groupID || ""}
              onChange={(e) => setDraft({ ...draft, groupID: e.target.value || null })}
            >
              <option value="">未分组</option>
              {flatGroups.map((g) => (
                <option key={g.group.id} value={g.group.id}>{g.path}</option>
              ))}
            </select>
          </div>
          <div className="form-row">
            <span className="form-label">认证方式</span>
            <select
              className="form-control"
              value={draft.authMethod}
              onChange={(e) => setDraft({ ...draft, authMethod: e.target.value as AuthMethod })}
            >
              <option value="password">密码</option>
              <option value="privateKey">私钥</option>
              <option value="privateKeyAndPassword">私钥 + 密码</option>
            </select>
          </div>

          {usesPrivateKey && (
            <>
              <div className="form-row">
                <span className="form-label">私钥路径</span>
                <div className="form-control">
                  <div style={{ display: "flex", gap: 6 }}>
                    <input
                      style={{ flex: 1 }}
                      value={draft.privateKeyPath || ""}
                      onChange={(e) => setDraft({ ...draft, privateKeyPath: e.target.value })}
                    />
                    <button onClick={handlePickKey}>选择…</button>
                  </div>
                </div>
              </div>
              <div className="form-row">
                <span className="form-label">私钥口令</span>
                <div className="form-control">
                  <input
                    type="password"
                    value={passphrase}
                    onChange={(e) => setPassphrase(e.target.value)}
                    placeholder="私钥未加密可留空"
                  />
                  <label style={{ display: "flex", alignItems: "center", gap: 6, fontSize: 12 }}>
                    <input
                      type="checkbox"
                      checked={draft.rememberPassphrase}
                      onChange={(e) => setDraft({ ...draft, rememberPassphrase: e.target.checked })}
                    />
                    把私钥口令加密保存到本机
                  </label>
                </div>
              </div>
            </>
          )}

          {usesPassword && (
            <div className="form-row">
              <span className="form-label">密码</span>
              <div className="form-control">
                <input
                  type="password"
                  value={password}
                  onChange={(e) => setPassword(e.target.value)}
                  placeholder="留空则沿用已保存密码或连接时输入"
                />
                <label style={{ display: "flex", alignItems: "center", gap: 6, fontSize: 12 }}>
                  <input
                    type="checkbox"
                    checked={draft.rememberPassword}
                    onChange={(e) => setDraft({ ...draft, rememberPassword: e.target.checked })}
                  />
                  把密码加密保存到本机
                </label>
              </div>
            </div>
          )}

          <div className="form-row">
            <span className="form-label">图形转发</span>
            <div className="form-control">
              <label style={{ display: "flex", alignItems: "center", gap: 6, fontSize: 12, paddingTop: 5 }}>
                <input
                  type="checkbox"
                  checked={Boolean(draft.enableX11Forwarding)}
                  onChange={(e) => setDraft({ ...draft, enableX11Forwarding: e.target.checked })}
                />
                启用 X11 图形转发（远端图形在本地显示，需运行 VcXsrv / Xming）
              </label>
            </div>
          </div>
        </div>

        {testResult && (
          <div style={{ fontSize: 12, color: testResult.ok ? "#4ade80" : "#f87171" }}>{testResult.msg}</div>
        )}

        <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between" }}>
          <button onClick={handleTest} disabled={testing || !valid}>
            {testing ? "测试中…" : "测试连接"}
          </button>
          <div style={{ display: "flex", gap: 8 }}>
            <button onClick={onCancel}>取消</button>
            <button disabled={!valid} onClick={() => onSave(draft, password || null, passphrase || null, false)}>
              仅保存
            </button>
            <button className="primary" disabled={!valid} onClick={() => onSave(draft, password || null, passphrase || null, true)}>
              保存并新建会话
            </button>
          </div>
        </div>
      </div>
    </div>
  );
};
