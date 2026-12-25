#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

usage() {
    cat >&2 <<'USAGE'
Usage: scripts/run-engine-shard.sh <lint-and-lifecycle|unit-and-integration> [--list-tests]
USAGE
    exit 2
}

[[ $# -ge 1 && $# -le 2 ]] || usage
shard="$1"
list_only=false
if [[ $# -eq 2 ]]; then
    [[ "$2" == "--list-tests" ]] || usage
    list_only=true
fi

engine=(--manifest-path vendor/paneru/Cargo.toml --target-dir vendor/paneru/target --locked --no-default-features)

# Collect integration tests in vendor/paneru/tests/*.rs dynamically so newly added test files
# are automatically picked up by the unit-and-integration shard without updating CI.
other_tests=()
for path in vendor/paneru/tests/*.rs; do
    name=$(basename "$path" .rs)
    [[ "$name" == "lifecycle_and_invariants" ]] && continue
    other_tests+=(--test "$name")
done

case "$shard" in
    lint-and-lifecycle)
        if $list_only; then
            printf '%s\n' lifecycle_and_invariants
            exit 0
        fi
        make engine-lint
        env -u CARGO_BUILD_TARGET cargo test "${engine[@]}" -p paneru --test lifecycle_and_invariants
        # Run doc-tests if any Rust doc-test fence exists in the Paneru workspace.
        if grep -rqE '^[[:space:]]*///[[:space:]]*```' vendor/paneru/src vendor/paneru/crates/*/src; then
            env -u CARGO_BUILD_TARGET cargo test "${engine[@]}" --workspace --doc
        fi
        ;;
    unit-and-integration)
        if $list_only; then
            for ((i = 1; i < ${#other_tests[@]}; i += 2)); do
                printf '%s\n' "${other_tests[$i]}"
            done
            exit 0
        fi
        # Use 6 test threads on 3-core macOS runners to hide thread-pool/mock wait bubbles
        # across the suites without wall-clock budget assertions (perf_budget lives in lifecycle_and_invariants).
        threads="${ENGINE_TEST_THREADS:-6}"
        env -u CARGO_BUILD_TARGET cargo test "${engine[@]}" --workspace --lib --bins -- --test-threads="$threads"
        # Only run `--workspace --exclude paneru --tests` if a member crate actually defines integration tests;
        # excluding `paneru` drops `paneru-engine/test-support` feature unification and forces a ~71s rebuild.
        crate_tests=()
        while IFS= read -r crate_test; do
            crate_tests+=("$crate_test")
        done < <(find vendor/paneru/crates -maxdepth 3 -path '*/tests/*.rs' 2>/dev/null | sort)
        if [[ ${#crate_tests[@]} -gt 0 ]]; then
            env -u CARGO_BUILD_TARGET cargo test "${engine[@]}" --workspace --exclude paneru --tests -- --test-threads="$threads"
        fi
        if [[ ${#other_tests[@]} -gt 0 ]]; then
            env -u CARGO_BUILD_TARGET cargo test "${engine[@]}" -p paneru "${other_tests[@]}" -- --test-threads="$threads"
        fi
        ;;
    *)
        usage
        ;;
esac
