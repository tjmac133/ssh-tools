import React, { useEffect, useState } from "react";
import {
  ArrowUp,
  Download,
  File,
  FileArchive,
  FileCode,
  FileText,
  Folder,
  Image as ImageIcon,
  KeyRound,
  RefreshCw,
  Settings,
  Terminal as TerminalIcon,
  Upload,
  X
} from "lucide-react";
import { RemoteFileItem } from "../../shared/types";
import { formatBytes, getFileStyle } from "../utils/terminalHelpers";

interface FileBrowserPanelProps {
  tabId: string;
  isConnected: boolean;
  isLocal: boolean;
  currentDirectory: string;
  followTerminal: boolean;
  onToggleFollow: (v: boolean) => void;
  onDirectoryChange: (dir: string) => void;
  onClose: () => void;
}

export const FileBrowserPanel: React.FC<FileBrowserPanelProps> = ({
  tabId,
  isConnected,
  isLocal,
  currentDirectory,
  followTerminal,
  onToggleFollow,
  onDirectoryChange,
  onClose
}) => {
  const [pathDraft, setPathDraft] = useState(currentDirectory);
  const [items, setItems] = useState<RemoteFileItem[]>([]);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [status, setStatus] = useState<string | null>(null);

  // 在线文本编辑器
  const [editorPath, setEditorPath] = useState<string | null>(null);
  const [editorText, setEditorText] = useState("");
  const [editorDirty, setEditorDirty] = useState(false);

  const loadDir = async (dir: string) => {
    if (!isConnected) return;
    setLoading(true);
    setError(null);
    try {
      const res = await window.sshTools.listDirectory(tabId, dir);
      setItems(res.items);
      setPathDraft(res.resolvedPath);
      if (res.resolvedPath !== currentDirectory) {
        onDirectoryChange(res.resolvedPath);
      }
    } catch (e: any) {
      setError(`无法浏览目录：${e?.message || e}`);
    } finally {
      setLoading(false);
    }
  };

  useEffect(() => {
    setPathDraft(currentDirectory);
    if (isConnected) {
      loadDir(currentDirectory);
    }
  }, [tabId, currentDirectory, isConnected]);

  useEffect(() => {
    return window.sshTools.onTransferProgress(({ tabId: incomingId, action, fileName, done, total }) => {
      if (incomingId !== tabId) return;
      const pct = total > 0 ? Math.min(100, Math.round((done / total) * 100)) : 0;
      setStatus(`${action} ${fileName}：${pct}%（${formatBytes(done)} / ${formatBytes(total)}）`);
    });
  }, [tabId]);

  const goParent = () => {
    onToggleFollow(false);
    if (isLocal) {
      const sep = currentDirectory.includes("\\") ? "\\" : "/";
      const parts = currentDirectory.split(sep).filter(Boolean);
      if (parts.length <= 1) return;
      const parent = (currentDirectory.startsWith("/") ? "/" : "") + parts.slice(0, -1).join(sep);
      loadDir(parent);
    } else {
      const normalized = currentDirectory.replace(/\/+$/, "");
      const idx = normalized.lastIndexOf("/");
      loadDir(idx <= 0 ? "/" : normalized.slice(0, idx));
    }
  };

  const openItem = async (item: RemoteFileItem) => {
    if (item.isDirectory) {
      onToggleFollow(false);
      loadDir(item.path);
      return;
    }
    if (editorPath && editorDirty && editorPath !== item.path) {
      if (!window.confirm("当前打开的文件有未保存修改，确定放弃并打开新文件吗？")) return;
    }
    try {
      const text = await window.sshTools.readTextFile(tabId, item.path);
      setEditorPath(item.path);
      setEditorText(text);
      setEditorDirty(false);
      setError(null);
    } catch (e: any) {
      setError(e?.message || String(e));
    }
  };

  const saveEditor = async () => {
    if (!editorPath) return;
    try {
      await window.sshTools.writeTextFile(tabId, editorPath, editorText);
      setEditorDirty(false);
      setStatus(`已保存 ${editorPath.split(/[\\/]/).pop()}`);
      loadDir(currentDirectory);
    } catch (e: any) {
      setError(`保存失败：${e?.message || e}`);
    }
  };

  const handleUploadPick = async () => {
    const files = await window.sshTools.pickFiles({ title: "选择要上传的文件", multi: true });
    for (const f of files) {
      try {
        setStatus(`正在上传 ${f.split(/[\\/]/).pop()}…`);
        await window.sshTools.uploadFile(tabId, f, currentDirectory);
        setStatus(`已上传 ${f.split(/[\\/]/).pop()}`);
      } catch (e: any) {
        setError(`上传失败：${e?.message || e}`);
      }
    }
    if (files.length > 0) loadDir(currentDirectory);
  };

  const handleDownload = async (item: RemoteFileItem) => {
    const target = await window.sshTools.saveFile({ title: "选择下载保存位置", defaultName: item.name });
    if (!target) return;
    try {
      setStatus(`正在下载 ${item.name}…`);
      await window.sshTools.downloadFile(tabId, item.path, target);
      setStatus(`已下载到 ${target}`);
    } catch (e: any) {
      setError(`下载失败：${e?.message || e}`);
    }
  };

  const handleDrop: React.DragEventHandler<HTMLDivElement> = async (e) => {
    e.preventDefault();
    const dropped = Array.from(e.dataTransfer.files) as Array<File & { path?: string }>;
    for (const f of dropped) {
      if (!f.path) continue;
      try {
        setStatus(`正在上传 ${f.name}…`);
        await window.sshTools.uploadFile(tabId, f.path, currentDirectory);
        setStatus(`已上传 ${f.name}`);
      } catch (err: any) {
        setError(`上传失败：${err?.message || err}`);
      }
    }
    if (dropped.length > 0) loadDir(currentDirectory);
  };

  const renderFileIcon = (item: RemoteFileItem) => {
    const s = getFileStyle(item);
    const props = { size: 14, style: { color: s.color, flexShrink: 0 } };
    switch (s.kind) {
      case "folder": return <Folder {...props} />;
      case "cert": return <KeyRound {...props} />;
      case "archive": return <FileArchive {...props} />;
      case "log": return <FileText {...props} />;
      case "config": return <Settings {...props} />;
      case "script": return <TerminalIcon {...props} />;
      case "code": return <FileCode {...props} />;
      case "media": return <ImageIcon {...props} />;
      case "doc": return <FileText {...props} />;
      default: return <File {...props} />;
    }
  };

  return (
    <div
      style={{ display: "flex", flexDirection: "column", height: "100%", background: "var(--bg-panel)" }}
      onDragOver={(e) => e.preventDefault()}
      onDrop={handleDrop}
    >
      <div style={{ display: "flex", alignItems: "center", gap: 6, padding: 8, borderBottom: "1px solid var(--border)" }}>
        <button onClick={goParent} disabled={!isConnected} title="上级目录">
          <ArrowUp size={13} />
        </button>
        <input
          style={{ flex: 1, minWidth: 0 }}
          value={pathDraft}
          onChange={(e) => setPathDraft(e.target.value)}
          onKeyDown={(e) => {
            if (e.key === "Enter") {
              onToggleFollow(false);
              loadDir(pathDraft);
            }
          }}
        />
        <button onClick={() => loadDir(currentDirectory)} disabled={!isConnected} title="刷新">
          <RefreshCw size={13} />
        </button>
        <button onClick={handleUploadPick} disabled={!isConnected} title="上传文件">
          <Upload size={13} />
        </button>
        <button
          className={followTerminal ? "active" : ""}
          onClick={() => onToggleFollow(!followTerminal)}
          title="跟随终端当前目录"
        >
          跟随
        </button>
        <button className="ghost" onClick={onClose} title="收起文件目录">
          <X size={14} />
        </button>
      </div>

      {error && (
        <div style={{ padding: "6px 10px", fontSize: 12, color: "#f87171", borderBottom: "1px solid var(--border)" }}>
          {error}
        </div>
      )}

      <div style={{ flex: 1, overflowY: "auto" }}>
        {loading && <div style={{ padding: 12, color: "var(--text-secondary)" }}>正在读取目录…</div>}
        {!loading && items.length === 0 && (
          <div style={{ padding: 12, color: "var(--text-secondary)" }}>目录为空</div>
        )}
        {items.map((item) => {
          const style = getFileStyle(item);
          const hidden = item.name.startsWith(".");
          return (
            <div
              key={item.path}
              className="sidebar-row"
              style={{
                justifyContent: "space-between",
                padding: "5px 10px",
                opacity: hidden ? 0.72 : 1
              }}
              onDoubleClick={() => openItem(item)}
            >
              <div style={{ display: "flex", alignItems: "center", gap: 7, minWidth: 0, flex: 1 }}>
                {renderFileIcon(item)}
                <span
                  style={{
                    color: style.kind === "default" || style.kind === "doc" ? "var(--text-primary)" : style.color,
                    overflow: "hidden",
                    textOverflow: "ellipsis",
                    whiteSpace: "nowrap"
                  }}
                >
                  {item.name}
                </span>
              </div>
              <div style={{ display: "flex", alignItems: "center", gap: 8, flexShrink: 0 }}>
                <span style={{ fontSize: 11, color: "var(--text-secondary)" }}>{formatBytes(item.size)}</span>
                {!item.isDirectory && (
                  <button
                    className="ghost"
                    style={{ padding: "2px 4px" }}
                    onClick={(e) => {
                      e.stopPropagation();
                      handleDownload(item);
                    }}
                    title="下载到本地"
                  >
                    <Download size={12} />
                  </button>
                )}
              </div>
            </div>
          );
        })}
      </div>

      {editorPath && (
        <div style={{ height: 220, borderTop: "1px solid var(--border)", display: "flex", flexDirection: "column" }}>
          <div style={{ display: "flex", alignItems: "center", gap: 8, padding: "6px 8px", borderBottom: "1px solid var(--border)" }}>
            <span style={{ fontSize: 12, fontWeight: 600, overflow: "hidden", textOverflow: "ellipsis", whiteSpace: "nowrap", flex: 1 }}>
              {editorPath}
            </span>
            {editorDirty && <span style={{ fontSize: 11, color: "var(--warning)" }}>未保存</span>}
            <button className="primary" onClick={saveEditor} disabled={!editorDirty}>
              保存
            </button>
            <button
              className="ghost"
              onClick={() => {
                setEditorPath(null);
                setEditorText("");
                setEditorDirty(false);
              }}
            >
              关闭
            </button>
          </div>
          <textarea
            className="mono"
            style={{ flex: 1, resize: "none", border: "none", borderRadius: 0, padding: 8, fontSize: 12 }}
            value={editorText}
            onChange={(e) => {
              setEditorText(e.target.value);
              setEditorDirty(true);
            }}
          />
        </div>
      )}

      {status && (
        <div style={{ padding: "5px 10px", fontSize: 11, color: "var(--text-secondary)", borderTop: "1px solid var(--border)" }}>
          {status}
        </div>
      )}
    </div>
  );
};
