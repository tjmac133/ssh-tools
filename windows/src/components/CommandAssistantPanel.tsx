import React, { useEffect, useState } from "react";
import { Plus, Shield, ShieldCheck, Sparkles, Trash2, X } from "lucide-react";
import {
  AICommandSuggestion,
  BUILTIN_SNIPPETS,
  CommandSnippet,
  LLM_PROVIDER_PRESETS,
  LLMAPIProtocol,
  LLMCommandConfig,
  TerminalPreferencesSnapshot
} from "../../shared/types";
import { detectDangerWarning } from "../utils/terminalHelpers";

interface CommandAssistantPanelProps {
  isConnected: boolean;
  isLocal: boolean;
  currentDirectory: string;
  preferences: TerminalPreferencesSnapshot;
  onUpdatePreferences: (next: TerminalPreferencesSnapshot) => void;
  onInsertCommand: (command: string, execute: boolean) => void;
  onClose: () => void;
}

const PROTOCOL_OPTIONS: Array<{ value: LLMAPIProtocol; label: string }> = [
  { value: "openAIChatCompletions", label: "OpenAI Chat Completions 格式" },
  { value: "openAIResponses", label: "OpenAI Responses API 格式" },
  { value: "anthropicMessages", label: "Anthropic Messages 格式" }
];

export const CommandAssistantPanel: React.FC<CommandAssistantPanelProps> = ({
  isConnected,
  isLocal,
  currentDirectory,
  preferences,
  onUpdatePreferences,
  onInsertCommand,
  onClose
}) => {
  const [search, setSearch] = useState("");
  const [category, setCategory] = useState("全部");
  const [aiPrompt, setAiPrompt] = useState("");
  const [isQuerying, setIsQuerying] = useState(false);
  const [aiResults, setAiResults] = useState<AICommandSuggestion[]>([]);
  const [aiMsg, setAiMsg] = useState<string | null>(null);
  const [aiErr, setAiErr] = useState(false);
  const [showLLMModal, setShowLLMModal] = useState(false);
  const [showAddModal, setShowAddModal] = useState(false);

  const [draftTitle, setDraftTitle] = useState("");
  const [draftCmd, setDraftCmd] = useState("");
  const [draftCat, setDraftCat] = useState("自定义");
  const [draftDetail, setDraftDetail] = useState("");
  const [draftDanger, setDraftDanger] = useState(false);

  const llmConfig: LLMCommandConfig = preferences.llmConfig ?? {
    providerID: "openai",
    apiProtocol: "openAIChatCompletions",
    baseURL: "https://api.openai.com/v1",
    model: "gpt-4o-mini",
    allowAutoWriteToTerminal: false,
    autoExecuteAfterWrite: false
  };

  const allSnippets = [...preferences.customSnippets, ...BUILTIN_SNIPPETS];
  const categories = ["全部", ...Array.from(new Set(allSnippets.map((s) => s.category)))];
  const filtered = allSnippets.filter((s) => {
    if (category !== "全部" && s.category !== category) return false;
    if (!search.trim()) return true;
    const q = search.trim().toLowerCase();
    return s.title.toLowerCase().includes(q) || s.command.toLowerCase().includes(q) || s.detail.toLowerCase().includes(q);
  });

  const runAIQuery = async () => {
    const prompt = aiPrompt.trim();
    if (!prompt) return;
    if (!llmConfig.baseURL.trim() || !llmConfig.model.trim()) {
      setShowLLMModal(true);
      return;
    }
    setIsQuerying(true);
    setAiMsg("正在向大模型查询命令…");
    setAiErr(false);
    try {
      const results = await window.sshTools.aiQuery({
        prompt,
        osHint: isLocal ? "Windows（PowerShell 本地终端）" : "Linux / Unix 远端主机",
        currentDirectory,
        config: llmConfig
      });
      setAiResults(results);
      const first = results[0];
      if (first) {
        if (llmConfig.allowAutoWriteToTerminal) {
          if (first.isDangerous) {
            setAiErr(true);
            setAiMsg("检测到高危命令，已阻止自动写入，请核对后手动操作。");
          } else if (isConnected) {
            onInsertCommand(first.command, llmConfig.autoExecuteAfterWrite);
            setAiErr(false);
            setAiMsg(
              llmConfig.autoExecuteAfterWrite
                ? "已自动写入并执行首条命令。"
                : "已自动写入控制台（未回车，核对后按回车即可执行）。"
            );
          } else {
            setAiMsg(`已查到 ${results.length} 条命令（当前未连接，未自动写入）。`);
          }
        } else {
          setAiMsg(`已查到 ${results.length} 条命令，点击「填入」或开启自动写入授权。`);
        }
      }
    } catch (e: any) {
      setAiErr(true);
      setAiMsg(e?.message || String(e));
    } finally {
      setIsQuerying(false);
    }
  };

  const toggleAutoWrite = () => {
    if (llmConfig.allowAutoWriteToTerminal) {
      onUpdatePreferences({
        ...preferences,
        llmConfig: { ...llmConfig, allowAutoWriteToTerminal: false, autoExecuteAfterWrite: false }
      });
    } else if (
      window.confirm("确认授权 AI 自动写入控制台？\n开启后，大模型查到的非高危命令会自动写入当前控制台（默认不自动回车，高危命令始终拦截）。")
    ) {
      onUpdatePreferences({
        ...preferences,
        llmConfig: { ...llmConfig, allowAutoWriteToTerminal: true }
      });
    }
  };

  const executeWithGuard = (command: string, isDangerous: boolean, detail: string) => {
    if (isDangerous || detectDangerWarning(command)) {
      if (!window.confirm(`高危命令确认：\n${command}\n\n${detail || "请确认执行风险"}\n\n确定要直接执行吗？`)) {
        return;
      }
    }
    onInsertCommand(command, true);
  };

  return (
    <div style={{ display: "flex", flexDirection: "column", height: "100%", background: "var(--bg-panel)" }}>
      <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", padding: 8, borderBottom: "1px solid var(--border)" }}>
        <span style={{ fontWeight: 600 }}>命令助手</span>
        <div style={{ display: "flex", gap: 4 }}>
          <button className="ghost" onClick={() => setShowLLMModal(true)} title="配置大模型与自动写入授权">
            <Sparkles size={14} />
          </button>
          <button className="ghost" onClick={() => setShowAddModal(true)} title="添加自定义命令">
            <Plus size={14} />
          </button>
          <button className="ghost" onClick={onClose} title="收起命令面板">
            <X size={14} />
          </button>
        </div>
      </div>

      {/* AI 查命令区块 */}
      <div style={{ padding: 8, borderBottom: "1px solid var(--border)", display: "flex", flexDirection: "column", gap: 6 }}>
        <div style={{ display: "flex", gap: 6 }}>
          <input
            style={{ flex: 1, minWidth: 0 }}
            placeholder="问 AI：如“查找大于100M的日志”"
            value={aiPrompt}
            onChange={(e) => setAiPrompt(e.target.value)}
            onKeyDown={(e) => e.key === "Enter" && runAIQuery()}
            disabled={isQuerying}
          />
          <button className="primary" onClick={runAIQuery} disabled={isQuerying || !aiPrompt.trim()}>
            {isQuerying ? "查询中…" : "查命令"}
          </button>
        </div>
        <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between" }}>
          <button className="ghost" style={{ padding: "2px 4px", fontSize: 11 }} onClick={toggleAutoWrite}>
            {llmConfig.allowAutoWriteToTerminal ? (
              <ShieldCheck size={13} color="#22c55e" />
            ) : (
              <Shield size={13} color="#94a3b8" />
            )}
            <span>{llmConfig.allowAutoWriteToTerminal ? "自动写入：已授权" : "自动写入：未授权"}</span>
          </button>
          <button className="ghost" style={{ padding: "2px 4px", fontSize: 11, color: "#60a5fa" }} onClick={() => setShowLLMModal(true)}>
            {llmConfig.model || "配置大模型…"}
          </button>
        </div>
        {aiMsg && (
          <div style={{ fontSize: 11, color: aiErr ? "#f87171" : "#4ade80" }}>{aiMsg}</div>
        )}
      </div>

      {/* 常用命令搜索与分类 */}
      <div style={{ padding: 8, borderBottom: "1px solid var(--border)", display: "flex", flexDirection: "column", gap: 6 }}>
        <input placeholder="搜索常用命令或用途…" value={search} onChange={(e) => setSearch(e.target.value)} />
        <div style={{ display: "flex", gap: 4, overflowX: "auto" }}>
          {categories.map((c) => (
            <button key={c} className={category === c ? "active" : ""} style={{ padding: "3px 8px", flexShrink: 0 }} onClick={() => setCategory(c)}>
              {c}
            </button>
          ))}
        </div>
      </div>

      <div style={{ flex: 1, overflowY: "auto", padding: 8, display: "flex", flexDirection: "column", gap: 8 }}>
        {aiResults.length > 0 && (
          <>
            <div style={{ display: "flex", justifyContent: "space-between", fontSize: 11, color: "var(--text-secondary)" }}>
              <span>AI 查询结果</span>
              <button className="ghost" style={{ padding: 0, fontSize: 11 }} onClick={() => { setAiResults([]); setAiMsg(null); }}>
                清空
              </button>
            </div>
            {aiResults.map((item) => (
              <div key={item.id} className="form-card" style={{ borderColor: "rgba(59,130,246,0.35)" }}>
                <div style={{ display: "flex", alignItems: "center", gap: 6 }}>
                  <Sparkles size={12} color="#60a5fa" />
                  <span style={{ fontWeight: 600, fontSize: 12 }}>AI 建议</span>
                  {item.isDangerous && <span className="badge-pill" style={{ color: "#f87171", background: "rgba(239,68,68,0.18)" }}>高危</span>}
                </div>
                <div className="mono" style={{ fontSize: 12, padding: 6, background: "rgba(59,130,246,0.1)", borderRadius: 5, wordBreak: "break-all" }}>
                  {item.command}
                </div>
                {item.explanation && <div style={{ fontSize: 11, color: "var(--text-secondary)" }}>{item.explanation}</div>}
                {item.warning && <div style={{ fontSize: 11, color: "#f87171" }}>{item.warning}</div>}
                <div style={{ display: "flex", gap: 6 }}>
                  <button disabled={!isConnected} onClick={() => onInsertCommand(item.command, false)}>填入</button>
                  <button disabled={!isConnected} onClick={() => executeWithGuard(item.command, item.isDangerous, item.warning || item.explanation)}>执行</button>
                  <div style={{ flex: 1 }} />
                  <button
                    onClick={() => {
                      const snippet: CommandSnippet = {
                        id: crypto.randomUUID(),
                        title: aiPrompt.trim().slice(0, 24) || "AI 命令",
                        command: item.command,
                        category: "AI 收藏",
                        detail: item.explanation,
                        isDangerous: item.isDangerous,
                        isBuiltIn: false
                      };
                      onUpdatePreferences({
                        ...preferences,
                        customSnippets: [snippet, ...preferences.customSnippets]
                      });
                      setAiMsg("已收藏到常用命令。");
                      setAiErr(false);
                    }}
                  >
                    收藏
                  </button>
                </div>
              </div>
            ))}
          </>
        )}

        {filtered.map((s) => (
          <div key={s.id} className="form-card">
            <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between" }}>
              <div style={{ display: "flex", alignItems: "center", gap: 6 }}>
                <span style={{ fontWeight: 600 }}>{s.title}</span>
                {s.isDangerous && <span className="badge-pill" style={{ color: "#f87171", background: "rgba(239,68,68,0.18)" }}>高危</span>}
              </div>
              {!s.isBuiltIn && (
                <button
                  className="ghost"
                  style={{ padding: 2 }}
                  onClick={() =>
                    onUpdatePreferences({
                      ...preferences,
                      customSnippets: preferences.customSnippets.filter((x) => x.id !== s.id)
                    })
                  }
                >
                  <Trash2 size={12} />
                </button>
              )}
            </div>
            <div className="mono" style={{ fontSize: 12, padding: 6, background: "rgba(255,255,255,0.05)", borderRadius: 5, wordBreak: "break-all" }}>
              {s.command}
            </div>
            {s.detail && <div style={{ fontSize: 11, color: "var(--text-secondary)" }}>{s.detail}</div>}
            <div style={{ display: "flex", alignItems: "center", gap: 6 }}>
              <button disabled={!isConnected} onClick={() => onInsertCommand(s.command, false)}>填入</button>
              <button disabled={!isConnected} onClick={() => executeWithGuard(s.command, s.isDangerous, s.detail)}>执行</button>
              <div style={{ flex: 1 }} />
              <span style={{ fontSize: 11, color: "var(--text-secondary)" }}>{s.category}</span>
            </div>
          </div>
        ))}
      </div>

      {showLLMModal && (
        <LLMConfigModal
          config={llmConfig}
          onClose={() => setShowLLMModal(false)}
          onSave={(next) => {
            onUpdatePreferences({ ...preferences, llmConfig: next });
            setShowLLMModal(false);
          }}
        />
      )}

      {showAddModal && (
        <div className="modal-backdrop">
          <div className="modal-card" style={{ width: 440 }}>
            <h3>添加常用命令</h3>
            <div className="form-card">
              <div className="form-row">
                <span className="form-label">名称</span>
                <input className="form-control" value={draftTitle} onChange={(e) => setDraftTitle(e.target.value)} />
              </div>
              <div className="form-row">
                <span className="form-label">命令内容</span>
                <input className="form-control" value={draftCmd} onChange={(e) => setDraftCmd(e.target.value)} />
              </div>
              <div className="form-row">
                <span className="form-label">分类</span>
                <input className="form-control" value={draftCat} onChange={(e) => setDraftCat(e.target.value)} />
              </div>
              <div className="form-row">
                <span className="form-label">用途说明</span>
                <input className="form-control" value={draftDetail} onChange={(e) => setDraftDetail(e.target.value)} />
              </div>
              <label style={{ display: "flex", alignItems: "center", gap: 6, marginLeft: 94 }}>
                <input type="checkbox" checked={draftDanger} onChange={(e) => setDraftDanger(e.target.checked)} />
                标记为高危命令（执行前二次确认）
              </label>
            </div>
            <div style={{ display: "flex", justifyContent: "flex-end", gap: 8 }}>
              <button onClick={() => setShowAddModal(false)}>取消</button>
              <button
                className="primary"
                disabled={!draftTitle.trim() || !draftCmd.trim()}
                onClick={() => {
                  const snippet: CommandSnippet = {
                    id: crypto.randomUUID(),
                    title: draftTitle.trim(),
                    command: draftCmd.trim(),
                    category: draftCat.trim() || "自定义",
                    detail: draftDetail.trim(),
                    isDangerous: draftDanger,
                    isBuiltIn: false
                  };
                  onUpdatePreferences({
                    ...preferences,
                    customSnippets: [snippet, ...preferences.customSnippets]
                  });
                  setDraftTitle("");
                  setDraftCmd("");
                  setDraftDetail("");
                  setDraftDanger(false);
                  setShowAddModal(false);
                }}
              >
                保存
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
};

const LLMConfigModal: React.FC<{
  config: LLMCommandConfig;
  onClose: () => void;
  onSave: (next: LLMCommandConfig) => void;
}> = ({ config, onClose, onSave }) => {
  const [providerID, setProviderID] = useState(config.providerID || "openai");
  const [apiProtocol, setApiProtocol] = useState<LLMAPIProtocol>(config.apiProtocol || "openAIChatCompletions");
  const [baseURL, setBaseURL] = useState(config.baseURL);
  const [model, setModel] = useState(config.model);
  const [apiKey, setApiKey] = useState("");
  const [hasSavedKey, setHasSavedKey] = useState(false);
  const [allowAutoWrite, setAllowAutoWrite] = useState(config.allowAutoWriteToTerminal);
  const [autoExecute, setAutoExecute] = useState(config.autoExecuteAfterWrite);
  const [testMsg, setTestMsg] = useState<string | null>(null);
  const [testOK, setTestOK] = useState(false);
  const [testing, setTesting] = useState(false);

  useEffect(() => {
    window.sshTools.aiHasApiKey().then(setHasSavedKey);
  }, []);

  const currentPreset = LLM_PROVIDER_PRESETS.find((p) => p.id === providerID);

  const previewEndpoint = (() => {
    let trimmed = baseURL.trim().replace(/\/+$/, "");
    if (!trimmed) return "请输入有效的 http:// 或 https:// 地址";
    if (apiProtocol === "openAIChatCompletions" && !trimmed.endsWith("/chat/completions")) trimmed += "/chat/completions";
    if (apiProtocol === "openAIResponses" && !trimmed.endsWith("/responses")) trimmed += "/responses";
    if (apiProtocol === "anthropicMessages" && !trimmed.endsWith("/messages")) {
      trimmed += trimmed.endsWith("/v1") ? "/messages" : "/v1/messages";
    }
    return trimmed;
  })();

  const handleTest = async () => {
    setTesting(true);
    setTestMsg("正在测试模型连接…");
    setTestOK(false);
    try {
      const items = await window.sshTools.aiQuery({
        prompt: "查看当前目录文件列表",
        osHint: "Windows",
        currentDirectory: "~",
        config: {
          providerID,
          apiProtocol,
          baseURL: baseURL.trim(),
          model: model.trim(),
          allowAutoWriteToTerminal: allowAutoWrite,
          autoExecuteAfterWrite: autoExecute
        },
        apiKey: apiKey.trim() || null
      });
      setTestOK(true);
      setTestMsg(`模型连接成功（示例返回：${items[0]?.command || "ls"}）。`);
    } catch (e: any) {
      setTestOK(false);
      setTestMsg(`测试失败：${e?.message || e}`);
    } finally {
      setTesting(false);
    }
  };

  const handleSave = async () => {
    if (apiKey.trim()) {
      await window.sshTools.aiSaveApiKey(apiKey.trim());
    }
    onSave({
      providerID,
      apiProtocol,
      baseURL: baseURL.trim(),
      model: model.trim(),
      allowAutoWriteToTerminal: allowAutoWrite,
      autoExecuteAfterWrite: allowAutoWrite ? autoExecute : false
    });
  };

  return (
    <div className="modal-backdrop">
      <div className="modal-card">
        <div>
          <h2 style={{ fontSize: 18 }}>大模型命令查询配置</h2>
          <p style={{ fontSize: 12, color: "var(--text-secondary)", marginTop: 4 }}>
            选择内置模型供应商或完全自定义接口地址与协议，API Key 仅使用本机 DPAPI 加密保存。
          </p>
        </div>

        <div className="form-card">
          <div className="form-row">
            <span className="form-label">模型供应商</span>
            <div className="form-control">
              <select
                value={providerID}
                onChange={(e) => {
                  const id = e.target.value;
                  setProviderID(id);
                  const preset = LLM_PROVIDER_PRESETS.find((p) => p.id === id);
                  if (preset && id !== "custom") {
                    setApiProtocol(preset.apiProtocol);
                    setBaseURL(preset.baseURL);
                    setModel(preset.defaultModel);
                  }
                }}
              >
                {LLM_PROVIDER_PRESETS.map((p) => (
                  <option key={p.id} value={p.id}>{p.name}</option>
                ))}
              </select>
            </div>
          </div>

          <div className="form-row">
            <span className="form-label">接口协议</span>
            <div className="form-control">
              <select value={apiProtocol} onChange={(e) => setApiProtocol(e.target.value as LLMAPIProtocol)}>
                {PROTOCOL_OPTIONS.map((o) => (
                  <option key={o.value} value={o.value}>{o.label}</option>
                ))}
              </select>
            </div>
          </div>

          <div className="form-row">
            <span className="form-label">接口地址</span>
            <div className="form-control">
              <input value={baseURL} onChange={(e) => setBaseURL(e.target.value)} placeholder="https://api.openai.com/v1" />
              <span style={{ fontSize: 11, color: "var(--text-secondary)", wordBreak: "break-all" }}>
                请求地址：{previewEndpoint}
              </span>
            </div>
          </div>

          <div className="form-row">
            <span className="form-label">模型名称</span>
            <div className="form-control">
              <div style={{ display: "flex", gap: 6 }}>
                <input style={{ flex: 1 }} value={model} onChange={(e) => setModel(e.target.value)} placeholder="如 gpt-4o-mini" />
                {currentPreset && currentPreset.suggestedModels.length > 0 && (
                  <select
                    style={{ width: 140 }}
                    value=""
                    onChange={(e) => { if (e.target.value) setModel(e.target.value); }}
                  >
                    <option value="">常用模型…</option>
                    {currentPreset.suggestedModels.map((m) => (
                      <option key={m} value={m}>{m}</option>
                    ))}
                  </select>
                )}
              </div>
            </div>
          </div>

          <div className="form-row">
            <span className="form-label">API Key</span>
            <div className="form-control">
              <input
                type="password"
                value={apiKey}
                onChange={(e) => setApiKey(e.target.value)}
                placeholder={hasSavedKey ? "已保存（留空沿用，或输入新 Key 覆盖）" : "输入 API Key（本机 Ollama 可留空）"}
              />
              {hasSavedKey && (
                <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", fontSize: 11 }}>
                  <span style={{ color: "#4ade80" }}>✓ 已安全保存在本机</span>
                  <button
                    className="danger"
                    style={{ padding: "2px 6px", fontSize: 11 }}
                    onClick={async () => {
                      await window.sshTools.aiClearApiKey();
                      setHasSavedKey(false);
                    }}
                  >
                    清除 Key
                  </button>
                </div>
              )}
            </div>
          </div>
        </div>

        <div className="form-card">
          <div style={{ fontWeight: 600 }}>控制台自动写入授权</div>
          <label style={{ display: "flex", alignItems: "center", gap: 8 }}>
            <input type="checkbox" checked={allowAutoWrite} onChange={(e) => setAllowAutoWrite(e.target.checked)} />
            授权：查询到非高危命令后自动写入控制台
          </label>
          <label style={{ display: "flex", alignItems: "center", gap: 8, opacity: allowAutoWrite ? 1 : 0.5 }}>
            <input type="checkbox" disabled={!allowAutoWrite} checked={autoExecute} onChange={(e) => setAutoExecute(e.target.checked)} />
            写入后自动回车执行（高危命令始终拦截）
          </label>
        </div>

        {testMsg && <div style={{ fontSize: 12, color: testOK ? "#4ade80" : "#f87171" }}>{testMsg}</div>}

        <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between" }}>
          <button onClick={handleTest} disabled={testing || !baseURL.trim() || !model.trim()}>
            {testing ? "测试中…" : "测试模型"}
          </button>
          <div style={{ display: "flex", gap: 8 }}>
            <button onClick={onClose}>取消</button>
            <button className="primary" onClick={handleSave}>保存</button>
          </div>
        </div>
      </div>
    </div>
  );
};
