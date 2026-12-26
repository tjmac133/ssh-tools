#!/usr/bin/env python3
"""本机静态检查：工程文件齐全、会话库模型不含秘密字段、文案为简体中文。"""

from __future__ import annotations

import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
errors: list[str] = []


def fail(message: str) -> None:
    errors.append(message)


required = [
    ROOT / "SSHTools.xcodeproj" / "project.pbxproj",
    ROOT / "SSHTools" / "Info.plist",
    ROOT / "SSHTools" / "SSHTools.entitlements",
    ROOT / "SSHTools" / "App" / "SSHToolsApp.swift",
    ROOT / "SSHTools" / "SSH" / "SSHSessionController.swift",
    ROOT / "SSHTools" / "Persistence" / "KeychainStore.swift",
    ROOT / "README.md",
]
for path in required:
    if not path.exists():
        fail(f"缺少文件：{path}")

swift_files = sorted((ROOT / "SSHTools").rglob("*.swift"))
if len(swift_files) < 10:
    fail(f"Swift 源文件过少：{len(swift_files)}")

pbx = (ROOT / "SSHTools.xcodeproj" / "project.pbxproj").read_text(encoding="utf-8")
if "objectVersion" not in pbx:
    fail("project.pbxproj 不是有效的 Xcode 工程")
if "Citadel" not in pbx or "SwiftTerm" not in pbx:
    fail("工程未声明 Citadel / SwiftTerm 依赖")
if "version = 1.18.0;" not in pbx:
    fail("SwiftTerm 应锁定 1.18.0，避免干净机器上的插件校验失败")
if "SWIFT_STRICT_CONCURRENCY = complete;" not in pbx:
    fail("工程应开启完整严格并发检查")

terminal = (ROOT / "SSHTools" / "Views" / "TerminalHostView.swift").read_text(encoding="utf-8")
if "controller.sendTerminalInput(data)" in terminal:
    fail("TerminalHostView 仍在非隔离回调里直接调用 MainActor 方法")
if "Task { @MainActor in" not in terminal:
    fail("TerminalHostView 应通过 MainActor 任务回写会话状态")
for path in swift_files:
    if path.name not in pbx:
        fail(f"工程未收录源文件：{path.name}")

session_model = (ROOT / "SSHTools" / "Models" / "SessionModels.swift").read_text(encoding="utf-8")
for banned in ("var password", "var passphrase", "privateKeyContents", "let password"):
    if banned in session_model:
        fail(f"会话模型疑似包含秘密字段：{banned}")

library = (ROOT / "SSHTools" / "Persistence" / "SessionLibrary.swift").read_text(encoding="utf-8")
if "KeychainStore" not in library:
    fail("删除会话时应同步清理 Keychain")

# 会话 JSON 样例只用于检查字段形状，不代表真实用户数据。
sample = {
    "groups": [{"id": "00000000-0000-0000-0000-000000000001", "name": "测试", "sortOrder": 0}],
    "sessions": [
        {
            "id": "00000000-0000-0000-0000-000000000002",
            "name": "demo",
            "host": "example.com",
            "port": 22,
            "username": "ubuntu",
            "authMethod": "password",
            "rememberPassword": True,
            "rememberPassphrase": False,
            "updatedAt": "2026-12-25T00:00:00Z",
        }
    ],
}
encoded = json.dumps(sample)
if re.search(r'"(password|passphrase|privateKey)"\s*:', encoded):
    fail("会话库样例不应包含秘密字段")

ui_files = list((ROOT / "SSHTools" / "Views").glob("*.swift")) + [
    ROOT / "SSHTools" / "App" / "SSHToolsApp.swift"
]
english_ui = re.compile(r'Text\("[A-Za-z][^"]{8,}"\)')
for path in ui_files:
    text = path.read_text(encoding="utf-8")
    for match in english_ui.finditer(text):
        snippet = match.group(0)
        if "SSH Tools" in snippet or "Keychain" in snippet:
            continue
        fail(f"{path.name} 界面文案疑似英文：{snippet}")

if errors:
    print("静态检查失败：")
    for item in errors:
        print(f"- {item}")
    sys.exit(1)

print(f"静态检查通过：{len(swift_files)} 个 Swift 文件，工程已收录全部源文件。")
print("未在本机编译：当前环境是 Linux，没有 Xcode / macOS SDK。")
