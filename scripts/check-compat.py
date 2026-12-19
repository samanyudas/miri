#!/usr/bin/env python3
"""Check that declared platform, toolchain, and engine versions agree with each other."""
import hashlib
import importlib.util
import re
import subprocess
import sys
import tomllib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ENGINE = ROOT / "vendor/paneru"
ENGINE_BASE = "24edaa97c52b785d8d1ce88d1359a088c5a865c2"
ENGINE_BRANCH = "miri/v0.5.3"
SUPPORTED_MACOS = "15.0"
RELEASE_APP_ID = "io.github.samanyudas.miri"
RELEASE_ENGINE_ID = "io.github.samanyudas.miri.engine"
DEVELOPER_APP_ID = "io.github.samanyudas.miri.dev"
DEVELOPER_ENGINE_ID = "io.github.samanyudas.miri.dev.engine"
# Sources/MiriCore/EngineCommand.swift mirrors the engine's command parser, so a change to it needs a review there.
MIRRORED_PARSER = {
    "crates/paneru-types/src/types/argv.rs": "8cc7829bab43e7023aa111f0a408d9bf7c57e2139ecbd61353a0e524d50eb8ac",
    "crates/paneru-types/src/types/commands.rs": "01eaba42fe6adcfc98ee4a1534b2df5f5fd4ead457e1e5dc8cb476568c8a9087",
}
# Sources/MiriCore/MachEngineTransport.swift mirrors Paneru's MessagePack + async-mach-ports wire contract directly.
# Hashing the Rust wire-type files catches every serde rename, rename_all, tag, raw string, or Codec change
# without maintaining a partial Rust parser in Python.
MIRRORED_WIRE = {
    "crates/paneru-types/src/types/wire.rs": "1dc463d1257022dca01e484b51e1cf8697509c9da5b53b98f16543bb67ab35b4",
    "crates/paneru-types/src/types/state.rs": "26ae29525b05a366c6b1ee716e4e44978dd6af63bdd237fb93f03a08b13cae28",
    "crates/paneru-types/src/types/commands.rs": "01eaba42fe6adcfc98ee4a1534b2df5f5fd4ead457e1e5dc8cb476568c8a9087",
}
EXPECTED_ASYNC_MACH_PORTS_VERSION = "0.3.0"
# Core Swift state-machine files modeled by TLA+ specs in verification/.
# Changing one requires reviewing the spec, running its make target, and updating the SHA-256 digest here.
MODELED_SWIFT_STATE_FILES = {
    "Sources/MiriCore/Engine.swift": (
        "verification/engine-lifecycle/EngineLifecycle.tla",
        "make verify-engine-lifecycle",
        "951a04c457208f2bbe710965102d79571b8df3eb06333d20dfc56d3ee2cd603f",
    ),
    "Sources/MiriCore/AppLifecyclePolicy.swift": (
        "verification/engine-lifecycle/EngineLifecycle.tla",
        "make verify-engine-lifecycle",
        "ca90b756112f55e4a3bd2fe9f98fad7696953a8802815030fbee35879cf980a3",
    ),
    "Sources/MiriCore/LicenseManager.swift": (
        "verification/license-manager/LicenseManager.tla",
        "make verify-license-manager",
        "d7fadbd8345f911560e44bab2c6d410b0ebb5ec60a78d3c400e2c4de92f9f48e",
    ),
    "Sources/MiriCore/KelviqLicense.swift": (
        "verification/license-manager/LicenseManager.tla",
        "make verify-license-manager",
        "f5a41091cbefae0c531a38b6c64f9f352daf29e5641a0834f8dafc8a27e50e38",
    ),
}
FORMAL_VERIFICATION_SKILLS = (
    (".claude/skills/verify-engine-lifecycle/SKILL.md", "root"),
    (".claude/skills/verify-license-manager/SKILL.md", "root"),
    (".claude/skills/verify-paneru-invariants/SKILL.md", "vendor/paneru"),
)
SYNC_COMMIT_RE = re.compile(r"Source revision last reviewed \(`sync-commit`\):\s*`([0-9a-f]{7,40})`")
MODELED_PATH_RE = re.compile(r"`((?:Sources|vendor/paneru)/[^`\s]+)`")


def version(text: str) -> tuple[int, ...]:
    return tuple(int(part) for part in text.split("."))


def git(*args: str) -> subprocess.CompletedProcess:
    return subprocess.run(["git", "-C", str(ENGINE), *args], capture_output=True, text=True)


def camel_to_snake(name: str) -> str:
    return re.sub(r"([a-z0-9])([A-Z])", r"\1_\2", name).lower()


def _strip_rust_line_comment(line: str) -> str:
    in_str = False
    escaped = False
    for idx, ch in enumerate(line):
        if in_str:
            if escaped:
                escaped = False
            elif ch == "\\":
                escaped = True
            elif ch == '"':
                in_str = False
            continue
        if ch == '"':
            in_str = True
        elif ch == "/" and idx + 1 < len(line) and line[idx + 1] == "/":
            return line[:idx]
    return line


def _serde_attr_has_flatten(attr: str) -> bool:
    """Return True only when a Rust attribute contains a standalone `flatten` item inside `serde(...)`."""
    idx = 0
    while True:
        match = re.search(r"\bserde\s*\(", attr[idx:])
        if not match:
            return False
        start = idx + match.end()
        depth = 1
        in_str = False
        escaped = False
        item_start = start
        pos = start
        while pos < len(attr) and depth > 0:
            ch = attr[pos]
            if in_str:
                if escaped:
                    escaped = False
                elif ch == "\\":
                    escaped = True
                elif ch == '"':
                    in_str = False
            elif ch == '"':
                in_str = True
            elif ch == "(":
                depth += 1
            elif ch == ")":
                depth -= 1
                if depth == 0:
                    if attr[item_start:pos].strip() == "flatten":
                        return True
                    break
            elif ch == "," and depth == 1:
                if attr[item_start:pos].strip() == "flatten":
                    return True
                item_start = pos + 1
            pos += 1
        idx = pos + 1


def _bracket_delta(text: str) -> int:
    delta = 0
    in_str = False
    escaped = False
    for ch in text:
        if in_str:
            if escaped:
                escaped = False
            elif ch == "\\":
                escaped = True
            elif ch == '"':
                in_str = False
        elif ch == '"':
            in_str = True
        elif ch == "[":
            delta += 1
        elif ch == "]":
            delta -= 1
    return delta


def rust_struct_fields(source: str, struct_name: str, _seen: frozenset[str] = frozenset()) -> set[str]:
    if struct_name in _seen:
        return set()
    next_seen = _seen | {struct_name}
    match = re.search(rf"\bpub struct {struct_name}\s*\{{(.*?)\n\}}", source, re.S)
    if not match:
        return set()
    fields: set[str] = set()
    flatten_next = False
    attr_buf: list[str] = []
    attr_depth = 0
    for raw_line in match.group(1).splitlines():
        stripped = _strip_rust_line_comment(raw_line).strip()
        if not stripped:
            continue
        if attr_depth > 0:
            attr_buf.append(stripped)
            attr_depth += _bracket_delta(stripped)
            if attr_depth <= 0:
                if _serde_attr_has_flatten(" ".join(attr_buf)):
                    flatten_next = True
                attr_buf = []
                attr_depth = 0
            continue
        if stripped.startswith("#["):
            attr_depth = _bracket_delta(stripped)
            if attr_depth <= 0:
                if _serde_attr_has_flatten(stripped):
                    flatten_next = True
                attr_depth = 0
            else:
                attr_buf = [stripped]
            continue
        field = re.match(r"^pub\s+(\w+)\s*:\s*([A-Za-z_][A-Za-z0-9_:]*)", stripped)
        if field:
            if flatten_next:
                target_type = field.group(2).rsplit("::", 1)[-1]
                fields.update(rust_struct_fields(source, target_type, next_seen))
            else:
                fields.add(field.group(1))
        flatten_next = False
    return fields


def rust_enum_variants_snake(source: str, enum_name: str) -> set[str]:
    match = re.search(rf"\bpub enum {enum_name}\s*\{{(.*?)\n\}}", source, re.S)
    if not match:
        return set()
    return {camel_to_snake(name) for name in re.findall(r"^\s*([A-Z]\w*)\s*(?:\{|,|\()", match.group(1), re.M)}


def swift_coding_keys(source: str, type_header: str, indent: int) -> set[str]:
    start = source.find(type_header)
    if start == -1:
        return set()
    body = source[start:]
    pad = " " * indent
    match = re.search(rf"^{pad}private enum CodingKeys:\s*String,\s*CodingKey\s*\{{(.*?)\n{pad}\}}", body, re.S | re.M)
    if not match:
        return set()
    return {camel_to_snake(name) for name in re.findall(r"\bcase\s+(\w+)", match.group(1))}


def query_state_schema_problems(engine_root: Path = ENGINE, repo_root: Path = ROOT) -> list[str]:
    state_rs = (engine_root / "crates/paneru-types/src/types/state.rs").read_text(encoding="utf-8")
    swift = (repo_root / "Sources/MiriCore/EngineQueryState.swift").read_text(encoding="utf-8")
    problems: list[str] = []
    mappings = [
        ("EngineQueryState", "public struct EngineQueryState:", 4, "QueryState"),
        ("EngineQueryState.Frame", "public struct Frame:", 8, "Frame"),
        ("EngineQueryState.Window", "public struct Window:", 8, "WindowState"),
        ("EngineQueryState.Workspace", "public struct Workspace:", 8, "VirtualWorkspaceState"),
    ]
    for swift_name, header, indent, rust_name in mappings:
        rust_fields = rust_struct_fields(state_rs, rust_name)
        swift_fields = swift_coding_keys(swift, header, indent)
        if not rust_fields or not swift_fields:
            problems.append(
                f"cannot parse {swift_name} in Sources/MiriCore/EngineQueryState.swift or {rust_name} in "
                "vendor/paneru/crates/paneru-types/src/types/state.rs"
            )
            continue
        for key in sorted(swift_fields - rust_fields):
            problems.append(
                f'{swift_name} decodes "{key}", which is missing from {rust_name} in '
                "vendor/paneru/crates/paneru-types/src/types/state.rs; update Sources/MiriCore/EngineQueryState.swift to match"
            )
    active_rust = rust_struct_fields(state_rs, "ActiveState")
    active_match = re.search(r"public struct Active:.*?public init\(", swift, re.S)
    active_swift = (
        {camel_to_snake(name) for name in re.findall(r"\bpublic var (\w+):", active_match.group(0))}
        if active_match
        else set()
    )
    if not active_rust or not active_swift:
        problems.append(
            "cannot parse EngineQueryState.Active or ActiveState in vendor/paneru/crates/paneru-types/src/types/state.rs"
        )
    else:
        for key in sorted(active_swift - active_rust):
            problems.append(
                f'EngineQueryState.Active decodes "{key}", which is missing from ActiveState in '
                "vendor/paneru/crates/paneru-types/src/types/state.rs; update Sources/MiriCore/EngineQueryState.swift to match"
            )
    event_variants = rust_enum_variants_snake(state_rs, "StateEvent")
    event_block = re.search(r"switch envelope\.event \{(.*?)\n\s*\}", swift, re.S)
    swift_events = set(re.findall(r'case\s+"(\w+)":', event_block.group(1))) if event_block else set()
    if not event_variants or not swift_events:
        problems.append(
            "cannot parse MiriDockEngineEvent tags or StateEvent in vendor/paneru/crates/paneru-types/src/types/state.rs"
        )
    else:
        for tag in sorted(swift_events - event_variants):
            problems.append(
                f'MiriDockEngineEvent matches event "{tag}", which is not in StateEvent in '
                "vendor/paneru/crates/paneru-types/src/types/state.rs; update Sources/MiriCore/EngineQueryState.swift to match"
            )
    return problems


# WindowRule matching/specificity functions in vendor/paneru/crates/paneru-engine/src/config/schema.rs mirrored by Sources/MiriCore/WindowRules.swift.
MIRRORED_WINDOW_RULE_FUNCTIONS = {
    "has_title_filter": "a2f2d40d5e48d3e1724e1f0d0219c31bc0b1dbd1f859d2e8f411057d23bbf06f",
    "targets_window_kind": "0dc0a8c7109b628d5346f3106729032e4c78c84288dd3c0aa9581f98970326a1",
    "specificity": "1bc2ae02d7c7bd991c1d954290c739796d44dcde943aacb82ae0a806573aac3a",
}


def rust_all_struct_fields(source: str, struct_name: str) -> set[str]:
    """Return every field (pub or private) of a Rust struct, excluding `#[serde(skip)]` fields."""
    match = re.search(rf"\bpub struct {struct_name}\s*\{{(.*?)\n\}}", source, re.S)
    if not match:
        return set()
    fields: set[str] = set()
    skip_next = False
    for line in match.group(1).splitlines():
        stripped = line.strip()
        if "#[serde(skip" in stripped:
            skip_next = True
            continue
        field = re.match(r"^(?:pub(?:\([^)]*\))?\s+)?(\w+)\s*:", stripped)
        if field:
            if not skip_next:
                fields.add(field.group(1))
            skip_next = False
    return fields


def swift_toml_table_keys(source: str, table_path: tuple[str, ...]) -> set[str]:
    """Extract TOML keys referenced for a given engine table path in Settings.swift."""
    keys: set[str] = set()
    table_pattern = r",\s*".join(rf'"{re.escape(part)}"' for part in table_path)
    # Matches ["options", "key"] and ["decorations", "inactive", "dim", "key"]
    for match in re.finditer(rf"\[\s*{table_pattern},\s*\"([a-z0-9_]+)\"\s*\]", source):
        keys.add(match.group(1))
    # Matches table: ["options"], key: "key" or set(..., ["options"], "key")
    for match in re.finditer(
        rf"(?:table:\s*)?\[\s*{table_pattern}\s*\]\s*,\s*(?:key:\s*)?\"([a-z0-9_]+)\"", source
    ):
        keys.add(match.group(1))
    return keys


def settings_options_parity_problems(engine_root: Path = ENGINE, repo_root: Path = ROOT) -> list[str]:
    """Verify every engine TOML key read or written by Settings.swift exists in Paneru's config structs."""
    settings_swift = (repo_root / "Sources/MiriCore/Settings.swift").read_text(encoding="utf-8")
    schema_rs = (engine_root / "crates/paneru-engine/src/config/schema.rs").read_text(encoding="utf-8")
    padding_rs = (engine_root / "crates/paneru-engine/src/config/padding.rs").read_text(encoding="utf-8")
    swipe_rs = (engine_root / "crates/paneru-engine/src/config/swipe.rs").read_text(encoding="utf-8")
    decorations_rs = (engine_root / "crates/paneru-engine/src/config/decorations.rs").read_text(encoding="utf-8")

    problems: list[str] = []
    checks = [
        (("options",), schema_rs, "MainOptions", "vendor/paneru/crates/paneru-engine/src/config/schema.rs"),
        (("padding",), padding_rs, "PaddingOptions", "vendor/paneru/crates/paneru-engine/src/config/padding.rs"),
        (("swipe", "gesture"), swipe_rs, "GestureOptions", "vendor/paneru/crates/paneru-engine/src/config/swipe.rs"),
        (("swipe", "scroll"), swipe_rs, "ScrollOptions", "vendor/paneru/crates/paneru-engine/src/config/swipe.rs"),
        (
            ("decorations", "active", "border"),
            decorations_rs,
            "GeneralBorderOptions",
            "vendor/paneru/crates/paneru-engine/src/config/decorations.rs",
        ),
        (
            ("decorations", "inactive", "dim"),
            decorations_rs,
            "GeneralDimOptions",
            "vendor/paneru/crates/paneru-engine/src/config/decorations.rs",
        ),
        (
            ("decorations", "menu"),
            decorations_rs,
            "MenubarOptions",
            "vendor/paneru/crates/paneru-engine/src/config/decorations.rs",
        ),
    ]
    # Also resolve local helper bindings in Settings.swift (e.g. `let gesture = ["swipe", "gesture"]`,
    # `let rule = ["windows", ...]`, `for legacy in [...]`).
    extra_keys: dict[tuple[str, ...], set[str]] = {
        ("options",): set(re.findall(r'for legacy in \[(.*?)\]', settings_swift) and re.findall(
            r'"([a-z0-9_]+)"', re.search(r'for legacy in \[(.*?)\]', settings_swift).group(1)
        )),
        ("padding",): set(re.findall(r'"([a-z0-9_]+)"', re.search(
            r'for side in \[(.*?)\]', settings_swift
        ).group(1))) if re.search(r'for side in \[(.*?)\]', settings_swift) else set(),
        ("swipe", "gesture"): set(re.findall(r'\bgesture\s*,\s*(?:key:\s*)?"([a-z0-9_]+)"', settings_swift)),
    }

    for table_path, rust_source, struct_name, rust_rel in checks:
        rust_fields = rust_all_struct_fields(rust_source, struct_name)
        swift_keys = swift_toml_table_keys(settings_swift, table_path) | extra_keys.get(table_path, set())
        table_label = ".".join(table_path)
        if not rust_fields or not swift_keys:
            problems.append(
                f"cannot parse [{table_label}] keys in Sources/MiriCore/Settings.swift or {struct_name} in {rust_rel}"
            )
            continue
        for key in sorted(swift_keys - rust_fields):
            problems.append(
                f'Sources/MiriCore/Settings.swift uses [{table_label}].{key}, which is missing from '
                f"{struct_name} in {rust_rel}; update Settings.swift or Paneru config to match"
            )

    window_fields = rust_all_struct_fields(schema_rs, "WindowParams")
    window_swift_keys = set(re.findall(r'\b(?:rule|floating)\s*,\s*(?:key:\s*)?"([a-z0-9_]+)"', settings_swift))
    if not window_fields or not window_swift_keys:
        problems.append(
            "cannot parse [windows.*] keys in Sources/MiriCore/Settings.swift or WindowParams in "
            "vendor/paneru/crates/paneru-engine/src/config/schema.rs"
        )
    else:
        for key in sorted(window_swift_keys - window_fields):
            problems.append(
                f'Sources/MiriCore/Settings.swift uses [windows.*].{key}, which is missing from '
                "WindowParams in vendor/paneru/crates/paneru-engine/src/config/schema.rs"
            )
    return problems


def wire_protocol_parity_problems(engine_root: Path = ENGINE) -> list[str]:
    """Require auditing MachEngineTransport.swift and its Rust-golden tests whenever Paneru's wire contract changes."""
    problems: list[str] = []
    for rel, expected_digest in MIRRORED_WIRE.items():
        source = engine_root / rel
        if not source.is_file():
            problems.append(f"vendor/paneru/{rel} is missing; cannot verify Mach/MessagePack wire contract")
            continue
        actual_digest = hashlib.sha256(source.read_bytes()).hexdigest()
        if actual_digest != expected_digest:
            problems.append(
                f"vendor/paneru/{rel} changed (sha256 {actual_digest}); verify PaneruWire in "
                "Sources/MiriCore/MachEngineTransport.swift and refresh the Rust-golden MessagePack tests in "
                "Tests/MiriCoreTests/MachEngineTransportTests.swift, then update MIRRORED_WIRE in "
                "scripts/check-compat.py"
            )

    cargo_lock_path = engine_root / "Cargo.lock"
    if not cargo_lock_path.is_file():
        problems.append("vendor/paneru/Cargo.lock is missing; cannot verify async-mach-ports version")
        return problems
    cargo_lock = tomllib.loads(cargo_lock_path.read_text(encoding="utf-8"))
    mach_versions = [
        pkg.get("version") for pkg in cargo_lock.get("package", []) if pkg.get("name") == "async-mach-ports"
    ]
    if mach_versions != [EXPECTED_ASYNC_MACH_PORTS_VERSION]:
        problems.append(
            f"vendor/paneru/Cargo.lock pins async-mach-ports {mach_versions}, expected "
            f"[{EXPECTED_ASYNC_MACH_PORTS_VERSION!r}]; verify Mach OOL framing in "
            "Sources/MiriCore/MachEngineTransport.swift, then update EXPECTED_ASYNC_MACH_PORTS_VERSION in "
            "scripts/check-compat.py"
        )
    return problems


def load_ci_selector(repo_root: Path):
    selector_path = repo_root / "scripts/ci-needs-native.py"
    if not selector_path.is_file():
        selector_path = Path(__file__).resolve().parent / "ci-needs-native.py"
    if not selector_path.is_file():
        return None
    spec = importlib.util.spec_from_file_location("ci_needs_native", selector_path)
    if not spec or not spec.loader:
        return None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def modeled_code_paths(text: str) -> list[str]:
    match = re.search(r"^### Modeled code\s*$(.*?)(?=^##\s|\Z)", text, re.M | re.S)
    if not match:
        return []
    seen: list[str] = []
    for path in MODELED_PATH_RE.findall(match.group(1)):
        if path not in seen:
            seen.append(path)
    return seen


def formal_verification_skills_problems(repo_root: Path = ROOT, engine_root: Path | None = None) -> list[str]:
    """Verify formal-verification skill modeled-code paths, CI verify routing, and sync-commit freshness."""
    problems: list[str] = []
    selector = load_ci_selector(repo_root)
    resolved_engine = engine_root if engine_root is not None else repo_root / "vendor/paneru"

    for skill_rel, repo_kind in FORMAL_VERIFICATION_SKILLS:
        skill_path = repo_root / skill_rel
        if not skill_path.is_file():
            problems.append(f"{skill_rel}: missing formal-verification skill")
            continue
        text = skill_path.read_text(encoding="utf-8")
        modeled = modeled_code_paths(text)
        if not modeled:
            problems.append(f"{skill_rel}: missing source paths under '### Modeled code'")
        for rel in modeled:
            target_path = (
                resolved_engine / rel.removeprefix("vendor/paneru/")
                if rel.startswith("vendor/paneru/")
                else repo_root / rel
            )
            if not target_path.is_file():
                problems.append(f"{skill_rel}: modeled source path does not exist: {rel}")
            if selector is not None and "verify" not in selector.jobs_for_path(rel):
                problems.append(
                    f"{skill_rel}: modeled source path {rel} does not trigger CI verify in scripts/ci-needs-native.py"
                )

        sync_match = SYNC_COMMIT_RE.search(text)
        if not sync_match:
            problems.append(f"{skill_rel}: missing 'Source revision last reviewed (`sync-commit`): `<sha>`' line")
            continue
        sync_commit = sync_match.group(1)
        repo_dir = repo_root if repo_kind == "root" else resolved_engine
        if not (repo_dir / ".git").exists():
            problems.append(f"{skill_rel}: missing git checkout at {repo_kind} to verify sync-commit {sync_commit}")
            continue
        head = subprocess.run(
            ["git", "-C", str(repo_dir), "rev-parse", "--verify", "HEAD"],
            capture_output=True, text=True,
        )
        if head.returncode != 0:
            problems.append(f"{skill_rel}: cannot resolve HEAD in {repo_kind} to verify sync-commit {sync_commit}")
            continue
        ancestor = subprocess.run(
            ["git", "-C", str(repo_dir), "merge-base", "--is-ancestor", sync_commit, "HEAD"],
            capture_output=True, text=True,
        )
        if ancestor.returncode != 0:
            problems.append(f"{skill_rel}: sync-commit {sync_commit} is not an ancestor of {repo_kind} HEAD")
            continue

        # For vendor/paneru, the pinned commit already exists before Miri pins it, so any modeled-file diff
        # since sync-commit can be rejected directly without a self-referential SHA paradox.
        if repo_kind == "vendor/paneru" and modeled:
            sub_paths = [rel.removeprefix("vendor/paneru/") for rel in modeled if rel.startswith("vendor/paneru/")]
            if sub_paths:
                diff = subprocess.run(
                    ["git", "-C", str(repo_dir), "diff", "--name-only", f"{sync_commit}..HEAD", "--", *sub_paths],
                    capture_output=True, text=True,
                )
                if diff.returncode != 0:
                    problems.append(f"{skill_rel}: failed to diff {repo_kind} from {sync_commit} to HEAD")
                else:
                    changed = [line for line in diff.stdout.splitlines() if line.strip()]
                    if changed:
                        pinned = head.stdout.strip()
                        problems.append(
                            f"{skill_rel}: modeled engine files changed between sync-commit {sync_commit[:8]} "
                            f"and {pinned[:8]} ({', '.join(changed)}); review the matching TLA+ spec, run "
                            "make verify-paneru-invariants, and update sync-commit"
                        )
    return problems


def modeled_swift_sync_problems(repo_root: Path = ROOT) -> list[str]:
    """Require TLA+ model review whenever a core modeled Swift state-machine file changes."""
    problems: list[str] = []
    for rel, (spec_path, verify_cmd, expected_digest) in MODELED_SWIFT_STATE_FILES.items():
        source = repo_root / rel
        if not source.is_file():
            problems.append(f"modeled Swift source missing: {rel}")
            continue
        actual_digest = hashlib.sha256(source.read_bytes()).hexdigest()
        if actual_digest != expected_digest:
            problems.append(
                f"{rel} changed (sha256 {actual_digest}); review {spec_path}, run `{verify_cmd}`, "
                "then update MODELED_SWIFT_STATE_FILES in scripts/check-compat.py"
            )
    return problems


def window_rules_parity_problems(engine_root: Path = ENGINE) -> list[str]:
    schema_rs = (engine_root / "crates/paneru-engine/src/config/schema.rs").read_text(encoding="utf-8")
    problems: list[str] = []
    for fn_name, digest in MIRRORED_WINDOW_RULE_FUNCTIONS.items():
        match = re.search(rf"(?:pub(?:\([^)]*\))?\s+)?fn {fn_name}\(&self\) -> (?:bool|u8) \{{.*?\n    \}}", schema_rs, re.S)
        if not match or hashlib.sha256(match.group(0).encode("utf-8")).hexdigest() != digest:
            problems.append(
                f"WindowParams::{fn_name} in vendor/paneru/crates/paneru-engine/src/config/schema.rs changed; "
                "update Sources/MiriCore/WindowRules.swift to match, then update MIRRORED_WINDOW_RULE_FUNCTIONS in "
                "scripts/check-compat.py"
            )
    return problems


def key_name_problems() -> list[str]:
    engine = (ENGINE / "crates/paneru-engine/src/config/keymap.rs").read_text()
    swift = (ROOT / "Sources/MiriCore/EngineKey.swift").read_text()
    problems = []
    for engine_function, swift_list in [("virtual_keycode", "layoutKeys"), ("literal_keycode", "literalKeys"),
                                        ("parse_modifiers", "modifierNames")]:
        body = re.search(rf"\n(?:pub(?:\([^)]*\))?\s+)?fn {engine_function}\(.*?\n}}\n", engine, re.S)
        listed = re.search(rf"static let {swift_list}: [^=]+ = \[(.*?)\n    \]", swift, re.S)
        if not body or not listed:
            problems.append(f"cannot find {engine_function} in the engine or {swift_list} in EngineKey.swift")
            continue
        if engine_function == "parse_modifiers":
            matches = set(re.findall(r'^\s*"(\w+)" => Modifiers::', body.group(0), re.M)) == set(
                re.findall(r'"(\w+)"', listed.group(1)))
        else:
            # Order matters: the engine uses the first table entry whose layout character matches a key name.
            pair = r'\("(\w+)", 0x([0-9a-f]+)\)'
            engine_pairs = [(name, int(code, 16)) for name, code in re.findall(pair, body.group(0))]
            swift_pairs = [(name, int(code, 16)) for name, code in re.findall(pair, listed.group(1))]
            matches = bool(engine_pairs) and engine_pairs == swift_pairs
        if not matches:
            problems.append(
                f"EngineKey.{swift_list} no longer matches the engine's {engine_function} in "
                "crates/paneru-engine/src/config/keymap.rs"
            )
    return problems


def main() -> int:
    problems = []
    package = (ROOT / "Package.swift").read_text()
    build = (ROOT / "scripts/build-app.sh").read_text()
    package_macos = re.search(r'\.macOS\("([\d.]+)"\)', package).group(1)
    plist_macos = re.search(r"<key>LSMinimumSystemVersion</key><string>([\d.]+)</string>", build).group(1)
    for name, value in [("Package.swift platform", package_macos), ("Info.plist minimum", plist_macos)]:
        if value != SUPPORTED_MACOS:
            problems.append(f"{name} is macOS {value}; release scope supports macOS {SUPPORTED_MACOS} and later")

    # Development builds must never share the release identity, or they share its Accessibility grant.
    if f'bundle_id="{DEVELOPER_APP_ID}"' not in build or f'bundle_id="{RELEASE_APP_ID}"' not in build:
        problems.append(
            f"scripts/build-app.sh must assign {DEVELOPER_APP_ID} for developer builds and {RELEASE_APP_ID} for release builds"
        )
    if (f'engine_id="{DEVELOPER_ENGINE_ID}"' not in build
            or f'engine_id="{RELEASE_ENGINE_ID}"' not in build
            or "--features miri-developer" not in build):
        problems.append(
            f"scripts/build-app.sh must assign {DEVELOPER_ENGINE_ID} for developer builds and {RELEASE_ENGINE_ID} for release builds"
        )
    release_scope = (ROOT / "decisions/release-scope.md").read_text()
    if f"The bundle ID is `{RELEASE_APP_ID}`" not in release_scope:
        problems.append(f"decisions/release-scope.md no longer names the release identity {RELEASE_APP_ID}")
    developer_plist = ENGINE / "assets/Info.developer.plist"
    if not developer_plist.exists() or f"<string>{DEVELOPER_ENGINE_ID}</string>" not in developer_plist.read_text():
        problems.append(f"the engine's assets/Info.developer.plist must embed {DEVELOPER_ENGINE_ID}")

    pinned_rust = tomllib.loads((ROOT / "rust-toolchain.toml").read_text())["toolchain"]["channel"]
    engine_rust = tomllib.loads((ENGINE / "Cargo.toml").read_text())["package"]["rust-version"]
    if version(pinned_rust) < version(engine_rust):
        problems.append(f"rust-toolchain.toml pins {pinned_rust}, below the engine's rust-version {engine_rust}")

    pin = subprocess.run(["git", "-C", str(ROOT), "ls-files", "--stage", "vendor/paneru"],
                         capture_output=True, text=True, check=True).stdout.split()[1]
    head = git("rev-parse", "HEAD").stdout.strip()
    if head != pin:
        problems.append(f"engine checkout {head or 'missing'} differs from the recorded pin {pin}; "
                        "run git submodule update --init")
    else:
        git("fetch", "--quiet", "origin", f"{ENGINE_BRANCH}:refs/remotes/origin/{ENGINE_BRANCH}")
        if git("merge-base", "--is-ancestor", ENGINE_BASE, pin).returncode != 0:
            problems.append(f"engine pin {pin} does not descend from the v0.5.3 base {ENGINE_BASE}")
        if git("merge-base", "--is-ancestor", pin, f"origin/{ENGINE_BRANCH}").returncode != 0:
            problems.append(f"engine pin {pin} is not published on the fork's {ENGINE_BRANCH} branch")

    if "let argv = command.split('_')" not in (ENGINE / "crates/paneru-engine/src/config/schema.rs").read_text():
        problems.append(
            "the engine no longer splits [bindings] keys on '_' in crates/paneru-engine/src/config/schema.rs; "
            "update Sources/MiriCore/EngineCommand.swift to match"
        )
    for name, digest in MIRRORED_PARSER.items():
        source = ENGINE / name
        if not source.exists() or hashlib.sha256(source.read_bytes()).hexdigest() != digest:
            problems.append(f"the engine's {name} changed; check that Sources/MiriCore/EngineCommand.swift still "
                            "mirrors it, then update MIRRORED_PARSER in scripts/check-compat.py")

    problems += key_name_problems()
    problems += query_state_schema_problems()
    problems += wire_protocol_parity_problems()
    problems += settings_options_parity_problems()
    problems += window_rules_parity_problems()
    problems += formal_verification_skills_problems()
    problems += modeled_swift_sync_problems()

    for problem in problems:
        print(problem)
    print(f"check-compat: macOS {SUPPORTED_MACOS}+, Rust {pinned_rust}, engine {pin[:7]}, "
          f"{len(problems)} problem(s)", file=sys.stderr)
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
