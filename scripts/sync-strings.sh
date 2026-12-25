#!/usr/bin/env bash
# Checks that every interface literal in Sources is localized, keeps Localization/Localizable.xcstrings equal to
# the strings the Swift compiler extracts, and checks that every string has a translation in each shipped language (#350).
# Usage: scripts/sync-strings.sh                           adds new strings and removes ones the code no longer uses
#        scripts/sync-strings.sh --check                   exits 1 when the catalog is out of date, and changes nothing
#        scripts/sync-strings.sh --check --stringsdata DIR reuses compiler-emitted .stringsdata files from an existing build
set -euo pipefail
cd "$(dirname "$0")/.."

check_only=false
prebuilt_stringsdata=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --check)
            check_only=true
            shift
            ;;
        --stringsdata)
            [[ $# -ge 2 ]] || { echo "usage: scripts/sync-strings.sh [--check] [--stringsdata DIR]" >&2; exit 2; }
            prebuilt_stringsdata="$2"
            shift 2
            ;;
        *)
            echo "usage: scripts/sync-strings.sh [--check] [--stringsdata DIR]" >&2
            exit 2
            ;;
    esac
done

catalog=Localization/Localizable.xcstrings
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

if [[ -n "$prebuilt_stringsdata" ]]; then
    [[ -d "$prebuilt_stringsdata" ]] || {
        echo "Missing stringsdata directory: $prebuilt_stringsdata" >&2
        exit 1
    }
    stringsdata="$work/stringsdata"
    mkdir -p "$stringsdata"
    # Filter pre-emitted .stringsdata files (for example from `swift test -Xswiftc -emit-localized-strings`) to
    # shipped app/core Swift sources (every Sources/**/*.swift except Sources/AXFixture and Sources/MiriCLI),
    # prune deleted sources from the cache dir, and verify complete coverage.
    python3 - "$prebuilt_stringsdata" "$stringsdata" <<'PY'
import glob, json, os, shutil, subprocess, sys
src_dir, dst_dir = sys.argv[1], sys.argv[2]
repo_root = os.path.realpath(".")
tracked = subprocess.check_output(["git", "ls-files", "Sources"], text=True).splitlines()
expected = {
    p for p in tracked
    if p.endswith(".swift") and not p.startswith(("Sources/AXFixture/", "Sources/MiriCLI/"))
}
covered = set()
for path in sorted(glob.glob(os.path.join(src_dir, "*.stringsdata"))):
    with open(path, encoding="utf-8") as handle:
        source = json.load(handle)["source"]
    if not os.path.isfile(source):
        os.remove(path)
        continue
    rel = os.path.relpath(os.path.realpath(source), repo_root)
    if rel in expected:
        covered.add(rel)
        shutil.copy2(path, os.path.join(dst_dir, os.path.basename(path)))
missing = sorted(expected - covered)
if missing:
    print(f"Missing .stringsdata for {len(missing)} source file(s): {', '.join(missing[:5])}", file=sys.stderr)
    sys.exit(1)
PY
else
    # The compiler writes one .stringsdata file per source file, with every key that SwiftUI or String(localized:) looks up.
    # A separate build path keeps these flags from invalidating the normal build.
    # An incremental build rewrites only the files it compiles, so the folder lasts between runs,
    # and a file whose source is gone is removed.
    stringsdata=.build/strings/stringsdata
    mkdir -p "$stringsdata"
    swift build --product Miri --build-path .build/strings \
        -Xswiftc -emit-localized-strings -Xswiftc -emit-localized-strings-path -Xswiftc "$PWD/$stringsdata" >/dev/null
    python3 - "$stringsdata" <<'PY'
import glob, json, os, sys
for path in glob.glob(os.path.join(sys.argv[1], "*.stringsdata")):
    with open(path, encoding="utf-8") as handle:
        source = json.load(handle)["source"]
    if not os.path.isfile(source):
        os.remove(path)
PY
fi

# Every literal that reads like interface text must be localized where it stands.
python3 scripts/check-strings.py --check "$stringsdata"

mkdir -p "$work/catalog"
cp "$catalog" "$work/catalog/Localizable.xcstrings"
xcrun xcstringstool sync "$work/catalog/Localizable.xcstrings" --stringsdata "$stringsdata"/*.stringsdata
# sync keeps a string the code no longer uses and marks it stale, so remove those here.
python3 - "$work/catalog/Localizable.xcstrings" <<'PY'
import json, sys
path = sys.argv[1]
catalog = json.load(open(path, encoding="utf-8"))
catalog["strings"] = {key: value for key, value in catalog["strings"].items() if value.get("extractionState") != "stale"}
with open(path, "w", encoding="utf-8") as file:
    json.dump(catalog, file, ensure_ascii=False, indent=2, sort_keys=True)
    file.write("\n")
PY

if $check_only; then
    if ! diff -u "$catalog" "$work/catalog/Localizable.xcstrings" >"$work/diff"; then
        head -40 "$work/diff" >&2
        echo "$catalog is out of date. Run make strings-update and commit the result." >&2
        exit 1
    fi
    echo "$catalog matches the strings in Sources."
    # New or changed English text is a new key, so it fails here until it is translated. TRANSLATION.md says how.
    python3 scripts/check-strings.py --translations "$catalog"
else
    cp "$work/catalog/Localizable.xcstrings" "$catalog"
    echo "Updated $catalog."
fi
