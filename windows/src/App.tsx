import React, { useEffect, useMemo, useRef, useState } from "react";
import {
  Columns,
  CopyPlus,
  GitBranch,
  Network,
  Palette,
  Plus,
  Rows,
  Terminal as TerminalIcon,
  X
} from "lucide-react";
import type { CloudStatusPayload } from "../electron/preload";
import {
  AuxiliaryPanel,
  BUILTIN_SNIPPETS,
  DEFAULT_CLOUD_SYNC_CONFIG,
  DEFAULT_PREFERENCES,
  HostKeyPrompt,
  SessionGroup,
  SessionLibrarySnapshot,
  SSHSession,
  TERMINAL_THEMES,
  TerminalPreferencesSnapshot,
  TerminalThemeID
} from "../shared/types";
import { CloudSyncModal } from "./components/CloudSyncModal";
import { CommandAssistantPanel } from "./components/CommandAssistantPanel";
import { FileBrowserPanel } from "./components/FileBrowserPanel";
import { HostEditorModal } from "./components/HostEditorModal";
import { HostMonitorPanel } from "./components/HostMonitorPanel";
import { Sidebar } from "./components/Sidebar";
import { TerminalPane } from "./components/TerminalPane";

interface SessionTab {
  id: string;
  isLocal: boolean;
  host?: SSHSession;
  title: string;
  state: "connecting" | "connected" | "disconnected" | "failed";
  statusText: string;
  cwd: string;
  gitBranch?: string | null;
  followTerminal: boolean;
  activePanel: AuxiliaryPanel | null;
}

export const App: React.FC = () => {
  const [library, setLibrary] = useState<SessionLibrarySnapshot>({ groups: [], sessions: [] });
  const [preferences, setPreferences] = useState<TerminalPreferencesSnapshot>(DEFAULT_PREFERENCES);
  const [cloudStatus, setCloudStatus] = useState<CloudStatusPayload>({
    config: DEFAULT_CLOUD_SYNC_CONFIG,
    isBaiduBound: false,
    hasBaiduRefreshToken: false,
    isWebDAVBound: false,
    hasSavedMasterPassword: false,
    hasRecoveryKey: false,
    lastAutoBackupError: null,
    baiduAuthExpiredReason: null
  });
  const [defaultUser, setDefaultUser] = useState("root");
  const [lastLibModifiedAt, setLastLibModifiedAt] = useState<number | null>(null);
  const [lastPrefModifiedAt, setLastPrefModifiedAt] = useState<number | null>(null);

  const [tabs, setTabs] = useState<SessionTab[]>([]);
  const [selectedTabID, setSelectedTabID] = useState<string | null>(null);
  const [selectedHostID, setSelectedHostID] = useState<string | null>(null);
  const [editorState, setEditorState] = useState<{ session: SSHSession; isCreating: boolean } | null>(null);
  const [showCloudSync, setShowCloudSync] = useState(false);
  const [showThemeMenu, setShowThemeMenu] = useState(false);
  const [hostKeyPrompt, setHostKeyPrompt] = useState<HostKeyPrompt | null>(null);

  const writersRef = useRef<Map<string, (text: string) => void>>(new Map());
  const splitContainerRef = useRef<HTMLDivElement | null>(null);
  const [isDraggingSplit, setIsDraggingSplit] = useState(false);

  useEffect(() => {
    window.sshTools.loadInitial().then((init) => {
      setLibrary(init.library);
      setPreferences(init.preferences);
      setCloudStatus(init.cloudStatus);
      setDefaultUser(init.defaultUsername || "root");
      const maxUpdated = init.library.sessions.reduce((acc, s) => Math.max(acc, Date.parse(s.updatedAt) || 0), 0);
      if (maxUpdated > 0) setLastLibModifiedAt(maxUpdated);
    });

    const unsubState = window.sshTools.onSessionState(({ tabId, state, reason, cwd }) => {
      setTabs((prev) =>
        prev.map((t) => {
          if (t.id !== tabId) return t;
          if (state === "connected") {
            return {
              ...t,
              state: "connected",
              cwd: cwd || t.cwd,
              statusText: t.isLocal ? "本地终端" : `已连接 ${t.host?.username}@${t.host?.host}:${t.host?.port}`
            };
          }
          return {
            ...t,
            state: "disconnected",
            statusText: reason || "连接已断开。"
          };
        })
      );
    });

    const unsubHostKey = window.sshTools.onHostKeyPrompt(({ prompt }) => {
      setHostKeyPrompt(prompt);
    });

    const unsubCloud = window.sshTools.onCloudStatusChanged((status) => {
      setCloudStatus(status);
    });

    return () => {
      unsubState();
      unsubHostKey();
      unsubCloud();
    };
  }, []);

  const persistLibrary = (next: SessionLibrarySnapshot) => {
    setLibrary(next);
    setLastLibModifiedAt(Date.now());
    window.sshTools.saveLibrary(next);
  };

  const persistPreferences = (next: TerminalPreferencesSnapshot) => {
    setPreferences(next);
    setLastPrefModifiedAt(Date.now());
    window.sshTools.savePreferences(next);
  };

  const backupReminderReason = useMemo(() => {
    const cfg = cloudStatus.config;
    const providerReady = cfg.provider === "baiduNetdisk" ? cloudStatus.isBaiduBound : Boolean(cfg.webDAVBaseURL.trim());
    if (!providerReady) return "尚未绑定网盘账号，点击完成云端备份配置";
    if (cfg.provider === "baiduNetdisk" && cloudStatus.baiduAuthExpiredReason) {
      return cloudStatus.baiduAuthExpiredReason;
    }
    if (cfg.autoBackupEnabled && !cloudStatus.hasSavedMasterPassword) {
      return "尚未保存本地加密主密码，配置完成后可自动备份到云端";
    }
    if (cloudStatus.lastAutoBackupError) return `上次自动备份失败：${cloudStatus.lastAutoBackupError}`;
    if (!cfg.lastBackupAt) {
      return library.sessions.length > 0
        ? `当前有 ${library.sessions.length} 台主机尚未备份，点击上传到云端`
        : "已绑定网盘但尚未执行过备份";
    }
    const lastBackupTs = Date.parse(cfg.lastBackupAt) || 0;
    if (lastLibModifiedAt && lastLibModifiedAt > lastBackupTs) {
      return "主机配置有未备份的新改动，点击同步到云端";
    }
    if (cfg.includeTerminalPreferences && lastPrefModifiedAt && lastPrefModifiedAt > lastBackupTs) {
      return "控制台偏好或自定义命令有未备份的新改动，点击同步到云端";
    }
    return null;
  }, [cloudStatus, library.sessions.length, lastLibModifiedAt, lastPrefModifiedAt]);

  const activeSessionCounts = useMemo(() => {
    const counts: Record<string, number> = {};
    for (const t of tabs) {
      if (!t.isLocal && t.host) {
        counts[t.host.id] = (counts[t.host.id] || 0) + 1;
      }
    }
    return counts;
  }, [tabs]);

  const localSessionCount = useMemo(() => tabs.filter((t) => t.isLocal).length, [tabs]);

  const hostStatuses = useMemo(() => {
    const statuses: Record<string, "connected" | "connecting" | "disconnected"> = {};
    const byHost: Record<string, SessionTab[]> = {};
    for (const t of tabs) {
      if (!t.isLocal && t.host) {
        (byHost[t.host.id] ||= []).push(t);
      }
    }
    for (const [hostId, hostTabs] of Object.entries(byHost)) {
      if (hostTabs.some((t) => t.state === "connected")) {
        statuses[hostId] = "connected";
      } else if (hostTabs.some((t) => t.state === "connecting")) {
        statuses[hostId] = "connecting";
      } else {
        statuses[hostId] = "disconnected";
      }
    }
    return statuses;
  }, [tabs]);

  const selectedTab = tabs.find((t) => t.id === selectedTabID) ?? null;

  // 控制台当前标签变化时，反向联动同步左侧主机列表高亮
  useEffect(() => {
    if (!selectedTab) return;
    if (selectedTab.isLocal) {
      setSelectedHostID(null);
    } else if (selectedTab.host) {
      setSelectedHostID(selectedTab.host.id);
    }
  }, [selectedTab?.id, selectedTab?.isLocal, selectedTab?.host?.id]);

  // 单击左侧主机：选中高亮；若该主机已有打开会话则切换过去（多会话可循环切换），不自动新建
  const selectHost = (host: SSHSession) => {
    setSelectedHostID(host.id);
    const matching = tabs.filter((t) => !t.isLocal && t.host?.id === host.id);
    if (matching.length === 0) return;
    const currentIdx = matching.findIndex((t) => t.id === selectedTabID);
    if (currentIdx >= 0 && matching.length > 1) {
      setSelectedTabID(matching[(currentIdx + 1) % matching.length].id);
    } else {
      setSelectedTabID(matching[0].id);
    }
  };

  // 单击左侧「本地终端」：已有本地终端标签则切换/循环切换，否则打开新本地终端
  const selectLocalTerminal = () => {
    const localTabs = tabs.filter((t) => t.isLocal);
    if (localTabs.length === 0) {
      openLocalTerminal();
      return;
    }
    const currentIdx = localTabs.findIndex((t) => t.id === selectedTabID);
    if (currentIdx >= 0 && localTabs.length > 1) {
      setSelectedTabID(localTabs[(currentIdx + 1) % localTabs.length].id);
    } else {
      setSelectedTabID(localTabs[0].id);
    }
  };

  const openLocalTerminal = async (cwd?: string) => {
    const localCount = tabs.filter((t) => t.isLocal).length;
    const tabId = crypto.randomUUID();
    const tab: SessionTab = {
      id: tabId,
      isLocal: true,
      title: localCount === 0 ? "本地终端" : `本地终端 ${localCount + 1}`,
      state: "connecting",
      statusText: "正在启动本地终端…",
      cwd: cwd || "",
      followTerminal: true,
      activePanel: null
    };
    setTabs((prev) => [...prev, tab]);
    setSelectedTabID(tabId);
    try {
      const res = await window.sshTools.connectLocal({ tabId, cwd });
      setTabs((prev) =>
        prev.map((t) => (t.id === tabId ? { ...t, state: "connected", cwd: res.cwd, statusText: `本地终端 · ${res.shell}` } : t))
      );
    } catch (e: any) {
      setTabs((prev) =>
        prev.map((t) => (t.id === tabId ? { ...t, state: "failed", statusText: e?.message || String(e) } : t))
      );
    }
  };

  const openNewSSHSession = async (host: SSHSession, password?: string | null, passphrase?: string | null) => {
    const existingCount = tabs.filter((t) => !t.isLocal && t.host?.id === host.id).length;
    const tabId = crypto.randomUUID();
    const tab: SessionTab = {
      id: tabId,
      isLocal: false,
      host,
      title: existingCount > 0 ? `${host.name} #${existingCount + 1}` : host.name,
      state: "connecting",
      statusText: `正在连接 ${host.username}@${host.host}:${host.port}…`,
      cwd: ".",
      followTerminal: true,
      activePanel: "files"
    };
    setTabs((prev) => [...prev, tab]);
    setSelectedTabID(tabId);
    try {
      const res = await window.sshTools.connectSSH({ tabId, session: host, password, passphrase });
      setTabs((prev) =>
        prev.map((t) =>
          t.id === tabId
            ? { ...t, state: "connected", cwd: res.cwd, statusText: `已连接 ${host.username}@${host.host}:${host.port}` }
            : t
        )
      );
    } catch (e: any) {
      setTabs((prev) =>
        prev.map((t) => (t.id === tabId ? { ...t, state: "failed", statusText: `连接失败：${e?.message || e}` } : t))
      );
    }
  };

  const closeTab = (tabId: string) => {
    window.sshTools.disconnectSession(tabId);
    writersRef.current.delete(tabId);
    setTabs((prev) => {
      const next = prev.filter((t) => t.id !== tabId);
      if (selectedTabID === tabId) {
        setSelectedTabID(next[next.length - 1]?.id ?? null);
      }
      return next;
    });
  };

  const updateTab = (tabId: string, updater: (t: SessionTab) => SessionTab) => {
    setTabs((prev) => prev.map((t) => (t.id === tabId ? updater(t) : t)));
  };

  const refreshGitBranchForTab = (tabId: string, dirPath: string) => {
    if (!dirPath) return;
    window.sshTools
      .getGitBranch(tabId, dirPath)
      .then((branch) => {
        setTabs((prev) => prev.map((t) => (t.id === tabId ? { ...t, gitBranch: branch } : t)));
      })
      .catch(() => {});
  };

  // 当前活跃标签切换或目录变化时自动刷新 Git 分支
  useEffect(() => {
    if (!selectedTab || selectedTab.state !== "connected" || !selectedTab.cwd) return;
    refreshGitBranchForTab(selectedTab.id, selectedTab.cwd);
  }, [selectedTab?.id, selectedTab?.state, selectedTab?.cwd]);

  const startResizeSplit: React.MouseEventHandler<HTMLDivElement> = (e) => {
    e.preventDefault();
    const container = splitContainerRef.current;
    if (!container) return;
    const rect = container.getBoundingClientRect();
    const isHoriz = preferences.workspaceLayout === "horizontal";
    const startCoord = isHoriz ? e.clientX : e.clientY;
    const startSize = isHoriz ? preferences.sidePanelWidth : preferences.bottomPanelHeight;
    setIsDraggingSplit(true);

    const onMove = (ev: MouseEvent) => {
      const delta = (isHoriz ? ev.clientX : ev.clientY) - startCoord;
      if (isHoriz) {
        const maxSide = Math.max(240, rect.width - 280);
        const nextW = Math.min(Math.max(startSize - delta, 240), maxSide);
        setPreferences((p) => ({ ...p, sidePanelWidth: Math.round(nextW) }));
      } else {
        const maxBottom = Math.max(160, rect.height - 180);
        const nextH = Math.min(Math.max(startSize - delta, 160), maxBottom);
        setPreferences((p) => ({ ...p, bottomPanelHeight: Math.round(nextH) }));
      }
    };

    const onUp = () => {
      setIsDraggingSplit(false);
      window.removeEventListener("mousemove", onMove);
      window.removeEventListener("mouseup", onUp);
      setPreferences((cur) => {
        window.sshTools.savePreferences(cur);
        return cur;
      });
    };

    window.addEventListener("mousemove", onMove);
    window.addEventListener("mouseup", onUp);
  };

  const allSnippets = useMemo(
    () => [...preferences.customSnippets, ...BUILTIN_SNIPPETS],
    [preferences.customSnippets]
  );

  return (
    <div className="app-layout">
      <Sidebar
        library={library}
        selectedHostID={selectedHostID}
        isLocalSelected={Boolean(selectedTab?.isLocal)}
        localSessionCount={localSessionCount}
        activeSessionCounts={activeSessionCounts}
        hostStatuses={hostStatuses}
        backupReminderReason={backupReminderReason}
        onSelectHost={selectHost}
        onSelectLocalTerminal={selectLocalTerminal}
        onOpenLocalTerminal={() => openLocalTerminal()}
        onOpenNewSession={(host) => openNewSSHSession(host)}
        onAddHost={(groupID) =>
          setEditorState({
            isCreating: true,
            session: {
              id: crypto.randomUUID(),
              name: "新主机",
              groupID: groupID ?? null,
              host: "",
              port: 22,
              username: defaultUser,
              authMethod: "password",
              privateKeyPath: null,
              rememberPassword: false,
              rememberPassphrase: false,
              updatedAt: new Date().toISOString()
            }
          })
        }
        onRenameHost={(host) => {
          const nextName = window.prompt("重命名连接：", host.name);
          if (!nextName?.trim() || nextName.trim() === host.name) return;
          const updated: SSHSession = {
            ...host,
            name: nextName.trim(),
            updatedAt: new Date().toISOString()
          };
          persistLibrary({
            ...library,
            sessions: library.sessions.map((s) => (s.id === host.id ? updated : s))
          });
          setTabs((prev) => {
            const matchingIds = prev.filter((t) => !t.isLocal && t.host?.id === updated.id).map((t) => t.id);
            return prev.map((t) => {
              const idx = matchingIds.indexOf(t.id);
              if (idx < 0) return t;
              return {
                ...t,
                host: updated,
                title: matchingIds.length > 1 ? `${updated.name} #${idx + 1}` : updated.name
              };
            });
          });
        }}
        onDuplicateHost={async (host) => {
          const existing = new Set(library.sessions.map((s) => s.name));
          let copyName = `${host.name} 副本`;
          let idx = 2;
          while (existing.has(copyName)) {
            copyName = `${host.name} 副本 ${idx}`;
            idx += 1;
          }
          const copy: SSHSession = {
            ...host,
            id: crypto.randomUUID(),
            name: copyName,
            updatedAt: new Date().toISOString()
          };
          if (host.rememberPassword || host.rememberPassphrase) {
            await window.sshTools.copySessionSecrets(host.id, copy.id);
          }
          persistLibrary({ ...library, sessions: [...library.sessions, copy] });
          setSelectedHostID(copy.id);
        }}
        onEditHost={(host) => setEditorState({ isCreating: false, session: host })}
        onDeleteHost={(host) => {
          tabs.filter((t) => !t.isLocal && t.host?.id === host.id).forEach((t) => closeTab(t.id));
          window.sshTools.deleteSessionSecrets(host.id);
          persistLibrary({ ...library, sessions: library.sessions.filter((s) => s.id !== host.id) });
        }}
        onCreateGroup={(parentID) => {
          const name = window.prompt(parentID ? "请输入子分组名称：" : "请输入分组名称：");
          if (!name?.trim()) return;
          const siblings = library.groups.filter((g) => (g.parentID ?? null) === parentID);
          const group: SessionGroup = {
            id: crypto.randomUUID(),
            name: name.trim(),
            sortOrder: siblings.length,
            parentID
          };
          persistLibrary({ ...library, groups: [...library.groups, group] });
        }}
        onRenameGroup={(group) => {
          const name = window.prompt("重命名分组：", group.name);
          if (!name?.trim()) return;
          persistLibrary({
            ...library,
            groups: library.groups.map((g) => (g.id === group.id ? { ...g, name: name.trim() } : g))
          });
        }}
        onDeleteGroup={(group) => {
          const parent = group.parentID ?? null;
          persistLibrary({
            groups: library.groups
              .filter((g) => g.id !== group.id)
              .map((g) => (g.parentID === group.id ? { ...g, parentID: parent } : g)),
            sessions: library.sessions.map((s) => (s.groupID === group.id ? { ...s, groupID: parent } : s))
          });
        }}
        onOpenCloudSync={() => setShowCloudSync(true)}
      />

      <main className="workspace-area">
        <div className="tab-bar">
          {tabs.map((tab) => (
            <div
              key={tab.id}
              className={`tab-item ${tab.id === selectedTabID ? "active" : ""}`}
              onClick={() => setSelectedTabID(tab.id)}
              onDoubleClick={() => {
                const next = window.prompt("重命名会话标签：", tab.title);
                if (next?.trim()) {
                  updateTab(tab.id, (t) => ({ ...t, title: next.trim() }));
                }
              }}
              title="双击可重命名会话标签"
            >
              {tab.isLocal ? <TerminalIcon size={12} /> : <Network size={12} />}
              <span>{tab.title}</span>
              <button
                className="ghost"
                style={{ padding: 1 }}
                onClick={(e) => {
                  e.stopPropagation();
                  closeTab(tab.id);
                }}
              >
                <X size={11} />
              </button>
            </div>
          ))}
          <button className="ghost" onClick={() => openLocalTerminal()} title="新建本地终端">
            <TerminalIcon size={14} />
          </button>
          <button
            className="ghost"
            onClick={() =>
              setEditorState({
                isCreating: true,
                session: {
                  id: crypto.randomUUID(),
                  name: "新主机",
                  groupID: null,
                  host: "",
                  port: 22,
                  username: defaultUser,
                  authMethod: "password",
                  privateKeyPath: null,
                  rememberPassword: false,
                  rememberPassphrase: false,
                  updatedAt: new Date().toISOString()
                }
              })
            }
            title="添加主机"
          >
            <Plus size={14} />
          </button>
        </div>

        {tabs.length === 0 ? (
          <div style={{ flex: 1, display: "flex", flexDirection: "column", alignItems: "center", justifyContent: "center", gap: 12 }}>
            <h1 style={{ fontSize: 28, fontWeight: 600 }}>SSH Tools</h1>
            <p style={{ color: "var(--text-secondary)" }}>
              双击左侧主机列表新建会话（同一主机可同时开启多个会话），或直接打开本地终端。
            </p>
            <div style={{ display: "flex", gap: 10 }}>
              <button
                className="primary"
                onClick={() =>
                  setEditorState({
                    isCreating: true,
                    session: {
                      id: crypto.randomUUID(),
                      name: "新主机",
                      groupID: null,
                      host: "",
                      port: 22,
                      username: defaultUser,
                      authMethod: "password",
                      privateKeyPath: null,
                      rememberPassword: false,
                      rememberPassphrase: false,
                      updatedAt: new Date().toISOString()
                    }
                  })
                }
              >
                添加主机
              </button>
              <button onClick={() => openLocalTerminal()}>打开本地终端</button>
            </div>
          </div>
        ) : (
          <div style={{ flex: 1, minHeight: 0, position: "relative" }}>
            {tabs.map((tab) => {
              const isSelected = tab.id === selectedTabID;
              return (
                <div
                  key={tab.id}
                  style={{
                    position: "absolute",
                    inset: 0,
                    display: "flex",
                    flexDirection: "column",
                    visibility: isSelected ? "visible" : "hidden",
                    pointerEvents: isSelected ? "auto" : "none",
                    zIndex: isSelected ? 1 : 0
                  }}
                >
                  {/* 状态条 */}
                  <div className="status-bar">
                    <span
                      className={`dot ${
                        tab.state === "connected" ? "green" : tab.state === "connecting" ? "orange" : "red"
                      }`}
                    />
                    <span style={{ fontSize: 12 }}>{tab.statusText}</span>
                    {tab.gitBranch && (
                      <button
                        className="ghost"
                        style={{
                          padding: "2px 8px",
                          borderRadius: 999,
                          background: "rgba(168, 85, 247, 0.16)",
                          color: "#c084fc",
                          fontSize: 11,
                          fontWeight: 500
                        }}
                        onClick={() => refreshGitBranchForTab(tab.id, tab.cwd)}
                        title={`当前 Git 分支：${tab.gitBranch}（点击刷新）`}
                      >
                        <GitBranch size={11} />
                        <span className="mono">{tab.gitBranch}</span>
                      </button>
                    )}
                    <div style={{ flex: 1 }} />

                    <button
                      onClick={() => (tab.isLocal ? openLocalTerminal(tab.cwd) : tab.host && openNewSSHSession(tab.host))}
                      title={tab.isLocal ? "再开一个本地终端" : "对当前主机再开一个独立会话"}
                    >
                      <CopyPlus size={13} /> 新会话
                    </button>

                    <div style={{ position: "relative" }}>
                      <button onClick={() => setShowThemeMenu((v) => !v)}>
                        <Palette size={13} /> 主题
                      </button>
                      {showThemeMenu && isSelected && (
                        <div
                          className="form-card"
                          style={{
                            position: "absolute",
                            right: 0,
                            top: 32,
                            width: 240,
                            background: "var(--bg-panel)",
                            zIndex: 50,
                            boxShadow: "0 12px 30px rgba(0,0,0,0.45)"
                          }}
                        >
                          <div style={{ fontSize: 11, color: "var(--text-secondary)" }}>控制台主题</div>
                          <select
                            value={preferences.selectedThemeID}
                            onChange={(e) =>
                              persistPreferences({ ...preferences, selectedThemeID: e.target.value as TerminalThemeID })
                            }
                          >
                            {TERMINAL_THEMES.map((t) => (
                              <option key={t.id} value={t.id}>{t.name}</option>
                            ))}
                          </select>
                          <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", fontSize: 12 }}>
                            <span>字号：{preferences.fontSize}pt</span>
                            <div style={{ display: "flex", gap: 4 }}>
                              <button onClick={() => persistPreferences({ ...preferences, fontSize: Math.max(10, preferences.fontSize - 1) })}>-</button>
                              <button onClick={() => persistPreferences({ ...preferences, fontSize: Math.min(24, preferences.fontSize + 1) })}>+</button>
                            </div>
                          </div>
                          <label style={{ display: "flex", alignItems: "center", gap: 6, fontSize: 12 }}>
                            <input
                              type="checkbox"
                              checked={preferences.highlightingEnabled}
                              onChange={(e) => persistPreferences({ ...preferences, highlightingEnabled: e.target.checked })}
                            />
                            启用关键词高亮
                          </label>
                          <label style={{ display: "flex", alignItems: "center", gap: 6, fontSize: 12 }}>
                            <input
                              type="checkbox"
                              checked={preferences.dangerousCommandWarningEnabled}
                              onChange={(e) =>
                                persistPreferences({ ...preferences, dangerousCommandWarningEnabled: e.target.checked })
                              }
                            />
                            高危命令输入提醒
                          </label>
                          <button onClick={() => setShowThemeMenu(false)}>关闭</button>
                        </div>
                      )}
                    </div>

                    {/* 互斥单选三面板 */}
                    <button
                      className={tab.activePanel === "commands" ? "active" : ""}
                      onClick={() =>
                        updateTab(tab.id, (t) => ({ ...t, activePanel: t.activePanel === "commands" ? null : "commands" }))
                      }
                    >
                      命令
                    </button>
                    <button
                      className={tab.activePanel === "hostMonitor" ? "active" : ""}
                      onClick={() =>
                        updateTab(tab.id, (t) => ({ ...t, activePanel: t.activePanel === "hostMonitor" ? null : "hostMonitor" }))
                      }
                    >
                      系统信息
                    </button>
                    <button
                      className={tab.activePanel === "files" ? "active" : ""}
                      onClick={() =>
                        updateTab(tab.id, (t) => ({ ...t, activePanel: t.activePanel === "files" ? null : "files" }))
                      }
                    >
                      文件
                    </button>

                    <button
                      onClick={() =>
                        persistPreferences({
                          ...preferences,
                          workspaceLayout: preferences.workspaceLayout === "horizontal" ? "vertical" : "horizontal"
                        })
                      }
                      title={preferences.workspaceLayout === "horizontal" ? "切换为上下分栏" : "切换为左右分栏"}
                    >
                      {preferences.workspaceLayout === "horizontal" ? <Rows size={13} /> : <Columns size={13} />}
                    </button>

                    {tab.state !== "connected" && tab.state !== "connecting" && (
                      <button
                        onClick={() =>
                          tab.isLocal
                            ? window.sshTools.connectLocal({ tabId: tab.id, cwd: tab.cwd })
                            : tab.host && window.sshTools.connectSSH({ tabId: tab.id, session: tab.host })
                        }
                      >
                        {tab.isLocal ? "重启" : "重连"}
                      </button>
                    )}
                    <button
                      disabled={tab.state !== "connected"}
                      onClick={() => {
                        window.sshTools.disconnectSession(tab.id);
                        updateTab(tab.id, (t) => ({ ...t, state: "disconnected", statusText: "连接已关闭。" }));
                      }}
                    >
                      {tab.isLocal ? "结束" : "断开"}
                    </button>
                  </div>

                  {/* 终端 + 可拖拽辅助面板 */}
                  <div
                    ref={isSelected ? splitContainerRef : undefined}
                    className={`split-container ${preferences.workspaceLayout === "vertical" ? "vertical" : ""}`}
                  >
                    <TerminalPane
                      tabId={tab.id}
                      isActive={isSelected}
                      preferences={preferences}
                      allSnippets={allSnippets}
                      onRegisterWriter={(id, fn) => writersRef.current.set(id, fn)}
                      onDirectoryHint={(dir) => {
                        if (tab.followTerminal && dir) {
                          updateTab(tab.id, (t) => ({ ...t, cwd: dir }));
                        }
                      }}
                    />

                    {tab.activePanel && (
                      <>
                        <div
                          className={`resize-handle ${preferences.workspaceLayout} ${isDraggingSplit ? "dragging" : ""}`}
                          onMouseDown={startResizeSplit}
                          onDoubleClick={() =>
                            persistPreferences({
                              ...preferences,
                              sidePanelWidth: 360,
                              bottomPanelHeight: 260
                            })
                          }
                          title="拖动调整大小，双击恢复默认比例"
                        />
                        <div
                          style={
                            preferences.workspaceLayout === "horizontal"
                              ? { width: preferences.sidePanelWidth, flexShrink: 0, minWidth: 240, height: "100%" }
                              : { height: preferences.bottomPanelHeight, flexShrink: 0, minHeight: 160, width: "100%" }
                          }
                        >
                          {tab.activePanel === "files" && (
                            <FileBrowserPanel
                              tabId={tab.id}
                              isConnected={tab.state === "connected"}
                              isLocal={tab.isLocal}
                              currentDirectory={tab.cwd}
                              followTerminal={tab.followTerminal}
                              onToggleFollow={(v) => updateTab(tab.id, (t) => ({ ...t, followTerminal: v }))}
                              onDirectoryChange={(dir) => updateTab(tab.id, (t) => ({ ...t, cwd: dir }))}
                              onClose={() => updateTab(tab.id, (t) => ({ ...t, activePanel: null }))}
                            />
                          )}
                          {tab.activePanel === "hostMonitor" && (
                            <HostMonitorPanel
                              tabId={tab.id}
                              isConnected={tab.state === "connected"}
                              onClose={() => updateTab(tab.id, (t) => ({ ...t, activePanel: null }))}
                            />
                          )}
                          {tab.activePanel === "commands" && (
                            <CommandAssistantPanel
                              isConnected={tab.state === "connected"}
                              isLocal={tab.isLocal}
                              currentDirectory={tab.cwd}
                              preferences={preferences}
                              onUpdatePreferences={persistPreferences}
                              onInsertCommand={(cmd, exec) => {
                                writersRef.current.get(tab.id)?.(exec ? `${cmd}\r` : cmd);
                              }}
                              onClose={() => updateTab(tab.id, (t) => ({ ...t, activePanel: null }))}
                            />
                          )}
                        </div>
                      </>
                    )}
                  </div>
                </div>
              );
            })}
          </div>
        )}
      </main>

      {editorState && (
        <HostEditorModal
          session={editorState.session}
          isCreating={editorState.isCreating}
          groups={library.groups}
          onCancel={() => setEditorState(null)}
          onSave={async (draft, password, passphrase, connectNow) => {
            const stored: SSHSession = {
              ...draft,
              name: draft.name.trim() || `${draft.username}@${draft.host}:${draft.port}`,
              updatedAt: new Date().toISOString()
            };
            const exists = library.sessions.some((s) => s.id === stored.id);
            const nextSessions = exists
              ? library.sessions.map((s) => (s.id === stored.id ? stored : s))
              : [...library.sessions, stored];
            persistLibrary({ ...library, sessions: nextSessions });
            await window.sshTools.saveSessionSecrets({
              sessionID: stored.id,
              password,
              passphrase,
              rememberPassword: stored.rememberPassword,
              rememberPassphrase: stored.rememberPassphrase
            });
            setTabs((prev) => {
              const matchingIds = prev.filter((t) => !t.isLocal && t.host?.id === stored.id).map((t) => t.id);
              return prev.map((t) => {
                const idx = matchingIds.indexOf(t.id);
                if (idx < 0) return t;
                return {
                  ...t,
                  host: stored,
                  title: matchingIds.length > 1 ? `${stored.name} #${idx + 1}` : stored.name
                };
              });
            });
            setEditorState(null);
            if (connectNow) openNewSSHSession(stored, password, passphrase);
          }}
        />
      )}

      {showCloudSync && (
        <CloudSyncModal
          cloudStatus={cloudStatus}
          library={library}
          reminderReason={backupReminderReason}
          onStatusChange={setCloudStatus}
          onRestored={(lib, prefs) => {
            setLibrary(lib);
            setPreferences(prefs);
          }}
          onClose={() => setShowCloudSync(false)}
        />
      )}

      {hostKeyPrompt && (
        <div className="modal-backdrop">
          <div className="modal-card" style={{ width: 460 }}>
            <h3 style={{ color: hostKeyPrompt.kind === "changed" ? "#f87171" : "var(--text-primary)" }}>
              {hostKeyPrompt.kind === "changed" ? "主机指纹已变化（注意安全风险）" : "首次连接该主机"}
            </h3>
            <div style={{ fontSize: 13 }}>
              {hostKeyPrompt.host}:{hostKeyPrompt.port}
            </div>
            <div className="mono" style={{ fontSize: 12, padding: 8, background: "rgba(255,255,255,0.05)", borderRadius: 6, wordBreak: "break-all" }}>
              指纹：{hostKeyPrompt.fingerprint}
            </div>
            {hostKeyPrompt.previousFingerprint && (
              <div className="mono" style={{ fontSize: 12, color: "#f87171", wordBreak: "break-all" }}>
                原先记录：{hostKeyPrompt.previousFingerprint}
              </div>
            )}
            <div style={{ display: "flex", justifyContent: "flex-end", gap: 8 }}>
              {hostKeyPrompt.kind === "changed" ? (
                <>
                  <button
                    className="danger"
                    onClick={() => {
                      window.sshTools.resolveHostKey(hostKeyPrompt.requestId, true);
                      setHostKeyPrompt(null);
                    }}
                  >
                    仍然信任新指纹
                  </button>
                  <button
                    className="primary"
                    onClick={() => {
                      window.sshTools.resolveHostKey(hostKeyPrompt.requestId, false);
                      setHostKeyPrompt(null);
                    }}
                  >
                    拒绝
                  </button>
                </>
              ) : (
                <>
                  <button
                    onClick={() => {
                      window.sshTools.resolveHostKey(hostKeyPrompt.requestId, false);
                      setHostKeyPrompt(null);
                    }}
                  >
                    拒绝
                  </button>
                  <button
                    className="primary"
                    onClick={() => {
                      window.sshTools.resolveHostKey(hostKeyPrompt.requestId, true);
                      setHostKeyPrompt(null);
                    }}
                  >
                    信任并继续
                  </button>
                </>
              )}
            </div>
          </div>
        </div>
      )}
    </div>
  );
};
