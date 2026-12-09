#!/usr/bin/env bash
# validate_multiagent.sh
#
# Health-check entrypoint for the multi-agent orchestration layer of
# sandbox-agents. Runs the integration suite, prints a per-suite summary,
# and emits a final report (text + machine-readable JSON when --json is
# passed) describing the health of the integration.
#
# Exit codes:
#   0  all suites green
#   1  at least one suite failed
#   2  required tooling missing
#
# Usage:
#   ./validate_multiagent.sh                 # human report
#   ./validate_multiagent.sh --json          # machine-readable report on stdout
#   ./validate_multiagent.sh --suite=02      # run a single suite by prefix
#   ./validate_multiagent.sh --quiet         # suppress per-test stdout
#   ./validate_multiagent.sh --report=PATH   # write JSON report to PATH
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TESTS_DIR="$REPO_ROOT/tests/integration"

JSON=0
QUIET=0
SUITE_FILTER=""
REPORT_PATH=""

usage() {
    cat <<EOF
Usage: $0 [--json] [--quiet] [--suite=<prefix>] [--report=<path>]
Validates the multi-agent integration by running tests in $TESTS_DIR.
EOF
}

for arg in "$@"; do
    case "$arg" in
        --json)        JSON=1 ;;
        --quiet)       QUIET=1 ;;
        --suite=*)     SUITE_FILTER="${arg#*=}" ;;
        --report=*)    REPORT_PATH="${arg#*=}" ;;
        -h|--help)     usage; exit 0 ;;
        *) printf 'unknown option: %s\n' "$arg" >&2; usage >&2; exit 64 ;;
    esac
done

if [[ -t 1 && "$JSON" == "0" ]]; then
    C_OK=$'\033[32m'; C_BAD=$'\033[31m'; C_DIM=$'\033[2m'; C_BOLD=$'\033[1m'; C_RST=$'\033[0m'
else
    C_OK=""; C_BAD=""; C_DIM=""; C_BOLD=""; C_RST=""
fi

# ---------------------------------------------------------------------------
# tool preflight
# ---------------------------------------------------------------------------
missing=()
for tool in bash jq mktemp date; do
    command -v "$tool" >/dev/null 2>&1 || missing+=("$tool")
done
if (( ${#missing[@]} > 0 )); then
    printf '%sFATAL%s missing required tools: %s\n' "$C_BAD" "$C_RST" "${missing[*]}" >&2
    exit 2
fi

# ---------------------------------------------------------------------------
# discover suites
# ---------------------------------------------------------------------------
shopt -s nullglob
all_suites=( "$TESTS_DIR"/*.sh )
shopt -u nullglob

if (( ${#all_suites[@]} == 0 )); then
    printf '%sFATAL%s no test suites found in %s\n' "$C_BAD" "$C_RST" "$TESTS_DIR" >&2
    exit 2
fi

suites=()
for s in "${all_suites[@]}"; do
    base="$(basename "$s")"
    if [[ -n "$SUITE_FILTER" && "$base" != "$SUITE_FILTER"* ]]; then
        continue
    fi
    suites+=("$s")
done

if (( ${#suites[@]} == 0 )); then
    printf '%sno suites match filter: %s%s\n' "$C_BAD" "$SUITE_FILTER" "$C_RST" >&2
    exit 2
fi

# ---------------------------------------------------------------------------
# run suites
# ---------------------------------------------------------------------------
declare -a SUITE_NAMES SUITE_RC SUITE_DURATIONS SUITE_OUTPUTS
overall_rc=0
overall_start_ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
overall_start_epoch=$(date +%s)

for suite in "${suites[@]}"; do
    name="$(basename "$suite" .sh)"
    SUITE_NAMES+=("$name")
    [[ "$JSON" == "0" && "$QUIET" == "0" ]] && \
        printf '\n%s━━━ running %s ━━━%s\n' "$C_BOLD" "$name" "$C_RST"
    out_file="$(mktemp)"
    start=$(date +%s)
    if [[ "$QUIET" == "1" || "$JSON" == "1" ]]; then
        bash "$suite" > "$out_file" 2>&1
        rc=$?
    else
        # Tee into both stdout and capture file (no pipefail since we set -uo)
        bash "$suite" 2>&1 | tee "$out_file"
        rc=${PIPESTATUS[0]}
    fi
    end=$(date +%s)
    SUITE_RC+=("$rc")
    SUITE_DURATIONS+=( "$(( end - start ))" )
    SUITE_OUTPUTS+=( "$out_file" )
    if (( rc != 0 )); then
        overall_rc=1
    fi
done

overall_end_epoch=$(date +%s)
overall_duration=$(( overall_end_epoch - overall_start_epoch ))

# ---------------------------------------------------------------------------
# render report
# ---------------------------------------------------------------------------
total=${#SUITE_NAMES[@]}
passed=0
failed=0
for rc in "${SUITE_RC[@]}"; do
    if (( rc == 0 )); then passed=$((passed+1)); else failed=$((failed+1)); fi
done

build_json_report() {
    local items="["
    local first=1
    local i
    for i in "${!SUITE_NAMES[@]}"; do
        local nm="${SUITE_NAMES[$i]}"
        local rc="${SUITE_RC[$i]}"
        local dur="${SUITE_DURATIONS[$i]}"
        local stat="ok"; [[ "$rc" != "0" ]] && stat="fail"
        local out="${SUITE_OUTPUTS[$i]}"
        local entry
        entry="$(jq -n \
            --arg n "$nm" \
            --argjson rc "$rc" \
            --argjson d  "$dur" \
            --arg s "$stat" \
            --rawfile o "$out" \
            '{name:$n, status:$s, exit_code:$rc, duration_seconds:$d, output:$o}')"
        if (( first )); then items+="$entry"; first=0
        else items+=",$entry"; fi
    done
    items+="]"
    jq -n \
        --arg started "$overall_start_ts" \
        --argjson dur "$overall_duration" \
        --argjson total "$total" \
        --argjson passed "$passed" \
        --argjson failed "$failed" \
        --argjson rc "$overall_rc" \
        --argjson suites "$items" \
        '{
            generated_at: now | todate,
            started_at: $started,
            duration_seconds: $dur,
            summary: {total:$total, passed:$passed, failed:$failed, exit_code:$rc},
            suites: $suites
        }'
}

if [[ -n "$REPORT_PATH" ]]; then
    build_json_report > "$REPORT_PATH"
    [[ "$QUIET" == "0" ]] && printf '\nJSON report written to %s\n' "$REPORT_PATH"
fi

if [[ "$JSON" == "1" ]]; then
    build_json_report
else
    printf '\n%s──────────── multi-agent integration health ────────────%s\n' "$C_BOLD" "$C_RST"
    printf '%-40s %-6s %s\n' "SUITE" "STATUS" "DURATION"
    for i in "${!SUITE_NAMES[@]}"; do
        local_rc="${SUITE_RC[$i]}"
        # Colour the label separately from the padding: putting the escape
        # codes inside the formatted field shifted the STATUS column.
        if (( local_rc == 0 )); then
            label_color="$C_OK"; label_text="OK"
        else
            label_color="$C_BAD"; label_text="FAIL"
        fi
        printf '%-40s %s%-6s%s %ss\n' \
            "${SUITE_NAMES[$i]}" "$label_color" "$label_text" "$C_RST" "${SUITE_DURATIONS[$i]}"
    done
    printf '\ntotal=%d  passed=%s%d%s  failed=%s%d%s  duration=%ss\n' \
        "$total" "$C_OK" "$passed" "$C_RST" \
        "$C_BAD" "$failed" "$C_RST" "$overall_duration"
    if (( overall_rc == 0 )); then
        printf '%sintegration: HEALTHY%s\n' "$C_OK" "$C_RST"
    else
        printf '%sintegration: DEGRADED%s — see failing suite output above\n' "$C_BAD" "$C_RST"
    fi
fi

# Cleanup capture files
for f in "${SUITE_OUTPUTS[@]}"; do
    rm -f "$f"
done

exit $overall_rc
