#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
development=false
release=false
allow_adhoc=false
version=""
build_number=""
sign_identity=""
prebuilt_engine=""

usage() {
    cat >&2 <<'USAGE'
Usage:
  scripts/build-app.sh [--allow-dirty-engine] [--prebuilt-engine <path>]
  scripts/build-app.sh --release --version <x.y.z> [--build-number <n>] [--sign-identity <id>] [--allow-adhoc]
USAGE
    exit 2
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --allow-dirty-engine)
            development=true
            shift
            ;;
        --prebuilt-engine)
            [[ $# -ge 2 ]] || usage
            prebuilt_engine="$2"
            shift 2
            ;;
        --release)
            release=true
            shift
            ;;
        --allow-adhoc)
            allow_adhoc=true
            shift
            ;;
        --version)
            [[ $# -ge 2 ]] || usage
            version="$2"
            shift 2
            ;;
        --build-number)
            [[ $# -ge 2 ]] || usage
            build_number="$2"
            shift 2
            ;;
        --sign-identity)
            [[ $# -ge 2 ]] || usage
            sign_identity="$2"
            shift 2
            ;;
        *)
            usage
            ;;
    esac
done

if $release; then
    $development && { echo "Release builds cannot use --allow-dirty-engine." >&2; exit 2; }
    [[ -z "$prebuilt_engine" ]] || { echo "Release builds cannot use --prebuilt-engine." >&2; exit 2; }
    [[ -n "$version" ]] || { echo "Release builds require --version <x.y.z>." >&2; exit 2; }
    [[ -n "$build_number" ]] || build_number="${GITHUB_RUN_NUMBER:-1}"
else
    [[ -z "$version" && -z "$build_number" && -z "$sign_identity" ]] || usage
    $allow_adhoc && usage
fi
if [[ -n "$prebuilt_engine" && ! -x "$prebuilt_engine" ]]; then
    echo "Prebuilt engine binary not found or not executable: $prebuilt_engine" >&2
    exit 1
fi
[[ "$(uname -m)" == arm64 ]] || { echo "Miri requires an arm64 Mac." >&2; exit 1; }
scripts/fetch-sparkle.sh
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

if $release; then
    swift build -c release -Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$sdk" >"$swift_log" 2>&1 &
    swift_pid=$!
    env -u CARGO_BUILD_TARGET cargo build --release --manifest-path vendor/paneru/Cargo.toml \
        --target-dir "$PWD/vendor/paneru/target" --locked --bin paneru --no-default-features >"$cargo_log" 2>&1 &
    cargo_pid=$!
else
    # Build the developer engine with Paneru's fast-release profile (opt-level = 3, lto = false,
    # codegen-units = 256) so Miri Developer runs without unoptimized Rust precondition overhead.
    # Default to line-tables-only for profiler/backtrace symbols with a small disk footprint, while
    # honoring explicit CARGO_PROFILE_FAST_RELEASE_DEBUG or legacy CARGO_PROFILE_DEV_DEBUG overrides.
    # fast-release inherits release (where Cargo defaults incremental = false), so re-enable incremental
    # compilation for local rebuilds; CARGO_INCREMENTAL=0 still overrides it in CI and low-disk runs.
    dev_engine_debug="${CARGO_PROFILE_FAST_RELEASE_DEBUG:-${CARGO_PROFILE_DEV_DEBUG:-line-tables-only}}"
    dev_engine_incremental="${CARGO_PROFILE_FAST_RELEASE_INCREMENTAL:-true}"
    swift build -Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$sdk" >"$swift_log" 2>&1 &
    swift_pid=$!
    if [[ -n "$prebuilt_engine" ]]; then
        printf 'Using prebuilt developer engine: %s\n' "$prebuilt_engine" >"$cargo_log"
        cargo_pid=""
    else
        env -u CARGO_BUILD_TARGET \
            CARGO_PROFILE_FAST_RELEASE_DEBUG="$dev_engine_debug" \
            CARGO_PROFILE_FAST_RELEASE_INCREMENTAL="$dev_engine_incremental" \
            cargo build --profile fast-release --manifest-path vendor/paneru/Cargo.toml \
            --target-dir "$PWD/vendor/paneru/target" --locked --bin paneru --no-default-features --features miri-developer >"$cargo_log" 2>&1 &
        cargo_pid=$!
    fi
fi

swift_status=0
wait "$swift_pid" || swift_status=$?
cargo_status=0
if [[ -n "$cargo_pid" ]]; then
    wait "$cargo_pid" || cargo_status=$?
fi
cat "$swift_log"
cat "$cargo_log"
(( swift_status == 0 && cargo_status == 0 )) || exit 1
if $release; then
    if [[ -x "$PWD/.build/release/Miri" && -x "$PWD/.build/release/MiriCLI" ]]; then
        bin="$PWD/.build/release"
    else
        bin=$(swift build -c release --show-bin-path)
    fi
    engine_bin="vendor/paneru/target/release/paneru"
    bundle="$PWD/.build/app/Miri.app"
    icon_name=AppIcon
    bundle_id="io.github.samanyudas.miri"
    engine_id="io.github.samanyudas.miri.engine"
    cli_id="io.github.samanyudas.miri.cli"
    bundle_name="Miri"
    short_version="$version"
    bundle_version="$build_number"
else
    if [[ -x "$PWD/.build/debug/Miri" && -x "$PWD/.build/debug/MiriCLI" ]]; then
        bin="$PWD/.build/debug"
    else
        bin=$(swift build --show-bin-path)
    fi
    engine_bin="vendor/paneru/target/fast-release/paneru"
    if [[ -n "$prebuilt_engine" ]]; then
        engine_bin="$prebuilt_engine"
    fi
    bundle="$PWD/.build/app/Miri Developer.app"
    # Miri Developer uses the yellow icon so it never passes for the released Miri, which uses the blue AppIcon.icon.
    icon_name=AppIcon-Developer
    bundle_id="io.github.samanyudas.miri.dev"
    engine_id="io.github.samanyudas.miri.dev.engine"
    cli_id="io.github.samanyudas.miri.dev.cli"
    bundle_name="Miri Developer"
    short_version="0.0.1"
    bundle_version="1"
fi
rm -rf "$bundle"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Helpers" "$bundle/Contents/Resources/bin" "$bundle/Contents/Frameworks"
# actool compiles the Icon Composer file into Assets.car, which holds the Light, Dark, and tinted icons, and an .icns fallback.
# Cache by icon contents, flags, and SDK/Xcode versions so unchanged icons skip ibtoold's cold compile (~9s on CI).
actool_flags=(
    --platform macosx
    --target-device mac
    --minimum-deployment-target 15.0
    --enable-on-demand-resources NO
)
sdk_version=$(xcrun --sdk macosx --show-sdk-version)
xcode_plist="$(xcode-select -p)/../version.plist"
if [[ -f "$xcode_plist" ]]; then
    actool_version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' -c 'Print :ProductBuildVersion' "$xcode_plist")
else
    actool_version=$(xcrun actool --version)
fi
icon_cache_key=$(
    {
        printf '%s\n' "$sdk_version" "$actool_version" "${actool_flags[@]}"
        find "assets/$icon_name.icon" -type f | LC_ALL=C sort | while IFS= read -r icon_file; do
            shasum -a 256 "$icon_file"
        done
    } | shasum -a 256 | awk '{print $1}'
)
icon_cache_dir="$PWD/.build/actool-cache/${icon_name}-${icon_cache_key}"
if [[ -s "$icon_cache_dir/Assets.car" && -s "$icon_cache_dir/$icon_name.icns" ]]; then
    cp "$icon_cache_dir/Assets.car" "$bundle/Contents/Resources/Assets.car"
    cp "$icon_cache_dir/$icon_name.icns" "$bundle/Contents/Resources/$icon_name.icns"
else
    icon_log="$PWD/.build/app/actool.log"
    xcrun actool "assets/$icon_name.icon" --compile "$bundle/Contents/Resources" --app-icon "$icon_name" \
        "${actool_flags[@]}" \
        --output-partial-info-plist "$PWD/.build/app/icon-info.plist" >"$icon_log" 2>&1 || {
        cat "$icon_log" >&2
        exit 1
    }
    [[ -s "$bundle/Contents/Resources/Assets.car" && -s "$bundle/Contents/Resources/$icon_name.icns" ]] || {
        echo "actool did not write Assets.car and $icon_name.icns. See $icon_log." >&2
        exit 1
    }
    mkdir -p "$icon_cache_dir"
    cp "$bundle/Contents/Resources/Assets.car" "$icon_cache_dir/Assets.car"
    cp "$bundle/Contents/Resources/$icon_name.icns" "$icon_cache_dir/$icon_name.icns"
fi
cp assets/menubar-icon.svg assets/menubar-icon-stopped.svg "$bundle/Contents/Resources/"
cp "$bin/Miri" "$bundle/Contents/MacOS/Miri"
cp "$bin/MiriCLI" "$bundle/Contents/Resources/bin/miri"
cp "$engine_bin" "$bundle/Contents/Helpers/miri-engine"
sparkle_src="$bin/Sparkle.framework"
if [[ ! -d "$sparkle_src" ]]; then
    echo "Sparkle.framework not found at $sparkle_src." >&2
    exit 1
fi
ditto "$sparkle_src" "$bundle/Contents/Frameworks/Sparkle.framework"
load_commands=$(otool -l "$bundle/Contents/MacOS/Miri")
if ! grep -Fq "@executable_path/../Frameworks" <<< "$load_commands"; then
    install_name_tool -add_rpath "@executable_path/../Frameworks" "$bundle/Contents/MacOS/Miri"
fi
[[ "$(lipo -archs "$bundle/Contents/MacOS/Miri")" == arm64 ]]
[[ "$(lipo -archs "$bundle/Contents/Resources/bin/miri")" == arm64 ]]
[[ "$(lipo -archs "$bundle/Contents/Helpers/miri-engine")" == arm64 ]]
linked_sdk=$(vtool -show-build "$bundle/Contents/MacOS/Miri" | awk '$1 == "sdk" {print $2}')
[[ "$linked_sdk" == "$sdk_version" ]] || {
    echo "Miri records SDK $linked_sdk, not the installed SDK. Check the -isysroot linker flag above." >&2
    exit 1
}
cli_linked_sdk=$(vtool -show-build "$bundle/Contents/Resources/bin/miri" | awk '$1 == "sdk" {print $2}')
[[ "$cli_linked_sdk" == "$sdk_version" ]] || {
    echo "miri records SDK $cli_linked_sdk, not the installed SDK. Check the -isysroot linker flag above." >&2
    exit 1
}
engine_sdk=$(vtool -show-build "$bundle/Contents/Helpers/miri-engine" | awk '$1 == "sdk" {print $2}')
[[ "$engine_sdk" == "$sdk_version" ]] || {
    engine_profile=$(if $release; then echo release; else echo fast-release; fi)
    echo "miri-engine records SDK $engine_sdk, not the installed SDK $sdk_version. Clean and rebuild it with: cargo clean --manifest-path vendor/paneru/Cargo.toml -p paneru --profile $engine_profile" >&2
    exit 1
}
cp LICENSE "$bundle/Contents/Resources/Miri-AGPL-3.0.txt"
cp vendor/paneru/LICENSE "$bundle/Contents/Resources/Paneru-AGPL-3.0.txt"
cp vendor/paneru/LICENSE-MIT.txt "$bundle/Contents/Resources/Paneru-MIT.txt"
cp vendor/Sparkle.xcframework/LICENSE "$bundle/Contents/Resources/Sparkle-LICENSE.txt"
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
# Optional Kelviq client config (reads .env.local only in dev builds; never bundles server keys).
kelviq_plist=""
kelviq_env="${KELVIQ_ENV:-}"
kelviq_client_key="${KELVIQ_CLIENT_API_KEY:-}"
kelviq_product_id="${KELVIQ_PRODUCT_ID:-}"
if ! $release && [[ -f .env.local ]]; then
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
    if $release; then
        kelviq_env="${kelviq_env:-production}"
    else
        kelviq_env="${kelviq_env:-sandbox}"
    fi
    kelviq_plist="<key>KelviqEnvironment</key><string>${kelviq_env}</string>
<key>KelviqClientAPIKey</key><string>${kelviq_client_key}</string>"
    if [[ -n "$kelviq_product_id" ]]; then
        kelviq_plist="${kelviq_plist}
<key>KelviqProductID</key><string>${kelviq_product_id}</string>"
    fi
fi
sparkle_plist=""
sparkle_public_key="${SPARKLE_PUBLIC_ED_KEY:-}"
sparkle_feed_url="${SPARKLE_FEED_URL:-https://releases.miriwm.app/appcast.xml}"
if $release && [[ -n "$sparkle_public_key" ]]; then
    sparkle_plist="<key>SUFeedURL</key><string>${sparkle_feed_url}</string>
<key>SUPublicEDKey</key><string>${sparkle_public_key}</string>
<key>SUEnableAutomaticChecks</key><true/>
<key>SUScheduledCheckInterval</key><integer>86400</integer>"
fi
cat > "$bundle/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$bundle_id</string>
<key>CFBundleName</key><string>$bundle_name</string>
<key>CFBundleDisplayName</key><string>$bundle_name</string>
<key>CFBundleIconFile</key><string>$icon_name</string>
<key>CFBundleIconName</key><string>$icon_name</string>
<key>CFBundleExecutable</key><string>Miri</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>$bundle_version</string>
<key>CFBundleShortVersionString</key><string>$short_version</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleLocalizations</key><array>$localizations</array>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>LSUIElement</key><true/>
<key>CFBundleURLTypes</key><array><dict>
<key>CFBundleTypeRole</key><string>Viewer</string>
<key>CFBundleURLName</key><string>$bundle_id</string>
<key>CFBundleURLSchemes</key><array><string>miri</string></array>
</dict></array>
$kelviq_plist
$sparkle_plist
</dict></plist>
PLIST
sign_sparkle() {
    local framework="$bundle/Contents/Frameworks/Sparkle.framework"
    local xpc
    for xpc in "$framework"/Versions/B/XPCServices/*.xpc; do
        [[ -d "$xpc" ]] || continue
        codesign "${sign_flags[@]}" --preserve-metadata=entitlements "$xpc"
    done
    if [[ -f "$framework/Versions/B/Autoupdate" ]]; then
        codesign "${sign_flags[@]}" "$framework/Versions/B/Autoupdate"
    fi
    if [[ -d "$framework/Versions/B/Updater.app" ]]; then
        codesign "${sign_flags[@]}" "$framework/Versions/B/Updater.app"
    fi
    codesign "${sign_flags[@]}" "$framework"
}

if $release; then
    identity="${sign_identity:-${APPLE_SIGNING_IDENTITY:-}}"
    if [[ -z "$identity" ]]; then
        if $allow_adhoc; then
            identity=-
        else
            echo "Release builds require --sign-identity or APPLE_SIGNING_IDENTITY (or --allow-adhoc for local dry-runs)." >&2
            exit 1
        fi
    fi
    sign_flags=(--force --sign "$identity")
    if [[ "$identity" != - ]]; then
        sign_flags+=(--options runtime --timestamp)
    fi
    sign_sparkle
    codesign "${sign_flags[@]}" --identifier "$cli_id" "$bundle/Contents/Resources/bin/miri"
    codesign "${sign_flags[@]}" --identifier "$engine_id" "$bundle/Contents/Helpers/miri-engine"
    codesign "${sign_flags[@]}" "$bundle"
else
    # A stable identity keeps the Accessibility grant across rebuilds. Without one, ad-hoc signing still works.
    identity=-
    if security unlock-keychain -p miri-developer-signing "$HOME/Library/Keychains/miri-developer-signing.keychain-db" 2>/dev/null \
        && identities=$(security find-identity -p codesigning) \
        && grep -Fq '"Miri Developer Local Signing"' <<< "$identities"; then
        identity="Miri Developer Local Signing"
    fi
    sign_flags=(--force --sign "$identity")
    sign_sparkle
    codesign "${sign_flags[@]}" --identifier "$cli_id" "$bundle/Contents/Resources/bin/miri"
    codesign "${sign_flags[@]}" --identifier "$engine_id" "$bundle/Contents/Helpers/miri-engine"
    codesign "${sign_flags[@]}" "$bundle"
fi
codesign --verify --strict --verbose=2 "$bundle/Contents/Frameworks/Sparkle.framework"
codesign --verify --strict --verbose=2 "$bundle/Contents/Resources/bin/miri"
codesign --verify --strict --verbose=2 "$bundle/Contents/Helpers/miri-engine"
codesign --verify --deep --strict --verbose=2 "$bundle"
if ! $release && [[ "$identity" == - ]]; then
    echo "Signed ad-hoc. Run scripts/setup-signing.sh to keep the Accessibility grant across rebuilds."
fi
printf 'Built %s (%s / %s)\nEngine source %s\nSigned with %s\n' "$bundle" "$short_version" "$bundle_version" "$revision" "$identity"
