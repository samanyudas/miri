---
name: verify-license-manager
description: Model-check Miri LicenseManager async validation, activation caching, revocation cleanup, and offline lease gating with TLA+ when changing LicenseManager.swift or KelviqLicense.swift.
---

# Verify LicenseManager invariants

Unit tests check the interleavings someone thought to write.
This check runs TLC over every reachable interleaving of background validation, activation, deactivation, cleanup retry, Keychain write/delete failures, wall-clock lease changes, and app relaunches in `verification/license-manager/LicenseManager.tla`.

## Run it

From the repository root:

```sh
make verify-license-manager
```

It runs `python3 scripts/verify-license-manager.py --mutants` and finishes in about 3 seconds after the first run.
It reuses the pinned TLC 1.7.4 jar and Temurin 21 Java runtime cached in `~/.cache/miri/verification` by `scripts/verify-engine-lifecycle.py`.
Set `JAVA` and `TLA2TOOLS` to use a local Java 11 or later binary and `tla2tools.jar`.
Add `--traces` to print the counterexample trace for every negative mutant.

Exit status:

- `0`: every rule holds and every negative mutant breaks its targeted rule.
- `1`: at least one rule or mutant produced an `UNEXPECTED` result.
  Read [Read the result](#read-the-result).
- `2`: Java or TLC failed to start, errored, or exceeded 120 seconds.

## The rules

Each rule is defined at the end of `verification/license-manager/LicenseManager.tla` and verified across 2,729 distinct states.

| Rule | It means | The harm when it breaks |
| --- | --- | --- |
| `StaleValidationNeverResurrects` | A background validation never overwrites a deactivated, superseded, or pending-cleanup license. | A revoked or replaced license is written back to Keychain. |
| `StaleValidationNeverRevokesNewer` | A background validation started for an older instance never revokes a newly activated license. | The user's newly activated Mac loses its license and gets locked out. |
| `RevokedLicenseNeverAllowed` | A revoked or deactivated instance never gets an allowed gate, even after Keychain delete fails and the app relaunches. | A revoked license keeps running Miri after restart. |
| `PendingCachePreventsDoubleSeat` | Retrying activation after a Keychain write failure reuses the cached activation instead of hitting Kelviq again. | One Mac consumes multiple activation seats. |
| `SilentValidationSurfacesStorageError` | Silent background validation surfaces local Keychain write failures instead of ignoring them. | Offline lease refresh silently fails until the user hits the 14-day wall. |
| `GateMatchesEffectiveBlockWhenReconciled` | After every reconciliation, `gateState` agrees with storage, revocation, cleanup, and clock lease state. | The UI or engine gate disagrees with the real license state. |
| `BlockedGateHasNoLeaseTimer` | Once reconciled into a blocked gate, no lease refresh timer remains armed. | A stale timer fires behind the license gate. |
| `DueLeaseSchedulesRefreshRetry` | While an allowed license is due for refresh, `scheduleNextCheck()` keeps scheduling periodic refresh retries instead of jumping straight to the 14-day deadline. | A missed 12-hour refresh is never retried until the 14-day offline lease expires ([#710](https://github.com/samanyudas/miri/pull/710)). |

### Negative mutants

Each mutant replays a real past bug and must fail its rule:

- `drop_stale_validate_guard` breaks `StaleValidationNeverResurrects` and `StaleValidationNeverRevokesNewer` (regression from `7eaef29b`).
- `drop_generation_guard` breaks `StaleValidationNeverResurrects` (stale validation writing while `cleanupPending` holds the same instance ID).
- `validate_revoked_pending_cleanup` breaks `StaleValidationNeverResurrects` (caught by TLC: `startMonitoring()` and `validate()` ran against a revoked instance pending cleanup, sending an unnecessary Kelviq request and risking notice overwrite while the gate stayed blocked).
- `drop_revoked_store` breaks `RevokedLicenseNeverAllowed` (failed Keychain deletion unlocking on relaunch, `7eaef29b`).
- `skip_pending_cache` breaks `PendingCachePreventsDoubleSeat` (reachability check for double seat burn on Keychain save retry, also covered by unit tests, `7eaef29b`).
- `swallow_silent_save_error` breaks `SilentValidationSurfacesStorageError` (reachability check for silent validation hiding Keychain write failure, also covered by unit tests).
- `skip_reconcile_on_clock` breaks `GateMatchesEffectiveBlockWhenReconciled` (stale gate after clock backdate or 14-day expiry, `#646`, `#649`).
- `keep_timer_when_blocked` breaks `BlockedGateHasNoLeaseTimer` (timer staying armed after gate blocks).
- `skip_refresh_retry_when_due` breaks `DueLeaseSchedulesRefreshRetry` (jumping directly to the 14-day offline deadline instead of scheduling a 12-hour refresh retry when a lease is already due, [#710](https://github.com/samanyudas/miri/pull/710)).

## Read the result

Read every result with the pstack `/statechart` skill, passing `verification/license-manager/LicenseManager.tla` and `LicenseManager.cfg`.
Write any temporary view module in a scratch folder outside the repository.

When a rule breaks unexpectedly on `Mutant = "none"`:

- **A real bug.** Every step of the counterexample is reachable in `Sources/MiriCore/LicenseManager.swift`.
  Report the sequence in Swift method names and fix the code, not the rule.
- **A modeling error.** A transition does something the Swift code cannot do.
  Tighten the model to match the Swift code and name the fixed step.

A mutant printing `UNEXPECTED ... holds` means the rule no longer catches that regression.
Investigate before continuing.

## Keep the model in step

When you change `Sources/MiriCore/LicenseManager.swift` or `Sources/MiriCore/KelviqLicense.swift` lease/gate transitions:

1. Update the matching operator in `verification/license-manager/LicenseManager.tla`.
2. Run `make verify-license-manager` and `make harness-tests`.
3. Update the hashes in `MODELED_SWIFT_STATE_FILES` (`scripts/check-compat.py`) alongside the source change, and advance `sync-commit` below only to a commit already on `main` (never an unmerged feature-branch commit, which disappears after squash merge).

Source revision last reviewed (`sync-commit`): `4d1321a1`.

### Modeled code

- `Sources/MiriCore/LicenseManager.swift`: `init(...)`, `startMonitoring()`, `checkLease()`, `reconcileGate()`, `activate(key:)`, `validate(silentOnNetworkError:)`, `deactivate()`, `retryCleanup()`, `scheduleNextCheck()`, and `markRevokedAndClearLocal(instanceId:)`.
- `Sources/MiriCore/KelviqLicense.swift`: `LicenseAccessState.evaluate(license:currentHardwareUUID:expectedEnvironment:now:)` lease validity states (`valid`, `expired`, `backdated`).

## What the check does not cover

- Bounds: 2 license instances (`inst1`, `inst2`), `MaxGen = 2`, at most one in-flight background validation, and `enforcementActive = true`.
- Interactive (`silentOnNetworkError: false`) validation and `retryCleanup()` share the same `isBusy` exclusion and generation guard as `activate` and `deactivate`, so the model focuses on the concurrent silent validation race.
- Keychain encryption (`EncryptedFileLicenseStorage`) and HTTP JSON parsing (`KelviqLicenseClient`) are tested directly by `Tests/MiriCoreTests/KelviqLicenseTests.swift`.
- A pass covers this model, not the Swift compiler or OS Keychain implementation.
