import React, { useEffect, useMemo, useState } from "react";
import {
  Archive,
  ArrowUp,
  Copy,
  Download,
  Edit3,
  File,
  FileArchive,
  FileCode,
  FilePlus,
  FileText,
  Folder,
  FolderPlus,
  Image as ImageIcon,
  KeyRound,
  PackagePlus,
  RefreshCw,
  Settings,
  Shield,
  Terminal as TerminalIcon,
  Trash2,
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

  // 多选与跨目录打包清单
  const [selectedPaths, setSelectedPaths] = useState<Set<string>>(new Set());
  const [stagedItems, setStagedItems] = useState<RemoteFileItem[]>([]);
  const [showStagingList, setShowStagingList] = useState(false);
  const [archiveModal, setArchiveModal] = useState<{
    items: RemoteFileItem[];
    clearStaging: boolean;
    name: string;
    format: "tar.gz" | "zip";
  } | null>(null);
  const [archiving, setArchiving] = useState(false);

  const selectedItems = useMemo(
    () => items.filter((item) => selectedPaths.has(item.path)),
    [items, selectedPaths]
  );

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
      setSelectedPaths(new Set());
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

  const handleCreateFolder = async () => {
    const name = window.prompt("新建文件夹名称：");
    if (!name?.trim()) return;
    try {
      await window.sshTools.createDirectory(tabId, currentDirectory, name.trim());
      setStatus(`已新建文件夹：${name.trim()}`);
      loadDir(currentDirectory);
    } catch (e: any) {
      setError(`新建文件夹失败：${e?.message || e}`);
    }
  };

  const handleCreateFile = async () => {
    const name = window.prompt("新建空白文件名称：");
    if (!name?.trim()) return;
    try {
      await window.sshTools.createFile(tabId, currentDirectory, name.trim());
      setStatus(`已新建文件：${name.trim()}`);
      loadDir(currentDirectory);
    } catch (e: any) {
      setError(`新建文件失败：${e?.message || e}`);
    }
  };

  const handleRename = async (item: RemoteFileItem) => {
    const nextName = window.prompt(`重命名「${item.name}」：`, item.name);
    if (!nextName?.trim() || nextName.trim() === item.name) return;
    try {
      const newPath = await window.sshTools.renameEntry(tabId, item.path, nextName.trim());
      if (editorPath === item.path) setEditorPath(newPath);
      setStatus(`已重命名为 ${nextName.trim()}`);
      loadDir(currentDirectory);
    } catch (e: any) {
      setError(`重命名失败：${e?.message || e}`);
    }
  };

  const handleDelete = async (item: RemoteFileItem) => {
    const msg = item.isDirectory
      ? `确定要递归删除文件夹「${item.name}」及其内部全部内容吗？此操作不可撤销。`
      : `确定要永久删除文件「${item.name}」吗？此操作不可撤销。`;
    if (!window.confirm(msg)) return;
    try {
      await window.sshTools.deleteEntry(tabId, item.path, item.isDirectory);
      if (editorPath === item.path) {
        setEditorPath(null);
        setEditorText("");
        setEditorDirty(false);
      }
      setStatus(`已删除 ${item.name}`);
      loadDir(currentDirectory);
    } catch (e: any) {
      setError(`删除失败：${e?.message || e}`);
    }
  };

  const handleChmod = async (item: RemoteFileItem) => {
    const defaultOctal = item.permissions ? (item.permissions & 0o777).toString(8) : (item.isDirectory ? "755" : "644");
    const octal = window.prompt(`修改「${item.name}」权限（八进制，如 755 / 644 / 600）：`, defaultOctal);
    if (!octal?.trim()) return;
    try {
      await window.sshTools.chmodEntry(tabId, item.path, octal.trim());
      setStatus(`已将 ${item.name} 权限修改为 ${octal.trim()}`);
      loadDir(currentDirectory);
    } catch (e: any) {
      setError(`修改权限失败：${e?.message || e}`);
    }
  };

  const handleCopyPath = (item: RemoteFileItem) => {
    navigator.clipboard.writeText(item.path).catch(() => {});
    setStatus(`已复制路径：${item.path}`);
  };

  const toggleSelectItem = (item: RemoteFileItem, e?: React.MouseEvent) => {
    setSelectedPaths((prev) => {
      const next = new Set(prev);
      if (e && !e.ctrlKey && !e.metaKey && !e.shiftKey) {
        if (next.size === 1 && next.has(item.path)) {
          next.clear();
        } else {
          next.clear();
          next.add(item.path);
        }
        return next;
      }
      if (next.has(item.path)) next.delete(item.path);
      else next.add(item.path);
      return next;
    });
  };

  const stageItemsForArchive = (targets: RemoteFileItem[]) => {
    if (!targets.length) return;
    setStagedItems((prev) => {
      const existing = new Set(prev.map((x) => x.path));
      const additions = targets.filter((t) => !existing.has(t.path));
      const next = [...prev, ...additions];
      setStatus(
        additions.length > 0
          ? `已加入打包清单（新增 ${additions.length} 项，共 ${next.length} 项）`
          : `所选项目已在打包清单中（共 ${next.length} 项）`
      );
      return next;
    });
  };

  const openArchiveModal = (targets: RemoteFileItem[], clearStaging: boolean) => {
    if (!targets.length) return;
    const now = new Date();
    const pad = (n: number) => String(n).padStart(2, "0");
    const stamp = `${now.getFullYear()}${pad(now.getMonth() + 1)}${pad(now.getDate())}-${pad(now.getHours())}${pad(now.getMinutes())}${pad(now.getSeconds())}`;
    const baseName = targets.length === 1 ? targets[0].name : `archive-${stamp}`;
    setArchiveModal({
      items: targets,
      clearStaging,
      name: `${baseName}.tar.gz`,
      format: "tar.gz"
    });
  };

  const runArchive = async () => {
    if (!archiveModal) return;
    setArchiving(true);
    setError(null);
    setStatus(`正在打包 ${archiveModal.name}（共 ${archiveModal.items.length} 项）…`);
    try {
      await window.sshTools.createArchive(
        tabId,
        archiveModal.items.map((x) => x.path),
        currentDirectory,
        archiveModal.name,
        archiveModal.format
      );
      if (archiveModal.clearStaging) {
        setStagedItems([]);
        setShowStagingList(false);
      }
      setStatus(`已生成压缩包：${archiveModal.name}（含 ${archiveModal.items.length} 项）`);
      setArchiveModal(null);
      loadDir(currentDirectory);
    } catch (e: any) {
      setError(`打包失败：${e?.message || e}`);
    } finally {
      setArchiving(false);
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
    if (item.isDirectory) {
      const destDir = await window.sshTools.pickDirectory({ title: `选择「${item.name}」的保存目录` });
      if (!destDir) return;
      try {
        setStatus(`正在递归扫描并下载目录 ${item.name}…`);
        const res = await window.sshTools.downloadDirectory(tabId, item.path, destDir);
        setStatus(`已下载目录 ${item.name}（共 ${res.files} 个文件）到 ${res.targetDir}`);
      } catch (e: any) {
        setError(`目录下载失败：${e?.message || e}`);
      }
      return;
    }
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
        <button onClick={handleCreateFolder} disabled={!isConnected} title="新建文件夹">
          <FolderPlus size={13} />
        </button>
        <button onClick={handleCreateFile} disabled={!isConnected} title="新建文件">
          <FilePlus size={13} />
        </button>
        <button
          onClick={() => stageItemsForArchive(selectedItems)}
          disabled={!isConnected || selectedItems.length === 0}
          title="将当前选中项加入跨目录打包清单"
        >
          <PackagePlus size={13} />
        </button>
        <button
          onClick={() =>
            selectedItems.length > 0
              ? openArchiveModal(selectedItems, false)
              : openArchiveModal(stagedItems, true)
          }
          disabled={!isConnected || (selectedItems.length === 0 && stagedItems.length === 0)}
          title="快速压缩所选项目或跨目录打包清单"
        >
          <Archive size={13} />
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
          const isSelected = selectedPaths.has(item.path);
          const isStaged = stagedItems.some((s) => s.path === item.path);
          return (
            <div
              key={item.path}
              className={`sidebar-row ${isSelected ? "selected" : ""}`}
              style={{
                justifyContent: "space-between",
                padding: "5px 10px",
                opacity: hidden ? 0.72 : 1
              }}
              onClick={(e) => toggleSelectItem(item, e)}
              onDoubleClick={() => openItem(item)}
            >
              <div style={{ display: "flex", alignItems: "center", gap: 7, minWidth: 0, flex: 1 }}>
                <input
                  type="checkbox"
                  checked={isSelected}
                  onClick={(e) => e.stopPropagation()}
                  onChange={() => toggleSelectItem(item)}
                  style={{ width: "auto", margin: 0 }}
                  title="多选"
                />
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
                {isStaged && (
                  <span title="已在跨目录打包清单中" style={{ color: "#f59e0b", display: "inline-flex" }}>
                    <Archive size={11} />
                  </span>
                )}
              </div>
              <div style={{ display: "flex", alignItems: "center", gap: 4, flexShrink: 0 }}>
                <span style={{ fontSize: 11, color: "var(--text-secondary)", marginRight: 4 }}>{formatBytes(item.size)}</span>
                <button
                  className="ghost"
                  style={{ padding: "2px 4px" }}
                  onClick={(e) => { e.stopPropagation(); stageItemsForArchive([item]); }}
                  title="加入跨目录打包清单"
                >
                  <PackagePlus size={12} />
                </button>
                <button
                  className="ghost"
                  style={{ padding: "2px 4px" }}
                  onClick={(e) => { e.stopPropagation(); handleDownload(item); }}
                  title={item.isDirectory ? "递归下载文件夹到本地" : "下载到本地"}
                >
                  <Download size={12} />
                </button>
                <button
                  className="ghost"
                  style={{ padding: "2px 4px" }}
                  onClick={(e) => { e.stopPropagation(); handleRename(item); }}
                  title="重命名"
                >
                  <Edit3 size={12} />
                </button>
                <button
                  className="ghost"
                  style={{ padding: "2px 4px" }}
                  onClick={(e) => { e.stopPropagation(); handleChmod(item); }}
                  title="修改权限 (chmod)"
                >
                  <Shield size={12} />
                </button>
                <button
                  className="ghost"
                  style={{ padding: "2px 4px" }}
                  onClick={(e) => { e.stopPropagation(); handleCopyPath(item); }}
                  title="复制完整路径"
                >
                  <Copy size={12} />
                </button>
                <button
                  className="ghost"
                  style={{ padding: "2px 4px", color: "#f87171" }}
                  onClick={(e) => { e.stopPropagation(); handleDelete(item); }}
                  title="删除"
                >
                  <Trash2 size={12} />
                </button>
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

      {stagedItems.length > 0 && (
        <div style={{ borderTop: "1px solid var(--border)", background: "rgba(245, 158, 11, 0.10)" }}>
          <div style={{ display: "flex", alignItems: "center", gap: 6, padding: "5px 10px", fontSize: 12 }}>
            <Archive size={13} color="#f59e0b" />
            <span style={{ flex: 1, overflow: "hidden", textOverflow: "ellipsis", whiteSpace: "nowrap" }}>
              跨目录打包清单：{stagedItems.length} 项（
              {new Set(stagedItems.map((x) => x.path.replace(/[\\/][^\\/]+$/, ""))).size} 个目录）
            </span>
            <button className="ghost" style={{ fontSize: 11, padding: "2px 6px" }} onClick={() => setShowStagingList((v) => !v)}>
              {showStagingList ? "收起" : "查看"}
            </button>
            <button
              className="ghost"
              style={{ fontSize: 11, padding: "2px 6px" }}
              onClick={() => {
                setStagedItems([]);
                setShowStagingList(false);
              }}
            >
              清空
            </button>
            <button
              className="primary"
              style={{ fontSize: 11, padding: "2px 8px" }}
              onClick={() => openArchiveModal(stagedItems, true)}
            >
              打包压缩…
            </button>
          </div>
          {showStagingList && (
            <div style={{ maxHeight: 130, overflowY: "auto", padding: "0 10px 6px 10px", display: "flex", flexDirection: "column", gap: 3 }}>
              {stagedItems.map((it) => (
                <div key={it.path} style={{ display: "flex", alignItems: "center", gap: 6, fontSize: 11 }}>
                  <span className="mono" style={{ flex: 1, overflow: "hidden", textOverflow: "ellipsis", whiteSpace: "nowrap" }}>
                    {it.path}
                  </span>
                  <button
                    className="ghost"
                    style={{ padding: 1 }}
                    onClick={() => setStagedItems((prev) => prev.filter((x) => x.path !== it.path))}
                    title="移出清单"
                  >
                    <X size={11} />
                  </button>
                </div>
              ))}
            </div>
          )}
        </div>
      )}

      {archiveModal && (
        <div className="modal-backdrop">
          <div className="modal-card" style={{ width: 440 }}>
            <h3>创建压缩包</h3>
            <div style={{ fontSize: 12, color: "var(--text-secondary)" }}>输出目录：{currentDirectory}</div>
            <div style={{ display: "flex", gap: 8 }}>
              {(["tar.gz", "zip"] as const).map((fmt) => (
                <button
                  key={fmt}
                  className={archiveModal.format === fmt ? "primary" : ""}
                  onClick={() => {
                    const stripped = archiveModal.name.replace(/\.(tar\.gz|zip)$/i, "");
                    setArchiveModal({ ...archiveModal, format: fmt, name: `${stripped}.${fmt}` });
                  }}
                >
                  .{fmt} {fmt === "tar.gz" ? "（推荐）" : ""}
                </button>
              ))}
            </div>
            <input
              value={archiveModal.name}
              onChange={(e) => setArchiveModal({ ...archiveModal, name: e.target.value })}
              placeholder="输入压缩包文件名"
            />
            <div style={{ fontSize: 12, color: "var(--text-secondary)" }}>
              包含项目（{archiveModal.items.length} 项，自动保留跨目录相对层级）：
            </div>
            <div
              className="mono"
              style={{
                maxHeight: 140,
                overflowY: "auto",
                padding: 8,
                borderRadius: 6,
                background: "rgba(255,255,255,0.05)",
                fontSize: 11,
                display: "flex",
                flexDirection: "column",
                gap: 3
              }}
            >
              {archiveModal.items.map((it) => (
                <div key={it.path} style={{ overflow: "hidden", textOverflow: "ellipsis", whiteSpace: "nowrap" }}>
                  {it.isDirectory ? "📁 " : "📄 "}
                  {it.path}
                </div>
              ))}
            </div>
            <div style={{ display: "flex", justifyContent: "flex-end", gap: 8 }}>
              <button onClick={() => setArchiveModal(null)} disabled={archiving}>
                取消
              </button>
              <button
                className="primary"
                onClick={runArchive}
                disabled={archiving || !archiveModal.name.trim()}
              >
                {archiving ? "正在打包…" : "开始打包"}
              </button>
            </div>
          </div>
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
