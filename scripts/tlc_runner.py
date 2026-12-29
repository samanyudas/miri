#!/usr/bin/env python3
"""Shared TLC/Java download, invocation, sharding, and trace formatting helpers."""
import hashlib
import os
import platform
import re
import subprocess
import sys
import tarfile
import tempfile
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

TLA2TOOLS = (
    "https://github.com/tlaplus/tlaplus/releases/download/v1.7.4/tla2tools.jar",
    "936a262061c914694dfd669a543be24573c45d5aa0ff20a8b96b23d01e050e88",
)
TEMURIN = "https://github.com/adoptium/temurin21-binaries/releases/download/jdk-21.0.13%2B9/"
JRE = {
    ("Darwin", "arm64"): (
        TEMURIN + "OpenJDK21U-jre_aarch64_mac_hotspot_21.0.13_9.tar.gz",
        "225bab0a09491ef06835488cd942f5d2befa9a0410a2484f0c8bbcf7506ec09a",
        "jdk-21.0.13+9-jre/Contents/Home/bin/java",
    ),
    ("Linux", "x86_64"): (
        TEMURIN + "OpenJDK21U-jre_x64_linux_hotspot_21.0.13_9.tar.gz",
        "a535a1df9c6284d9618872984e026ae0352d1f7e9e0605425c0e6114f47351dd",
        "jdk-21.0.13+9-jre/bin/java",
    ),
}
# A full run takes seconds, so a run past this limit has a model with no bound.
TLC_TIMEOUT = 120
CACHE = Path(os.environ.get("XDG_CACHE_HOME", Path.home() / ".cache")) / "miri" / "verification"

# Short-lived single-worker TLC JVMs run in parallel for invariants and mutants; SerialGC + C1-only + bounded heap
# avoid startup overhead. Large state graphs and temporal liveness tableaux benefit from C2 JIT + ParallelGC.
JVM_FLAGS = ["-XX:+UseSerialGC", "-Xms64m", "-Xmx256m", "-XX:TieredStopAtLevel=1"]
C2_JVM_FLAGS = ["-XX:+UseParallelGC", "-Xms64m", "-Xmx512m"]
DISTINCT_STATES_RE = re.compile(r"(?m)^\d+ states generated, (\d+) distinct states found, 0 states left on queue\.")
STATE_RE = re.compile(r"^State (\d+): <(\w+)|^State \d+: Stuttering|^Back to state \d+")


def download(url: str, sha256: str, destination: Path) -> None:
    if destination.exists() and hashlib.sha256(destination.read_bytes()).hexdigest() == sha256:
        return
    destination.parent.mkdir(parents=True, exist_ok=True)
    print(f"Downloading {url}", file=sys.stderr)
    with urllib.request.urlopen(url) as response:
        data = response.read()
    if hashlib.sha256(data).hexdigest() != sha256:
        sys.exit(f"Checksum mismatch for {url}")
    destination.write_bytes(data)


def tools() -> tuple[str, str]:
    """Returns the java binary and tla2tools.jar. JAVA and TLA2TOOLS override the pinned downloads."""
    jar = os.environ.get("TLA2TOOLS")
    if not jar:
        path = CACHE / "tla2tools-1.7.4.jar"
        download(*TLA2TOOLS, path)
        jar = str(path)
    java = os.environ.get("JAVA")
    if not java:
        key = (platform.system(), platform.machine())
        if key not in JRE:
            sys.exit(f"No pinned Java for {key}. Set JAVA to a Java 11 or later binary.")
        url, sha256, binary = JRE[key]
        archive = CACHE / Path(url).name
        java_path = CACHE / binary
        if not java_path.exists():
            download(url, sha256, archive)
            with tarfile.open(archive) as tar:
                tar.extractall(CACHE, filter="tar")
        java = str(java_path)
    return java, jar


def parse_shard(raw: str | None) -> tuple[int, int] | None:
    if raw is None:
        return None
    match = re.fullmatch(r"(\d+)/(\d+)", raw)
    if not match:
        raise ValueError(f"invalid --shard {raw!r}; expected K/N (for example 1/3)")
    index, total = int(match.group(1)), int(match.group(2))
    if total < 1 or not (1 <= index <= total):
        raise ValueError(f"invalid --shard {raw!r}; K must be in 1..N")
    return index, total


def select_shard(items: list, shard: tuple[int, int] | None) -> list:
    if shard is None:
        return items
    index, total = shard
    return [item for i, item in enumerate(items) if (i % total) == (index - 1)]


def run_tlc_rules(
    java: str,
    jar: str,
    spec: Path,
    invariants: list[str],
    properties: list[str],
    mutant: str,
    *,
    check_deadlock: bool = True,
    jvm_flags: list[str] = JVM_FLAGS,
    workers: int = 1,
    timeout: int = TLC_TIMEOUT,
    timeout_hint: str = "",
) -> tuple[str, str]:
    """Checks one or more rules in a single TLC JVM. Returns ("holds"|"breaks"|"error", output)."""
    try:
        with tempfile.TemporaryDirectory() as tmp:
            # TLC looks for the config next to the spec, so both go in the scratch folder.
            (Path(tmp) / spec.name).write_bytes(spec.read_bytes())
            cfg_lines = []
            if not check_deadlock:
                cfg_lines.append("CHECK_DEADLOCK FALSE")
            cfg_lines += ["SPECIFICATION Spec", f'CONSTANT Mutant = "{mutant}"']
            cfg_lines += [f"INVARIANT {rule}" for rule in invariants]
            cfg_lines += [f"PROPERTY {rule}" for rule in properties]
            (Path(tmp) / "check.cfg").write_text("\n".join(cfg_lines) + "\n")
            result = subprocess.run(
                [
                    java,
                    *jvm_flags,
                    f"-Djava.io.tmpdir={tmp}",
                    "-cp",
                    jar,
                    "tlc2.TLC",
                    "-workers",
                    str(workers),
                    "-metadir",
                    "states",
                    "-config",
                    "check.cfg",
                    spec.name,
                ],
                cwd=tmp,
                capture_output=True,
                text=True,
                timeout=timeout,
            )
    except OSError as error:
        return "error", f"Java could not start: {error}"
    except subprocess.TimeoutExpired:
        message = f"TLC ran longer than {timeout} seconds for {spec.name}."
        return "error", f"{message} {timeout_hint}".strip()
    output = result.stdout + result.stderr
    if "Model checking completed. No error has been found." in output:
        return "holds", output
    if re.search(r"Invariant \w+ is violated|Temporal properties were violated", output):
        return "breaks", output
    return "error", output


def format_field_trace(
    output: str,
    fields: list[str],
    value_pattern: str,
    *,
    verbose_stutter: bool = False,
) -> list[str]:
    """Formats a TLC counterexample as one line per step with selected record fields."""
    lines: list[str] = []
    step: str | None = None
    record = ""

    def flush() -> None:
        if step is None:
            return
        values = []
        for field in fields:
            found = re.search(rf"\b{field} \|-> ({value_pattern})", record)
            if found:
                values.append(f"{field}={found.group(1)}")
        lines.append(f"{step}: " + ", ".join(values))

    for line in output.splitlines():
        match = STATE_RE.match(line)
        if match:
            flush()
            record = ""
            if match.group(2):
                step = f"{match.group(1)}. {match.group(2)}"
            elif verbose_stutter and "Stuttering" in line:
                step = None
                lines.append("   then nothing more happens, forever")
            elif verbose_stutter:
                step = None
                lines.append(f"   then {line.split(':', 1)[0].lower()}, and the steps from there repeat forever")
            else:
                step = None
                lines.append(line.strip())
            continue
        if step is not None:
            record += " " + line.strip()
    flush()
    return lines


def short_trace(output: str) -> list[str]:
    steps = []
    for line in output.splitlines():
        match = STATE_RE.match(line)
        if match and match.group(2):
            steps.append(f"{match.group(1)}. {match.group(2)}")
        elif match:
            steps.append(line.strip())
    return steps


def full_trace(output: str) -> list[str]:
    lines: list[str] = []
    step: str | None = None
    record: list[str] = []

    def flush() -> None:
        if step is not None:
            body = " ".join(record).strip()
            lines.append(f"{step}: {body}" if body else step)

    for raw in output.splitlines():
        match = STATE_RE.match(raw)
        if match:
            flush()
            record = []
            if match.group(2):
                step = f"{match.group(1)}. {match.group(2)}"
            else:
                step = None
                lines.append(raw.strip())
            continue
        if step is not None:
            stripped = raw.strip()
            if not stripped or re.match(r"^\d+ states generated\b", stripped) or stripped.startswith(
                ("Finished ", "Model checking", "The depth", "The average")
            ):
                flush()
                step = None
                record = []
            else:
                record.append(stripped)
    flush()
    return lines
