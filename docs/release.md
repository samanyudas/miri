# Release guide and prerequisites

This document records the release prerequisites, credential owners, publishing workflow, and remaining acceptance evidence tracked by [#82](https://github.com/samanyudas/miri/issues/82).
No secret values appear here or in issue comments.
Sam owns all release tags, signing credentials, and public release decisions.

## Required credentials and owners

All release credentials live in the GitHub Actions `release` environment on `samanyudas/miri`.

| Area | GitHub environment secrets and variables | Owner | Notes |
| --- | --- | --- | --- |
| Apple Developer ID signing | `APPLE_CERTIFICATE_P12_BASE64`, `APPLE_CERTIFICATE_PASSWORD`, `APPLE_SIGNING_IDENTITY` | Sam | Signs `Miri.app`, `miri-engine`, `Sparkle.framework`, and the release DMG with hardened runtime and timestamps. |
| Apple notarization | `APPLE_NOTARY_KEY_P8_BASE64`, `APPLE_NOTARY_KEY_ID`, `APPLE_NOTARY_ISSUER_ID` | Sam | Submits the signed DMG to `xcrun notarytool` and staples the ticket before upload. |
| Sparkle 2 updates | `SPARKLE_PRIVATE_KEY`, `SPARKLE_PUBLIC_ED_KEY`, `SPARKLE_FEED_URL` | Sam | Ed25519 signs each release DMG for `https://releases.miriwm.app/appcast.xml`. |
| Cloudflare R2 hosting | `R2_ACCOUNT_ID`, `R2_BUCKET`, `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY`, `RELEASES_BASE_URL` | Sam | Hosts immutable versioned DMGs, SHA-256 files, and `appcast.xml` at `https://releases.miriwm.app`. |
| Homebrew tap sync | `HOMEBREW_TAP_TOKEN`, `HOMEBREW_TAP_REPO` | Sam | Updates `Casks/miri.rb` in `samanyudas/homebrew-tap` after a stable release is published. |
| Kelviq licensing | `KELVIQ_ENV`, `KELVIQ_CLIENT_API_KEY`, `KELVIQ_PRODUCT_ID` | Sam | Pre-launch `v0.1.x` validation builds use `sandbox`; switch to `production` with production credentials before `v1.0.0`. |

## Release workflow

1. Confirm `main` passes CI and pins the reviewed `vendor/paneru` commit on `miri/v0.5.3`.
2. Run [Release](../.github/workflows/release.yml) via `workflow_dispatch` with the version number (for example `1.0.0`), or push tag `v1.0.0`.
   The workflow builds `Miri.app` and `miri-engine` in release mode without `miri-developer`, signs with Developer ID, builds and notarizes the branded DMG via [`scripts/package-dmg.sh`](../scripts/package-dmg.sh), verifies Gatekeeper acceptance and launch checks, signs the DMG for Sparkle, and creates a Draft GitHub Release with notes generated from [`.github/release.yml`](../.github/release.yml).
3. Review the Draft GitHub Release notes against the built artifact and edit them if needed before publishing.
   Writing entries as a bold headline followed by an indented one-sentence detail line keeps GitHub Releases and Sparkle's inline update sheet aligned.
4. Publish the GitHub Release.
   Publishing a non-prerelease release triggers [Publish Release](../.github/workflows/publish-release.yml), which verifies the DMG checksum, uploads the immutable DMG and `.sha256` to Cloudflare R2, updates `appcast.xml` via [`scripts/generate-appcast.py`](../scripts/generate-appcast.py), and syncs `Casks/miri.rb` in `samanyudas/homebrew-tap` via [`scripts/render-homebrew-cask.py`](../scripts/render-homebrew-cask.py).
   A duplicate tag push after publication is skipped automatically by the `decide` job in [Release](../.github/workflows/release.yml).

## Verification state and remaining acceptance gaps

Pre-launch validation releases `v0.1.1` through `v0.1.3` (`KELVIQ_ENV=sandbox`) verified Developer ID signing (`H5FD6BJZW9`), Apple notarization and stapling, Cloudflare R2 hosting, Homebrew `0.1.1` to `0.1.2` upgrade quit-and-reopen, and Sparkle 2 `0.1.2` to `0.1.3` updates on macOS 27.0.1.

The following items remain before `v1.0.0` is complete:

- Switch the `release` environment from `KELVIQ_ENV=sandbox` to `KELVIQ_ENV=production` with production credentials, cut the frozen release candidate, and record its version, app revision, engine revision, and artifact hashes in [#82](https://github.com/samanyudas/miri/issues/82) and the [acceptance ledger](acceptance-ledger.md#release-candidate).
- Run release-bundle selftests against the stable `Miri.app` in the release workflow ([#395](https://github.com/samanyudas/miri/issues/395)).
- Verify silent automatic background updates (`AU-2`) and settings preservation plus recovery after a failed or interrupted update ([#82](https://github.com/samanyudas/miri/issues/82)).
- Complete the pending app, multi-monitor, hardware ([#376](https://github.com/samanyudas/miri/issues/376), [#417](https://github.com/samanyudas/miri/issues/417)), and endurance checks recorded in the [acceptance ledger](acceptance-ledger.md).
