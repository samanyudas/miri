#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
development=false
if [[ "${1:-}" == "--allow-dirty-engine" && $# == 1 ]]; then
    development=true
elif [[ $# != 0 ]]; then
    echo "Usage: $0 [--allow-dirty-engine]" >&2
    exit 2
fi
[[ "$(uname -m)" == arm64 ]] || { echo "This prototype requires an arm64 Mac." >&2; exit 1; }
revision=$(git -C vendor/paneru rev-parse HEAD)
pin=$(git ls-files --stage vendor/paneru | awk '{print $2}')
[[ "$revision" == "$pin" ]] || { echo "Engine HEAD differs from the recorded submodule pin." >&2; exit 1; }
git -C vendor/paneru merge-base --is-ancestor 24edaa97c52b785d8d1ce88d1359a088c5a865c2 HEAD || {
    echo "The engine must descend from the required v0.5.3 base (24edaa97c52b785d8d1ce88d1359a088c5a865c2)." >&2
    exit 1
}
if [[ -n "$(git -C vendor/paneru status --porcelain)" ]]; then
    $development || { echo "The engine checkout is dirty. Commit and pin the patch first." >&2; exit 1; }
    revision="${revision}-dirty"
fi
# The linker reads the SDK version only from -isysroot or SDKROOT, and swift build passes neither to it.
# Without -isysroot it records the minimum macOS version as the SDK, and newer macOS then runs Miri in a compatibility mode.
# Build the Swift app and Rust engine concurrently; they are independent until bundling below.
sdk=$(xcrun --sdk macosx --show-sdk-path)
swift_log=$(mktemp)
cargo_log=$(mktemp)
trap 'rm -f "$swift_log" "$cargo_log"' EXIT

swift build -Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$sdk" >"$swift_log" 2>&1 &
swift_pid=$!
env -u CARGO_BUILD_TARGET cargo build --manifest-path vendor/paneru/Cargo.toml \
    --target-dir "$PWD/vendor/paneru/target" --locked --bin paneru --no-default-features --features miri-developer >"$cargo_log" 2>&1 &
cargo_pid=$!

swift_status=0
wait "$swift_pid" || swift_status=$?
cargo_status=0
wait "$cargo_pid" || cargo_status=$?
cat "$swift_log"
cat "$cargo_log"
(( swift_status == 0 && cargo_status == 0 )) || exit 1
bin=$(swift build --show-bin-path)
bundle="$PWD/.build/app/Miri Developer.app"
rm -rf "$bundle"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Helpers" "$bundle/Contents/Resources"
# Miri Developer uses the yellow icon so it never passes for the released Miri, which uses the blue AppIcon.icon.
# actool compiles the Icon Composer file into Assets.car, which holds the Light, Dark, and tinted icons, and an .icns fallback.
icon_name=AppIcon-Developer
icon_log="$PWD/.build/app/actool.log"
xcrun actool "assets/$icon_name.icon" --compile "$bundle/Contents/Resources" --app-icon "$icon_name" \
    --platform macosx --target-device mac --minimum-deployment-target 15.0 --enable-on-demand-resources NO \
    --output-partial-info-plist "$PWD/.build/app/icon-info.plist" >"$icon_log" 2>&1 || {
    cat "$icon_log" >&2
    exit 1
}
[[ -s "$bundle/Contents/Resources/Assets.car" && -s "$bundle/Contents/Resources/$icon_name.icns" ]] || {
    echo "actool did not write Assets.car and $icon_name.icns. See $icon_log." >&2
    exit 1
}
cp assets/menubar-icon.svg assets/menubar-icon-stopped.svg "$bundle/Contents/Resources/"
cp "$bin/Miri" "$bundle/Contents/MacOS/Miri"
cp vendor/paneru/target/debug/paneru "$bundle/Contents/Helpers/miri-engine"
[[ "$(lipo -archs "$bundle/Contents/MacOS/Miri")" == arm64 ]]
[[ "$(lipo -archs "$bundle/Contents/Helpers/miri-engine")" == arm64 ]]
linked_sdk=$(vtool -show-build "$bundle/Contents/MacOS/Miri" | awk '$1 == "sdk" {print $2}')
[[ "$linked_sdk" == "$(xcrun --sdk macosx --show-sdk-version)" ]] || {
    echo "Miri records SDK $linked_sdk, not the installed SDK. Check the -isysroot linker flag above." >&2
    exit 1
}
cp LICENSE "$bundle/Contents/Resources/Miri-GPL-3.0.txt"
cp vendor/paneru/LICENSE.txt "$bundle/Contents/Resources/Paneru-MIT.txt"
printf '%s\n' "$revision" > "$bundle/Contents/Resources/engine-revision.txt"
# The string catalog becomes one .lproj folder per language. English needs only the plural forms,
# because each English string is its own key.
xcrun xcstringstool compile Localization/Localizable.xcstrings --output-directory "$bundle/Contents/Resources"
# macOS shows a translation only for a language that Info.plist lists, so list every language the catalog holds.
localizations=$(python3 - <<'PY'
import json
catalog = json.load(open("Localization/Localizable.xcstrings", encoding="utf-8"))
languages = {"en"} | {language for entry in catalog["strings"].values() for language in entry.get("localizations", {})}
print("".join(f"<string>{language}</string>" for language in sorted(languages)))
PY
)
# Optional Kelviq client config (reads .env.local if present; never bundles server keys).
kelviq_plist=""
kelviq_env="${KELVIQ_ENV:-}"
kelviq_client_key="${KELVIQ_CLIENT_API_KEY:-}"
kelviq_product_id="${KELVIQ_PRODUCT_ID:-}"
if [[ -f .env.local ]]; then
    while IFS='=' read -r k v; do
        [[ -z "$k" || "$k" == \#* ]] && continue
        v="${v%$'\r'}"
        case "$k" in
            KELVIQ_ENV) [[ -z "$kelviq_env" ]] && kelviq_env="$v" ;;
            KELVIQ_CLIENT_API_KEY) [[ -z "$kelviq_client_key" ]] && kelviq_client_key="$v" ;;
            KELVIQ_PRODUCT_ID) [[ -z "$kelviq_product_id" ]] && kelviq_product_id="$v" ;;
        esac
    done < .env.local
fi
if [[ -n "$kelviq_client_key" ]]; then
    kelviq_env="${kelviq_env:-sandbox}"
    kelviq_plist="<key>KelviqEnvironment</key><string>${kelviq_env}</string>
<key>KelviqClientAPIKey</key><string>${kelviq_client_key}</string>"
    if [[ -n "$kelviq_product_id" ]]; then
        kelviq_plist="${kelviq_plist}
<key>KelviqProductID</key><string>${kelviq_product_id}</string>"
    fi
fi
cat > "$bundle/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.samanyudas.miri.dev</string>
<key>CFBundleName</key><string>Miri Developer</string>
<key>CFBundleDisplayName</key><string>Miri Developer</string>
<key>CFBundleIconFile</key><string>$icon_name</string>
<key>CFBundleIconName</key><string>$icon_name</string>
<key>CFBundleExecutable</key><string>Miri</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>0.0.1</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleLocalizations</key><array>$localizations</array>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>LSUIElement</key><true/>
$kelviq_plist
</dict></plist>
PLIST
# A stable identity keeps the Accessibility grant across rebuilds. Without one, ad-hoc signing still works.
identity=-
if security unlock-keychain -p miri-developer-signing "$HOME/Library/Keychains/miri-developer-signing.keychain-db" 2>/dev/null \
    && security find-identity -p codesigning | grep -q '"Miri Developer Local Signing"'; then
    identity="Miri Developer Local Signing"
fi
codesign --force --sign "$identity" --identifier io.github.samanyudas.miri.dev.engine "$bundle/Contents/Helpers/miri-engine"
codesign --force --sign "$identity" "$bundle"
codesign --verify --strict "$bundle/Contents/Helpers/miri-engine"
codesign --verify --strict "$bundle"
[[ "$identity" == - ]] && echo "Signed ad-hoc. Run scripts/setup-signing.sh to keep the Accessibility grant across rebuilds."
printf 'Built %s\nEngine source %s\nSigned with %s\n' "$bundle" "$revision" "$identity"
