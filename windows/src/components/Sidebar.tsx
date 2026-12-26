import React, { useState } from "react";
import {
  ChevronDown,
  ChevronRight,
  Cloud,
  Edit3,
  Folder,
  FolderOpen,
  FolderPlus,
  Plus,
  Terminal,
  Trash2
} from "lucide-react";
import { SessionGroup, SessionLibrarySnapshot, SSHSession } from "../../shared/types";

interface SidebarProps {
  library: SessionLibrarySnapshot;
  activeSessionCounts: Record<string, number>;
  backupReminderReason: string | null;
  onOpenLocalTerminal: () => void;
  onOpenNewSession: (host: SSHSession) => void;
  onAddHost: (groupID?: string | null) => void;
  onEditHost: (host: SSHSession) => void;
  onDeleteHost: (host: SSHSession) => void;
  onCreateGroup: (parentID: string | null) => void;
  onRenameGroup: (group: SessionGroup) => void;
  onDeleteGroup: (group: SessionGroup) => void;
  onOpenCloudSync: () => void;
}

export const Sidebar: React.FC<SidebarProps> = ({
  library,
  activeSessionCounts,
  backupReminderReason,
  onOpenLocalTerminal,
  onOpenNewSession,
  onAddHost,
  onEditHost,
  onDeleteHost,
  onCreateGroup,
  onRenameGroup,
  onDeleteGroup,
  onOpenCloudSync
}) => {
  const [selectedHostID, setSelectedHostID] = useState<string | null>(null);
  const [collapsed, setCollapsed] = useState<Record<string, boolean>>({});

  const ungrouped = library.sessions.filter((s) => !s.groupID);
  const rootGroups = library.groups
    .filter((g) => !g.parentID)
    .sort((a, b) => a.sortOrder - b.sortOrder || a.name.localeCompare(b.name));

  const renderHost = (host: SSHSession, depth = 0) => {
    const count = activeSessionCounts[host.id] || 0;
    const isSelected = selectedHostID === host.id;
    return (
      <div
        key={host.id}
        className={`sidebar-row ${isSelected ? "selected" : ""}`}
        style={{ paddingLeft: 10 + depth * 14, justifyContent: "space-between" }}
        onClick={() => setSelectedHostID(host.id)}
        onDoubleClick={() => {
          setSelectedHostID(host.id);
          onOpenNewSession(host);
        }}
        title="双击新建会话（同一主机可开多个会话）"
      >
        <div style={{ minWidth: 0, flex: 1 }}>
          <div style={{ overflow: "hidden", textOverflow: "ellipsis", whiteSpace: "nowrap" }}>{host.name}</div>
          <div style={{ fontSize: 11, color: "var(--text-secondary)", overflow: "hidden", textOverflow: "ellipsis", whiteSpace: "nowrap" }}>
            {host.username}@{host.host}:{host.port}
          </div>
        </div>
        <div style={{ display: "flex", alignItems: "center", gap: 4, flexShrink: 0 }}>
          {count > 0 && (
            <span className="badge-pill" title={`当前已打开 ${count} 个会话`}>
              <span className="dot green" /> {count}
            </span>
          )}
          <button
            className="ghost"
            style={{ padding: 2 }}
            onClick={(e) => {
              e.stopPropagation();
              onEditHost(host);
            }}
            title="编辑主机"
          >
            <Edit3 size={12} />
          </button>
          <button
            className="ghost"
            style={{ padding: 2 }}
            onClick={(e) => {
              e.stopPropagation();
              if (window.confirm(`确认删除主机「${host.name}」吗？`)) onDeleteHost(host);
            }}
            title="删除主机"
          >
            <Trash2 size={12} />
          </button>
        </div>
      </div>
    );
  };

  const renderGroup = (group: SessionGroup, depth = 0): React.ReactNode => {
    const isCollapsed = Boolean(collapsed[group.id]);
    const children = library.groups
      .filter((g) => g.parentID === group.id)
      .sort((a, b) => a.sortOrder - b.sortOrder || a.name.localeCompare(b.name));
    const hosts = library.sessions.filter((s) => s.groupID === group.id);

    return (
      <div key={group.id}>
        <div
          className="sidebar-row"
          style={{ paddingLeft: 6 + depth * 14, justifyContent: "space-between" }}
          onClick={() => setCollapsed({ ...collapsed, [group.id]: !isCollapsed })}
        >
          <div style={{ display: "flex", alignItems: "center", gap: 5, minWidth: 0, flex: 1 }}>
            {isCollapsed ? <ChevronRight size={13} /> : <ChevronDown size={13} />}
            {isCollapsed ? <Folder size={14} color="#3b82f6" /> : <FolderOpen size={14} color="#3b82f6" />}
            <span style={{ fontWeight: 500, overflow: "hidden", textOverflow: "ellipsis", whiteSpace: "nowrap" }}>
              {group.name}
            </span>
          </div>
          <div style={{ display: "flex", gap: 2, flexShrink: 0 }}>
            <button
              className="ghost"
              style={{ padding: 2 }}
              onClick={(e) => {
                e.stopPropagation();
                onCreateGroup(group.id);
              }}
              title="新建子分组"
            >
              <FolderPlus size={12} />
            </button>
            <button
              className="ghost"
              style={{ padding: 2 }}
              onClick={(e) => {
                e.stopPropagation();
                onAddHost(group.id);
              }}
              title="在此分组添加主机"
            >
              <Plus size={12} />
            </button>
            <button
              className="ghost"
              style={{ padding: 2 }}
              onClick={(e) => {
                e.stopPropagation();
                onRenameGroup(group);
              }}
              title="重命名分组"
            >
              <Edit3 size={12} />
            </button>
            <button
              className="ghost"
              style={{ padding: 2 }}
              onClick={(e) => {
                e.stopPropagation();
                if (window.confirm(`删除分组「${group.name}」？（子分组和主机将自动上移，不会被删除）`)) {
                  onDeleteGroup(group);
                }
              }}
              title="删除分组"
            >
              <Trash2 size={12} />
            </button>
          </div>
        </div>
        {!isCollapsed && (
          <div>
            {children.map((child) => renderGroup(child, depth + 1))}
            {hosts.map((h) => renderHost(h, depth + 1))}
          </div>
        )}
      </div>
    );
  };

  return (
    <aside className="sidebar">
      <div className="sidebar-list">
        <div className="sidebar-section-title">本地</div>
        <div className="sidebar-row" onClick={onOpenLocalTerminal}>
          <Terminal size={14} color="#38bdf8" />
          <span>本地终端（PowerShell）</span>
        </div>

        <div className="sidebar-section-title">未分组</div>
        {ungrouped.length === 0 ? (
          <div style={{ padding: "4px 10px", fontSize: 12, color: "var(--text-secondary)" }}>没有主机</div>
        ) : (
          ungrouped.map((h) => renderHost(h, 0))
        )}

        {rootGroups.length > 0 && (
          <>
            <div className="sidebar-section-title">主机分组</div>
            {rootGroups.map((g) => renderGroup(g, 0))}
          </>
        )}
      </div>

      <div className="sidebar-footer">
        <button style={{ flex: 1, justifyContent: "center" }} onClick={() => onAddHost(null)}>
          添加主机
        </button>
        <button
          style={{ position: "relative", padding: "5px 8px" }}
          onClick={onOpenCloudSync}
          title={backupReminderReason || "网盘备份与同步（已是最新）"}
        >
          <Cloud size={15} />
          {backupReminderReason && <span className="alert-red-badge">!</span>}
        </button>
        <button onClick={() => onCreateGroup(null)} title="新建顶级分组">
          <FolderPlus size={14} />
        </button>
      </div>
    </aside>
  );
};
