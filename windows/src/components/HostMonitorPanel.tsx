import React, { useEffect, useState } from "react";
import { RefreshCw, X } from "lucide-react";
import { HostMonitorSnapshot } from "../../shared/types";

interface HostMonitorPanelProps {
  tabId: string;
  isConnected: boolean;
  onClose: () => void;
}

export const HostMonitorPanel: React.FC<HostMonitorPanelProps> = ({ tabId, isConnected, onClose }) => {
  const [snapshot, setSnapshot] = useState<HostMonitorSnapshot | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [loading, setLoading] = useState(false);

  const collect = async () => {
    if (!isConnected) return;
    setLoading(true);
    try {
      const data = await window.sshTools.collectHostMonitor(tabId);
      setSnapshot(data);
      setError(null);
    } catch (e: any) {
      setError(`无法读取系统信息：${e?.message || e}`);
    } finally {
      setLoading(false);
    }
  };

  useEffect(() => {
    if (!isConnected) return;
    collect();
    const timer = setInterval(collect, 5000);
    return () => clearInterval(timer);
  }, [tabId, isConnected]);

  const metric = (label: string, value: string) => (
    <div style={{ display: "flex", flexDirection: "column", gap: 4 }}>
      <span style={{ fontSize: 11, color: "var(--text-secondary)" }}>{label}</span>
      <pre
        className="mono"
        style={{
          whiteSpace: "pre-wrap",
          wordBreak: "break-word",
          fontSize: 12,
          background: "rgba(255,255,255,0.03)",
          padding: 8,
          borderRadius: 6
        }}
      >
        {value || "—"}
      </pre>
    </div>
  );

  return (
    <div style={{ display: "flex", flexDirection: "column", height: "100%", background: "var(--bg-panel)" }}>
      <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", padding: 8, borderBottom: "1px solid var(--border)" }}>
        <span style={{ fontWeight: 600 }}>系统信息</span>
        <div style={{ display: "flex", alignItems: "center", gap: 6 }}>
          <button onClick={collect} disabled={!isConnected || loading}>
            <RefreshCw size={12} /> 刷新
          </button>
          <button className="ghost" onClick={onClose} title="收起系统信息">
            <X size={14} />
          </button>
        </div>
      </div>

      {error && <div style={{ padding: 10, color: "#f87171", fontSize: 12 }}>{error}</div>}

      <div style={{ flex: 1, overflowY: "auto", padding: 10, display: "flex", flexDirection: "column", gap: 10 }}>
        {snapshot ? (
          <>
            {metric("系统", snapshot.osText)}
            {metric("运行时间", snapshot.uptimeText)}
            {metric("负载", snapshot.loadText)}
            {metric("CPU", snapshot.cpuText)}
            {metric("内存", snapshot.memoryText)}
            {metric("磁盘", snapshot.diskText)}
            {metric("网络", snapshot.networkText)}
            <span style={{ fontSize: 11, color: "var(--text-secondary)" }}>
              采集时间：{new Date(snapshot.collectedAt).toLocaleTimeString()}
            </span>
          </>
        ) : (
          <div style={{ color: "var(--text-secondary)" }}>
            {isConnected ? "正在读取系统运行情况…" : "连接成功后可查看系统运行情况。"}
          </div>
        )}
      </div>
    </div>
  );
};
