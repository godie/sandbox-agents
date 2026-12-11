#!/usr/bin/env bash
# tests/integration/01_executors_init.sh
#
# Validates that the static set of executor wrappers (sandbox-*) exists,
# is executable, and references a known runner / target.
#
# This test does NOT spin up Docker — it only validates the contract that
# every wrapper documented in README.md is on disk and resolves correctly.
# That keeps the suite runnable in CI without Docker, while still catching
# the most common breakage (missing wrapper or typo in RUNNER=...).
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/test-helpers.sh
source "$SCRIPT_DIR/../lib/test-helpers.sh"

EXPECTED_WRAPPERS=(
    sandbox-claude
    sandbox-codex
    sandbox-copilot
    sandbox-hermes
    sandbox-ollama
    sandbox-opencode
    sandbox-qwen
    sandbox-shell
    sandbox-agent
    sandbox-agents
    sandbox-multiagent
    sandbox-vibe
    sandbox-agy
    sandbox-devin
    sandbox-openhands
    sandbox-freepi
)

EXPECTED_RUNNERS=(opencode copilot hermes ollama claude qwen codex vibe devin openhands agy)

test_wrapper_exists_and_executable() {
    local name
    for name in "${EXPECTED_WRAPPERS[@]}"; do
        local path="$REPO_ROOT/bin/$name"
        assert_file_exists "$path" "missing wrapper $name" || return 1
        [[ -x "$path" ]] || fail "wrapper not executable: $path" || return 1
    done
}

test_runner_dispatch_in_run_task() {
    # Each runner referenced by a wrapper must have a matching run_<name>
    # function in scripts/run-task.sh OR a case branch in the case statement.
    local rt="$REPO_ROOT/scripts/run-task.sh"
    assert_file_exists "$rt" || return 1
    local runner
    for runner in "${EXPECTED_RUNNERS[@]}"; do
        if ! grep -Eq "^[[:space:]]*${runner}( \||\)|\\|)" "$rt" \
            && ! grep -Eq "^[[:space:]]*${runner}[[:space:]]*\\|" "$rt"; then
            fail "runner '$runner' has no case branch in run-task.sh" || return 1
        fi
    done
}

test_orchestrator_help_works() {
    local out
    out="$("$REPO_ROOT/scripts/multiagent-orchestrator.sh" --help 2>&1)" || return 1
    assert_contains "$out" "Usage:"           || return 1
    assert_contains "$out" "--mode="          || return 1
    assert_contains "$out" "sequential"       || return 1
    assert_contains "$out" "parallel"         || return 1
}

test_dockerfile_lists_required_tools() {
    local df="$REPO_ROOT/Dockerfile"
    assert_file_exists "$df" || return 1
    local content
    content="$(cat "$df")"
    assert_contains "$content" "jq"           "Dockerfile must install jq"        || return 1
    assert_contains "$content" "git"          "Dockerfile must install git"       || return 1
    assert_contains "$content" "gh"           "Dockerfile must install gh"        || return 1
    assert_contains "$content" "claude-code"  "Dockerfile must install claude"    || return 1
    assert_contains "$content" "qwen-code"    "Dockerfile must install qwen-code" || return 1
}

test_known_runners_in_orchestrator() {
    local out
    out="$(grep 'KNOWN_RUNNERS=' "$REPO_ROOT/scripts/multiagent-orchestrator.sh" | head -1)"
    local r
    for r in "${EXPECTED_RUNNERS[@]}"; do
        assert_contains "$out" "$r" "orchestrator missing runner '$r' in KNOWN_RUNNERS" || return 1
    done
}

test_no_secrets_in_container_argv() {
    # Credentials must not travel as `docker run -e` values: they end up in
    # `docker inspect` and in the host process argument list.
    local sd="$REPO_ROOT/scripts/sandbox-docker.sh"
    assert_file_exists "$sd" || return 1
    local forbidden
    for forbidden in '-e GIT_SSH_PRIVATE_KEY' '-e GITHUB_TOKEN' '-e GH_TOKEN'; do
        if grep -qF -- "$forbidden" "$sd"; then
            fail "sandbox-docker.sh still passes '$forbidden' on the command line"
            return 1
        fi
    done
    assert_contains "$(cat "$sd")" "/run/secrets/github_token" \
        "token must be handed over as a file mount" || return 1
}

test_build_inputs_are_pinned() {
    local df="$REPO_ROOT/Dockerfile"
    assert_file_exists "$df" || return 1
    local content
    content="$(cat "$df")"

    # No remote script may be piped into a shell.
    # `sh` must be the command itself: `| sha256sum` is a checksum, not a shell.
    if grep -Eq 'curl[^|]*\|[[:space:]]*(ba|da|z)?sh([[:space:]]|$)' "$df"; then
        fail "Dockerfile pipes a remote script into a shell"
        return 1
    fi
    # Every package spec must carry a version: quoted package lines in the
    # multi-line install need an '@', and pip needs '=='.
    local line
    while IFS= read -r line; do
        if [[ "$line" =~ ^\ *\"([^\"]+)\" ]]; then
            assert_contains "${BASH_REMATCH[1]}" '@' \
                "unpinned package: ${BASH_REMATCH[1]}" || return 1
        fi
    done < "$df"
    if grep -q 'pip3 install' "$df"; then
        grep -q 'pip3 install.*==' "$df" \
            || { fail "pip3 install without == version"; return 1; }
    fi
    assert_contains "$content" "ARG OPENCODE_VERSION" "build versions must be declared" || return 1
    # Secrets mountpoint must exist as a file so a bind mount does not become a directory.
    assert_contains "$content" "/run/secrets/github_token" || return 1
}

main() {
    printf '\n=== 01: executor & container-init validation ===\n'
    test_case "every documented wrapper exists and is executable" \
        test_wrapper_exists_and_executable
    test_case "no credentials are passed to docker run as -e values" \
        test_no_secrets_in_container_argv
    test_case "build inputs are pinned and no remote script is piped to a shell" \
        test_build_inputs_are_pinned
    test_case "every wrapper's runner is dispatched in run-task.sh" \
        test_runner_dispatch_in_run_task
    test_case "multiagent-orchestrator --help advertises both modes" \
        test_orchestrator_help_works
    test_case "Dockerfile installs core tools (jq, git, gh, claude, qwen)" \
        test_dockerfile_lists_required_tools
    test_case "orchestrator KNOWN_RUNNERS lists every documented runner" \
        test_known_runners_in_orchestrator
    test_summary
}
main "$@"
