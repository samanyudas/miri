#!/bin/bash
# Downloads the pinned Sparkle 2 XCFramework into vendor/Sparkle.xcframework with SHA-256 verification.
set -euo pipefail
cd "$(dirname "$0")/.."

version="2.10.1"
expected_sha256="4c2e48a3e50ebcc2c88a58a4c7264a1a99c3c31857ce754357afb9cdb323022a"
expected_license_sha256="389a4e4e9a32f059775b13a06e25a591445ba229d2838d26dd3e7c0c45127cfe"
target_dir="vendor/Sparkle.xcframework"
license_file="$target_dir/LICENSE"
stamp_file="$target_dir/.miri-sparkle-version"
expected_stamp="$version:$expected_sha256:$expected_license_sha256"

if [[ -d "$target_dir" && -f "$license_file" && -f "$stamp_file" && "$(cat "$stamp_file")" == "$expected_stamp" ]]; then
    exit 0
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

archive="$tmp/Sparkle-for-Swift-Package-Manager.zip"
url="https://github.com/sparkle-project/Sparkle/releases/download/${version}/Sparkle-for-Swift-Package-Manager.zip"
curl -fsSL --retry 5 --retry-delay 5 "$url" -o "$archive"
printf '%s  %s\n' "$expected_sha256" "$archive" | shasum -a 256 -c - >/dev/null

license_tmp="$tmp/LICENSE"
license_url="https://raw.githubusercontent.com/sparkle-project/Sparkle/${version}/LICENSE"
curl -fsSL --retry 5 --retry-delay 5 "$license_url" -o "$license_tmp"
printf '%s  %s\n' "$expected_license_sha256" "$license_tmp" | shasum -a 256 -c - >/dev/null

ditto -xk "$archive" "$tmp/unpacked"
[[ -d "$tmp/unpacked/Sparkle.xcframework" ]] || {
    echo "Sparkle archive did not contain Sparkle.xcframework." >&2
    exit 1
}

mkdir -p vendor
rm -rf "$target_dir"
mv "$tmp/unpacked/Sparkle.xcframework" "$target_dir"
mv "$license_tmp" "$license_file"
printf '%s\n' "$expected_stamp" > "$stamp_file"
echo "Installed Sparkle ${version} at ${target_dir}"
