#!/usr/bin/env bash
# tests/lib/test-helpers.sh
# Minimal, dependency-free test harness for bash integration tests.
#
# Usage from a test script:
#   source "$(dirname "${BASH_SOURCE[0]}")/../lib/test-helpers.sh"
#   test_case "description" my_test_function
#   ...
#   test_summary
#
# Each test function MUST return non-zero (or call `fail`) on failure.
set -uo pipefail

# Colors only when stdout is a TTY
if [[ -t 1 ]]; then
    _C_RED=$'\033[31m'; _C_GREEN=$'\033[32m'; _C_YEL=$'\033[33m'
    _C_DIM=$'\033[2m'; _C_RESET=$'\033[0m'
else
    _C_RED=""; _C_GREEN=""; _C_YEL=""; _C_DIM=""; _C_RESET=""
fi

TESTS_PASSED=0
TESTS_FAILED=0
TESTS_TOTAL=0
FAILED_NAMES=()

# Find the repo root regardless of where the test is invoked from.
TEST_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$TEST_LIB_DIR/../.." && pwd)"
export REPO_ROOT

# Each test gets a fresh temp dir under /tmp. Cleaned up at exit.
TMP_BASE="${TEST_TMP_BASE:-/tmp/sandbox-multiagent-tests-$$}"
mkdir -p "$TMP_BASE"
trap 'rm -rf "$TMP_BASE"' EXIT

mktempdir() {
    local d
    d="$(mktemp -d "$TMP_BASE/case.XXXXXX")"
    printf '%s\n' "$d"
}

assert_eq() {
    local expected="$1" actual="$2" msg="${3:-values differ}"
    if [[ "$expected" != "$actual" ]]; then
        printf '  %sassertion failed%s: %s\n    expected: %q\n    actual:   %q\n' \
            "$_C_RED" "$_C_RESET" "$msg" "$expected" "$actual" >&2
        return 1
    fi
}

assert_file_exists() {
    local path="$1" msg="${2:-file not found}"
    if [[ ! -f "$path" ]]; then
        printf '  %sassertion failed%s: %s — %s\n' "$_C_RED" "$_C_RESET" "$msg" "$path" >&2
        return 1
    fi
}

assert_dir_exists() {
    local path="$1" msg="${2:-directory not found}"
    if [[ ! -d "$path" ]]; then
        printf '  %sassertion failed%s: %s — %s\n' "$_C_RED" "$_C_RESET" "$msg" "$path" >&2
        return 1
    fi
}

assert_contains() {
    local haystack="$1" needle="$2" msg="${3:-substring not found}"
    if [[ "$haystack" != *"$needle"* ]]; then
        printf '  %sassertion failed%s: %s\n    expected substring: %q\n    haystack: %q\n' \
            "$_C_RED" "$_C_RESET" "$msg" "$needle" "$haystack" >&2
        return 1
    fi
}

assert_json_eq() {
    local path="$1" jq_query="$2" expected="$3"
    local actual
    actual="$(jq -r "$jq_query" "$path")" || return 1
    assert_eq "$expected" "$actual" "jq($jq_query) on $path"
}

fail() {
    printf '  %sFAIL%s: %s\n' "$_C_RED" "$_C_RESET" "$*" >&2
    return 1
}

test_case() {
    local desc="$1"; shift
    TESTS_TOTAL=$(( TESTS_TOTAL + 1 ))
    printf '%s▶%s %s\n' "$_C_DIM" "$_C_RESET" "$desc"
    if ( "$@" ); then
        TESTS_PASSED=$(( TESTS_PASSED + 1 ))
        printf '  %s✔ pass%s\n' "$_C_GREEN" "$_C_RESET"
    else
        TESTS_FAILED=$(( TESTS_FAILED + 1 ))
        FAILED_NAMES+=("$desc")
        printf '  %s✘ fail%s\n' "$_C_RED" "$_C_RESET"
    fi
}

test_summary() {
    printf '\n%s──────────── results ────────────%s\n' "$_C_DIM" "$_C_RESET"
    printf 'total:  %d\n' "$TESTS_TOTAL"
    printf 'passed: %s%d%s\n' "$_C_GREEN" "$TESTS_PASSED" "$_C_RESET"
    printf 'failed: %s%d%s\n' "$_C_RED" "$TESTS_FAILED" "$_C_RESET"
    if (( TESTS_FAILED > 0 )); then
        printf '\nfailed cases:\n'
        local n
        for n in "${FAILED_NAMES[@]}"; do
            printf '  - %s\n' "$n"
        done
        return 1
    fi
    return 0
}
