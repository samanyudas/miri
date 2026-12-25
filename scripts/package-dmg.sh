#!/bin/bash
# Packages the built app into a compressed disk image and checks the mounted copy.
set -euo pipefail
cd "$(dirname "$0")/.."

release=false
version=""
sign_identity=""
notarize=false

usage() {
    cat >&2 <<'USAGE'
Usage:
  scripts/package-dmg.sh
  scripts/package-dmg.sh --release --version <x.y.z> [--sign-identity <id>] [--notarize]
USAGE
    exit 2
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --release)
            release=true
            shift
            ;;
        --version)
            [[ $# -ge 2 ]] || usage
            version="$2"
            shift 2
            ;;
        --sign-identity)
            [[ $# -ge 2 ]] || usage
            sign_identity="$2"
            shift 2
            ;;
        --notarize)
            notarize=true
            shift
            ;;
        *)
            usage
            ;;
    esac
done

if $release; then
    [[ -n "$version" ]] || { echo "Release packaging requires --version <x.y.z>." >&2; exit 2; }
else
    [[ -z "$version" && -z "$sign_identity" ]] || usage
    $notarize && usage
fi

# hdiutil fails intermittently on CI runners, often with "Resource busy",
# while another process still holds the image. Retry, and show each failure.
retry() {
    local attempt
    for attempt in 1 2 3; do
        "$@" && return 0
        echo "package-dmg.sh: attempt $attempt failed: $*" >&2
        [[ "$attempt" -lt 3 ]] && sleep 3
    done
    return 1
}

if ! $release; then
    app=".build/app/Miri Developer.app"
    [[ -d "$app" ]] || { echo "Run scripts/build-app.sh first." >&2; exit 1; }
    revision=$(git rev-parse --short HEAD)
    dmg=".build/Miri-Developer-$revision.dmg"
    staging=$(mktemp -d)
    mount=$(mktemp -d)
    trap 'hdiutil detach -quiet "$mount" 2>/dev/null || true; rm -rf "$staging" "$mount"' EXIT
    trap 'echo "package-dmg.sh: line $LINENO failed: $BASH_COMMAND" >&2' ERR

    ditto "$app" "$staging/Miri Developer.app"
    ln -s /Applications "$staging/Applications"
    rm -f "$dmg"
    retry hdiutil create -quiet -volname "Miri Developer" -srcfolder "$staging" -format UDZO -ov "$dmg"
    retry hdiutil verify -quiet "$dmg"
    retry hdiutil attach -quiet -readonly -nobrowse -mountpoint "$mount" "$dmg"
    codesign --verify --strict "$mount/Miri Developer.app"
    codesign --verify --strict "$mount/Miri Developer.app/Contents/Resources/bin/miri"
    codesign --verify --strict "$mount/Miri Developer.app/Contents/Helpers/miri-engine"
    cmp "$app/Contents/Resources/engine-revision.txt" "$mount/Miri Developer.app/Contents/Resources/engine-revision.txt"
    printf 'Packaged %s (%s)\n' "$dmg" "$(du -h "$dmg" | cut -f1)"
    exit 0
fi

app=".build/app/Miri.app"
[[ -d "$app" ]] || { echo "Run scripts/build-app.sh --release --version $version first." >&2; exit 1; }

dmgbuild_bin="${DMGBUILD:-dmgbuild}"
command -v "$dmgbuild_bin" >/dev/null 2>&1 || {
    echo "dmgbuild not found (install with 'pip install dmgbuild' or set DMGBUILD=/path/to/dmgbuild)." >&2
    exit 1
}

dmg=".build/Miri-${version}.dmg"
checksum_file="${dmg}.sha256"
mount=$(mktemp -d)
trap 'hdiutil detach -quiet "$mount" 2>/dev/null || true; rm -rf "$mount"' EXIT
trap 'echo "package-dmg.sh: line $LINENO failed: $BASH_COMMAND" >&2' ERR

rm -f "$dmg" "$checksum_file"
retry "$dmgbuild_bin" \
    -s assets/dmg/dmgbuild-settings.py \
    -D "app_path=$PWD/$app" \
    -D "app_name=Miri.app" \
    -D "background=$PWD/assets/dmg/background.png" \
    "Miri" \
    "$dmg"

identity="${sign_identity:-${APPLE_SIGNING_IDENTITY:-}}"
if [[ -n "$identity" && "$identity" != - ]]; then
    codesign --force --timestamp --sign "$identity" "$dmg"
    codesign --verify --strict --verbose=2 "$dmg"
fi

if $notarize; then
    [[ -n "$identity" && "$identity" != - ]] || { echo "--notarize requires a Developer ID signing identity." >&2; exit 1; }
    [[ -n "${APPLE_NOTARY_KEY_PATH:-}" && -f "$APPLE_NOTARY_KEY_PATH" ]] || { echo "APPLE_NOTARY_KEY_PATH must point to the .p8 key file." >&2; exit 1; }
    [[ -n "${APPLE_NOTARY_KEY_ID:-}" && -n "${APPLE_NOTARY_ISSUER_ID:-}" ]] || { echo "APPLE_NOTARY_KEY_ID and APPLE_NOTARY_ISSUER_ID are required." >&2; exit 1; }

    xcrun notarytool submit "$dmg" \
        --key "$APPLE_NOTARY_KEY_PATH" \
        --key-id "$APPLE_NOTARY_KEY_ID" \
        --issuer "$APPLE_NOTARY_ISSUER_ID" \
        --wait
    xcrun stapler staple "$dmg"
    xcrun stapler validate "$dmg"
fi

retry hdiutil verify -quiet "$dmg"
retry hdiutil attach -quiet -readonly -nobrowse -mountpoint "$mount" "$dmg"

[[ -d "$mount/Miri.app" ]] || { echo "Mounted DMG is missing Miri.app." >&2; exit 1; }
[[ -L "$mount/Applications" ]] || { echo "Mounted DMG is missing Applications symlink." >&2; exit 1; }
[[ -f "$mount/.DS_Store" ]] || { echo "Mounted DMG is missing .DS_Store layout." >&2; exit 1; }
compgen -G "$mount/.background*" >/dev/null || { echo "Mounted DMG is missing .background image." >&2; exit 1; }

codesign --verify --deep --strict --verbose=2 "$mount/Miri.app"
codesign --verify --strict --verbose=2 "$mount/Miri.app/Contents/Resources/bin/miri"
codesign --verify --strict --verbose=2 "$mount/Miri.app/Contents/Helpers/miri-engine"
cmp "$app/Contents/Resources/engine-revision.txt" "$mount/Miri.app/Contents/Resources/engine-revision.txt"

mounted_id=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$mount/Miri.app/Contents/Info.plist")
mounted_version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$mount/Miri.app/Contents/Info.plist")
[[ "$mounted_id" == "io.github.samanyudas.miri" ]] || { echo "Unexpected bundle identifier: $mounted_id" >&2; exit 1; }
[[ "$mounted_version" == "$version" ]] || { echo "Unexpected bundle version: $mounted_version (expected $version)" >&2; exit 1; }

if $notarize; then
    spctl --assess --type open --context context:primary-signature -vv "$dmg"
    spctl --assess --type execute -vv "$mount/Miri.app"
fi

(
    cd "$(dirname "$dmg")"
    shasum -a 256 "$(basename "$dmg")" > "$(basename "$checksum_file")"
)
printf 'Packaged %s (%s)\nChecksum %s\n' "$dmg" "$(du -h "$dmg" | cut -f1)" "$(cat "$checksum_file")"
