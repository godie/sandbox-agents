#!/usr/bin/env bash
# scripts/lib/handoff.sh
# Filesystem-based handoff bus for multi-agent orchestration.
#
# Layout (all paths relative to $HANDOFF_ROOT, default .sandbox/handoff/<flow-id>):
#   flow.json       — flow definition (read-only after creation)
#   inbox/<step>.json   — audit record of the message handed to a step
#   outbox/<step>.json  — result the orchestrator records for a step
#   log/<step>.log      — full stdout/stderr capture of the step
#   state.json          — incremental flow state (current step, statuses)
#
# IMPORTANT: the handoff root is NOT mounted into the agent container — only the
# step workdir is (as /workspace). Agents never read inbox/ directly; the
# orchestrator delivers upstream work by embedding outbox summaries in the step
# prompt (see build_step_prompt in multiagent-orchestrator.sh). inbox/outbox are
# the durable audit trail of that exchange, and handoff_receive is an operator /
# test helper, not an agent API.
#
# Functions are intentionally small, side-effect-clear, and dependency-light:
# only POSIX utilities + jq are required (jq is already in the sandbox image).
#
# All public functions log to stderr; stdout is reserved for return values
# (paths, JSON) so callers can capture them safely.
#
# This file is sourced, so it must not touch the caller's shell options:
# turning on -e/-u here would leak into scripts that do not expect them (and
# would break a caller that inspects a failed handoff_* call). Entry points
# such as multiagent-orchestrator.sh set their own options.

# ---------------------------------------------------------------------------
# logging helpers (always to stderr — keep stdout machine-readable)
# ---------------------------------------------------------------------------
handoff_log()  { printf '[handoff] %s\n' "$*" >&2; }
handoff_warn() { printf '[handoff] WARN: %s\n' "$*" >&2; }
handoff_err()  { printf '[handoff] ERROR: %s\n' "$*" >&2; }

# ---------------------------------------------------------------------------
# preconditions
# ---------------------------------------------------------------------------
handoff_require_jq() {
    command -v jq >/dev/null 2>&1 || {
        handoff_err "'jq' is required but not installed"
        return 1
    }
}

# ---------------------------------------------------------------------------
# handoff_valid_flow_id <flow_id>
# A flow id becomes a directory name and lands in JSON, so keep it boring:
# start alphanumeric, then letters/digits/dot/underscore/dash only. No '/',
# no '..', no quotes, no newlines.
# ---------------------------------------------------------------------------
handoff_valid_flow_id() {
    local flow_id="${1:-}"
    (( ${#flow_id} > 0 && ${#flow_id} <= 128 )) || return 1
    [[ "$flow_id" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || return 1
    return 0
}

# ---------------------------------------------------------------------------
# handoff_init <flow_id> <root_dir>
# Creates the directory layout for a new flow and prints the handoff root.
# Idempotent: re-running for the same flow_id is a no-op (does not wipe).
# ---------------------------------------------------------------------------
handoff_init() {
    local flow_id="${1:?flow_id required}"
    local base_dir="${2:-.sandbox/handoff}"
    if ! handoff_valid_flow_id "$flow_id"; then
        handoff_err "invalid flow_id '$flow_id' (letters, digits, '.', '_', '-'; must start alphanumeric)"
        return 1
    fi
    handoff_require_jq
    local root="$base_dir/$flow_id"
    mkdir -p "$root/inbox" "$root/outbox" "$root/log"
    if [[ ! -f "$root/state.json" ]]; then
        jq -n --arg id "$flow_id" '{flow_id:$id,status:"initialized",steps:{}}' \
            > "$root/state.json"
    fi
    printf '%s\n' "$root"
}

# ---------------------------------------------------------------------------
# handoff_write_json <path> <json>
# Validates with jq into a temp file next to the target and renames it into
# place, so a concurrent reader never sees a half-written or invalid file.
# ---------------------------------------------------------------------------
handoff_write_json() {
    local path="${1:?path required}"
    local json="${2:?json required}"
    handoff_require_jq
    local tmp
    tmp="$(mktemp "$path.XXXXXX")" || return 1
    if printf '%s\n' "$json" | jq '.' > "$tmp" 2>/dev/null; then
        mv "$tmp" "$path"
        return 0
    fi
    rm -f "$tmp"
    handoff_err "refusing to write malformed JSON to $path"
    return 1
}

# ---------------------------------------------------------------------------
# handoff_write_flow <root> <flow_json>
# Persists the canonical flow definition (used by orchestrator + auditors).
# ---------------------------------------------------------------------------
handoff_write_flow() {
    local root="${1:?root required}"
    local payload="${2:?payload required}"
    handoff_write_json "$root/flow.json" "$payload"
}

# ---------------------------------------------------------------------------
# handoff_send <root> <step_id> <message_json>
# Writes an inbox message for the next step. Caller's responsibility to ensure
# message_json is valid JSON; we re-format with jq to fail fast on malformed
# input.
# ---------------------------------------------------------------------------
handoff_send() {
    local root="${1:?root required}"
    local step_id="${2:?step_id required}"
    local message="${3:?message required}"
    handoff_write_json "$root/inbox/$step_id.json" "$message" || return 1
    handoff_log "sent message to step '$step_id' at $root/inbox/$step_id.json"
}

# ---------------------------------------------------------------------------
# handoff_receive <root> <step_id>
# Prints the message recorded for <step_id>, or returns non-zero if absent.
# Operator/debug helper and test seam: the orchestrator does not call it, and an
# agent inside the container cannot (the handoff root is not mounted).
# ---------------------------------------------------------------------------
handoff_receive() {
    local root="${1:?root required}"
    local step_id="${2:?step_id required}"
    local path="$root/inbox/$step_id.json"
    if [[ ! -f "$path" ]]; then
        handoff_err "no inbox message for step '$step_id' at $path"
        return 1
    fi
    cat "$path"
}

# ---------------------------------------------------------------------------
# handoff_emit <root> <step_id> <status> <summary> [extra_json]
# Called by an agent step to publish its result. The "summary" can be a short
# free-text or JSON-encoded string (we always escape it).
# ---------------------------------------------------------------------------
handoff_emit() {
    local root="${1:?root required}"
    local step_id="${2:?step_id required}"
    local status="${3:?status required}"
    local summary="${4:-}"
    local extra="${5:-{\}}"
    handoff_require_jq
    local ts
    ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    local payload
    if ! payload="$(jq -n \
        --arg step  "$step_id" \
        --arg stat  "$status" \
        --arg sum   "$summary" \
        --arg ts    "$ts" \
        --argjson extra "$extra" \
        '{step:$step,status:$stat,summary:$sum,timestamp:$ts,extra:$extra}')"; then
        handoff_err "step '$step_id' produced invalid extra JSON"
        return 1
    fi
    handoff_write_json "$root/outbox/$step_id.json" "$payload" || return 1
    handoff_log "step '$step_id' emitted status=$status"
}

# ---------------------------------------------------------------------------
# handoff_set_state <root> <step_id> <status>
# Updates the cumulative state.json so a watcher can see progress without
# scanning outbox/.
# ---------------------------------------------------------------------------
# NOTE: this is a read-modify-write on a file shared by every step, so it is
# serialised with handoff_lock. Parallel flows were losing updates without it.
handoff_set_state() {
    local root="${1:?root required}"
    local step_id="${2:?step_id required}"
    local status="${3:?status required}"
    handoff_require_jq
    handoff_lock "$root" || return 1
    local tmp
    tmp="$(mktemp "$root/state.json.XXXXXX")" || { handoff_unlock "$root"; return 1; }
    if ! jq --arg step "$step_id" --arg status "$status" \
        '.steps[$step] = $status | .updated_at = (now | todate)' \
        "$root/state.json" > "$tmp"; then
        rm -f "$tmp"
        handoff_unlock "$root"
        handoff_err "could not update state for step '$step_id'"
        return 1
    fi
    mv "$tmp" "$root/state.json"
    handoff_unlock "$root"
}

# ---------------------------------------------------------------------------
# handoff_status <root>
# Prints the current state.json (for debugging/CLIs).
# ---------------------------------------------------------------------------
handoff_status() {
    local root="${1:?root required}"
    cat "$root/state.json"
}

# ---------------------------------------------------------------------------
# handoff_lock <root> [<timeout_seconds>]
# Acquires a coarse-grained lock on the flow. We use mkdir for atomicity —
# `flock(1)` is not always available in slim Docker images.
# Caller must invoke handoff_unlock when done.
# ---------------------------------------------------------------------------
handoff_lock() {
    local root="${1:?root required}"
    local timeout="${2:-30}"
    local lock="$root/.lock"
    local waited=0
    local owner
    while ! mkdir "$lock" 2>/dev/null; do
        # Recover from a lock left behind by a killed process.
        if [[ -f "$lock/pid" ]]; then
            owner="$(cat "$lock/pid" 2>/dev/null || true)"
            if [[ -n "$owner" ]] && ! kill -0 "$owner" 2>/dev/null; then
                handoff_warn "removing stale lock held by dead pid $owner"
                rm -rf "$lock"
                continue
            fi
        fi
        if (( waited >= timeout )); then
            handoff_err "timeout acquiring lock at $lock"
            return 1
        fi
        sleep 1
        waited=$(( waited + 1 ))
    done
    printf '%s\n' "$$" > "$lock/pid" 2>/dev/null || true
    return 0
}

handoff_unlock() {
    local root="${1:?root required}"
    rm -rf "$root/.lock"
}

# Allow sourcing without executing anything else.
true
