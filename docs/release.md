# Release guide and prerequisites

This document records the release prerequisites, credential owners, publishing workflow, and remaining acceptance evidence tracked by [#82](https://github.com/samanyudas/miri/issues/82).
No secret values appear here or in issue comments.
Sam owns all release tags, signing credentials, and public release decisions.

## Prerequisites and credentials

Release builds run on the `xcode-27` macOS runner label that [CI](../.github/workflows/ci.yml) already uses.
Required credentials live in the GitHub Actions `release` environment on `samanyudas/miri`, while several non-secret settings fall back to workflow defaults when unset.

### Required secrets

| Area | Secret names | Owner | Notes |
| --- | --- | --- | --- |
| Apple Developer ID signing | `APPLE_CERTIFICATE_P12_BASE64`, `APPLE_CERTIFICATE_PASSWORD`, `APPLE_SIGNING_IDENTITY` | Sam | Signs `Miri.app`, `miri-engine`, and `Sparkle.framework` with hardened runtime and timestamps ([`scripts/build-app.sh`](../scripts/build-app.sh)), and signs the release DMG with a timestamp ([`scripts/package-dmg.sh`](../scripts/package-dmg.sh)). |
| Apple notarization | `APPLE_NOTARY_KEY_P8_BASE64`, `APPLE_NOTARY_KEY_ID`, `APPLE_NOTARY_ISSUER_ID` | Sam | Submits the signed DMG to `xcrun notarytool --wait` and staples and validates the ticket before upload. |
| Sparkle 2 updates | `SPARKLE_PRIVATE_KEY` | Sam | Ed25519 private key used by `sign_update` to sign each release DMG. |
| Cloudflare R2 hosting | `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY` | Sam | Authenticates uploads of immutable DMGs, `.sha256` files, `latest/Miri.dmg`, and `appcast.xml`. |
| Homebrew tap sync | `HOMEBREW_TAP_TOKEN` | Sam | Pushes `Casks/miri.rb` updates to `samanyudas/homebrew-tap`. |
| Kelviq licensing | `KELVIQ_CLIENT_API_KEY`, `KELVIQ_PRODUCT_ID` | Sam | `KELVIQ_CLIENT_API_KEY` is required by `release.yml`; `KELVIQ_PRODUCT_ID` is optional in the workflow validation step but currently set in the `release` environment and bundled when non-empty. Switch both to production values before `v1.0.0`. |

### Environment variables

| Variable name | Accepted source | Owner | Notes |
| --- | --- | --- | --- |
| `KELVIQ_ENV` | Variable only (`vars.KELVIQ_ENV`) | Sam | Must be stored as an environment variable, never as a secret, because `release.yml` ignores a secret of this name. Set to `sandbox` for pre-launch `v0.1.x` builds; setting it to `production` or deleting it builds with `production`. |
| `R2_ACCOUNT_ID` | Variable or secret (`vars` preferred) | Sam | Cloudflare account ID used to build the R2 S3 endpoint URL. Currently set as a variable. |
| `SPARKLE_PUBLIC_ED_KEY` | Variable or secret (`vars` preferred) | Sam | Public Ed25519 key embedded as `SUPublicEDKey` in `Miri.app`. Currently set as a variable. |

### Optional variable overrides

These variables are unset in the `release` environment today and fall back to the workflow defaults below unless overridden.

| Variable name | Accepted source | Default when unset | Owner |
| --- | --- | --- | --- |
| `SPARKLE_FEED_URL` | Variable only (`vars`) | `https://releases.miriwm.app/appcast.xml` | Sam |
| `R2_BUCKET` | Variable only (`vars`) | `miri-releases` | Sam |
| `RELEASES_BASE_URL` | Variable only (`vars`) | `https://releases.miriwm.app` | Sam |
| `HOMEBREW_TAP_REPO` | Variable only (`vars`) | `samanyudas/homebrew-tap` | Sam |

## Release workflow

1. Confirm `main` passes CI and pins the reviewed `vendor/paneru` commit on `miri/v0.6.1`.
2. Run `python3 scripts/changelog.py release 1.0.0` with the new version, review the entries in [`CHANGELOG.md`](../CHANGELOG.md), and merge that change to `main`.
   The command moves the `Unreleased` entries into a dated version and updates the comparison links.
   Skip this step for a version with a prerelease suffix, such as `1.0.0-beta.1`, which uses the `Unreleased` entries as its notes and leaves them in place.
   A plain version such as `1.0.0` always needs this step, even when you mark its GitHub Release as a prerelease.
3. Run [Release](../.github/workflows/release.yml) via `workflow_dispatch` with the version number (for example `1.0.0`), or push tag `v1.0.0`.
   The `release` job runs on `xcode-27`, stops at once if `CHANGELOG.md` has no entries for the version, builds `Miri.app` and `miri-engine` in release mode without `miri-developer`, signs the app bundle with hardened runtime and timestamps, packages and signs the branded DMG with a timestamp via [`scripts/package-dmg.sh`](../scripts/package-dmg.sh), notarizes and staples the DMG, runs Gatekeeper checks and release selftests, signs the DMG for Sparkle, and creates a Draft GitHub Release with the version's `CHANGELOG.md` entries via [`scripts/changelog.py`](../scripts/changelog.py).
4. Review the Draft GitHub Release notes against the built artifact.
   Make any correction in `CHANGELOG.md` first, then copy it into the draft.
5. Publish the GitHub Release.
   Publishing a non-prerelease release triggers [Publish Release](../.github/workflows/publish-release.yml), which verifies the DMG checksum, uploads the immutable DMG and `.sha256` to Cloudflare R2, updates `latest/Miri.dmg` (served at `https://releases.miriwm.app/latest/Miri.dmg` with a versioned `Content-Disposition` filename) and `appcast.xml` via [`scripts/generate-appcast.py`](../scripts/generate-appcast.py), and syncs `Casks/miri.rb` in `samanyudas/homebrew-tap` via [`scripts/render-homebrew-cask.py`](../scripts/render-homebrew-cask.py).
   Prereleases (versions containing `-` or runs with `prerelease` enabled) skip [Publish Release](../.github/workflows/publish-release.yml).
   [Publish Release](../.github/workflows/publish-release.yml) refuses any tag that does not match the latest published stable release, and Sam can rerun it by hand via `workflow_dispatch` with a `tag` input.
   A duplicate tag push after publication is skipped automatically by the `decide` job in [Release](../.github/workflows/release.yml).

## Verification state and remaining acceptance gaps

Pre-launch releases `v0.1.0` through `v0.1.4` (`KELVIQ_ENV=sandbox`) are publicly published on GitHub, Cloudflare R2, and `samanyudas/homebrew-tap` as unsupported validation builds.
`v0.1.0` was the initial published test release, and `v0.1.1` through `v0.1.3` were used for live checks on macOS 27.0.1 covering Developer ID signing (`H5FD6BJZW9`), Apple notarization and stapling, Cloudflare R2 hosting, Homebrew `0.1.1` to `0.1.2` upgrade quit-and-reopen, and Sparkle 2 `0.1.2` to `0.1.3` updates ([Release run 49004081377](https://github.com/samanyudas/miri/actions/runs/49004081377), [Publish Release run 49006075796](https://github.com/samanyudas/miri/actions/runs/49006075796), [#82 comment](https://github.com/samanyudas/miri/issues/82#issuecomment-7657049932)).
On 13 December 2026, Sam also live-verified silent automatic background Sparkle 2 updates (EdDSA verification and relaunch into `0.1.3` build `12`), byte-identical `config.toml` preservation, surviving Accessibility, and failed or interrupted update recovery on `v0.1.2` to `v0.1.3` direct installs ([#82 comment](https://github.com/samanyudas/miri/issues/82#issuecomment-7670457628)).
On 16 December 2026, `v0.1.4` (`c6bc8836`, bundled engine `0315f4b8`) also verified the release-mode engine build and release-bundle selftests (`spctl --assess`, `test-permission-prototype.sh --release`, and `test-window-recovery.sh --release`) in [Release run 49857069784](https://github.com/samanyudas/miri/actions/runs/49857069784), closing [#395](https://github.com/samanyudas/miri/issues/395).
These pre-launch results are not acceptance-ledger results.
Checks `AR-1` through `AR-3` (including `AR-3` distributed source and license notices) and `AU-1` through `AU-5` stay **Pending** in the [acceptance ledger](acceptance-ledger.md) until they run against the frozen release candidate.

The following items remain before `v1.0.0` is complete:

- Switch `KELVIQ_ENV` from `sandbox` to `production` (or remove it) with production Kelviq credentials, cut the frozen release candidate, and record its version, app revision, engine revision, and artifact hashes in [#82](https://github.com/samanyudas/miri/issues/82) and the [acceptance ledger](acceptance-ledger.md#release-candidate).
- Run the release and update acceptance checks (`AR-1` through `AR-3`, including `AR-3` distributed source and license notices, and `AU-1` through `AU-5`) against the frozen release candidate ([#82](https://github.com/samanyudas/miri/issues/82), [acceptance ledger](acceptance-ledger.md)).
- Complete the remaining app, multi-monitor, hardware ([#376](https://github.com/samanyudas/miri/issues/376), [#417](https://github.com/samanyudas/miri/issues/417)), and endurance checks recorded in the [acceptance ledger](acceptance-ledger.md).
