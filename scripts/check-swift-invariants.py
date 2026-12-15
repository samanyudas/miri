#!/usr/bin/env python3
"""Check Swift sources for recurring invariants learned from past Miri bugs.

Each failure names the rule and the exact fix.
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

# Parsers that must match Rust UTF-8 / Unicode scalar splitting (bugs 46126c4b, eca2e2c9, 8aedee40, 3dfc5f1d).
RUST_PARITY_SWIFT_FILES = (
    "Sources/MiriCore/EngineCommand.swift",
    "Sources/MiriCore/EngineKey.swift",
    "Sources/MiriCore/WindowRuleRegex.swift",
)

# Only SetupChecker.swift (AccessibilityPane) and SettingsGuide.swift may name macOS 27 Accessibility panes directly.
ACCESSIBILITY_PANE_OWNERS = {
    "Sources/MiriCore/SetupChecker.swift",
    "Sources/MiriCore/SettingsGuide.swift",
}
HARDCODED_PANE_NAMES = (
    "Device Control and Data Access",
    "System & App Protection Override",
)

GRAPHEME_SPLIT = re.compile(r"(?<!\.unicodeScalars)(?<!\.utf8)\.split\s*\(\s*separator:")
COMPONENTS_SPLIT = re.compile(r"\.components\s*\(\s*separatedBy:")
FORBIDDEN_SYSTEM_WRITES = (
    (re.compile(r"\bCFPreferencesSet(?:App)?Value\b"), "CFPreferencesSet*"),
    (re.compile(r"\btccutil\b"), "tccutil"),
    (re.compile(r'"defaults"[^;\n]*"write"'), "defaults write"),
    (re.compile(r"UserDefaults\s*\(\s*suiteName:[^\n]*\)\??\.(?:set|removeObject|setPersistentDomain|removePersistentDomain)\b"),
     "UserDefaults(suiteName:) write"),
    (re.compile(r"\.(?:setPersistentDomain|removePersistentDomain)\s*\("), "UserDefaults persistent domain write"),
)
STRING_LITERAL = re.compile(r'"(?:\\.|[^"\\])*"')


def strip_line_comment(line: str) -> str:
    in_string = False
    escaped = False
    for index, ch in enumerate(line):
        if in_string:
            if escaped:
                escaped = False
            elif ch == "\\":
                escaped = True
            elif ch == '"':
                in_string = False
        else:
            if ch == '"':
                in_string = True
            elif ch == "/" and index + 1 < len(line) and line[index + 1] == "/":
                return line[:index]
    return line


def check_swift_invariants(root: Path = ROOT) -> list[str]:
    problems: list[str] = []
    sources = root / "Sources"
    if not sources.is_dir():
        return [f"missing Sources directory under {root}"]

    for path in sorted(sources.rglob("*.swift")):
        rel = path.relative_to(root).as_posix()
        text = path.read_text(encoding="utf-8")
        for number, raw_line in enumerate(text.splitlines(), 1):
            code = strip_line_comment(raw_line)
            where = f"{rel}:{number}"

            if rel in RUST_PARITY_SWIFT_FILES:
                if GRAPHEME_SPLIT.search(code) or COMPONENTS_SPLIT.search(code):
                    problems.append(
                        f"{where}: [rust-utf8-scalar-parity] grapheme-cluster String split diverges from Rust "
                        "on combining marks (bugs 46126c4b, eca2e2c9); use .unicodeScalars.split(separator:) instead"
                    )

            for pattern, label in FORBIDDEN_SYSTEM_WRITES:
                if pattern.search(code):
                    problems.append(
                        f"{where}: [no-system-preference-writes] Miri must never mutate macOS preferences or TCC "
                        f"({label}); read preferences via SetupProbe / CFPreferencesCopyAppValue only"
                    )

            if rel not in ACCESSIBILITY_PANE_OWNERS:
                for literal in STRING_LITERAL.findall(code):
                    for pane in HARDCODED_PANE_NAMES:
                        if pane in literal:
                            problems.append(
                                f'{where}: [single-accessibility-pane-source] hardcoded pane name "{pane}" drifts across '
                                "macOS versions (#662); read AccessibilityPane(macOSMajorVersion:macOSMinorVersion:).name"
                            )
    return problems


def main() -> int:
    root = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else ROOT
    problems = check_swift_invariants(root)
    for problem in problems:
        print(problem)
    print(f"check-swift-invariants: {len(problems)} problem(s)", file=sys.stderr)
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
