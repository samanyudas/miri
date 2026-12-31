# One entry point for setup and verification. CI runs `make lint` on Linux and `make native` on macOS.
# Cargo runs from the repository root so rust-toolchain.toml selects the pinned Rust and .cargo/config.toml applies.
.DEFAULT_GOAL := check
ENGINE := --manifest-path vendor/paneru/Cargo.toml --target-dir vendor/paneru/target --locked --no-default-features
SHELL_SCRIPTS := $(shell git ls-files '*.sh' .githooks)

.PHONY: setup pre-push check lint lint-doctor docs harness-tests shell actions compat swift-invariants native doctor swift-lint strings strings-update engine-format engine-lint build test swift-test engine-test e2e package format verify verify-engine-lifecycle verify-license-manager verify-paneru-invariants verify-kani

setup:
	git submodule update --init
	scripts/fetch-sparkle.sh
	git config core.hooksPath .githooks
	rustup toolchain install
	scripts/setup-signing.sh
	scripts/doctor.sh all

check: lint native

# The checks that finish in seconds. The pre-push hook in .githooks runs them.
pre-push: lint swift-lint engine-format

lint: lint-doctor docs harness-tests shell actions compat swift-invariants

lint-doctor:
	scripts/doctor.sh lint

docs:
	python3 scripts/check-docs.py

harness-tests:
	python3 -m unittest discover -s scripts/tests

shell:
	shellcheck $(SHELL_SCRIPTS)

actions:
	actionlint

compat:
	python3 scripts/check-compat.py

swift-invariants:
	python3 scripts/check-swift-invariants.py

native: doctor swift-lint strings engine-lint build test e2e package

doctor:
	scripts/doctor.sh native

swift-lint:
	swift format lint --strict --recursive Sources Tests Package.swift

# Fails on interface text in Sources that is not localized where it stands, or when Localization/Localizable.xcstrings
# differs from the strings the compiler extracts. `make strings-update` fixes the catalog. It needs macOS.
strings:
	scripts/fetch-sparkle.sh
	scripts/sync-strings.sh --check

strings-update:
	scripts/fetch-sparkle.sh
	scripts/sync-strings.sh

engine-format:
	env -u CARGO_BUILD_TARGET cargo fmt --all --manifest-path vendor/paneru/Cargo.toml --check

engine-lint: engine-format
	env -u CARGO_BUILD_TARGET cargo clippy $(ENGINE) --workspace --lib --bins -- -D warnings
	env -u CARGO_BUILD_TARGET cargo clippy $(ENGINE) --all-targets -- -D warnings

build:
	scripts/build-app.sh

test: swift-test engine-test

swift-test:
	scripts/fetch-sparkle.sh
	scripts/swift-debug.sh test

engine-test:
	env -u CARGO_BUILD_TARGET cargo test $(ENGINE)

# The selftests launch Miri Developer from this checkout, so they hold the live-test lock while they run.
# An agent that already holds the lock passes its own owner: `make e2e LIVE_LOCK_OWNER="<owner>"`.
LIVE_LOCK_OWNER ?= make e2e in $(CURDIR)
e2e:
	python3 scripts/live-lock.py run --owner "$(LIVE_LOCK_OWNER)" --minutes 15 \
		--task "make e2e launches Miri Developer selftests from this checkout" \
		-- sh -c 'scripts/test-permission-prototype.sh && scripts/test-window-recovery.sh'

package:
	scripts/package-dmg.sh

format:
	swift format format --in-place --recursive Sources Tests Package.swift

# Model-checks all formal TLA+ specifications and negative mutants. CI runs this on Linux.
verify: verify-engine-lifecycle verify-license-manager verify-paneru-invariants

# Model-checks the engine lifecycle. .claude/skills/verify-engine-lifecycle/SKILL.md says when and how to read it.
verify-engine-lifecycle:
	python3 scripts/verify-engine-lifecycle.py --mutants

# Model-checks LicenseManager async validation, revocation cleanup, and lease gating. .claude/skills/verify-license-manager/SKILL.md says when and how to read it.
verify-license-manager:
	python3 scripts/verify-license-manager.py --mutants

# Model-checks Paneru focus history, async window writer, capture access, resize-cover morph, swipe/settling, virtual desktops, overview desktop bar, and gesture routing invariants. .claude/skills/verify-paneru-invariants/SKILL.md says when and how to read it.
verify-paneru-invariants:
	python3 scripts/verify-paneru-invariants.py

# Runs bounded Kani/CBMC proofs for pure Paneru layout math (binpack_heights, ColumnSizing).
verify-kani:
	python3 scripts/verify-kani.py
