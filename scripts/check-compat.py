#!/usr/bin/env python3
"""Check that declared platform, toolchain, and engine versions agree with each other."""
import hashlib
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


def version(text: str) -> tuple[int, ...]:
    return tuple(int(part) for part in text.split("."))


def git(*args: str) -> subprocess.CompletedProcess:
    return subprocess.run(["git", "-C", str(ENGINE), *args], capture_output=True, text=True)


def camel_to_snake(name: str) -> str:
    return re.sub(r"([a-z0-9])([A-Z])", r"\1_\2", name).lower()


def rust_struct_fields(source: str, struct_name: str) -> set[str]:
    match = re.search(rf"\bpub struct {struct_name}\s*\{{(.*?)\n\}}", source, re.S)
    if not match:
        return set()
    return set(re.findall(r"^\s*pub\s+(\w+)\s*:", match.group(1), re.M))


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


# WindowRule matching/specificity functions in vendor/paneru/crates/paneru-engine/src/config.rs mirrored by Sources/MiriCore/WindowRules.swift.
MIRRORED_WINDOW_RULE_FUNCTIONS = {
    "has_title_filter": "a2f2d40d5e48d3e1724e1f0d0219c31bc0b1dbd1f859d2e8f411057d23bbf06f",
    "targets_window_kind": "0dc0a8c7109b628d5346f3106729032e4c78c84288dd3c0aa9581f98970326a1",
    "specificity": "903374047b8ac170bc2c91e2e149b0615261685b8d38b5869b42150561c707fc",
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
    config_rs = (engine_root / "crates/paneru-engine/src/config.rs").read_text(encoding="utf-8")
    padding_rs = (engine_root / "crates/paneru-engine/src/config/padding.rs").read_text(encoding="utf-8")
    swipe_rs = (engine_root / "crates/paneru-engine/src/config/swipe.rs").read_text(encoding="utf-8")
    decorations_rs = (engine_root / "crates/paneru-engine/src/config/decorations.rs").read_text(encoding="utf-8")

    problems: list[str] = []
    checks = [
        (("options",), config_rs, "MainOptions", "vendor/paneru/crates/paneru-engine/src/config.rs"),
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

    window_fields = rust_all_struct_fields(config_rs, "WindowParams")
    window_swift_keys = set(re.findall(r'\b(?:rule|floating)\s*,\s*(?:key:\s*)?"([a-z0-9_]+)"', settings_swift))
    if not window_fields or not window_swift_keys:
        problems.append(
            "cannot parse [windows.*] keys in Sources/MiriCore/Settings.swift or WindowParams in "
            "vendor/paneru/crates/paneru-engine/src/config.rs"
        )
    else:
        for key in sorted(window_swift_keys - window_fields):
            problems.append(
                f'Sources/MiriCore/Settings.swift uses [windows.*].{key}, which is missing from '
                "WindowParams in vendor/paneru/crates/paneru-engine/src/config.rs"
            )
    return problems


def window_rules_parity_problems(engine_root: Path = ENGINE) -> list[str]:
    config_rs = (engine_root / "crates/paneru-engine/src/config.rs").read_text(encoding="utf-8")
    problems: list[str] = []
    for fn_name, digest in MIRRORED_WINDOW_RULE_FUNCTIONS.items():
        match = re.search(rf"(?:pub\(crate\)\s+)?fn {fn_name}\(&self\) -> (?:bool|u8) \{{.*?\n    \}}", config_rs, re.S)
        if not match or hashlib.sha256(match.group(0).encode("utf-8")).hexdigest() != digest:
            problems.append(
                f"WindowParams::{fn_name} in vendor/paneru/crates/paneru-engine/src/config.rs changed; "
                "update Sources/MiriCore/WindowRules.swift to match, then update MIRRORED_WINDOW_RULE_FUNCTIONS in "
                "scripts/check-compat.py"
            )
    return problems


def key_name_problems() -> list[str]:
    engine = (ENGINE / "crates/paneru-engine/src/config.rs").read_text()
    swift = (ROOT / "Sources/MiriCore/EngineKey.swift").read_text()
    problems = []
    for engine_function, swift_list in [("virtual_keycode", "layoutKeys"), ("literal_keycode", "literalKeys"),
                                        ("parse_modifiers", "modifierNames")]:
        body = re.search(rf"\nfn {engine_function}\(.*?\n}}\n", engine, re.S)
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
                "crates/paneru-engine/src/config.rs"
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

    if "let argv = command.split('_')" not in (ENGINE / "crates/paneru-engine/src/config.rs").read_text():
        problems.append(
            "the engine no longer splits [bindings] keys on '_' in crates/paneru-engine/src/config.rs; "
            "update Sources/MiriCore/EngineCommand.swift to match"
        )
    for name, digest in MIRRORED_PARSER.items():
        source = ENGINE / name
        if not source.exists() or hashlib.sha256(source.read_bytes()).hexdigest() != digest:
            problems.append(f"the engine's {name} changed; check that Sources/MiriCore/EngineCommand.swift still "
                            "mirrors it, then update MIRRORED_PARSER in scripts/check-compat.py")

    problems += key_name_problems()
    problems += query_state_schema_problems()
    problems += settings_options_parity_problems()
    problems += window_rules_parity_problems()

    for problem in problems:
        print(problem)
    print(f"check-compat: macOS {SUPPORTED_MACOS}+, Rust {pinned_rust}, engine {pin[:7]}, "
          f"{len(problems)} problem(s)", file=sys.stderr)
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
