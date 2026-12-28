import React, { useEffect, useRef } from "react";
import { Terminal } from "@xterm/xterm";
import { FitAddon } from "@xterm/addon-fit";
import { WebLinksAddon } from "@xterm/addon-web-links";
import {
  CommandSnippet,
  TERMINAL_THEMES,
  TerminalPreferencesSnapshot
} from "../../shared/types";
import {
  CommandArgSuggestion,
  CommandUsageHint,
  detectDangerWarning,
  extractCommandFromTerminalLine,
  matchArgumentSuggestions,
  matchCommandUsageHint,
  matchInlineSuggestions,
  OutputHighlighter
} from "../utils/terminalHelpers";

interface TerminalPaneProps {
  tabId: string;
  isActive: boolean;
  preferences: TerminalPreferencesSnapshot;
  allSnippets: CommandSnippet[];
  onRegisterWriter: (tabId: string, fn: (text: string) => void) => void;
  onDirectoryHint?: (dir: string) => void;
  onTitleChange?: (title: string) => void;
}

export const TerminalPane: React.FC<TerminalPaneProps> = ({
  tabId,
  isActive,
  preferences,
  allSnippets,
  onRegisterWriter,
  onDirectoryHint,
  onTitleChange
}) => {
  const containerRef = useRef<HTMLDivElement | null>(null);
  const termRef = useRef<Terminal | null>(null);
  const fitRef = useRef<FitAddon | null>(null);
  const highlighterRef = useRef(new OutputHighlighter());
  const inputBufferRef = useRef("");
  const historyRef = useRef<string[]>([]);
  const prefsRef = useRef(preferences);
  const snippetsRef = useRef(allSnippets);

  const [warning, setWarning] = React.useState<string | null>(null);
  const [usageHint, setUsageHint] = React.useState<CommandUsageHint | null>(null);
  const [argSuggestions, setArgSuggestions] = React.useState<CommandArgSuggestion[]>([]);
  const [suggestions, setSuggestions] = React.useState<CommandSnippet[]>([]);
  const [contextMenu, setContextMenu] = React.useState<{ x: number; y: number; hasSelection: boolean } | null>(null);

  prefsRef.current = preferences;
  snippetsRef.current = allSnippets;

  const refreshAdvisories = () => {
    const buf = inputBufferRef.current;
    setWarning(prefsRef.current.dangerousCommandWarningEnabled ? detectDangerWarning(buf) : null);
    setUsageHint(matchCommandUsageHint(buf));
    setArgSuggestions(matchArgumentSuggestions(buf));
    setSuggestions(matchInlineSuggestions(buf, snippetsRef.current, historyRef.current));
  };

  useEffect(() => {
    const el = containerRef.current;
    if (!el) return;

    const theme = TERMINAL_THEMES.find((t) => t.id === preferences.selectedThemeID) ?? TERMINAL_THEMES[0];
    const term = new Terminal({
      cursorBlink: true,
      fontSize: preferences.fontSize,
      fontFamily: '"Cascadia Code", "Consolas", "JetBrains Mono", monospace',
      theme: {
        background: theme.background,
        foreground: theme.foreground,
        cursor: theme.cursor,
        selectionBackground: theme.selectionBackground,
        black: theme.ansi[0],
        red: theme.ansi[1],
        green: theme.ansi[2],
        yellow: theme.ansi[3],
        blue: theme.ansi[4],
        magenta: theme.ansi[5],
        cyan: theme.ansi[6],
        white: theme.ansi[7],
        brightBlack: theme.ansi[8],
        brightRed: theme.ansi[9],
        brightGreen: theme.ansi[10],
        brightYellow: theme.ansi[11],
        brightBlue: theme.ansi[12],
        brightMagenta: theme.ansi[13],
        brightCyan: theme.ansi[14],
        brightWhite: theme.ansi[15]
      }
    });

    const fit = new FitAddon();
    const links = new WebLinksAddon((_evt, uri) => {
      window.sshTools.openExternal(uri);
    });
    term.loadAddon(fit);
    term.loadAddon(links);
    term.open(el);
    fit.fit();

    termRef.current = term;
    fitRef.current = fit;

    const sendToSession = (data: string) => {
      window.sshTools.writeTerminal(tabId, data);
    };

    // 支持 Ctrl+Shift+C 复制选区、Ctrl+Shift+V 粘贴剪贴板
    term.attachCustomKeyEventHandler((ev) => {
      if (ev.type === "keydown" && ev.ctrlKey && ev.shiftKey && ev.key.toLowerCase() === "c") {
        if (term.hasSelection()) {
          navigator.clipboard.writeText(term.getSelection()).catch(() => {});
        }
        return false;
      }
      if (ev.type === "keydown" && ev.ctrlKey && ev.shiftKey && ev.key.toLowerCase() === "v") {
        navigator.clipboard
          .readText()
          .then((text) => {
            if (text) sendToSession(text);
          })
          .catch(() => {});
        return false;
      }
      return true;
    });

    onRegisterWriter(tabId, (text: string) => {
      if (text.endsWith("\r") || text.endsWith("\n")) {
        inputBufferRef.current = "";
      } else {
        inputBufferRef.current = text;
      }
      refreshAdvisories();
      sendToSession(text);
      term.focus();
    });

    const syncLiveCursorLine = () => {
      const buf = term.buffer.active;
      if (buf.type === "alternate") {
        inputBufferRef.current = "";
        refreshAdvisories();
        return;
      }
      const absRow = buf.baseY + buf.cursorY;
      const currentLine = buf.getLine(absRow);
      if (!currentLine) return;

      // 向上回溯拼接自动换行的完整逻辑行
      let startRow = absRow;
      let probe = currentLine;
      while (startRow > 0 && probe.isWrapped) {
        const prev = buf.getLine(startRow - 1);
        if (!prev) break;
        startRow -= 1;
        probe = prev;
      }

      let combined = "";
      for (let r = startRow; r < absRow; r++) {
        const line = buf.getLine(r);
        if (line) combined += line.translateToString(false);
      }
      if (buf.cursorX > 0) {
        combined += currentLine.translateToString(false, 0, buf.cursorX);
      }

      const extracted = extractCommandFromTerminalLine(combined);
      const nextValue = extracted ?? "";
      if (nextValue !== inputBufferRef.current) {
        inputBufferRef.current = nextValue;
        refreshAdvisories();
      }
    };

    term.onData((data) => {
      // 仅在回车/中断键时记录历史并立即清空提示，实际输入内容以 xterm 光标行缓冲区为准
      for (const ch of data) {
        const code = ch.charCodeAt(0);
        if (code === 13 || code === 10) {
          const executed = inputBufferRef.current.trim();
          if (executed.length >= 2) {
            historyRef.current = [...historyRef.current.filter((h) => h !== executed), executed].slice(-50);
          }
          inputBufferRef.current = "";
          refreshAdvisories();
          break;
        } else if (code === 3 || code === 21 || code === 4) {
          inputBufferRef.current = "";
          refreshAdvisories();
          break;
        }
      }
      sendToSession(data);
    });

    term.onTitleChange((title) => {
      if (title) onTitleChange?.(title);
    });

    // 监听 OSC 7 目录上报
    term.parser.registerOscHandler(7, (data) => {
      try {
        if (data.startsWith("file://")) {
          const u = new URL(data);
          onDirectoryHint?.(decodeURIComponent(u.pathname));
        } else if (data.startsWith("/")) {
          onDirectoryHint?.(data);
        }
      } catch {
        // ignore invalid OSC 7
      }
      return true;
    });

    const unsubData = window.sshTools.onSessionData(({ tabId: incomingId, data }) => {
      if (incomingId !== tabId) return;
      const out = highlighterRef.current.process(
        data,
        prefsRef.current.highlightingEnabled,
        prefsRef.current.enabledHighlightKinds
      );
      term.write(out, () => syncLiveCursorLine());
    });

    const resizeObserver = new ResizeObserver(() => {
      try {
        fit.fit();
        if (term.cols > 0 && term.rows > 0) {
          window.sshTools.resizeTerminal(tabId, term.cols, term.rows);
        }
      } catch {
        // ignore resize errors when hidden
      }
    });
    resizeObserver.observe(el);

    const closeMenu = () => setContextMenu(null);
    const onKeyDown = (e: KeyboardEvent) => {
      if (e.key === "Escape") setContextMenu(null);
    };
    window.addEventListener("click", closeMenu);
    window.addEventListener("keydown", onKeyDown);

    return () => {
      window.removeEventListener("click", closeMenu);
      window.removeEventListener("keydown", onKeyDown);
      unsubData();
      resizeObserver.disconnect();
      term.dispose();
    };
  }, [tabId]);

  // 主题与字号实时生效
  useEffect(() => {
    const term = termRef.current;
    const fit = fitRef.current;
    if (!term) return;
    const theme = TERMINAL_THEMES.find((t) => t.id === preferences.selectedThemeID) ?? TERMINAL_THEMES[0];
    term.options.fontSize = preferences.fontSize;
    term.options.theme = {
      background: theme.background,
      foreground: theme.foreground,
      cursor: theme.cursor,
      selectionBackground: theme.selectionBackground,
      black: theme.ansi[0],
      red: theme.ansi[1],
      green: theme.ansi[2],
      yellow: theme.ansi[3],
      blue: theme.ansi[4],
      magenta: theme.ansi[5],
      cyan: theme.ansi[6],
      white: theme.ansi[7],
      brightBlack: theme.ansi[8],
      brightRed: theme.ansi[9],
      brightGreen: theme.ansi[10],
      brightYellow: theme.ansi[11],
      brightBlue: theme.ansi[12],
      brightMagenta: theme.ansi[13],
      brightCyan: theme.ansi[14],
      brightWhite: theme.ansi[15]
    };
    if (isActive && fit) {
      setTimeout(() => {
        try {
          fit.fit();
          window.sshTools.resizeTerminal(tabId, term.cols, term.rows);
        } catch {
          // ignore
        }
      }, 20);
    }
  }, [preferences.selectedThemeID, preferences.fontSize, isActive, tabId]);

  const applySuggestion = (snippet: CommandSnippet) => {
    const cur = inputBufferRef.current;
    if (snippet.command.toLowerCase().startsWith(cur.toLowerCase())) {
      const suffix = snippet.command.slice(cur.length);
      window.sshTools.writeTerminal(tabId, suffix);
    } else {
      window.sshTools.writeTerminal(tabId, `\x15${snippet.command}`);
    }
    inputBufferRef.current = snippet.command;
    refreshAdvisories();
    termRef.current?.focus();
  };

  const handleContextMenu: React.MouseEventHandler<HTMLDivElement> = (e) => {
    e.preventDefault();
    const term = termRef.current;
    setContextMenu({
      x: e.clientX,
      y: e.clientY,
      hasSelection: Boolean(term?.hasSelection())
    });
  };

  const applyArgumentSuggestion = (arg: CommandArgSuggestion) => {
    const insertion = arg.appendSpace ? `${arg.token} ` : arg.token;
    const buf = inputBufferRef.current;
    const hasTrailingSpace = /\s$/.test(buf);

    if (hasTrailingSpace || buf.length === 0) {
      inputBufferRef.current = buf + insertion;
      window.sshTools.writeTerminal(tabId, insertion);
    } else {
      const parts = buf.split(" ");
      const lastToken = parts[parts.length - 1] || "";
      if (arg.token.toLowerCase().startsWith(lastToken.toLowerCase())) {
        const suffix = insertion.slice(lastToken.length);
        inputBufferRef.current = buf + suffix;
        window.sshTools.writeTerminal(tabId, suffix);
      } else {
        const backspaces = "\x7f".repeat(lastToken.length);
        inputBufferRef.current = buf.slice(0, buf.length - lastToken.length) + insertion;
        window.sshTools.writeTerminal(tabId, backspaces + insertion);
      }
    }
    refreshAdvisories();
    termRef.current?.focus();
  };

  const handleCopySelection = () => {
    const term = termRef.current;
    if (term?.hasSelection()) {
      navigator.clipboard.writeText(term.getSelection()).catch(() => {});
    }
    setContextMenu(null);
    term?.focus();
  };

  const handlePasteClipboard = async () => {
    setContextMenu(null);
    try {
      const text = await navigator.clipboard.readText();
      if (text) {
        window.sshTools.writeTerminal(tabId, text);
      }
    } catch {
      // ignore clipboard read failure
    }
    termRef.current?.focus();
  };

  const handleSelectAll = () => {
    termRef.current?.selectAll();
    setContextMenu(null);
  };

  const handleClear = () => {
    termRef.current?.clear();
    window.sshTools.writeTerminal(tabId, "\x0c");
    setContextMenu(null);
    termRef.current?.focus();
  };

  return (
    <div style={{ flex: 1, minHeight: 0, display: "flex", flexDirection: "column", position: "relative" }}>
      {warning && (
        <div
          style={{
            display: "flex",
            alignItems: "center",
            justifyContent: "space-between",
            padding: "6px 12px",
            background: "rgba(239, 68, 68, 0.9)",
            color: "#fff",
            fontSize: 12,
            fontWeight: 500
          }}
        >
          <span>⚠ {warning}</span>
          <button className="ghost" style={{ color: "#fff", padding: "2px 6px" }} onClick={() => setWarning(null)}>
            ✕
          </button>
        </div>
      )}

      {usageHint && (
        <div
          style={{
            display: "flex",
            alignItems: "center",
            gap: 8,
            padding: "5px 10px",
            background: "rgba(250, 204, 21, 0.08)",
            borderBottom: "1px solid var(--border)",
            fontSize: 11,
            overflow: "hidden"
          }}
        >
          <span style={{ color: "#facc15", flexShrink: 0 }}>💡</span>
          <span
            className="mono"
            style={{
              padding: "1px 6px",
              borderRadius: 4,
              background: "rgba(59, 130, 246, 0.18)",
              fontWeight: 600,
              flexShrink: 0
            }}
          >
            {usageHint.command}
          </span>
          <span
            className="mono"
            style={{ overflow: "hidden", textOverflow: "ellipsis", whiteSpace: "nowrap" }}
            title={usageHint.syntax}
          >
            {usageHint.syntax}
          </span>
          <span style={{ color: "var(--border)", flexShrink: 0 }}>|</span>
          <span
            style={{
              color: "var(--text-secondary)",
              overflow: "hidden",
              textOverflow: "ellipsis",
              whiteSpace: "nowrap"
            }}
            title={usageHint.flagsSummary}
          >
            {usageHint.flagsSummary}
          </span>
        </div>
      )}

      {argSuggestions.length > 0 && (
        <div
          style={{
            display: "flex",
            alignItems: "center",
            gap: 6,
            padding: "5px 10px",
            background: "rgba(34, 197, 94, 0.06)",
            borderBottom: "1px solid var(--border)",
            overflowX: "auto"
          }}
        >
          <span style={{ fontSize: 11, color: "var(--text-secondary)", flexShrink: 0 }}>参数补全：</span>
          {argSuggestions.map((a) => (
            <button
              key={a.id}
              className="ghost"
              style={{
                background: "rgba(34, 197, 94, 0.14)",
                borderRadius: 999,
                padding: "2px 9px",
                fontSize: 11,
                flexShrink: 0
              }}
              onClick={() => applyArgumentSuggestion(a)}
              title={`点击原地补全参数：${a.token}（${a.description}）`}
            >
              <span className="mono" style={{ color: "var(--accent)", fontWeight: 600 }}>
                {a.token}
              </span>
              <span style={{ color: "var(--text-secondary)" }}>{a.description}</span>
            </button>
          ))}
        </div>
      )}

      {suggestions.length > 0 && (
        <div
          style={{
            display: "flex",
            alignItems: "center",
            gap: 6,
            padding: "5px 10px",
            background: "rgba(255,255,255,0.05)",
            borderBottom: "1px solid var(--border)",
            overflowX: "auto"
          }}
        >
          <span style={{ fontSize: 11, color: "var(--text-secondary)", flexShrink: 0 }}>写法推荐：</span>
          {suggestions.map((s) => (
            <button
              key={s.id}
              className="ghost"
              style={{
                background: "rgba(59, 130, 246, 0.14)",
                borderRadius: 999,
                padding: "2px 9px",
                fontSize: 11,
                flexShrink: 0
              }}
              onClick={() => applySuggestion(s)}
              title={`点击写入控制台（不自动回车）：${s.command}`}
            >
              <span>{s.title}</span>
              <span className="mono" style={{ color: "var(--text-secondary)" }}>
                {s.command}
              </span>
            </button>
          ))}
        </div>
      )}

      <div
        ref={containerRef}
        onContextMenu={handleContextMenu}
        style={{
          flex: 1,
          minHeight: 0,
          width: "100%",
          padding: 4,
          background: (TERMINAL_THEMES.find((t) => t.id === preferences.selectedThemeID) ?? TERMINAL_THEMES[0]).background
        }}
      />

      {contextMenu && (
        <div
          style={{
            position: "fixed",
            left: contextMenu.x,
            top: contextMenu.y,
            minWidth: 140,
            background: "var(--bg-panel)",
            border: "1px solid var(--border)",
            borderRadius: 8,
            padding: 4,
            boxShadow: "0 12px 28px rgba(0,0,0,0.45)",
            zIndex: 200,
            display: "flex",
            flexDirection: "column",
            gap: 2
          }}
          onClick={(e) => e.stopPropagation()}
        >
          <button
            className="ghost"
            style={{ justifyContent: "space-between", width: "100%" }}
            disabled={!contextMenu.hasSelection}
            onClick={handleCopySelection}
          >
            <span>复制</span>
            <span style={{ fontSize: 10, color: "var(--text-secondary)" }}>Ctrl+Shift+C</span>
          </button>
          <button
            className="ghost"
            style={{ justifyContent: "space-between", width: "100%" }}
            onClick={handlePasteClipboard}
          >
            <span>粘贴</span>
            <span style={{ fontSize: 10, color: "var(--text-secondary)" }}>Ctrl+Shift+V</span>
          </button>
          <div style={{ height: 1, background: "var(--border)", margin: "2px 4px" }} />
          <button className="ghost" style={{ justifyContent: "flex-start", width: "100%" }} onClick={handleSelectAll}>
            全选
          </button>
          <button className="ghost" style={{ justifyContent: "flex-start", width: "100%" }} onClick={handleClear}>
            清屏
          </button>
        </div>
      )}
    </div>
  );
};
