#!/usr/bin/env bash
# scripts/multiagent-orchestrator.sh
#
# Drives a multi-agent flow on top of the existing single-agent runners.
#
# Two modes:
#   --mode=sequential  → run agents one after another. Each agent receives the
#                        previous outbox summary as extra CONTEXT.
#   --mode=parallel    → fan-out: spawn one container per agent, each working
#                        in its own git worktree (.sandbox/work/<step>).
#                        Collect outboxes once all finish. A final fan-in step
#                        is the responsibility of the caller.
#
# Inputs:
#   --flow=<file.json>  JSON describing the flow. Schema:
#       {
#         "flow_id": "review-001",
#         "task":    "Refactor X",
#         "context": "optional extra context",
#         "agents":  [
#           {"id":"plan",    "runner":"claude",   "prompt":"plan the work"},
#           {"id":"impl",    "runner":"opencode", "prompt":"implement plan"}
#         ]
#       }
#
# Or, for ad-hoc CLI use:
#   --task='...' --agents=claude,opencode --mode=sequential
#
# Environment:
#   HANDOFF_ROOT   directory under which .sandbox/handoff/<flow-id> lives
#                  (default: $PWD/.sandbox/handoff)
#   DRY_RUN=1      do not call agents; record stub outboxes (used by tests)
#   MULTIAGENT_DISPATCH=<cmd>  override how each step is dispatched. The
#                  command receives env vars STEP_ID, STEP_RUNNER, STEP_PROMPT,
#                  STEP_HANDOFF_ROOT, STEP_WORKDIR. Defaults to invoking
#                  $SANDBOX_ROOT/bin/sandbox-<runner>. Tests use DRY_RUN
#                  instead.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Overridable so tests can point the dispatcher at stub wrappers.
SANDBOX_ROOT="${SANDBOX_ROOT:-$(cd "$SCRIPT_DIR/.." && pwd)}"

# shellcheck source=lib/handoff.sh
source "$SCRIPT_DIR/lib/handoff.sh"

usage() {
    cat <<EOF
Usage:
  $0 --flow=<file.json> [--mode=sequential|parallel] [--dry-run]
  $0 --task='...' --agents=<runner1,runner2,...> [--mode=...] [--flow-id=ID]

Options:
  --flow=<path>     JSON flow definition (see header for schema)
  --task=<str>      Single shared task (used when --flow not provided)
  --agents=<csv>    Comma-separated runner ids (e.g. claude,opencode)
  --mode=<m>        sequential (default) | parallel
  --flow-id=<id>    Override flow id (default: derived from timestamp)
  --context=<str>   Extra context appended to each agent prompt
  --handoff-root=<dir>  Where to place .sandbox/handoff (default: \$PWD)
  --dry-run         Do not call agents; emit stub outboxes
  -h, --help        Show this help

Exit codes:
  0   all steps succeeded
  10  malformed flow (bad JSON, missing fields, invalid flow_id)
  11  unknown or missing runner for a step
  12  step failure (one or more agents failed)
  64  bad command line (unknown option, invalid --mode)
EOF
}

# ---------------------------------------------------------------------------
# argument parsing
# ---------------------------------------------------------------------------
FLOW_FILE=""
TASK=""
AGENTS_CSV=""
MODE="sequential"
FLOW_ID=""
EXTRA_CONTEXT=""
HANDOFF_BASE="${HANDOFF_ROOT:-$PWD/.sandbox/handoff}"
DRY_RUN="${DRY_RUN:-0}"

for arg in "$@"; do
    case "$arg" in
        --flow=*)         FLOW_FILE="${arg#*=}" ;;
        --task=*)         TASK="${arg#*=}" ;;
        --agents=*)       AGENTS_CSV="${arg#*=}" ;;
        --mode=*)         MODE="${arg#*=}" ;;
        --flow-id=*)      FLOW_ID="${arg#*=}" ;;
        --context=*)      EXTRA_CONTEXT="${arg#*=}" ;;
        --handoff-root=*) HANDOFF_BASE="${arg#*=}" ;;
        --dry-run)        DRY_RUN=1 ;;
        -h|--help)        usage; exit 0 ;;
        *)
            handoff_err "unknown option: $arg"
            usage >&2
            exit 64
            ;;
    esac
done

if [[ "$MODE" != "sequential" && "$MODE" != "parallel" ]]; then
    handoff_err "invalid --mode='$MODE' (expected sequential|parallel)"
    exit 64
fi

handoff_require_jq

# ---------------------------------------------------------------------------
# build flow.json (either from file, or from --task/--agents)
# ---------------------------------------------------------------------------
build_flow_from_args() {
    [[ -n "$TASK" ]]       || { handoff_err "--task is required when --flow is not used"; exit 10; }
    [[ -n "$AGENTS_CSV" ]] || { handoff_err "--agents is required when --flow is not used"; exit 10; }
    local agents_json="[]"
    local idx=0
    IFS=',' read -ra runners <<<"$AGENTS_CSV"
    for r in "${runners[@]}"; do
        idx=$(( idx + 1 ))
        agents_json="$(printf '%s' "$agents_json" | jq \
            --arg id   "step$idx" \
            --arg run  "$r" \
            --arg prom "$TASK" \
            '. + [{id:$id, runner:$run, prompt:$prom}]')"
    done
    jq -n \
        --arg id  "${FLOW_ID:-flow-$(date -u +%Y%m%dT%H%M%S)}" \
        --arg t   "$TASK" \
        --arg ctx "$EXTRA_CONTEXT" \
        --argjson ags "$agents_json" \
        '{flow_id:$id, task:$t, context:$ctx, agents:$ags}'
}

if [[ -n "$FLOW_FILE" ]]; then
    [[ -f "$FLOW_FILE" ]] || { handoff_err "flow file not found: $FLOW_FILE"; exit 10; }
    FLOW_JSON="$(jq '.' "$FLOW_FILE")" || { handoff_err "invalid JSON in $FLOW_FILE"; exit 10; }
else
    FLOW_JSON="$(build_flow_from_args)"
fi

# Validate minimum schema. Step ids become path components (worktree, inbox,
# outbox, log), so they follow the same slug rule as the flow id; a flow file
# that says "../../x" must never reach the filesystem.
printf '%s\n' "$FLOW_JSON" | jq -e '
    (.flow_id // empty) and
    (.agents | type == "array") and
    (.agents | length > 0) and
    (.agents | all(.id and .runner)) and
    (.agents | all(.id | type == "string" and test("^[A-Za-z0-9][A-Za-z0-9._-]*$"))) and
    (.agents | ([.[].id] | length) == ([.[].id] | unique | length))
' >/dev/null || {
    handoff_err "flow JSON is missing required fields, has a non-slug step id, or repeats an id"
    exit 10
}

if [[ -z "$FLOW_ID" ]]; then
    FLOW_ID="$(printf '%s\n' "$FLOW_JSON" | jq -r '.flow_id')"
fi

# The flow id names a directory under HANDOFF_ROOT and is embedded in JSON, so
# reject anything that is not a plain slug before touching the filesystem.
if ! handoff_valid_flow_id "$FLOW_ID"; then
    handoff_err "invalid flow_id '$FLOW_ID' (letters, digits, '.', '_', '-'; must start alphanumeric)"
    exit 10
fi

# ---------------------------------------------------------------------------
# initialise handoff bus
# ---------------------------------------------------------------------------
ROOT="$(handoff_init "$FLOW_ID" "$HANDOFF_BASE")" || {
    handoff_err "could not initialise handoff root under '$HANDOFF_BASE'"
    exit 10
}
handoff_write_flow "$ROOT" "$FLOW_JSON"
handoff_log "flow '$FLOW_ID' initialised at $ROOT (mode=$MODE, dry_run=$DRY_RUN)"

# mark_flow_status <status>
# Writes a flow-level status under the same lock the steps use, so a status
# change cannot race a step update. Terminal statuses also stamp a timestamp.
mark_flow_status() {
    local status="$1"
    handoff_lock "$ROOT" || return 1
    local tmp
    tmp="$(mktemp "$ROOT/state.json.XXXXXX")" || { handoff_unlock "$ROOT"; return 1; }
    if jq --arg s "$status" \
        '.status=$s | .updated_at=(now|todate)
         | if $s == "completed" then .completed_at=(now|todate) else . end
         | if $s == "failed" then .failed_at=(now|todate) else . end' \
        "$ROOT/state.json" > "$tmp"; then
        mv "$tmp" "$ROOT/state.json"
    else
        rm -f "$tmp"
        handoff_unlock "$ROOT"
        handoff_err "could not set flow status '$status'"
        return 1
    fi
    handoff_unlock "$ROOT"
}

# Mark flow as running.
mark_flow_status running || true

# ---------------------------------------------------------------------------
# dispatch helpers
# ---------------------------------------------------------------------------
KNOWN_RUNNERS=(opencode copilot claude qwen codex vibe devin openhands agy hermes ollama)

is_known_runner() {
    local r="$1"
    local k
    for k in "${KNOWN_RUNNERS[@]}"; do
        [[ "$k" == "$r" ]] && return 0
    done
    return 1
}

# step_dispatch_dry: stub used in tests / preview
step_dispatch_dry() {
    local step_id="$1"
    local runner="$2"
    local prompt="$3"
    handoff_emit "$ROOT" "$step_id" "ok" \
        "[dry-run] $runner would run with prompt of $(printf '%s' "$prompt" | wc -c) chars" \
        "{\"runner\":\"$runner\"}"
    handoff_set_state "$ROOT" "$step_id" "ok"
}

# step_dispatch_real: uses bin/sandbox-<runner> wrapper
step_dispatch_real() {
    local step_id="$1"
    local runner="$2"
    local prompt="$3"
    local workdir="${4:-$PWD}"
    local wrapper="$SANDBOX_ROOT/bin/sandbox-$runner"
    if [[ -n "${MULTIAGENT_DISPATCH:-}" ]]; then
        STEP_ID="$step_id" \
        STEP_RUNNER="$runner" \
        STEP_PROMPT="$prompt" \
        STEP_HANDOFF_ROOT="$ROOT" \
        STEP_WORKDIR="$workdir" \
            bash -c "$MULTIAGENT_DISPATCH" \
            > "$ROOT/log/$step_id.log" 2>&1
        local rc=$?
    elif [[ -x "$wrapper" ]]; then
        TASK="$prompt" SANDBOX_SKIP_PR=1 SANDBOX_SKIP_BRANCH=1 \
            "$wrapper" "$workdir" \
            > "$ROOT/log/$step_id.log" 2>&1
        local rc=$?
    else
        handoff_err "no wrapper found for runner '$runner' at $wrapper"
        handoff_emit "$ROOT" "$step_id" "fail" "wrapper missing for runner $runner"
        handoff_set_state "$ROOT" "$step_id" "fail"
        return 11
    fi
    if (( rc == 0 )); then
        handoff_emit "$ROOT" "$step_id" "ok" \
            "$runner finished ($(wc -l < "$ROOT/log/$step_id.log") lines logged)" \
            "{\"runner\":\"$runner\",\"workdir\":\"$workdir\"}"
        handoff_set_state "$ROOT" "$step_id" "ok"
    else
        handoff_emit "$ROOT" "$step_id" "fail" \
            "$runner exited with code $rc" \
            "{\"runner\":\"$runner\",\"exit_code\":$rc}"
        handoff_set_state "$ROOT" "$step_id" "fail"
    fi
    return $rc
}

dispatch_step() {
    local step_id="$1"; shift
    local runner="$1"; shift
    local prompt="$1"; shift
    local workdir="${1:-$PWD}"

    is_known_runner "$runner" || {
        handoff_err "unknown runner '$runner' (allowed: ${KNOWN_RUNNERS[*]})"
        handoff_emit "$ROOT" "$step_id" "fail" "unknown runner $runner"
        handoff_set_state "$ROOT" "$step_id" "fail"
        return 11
    }

    handoff_set_state "$ROOT" "$step_id" "running"

    if [[ "$DRY_RUN" == "1" ]]; then
        step_dispatch_dry "$step_id" "$runner" "$prompt"
        return 0
    fi
    step_dispatch_real "$step_id" "$runner" "$prompt" "$workdir"
}

# Build the prompt that an agent step receives. Combines flow.task,
# flow.context, agent.prompt, plus a digest of upstream outboxes.
#
# This concatenation IS the inter-step channel: the handoff root lives outside
# the container, so inbox/<step>.json is written for the audit trail only and
# agents cannot read it. Anything step N+1 must know has to land in this text.
build_step_prompt() {
    local step_idx="$1"
    local step_id="$2"
    local agent_prompt="$3"
    local flow_task
    flow_task="$(printf '%s\n' "$FLOW_JSON" | jq -r '.task // ""')"
    local flow_ctx
    flow_ctx="$(printf '%s\n' "$FLOW_JSON" | jq -r '.context // ""')"
    local upstream=""
    if [[ "$MODE" == "sequential" && "$step_idx" -gt 0 ]]; then
        # Concatenate previous outbox summaries
        upstream="$(jq -s 'map("- " + .step + " (" + .status + "): " + .summary) | join("\n")' \
            "$ROOT"/outbox/*.json 2>/dev/null || true)"
    fi
    {
        printf 'Step: %s\n' "$step_id"
        printf 'Flow task: %s\n' "$flow_task"
        [[ -n "$flow_ctx" ]] && printf 'Shared context: %s\n' "$flow_ctx"
        [[ -n "$upstream" ]] && {
            printf '\nUpstream agent outputs:\n%s\n' "$upstream"
        }
        printf '\nYour assignment:\n%s\n' "$agent_prompt"
        printf '\nWrite results to /workspace and update file headers as needed.\n'
    }
}

# ---------------------------------------------------------------------------
# sequential mode
# ---------------------------------------------------------------------------
run_sequential() {
    local count
    count="$(printf '%s\n' "$FLOW_JSON" | jq -r '.agents | length')"
    local i
    local fail=0
    for (( i=0; i<count; i++ )); do
        local id      runner prompt full_prompt
        id="$(printf '%s\n' "$FLOW_JSON" | jq -r ".agents[$i].id")"
        runner="$(printf '%s\n' "$FLOW_JSON" | jq -r ".agents[$i].runner")"
        prompt="$(printf '%s\n' "$FLOW_JSON" | jq -r ".agents[$i].prompt // .task")"
        full_prompt="$(build_step_prompt "$i" "$id" "$prompt")"
        handoff_send "$ROOT" "$id" \
            "$(jq -n --arg p "$full_prompt" --arg r "$runner" '{prompt:$p,runner:$r}')"
        handoff_log "[seq $((i+1))/$count] dispatching '$id' with runner '$runner'"
        if ! dispatch_step "$id" "$runner" "$full_prompt" "$PWD"; then
            handoff_warn "step '$id' failed; aborting sequential flow"
            fail=1
            break
        fi
    done
    return $fail
}

# ---------------------------------------------------------------------------
# git worktree helpers (parallel mode gives every step its own checkout)
# ---------------------------------------------------------------------------

# worktree_owned_by_repo <repo_root> <path>
# True only if <path> is a worktree registered for <repo_root>. Paths are
# compared after resolving symlinks, because macOS reports /tmp as /private/tmp
# in `git worktree list` while the caller may hold the /tmp form.
worktree_owned_by_repo() {
    local repo_root="$1"
    local target="$2"
    local want wt resolved
    want="$(cd "$target" 2>/dev/null && pwd -P || printf '%s' "$target")"
    while IFS= read -r wt; do
        [[ -z "$wt" ]] && continue
        resolved="$(cd "$wt" 2>/dev/null && pwd -P || printf '%s' "$wt")"
        [[ "$resolved" == "$want" ]] && return 0
    done < <(git -C "$repo_root" worktree list --porcelain 2>/dev/null | sed -n 's/^worktree //p')
    return 1
}

# prepare_step_worktree <path>
# Creates a real git worktree of the repo the orchestrator runs in, so the
# agent it is mounted to actually sees a repository. Fails loudly instead of
# handing out an empty directory.
prepare_step_worktree() {
    local path="$1"
    local repo_root
    repo_root="$(git rev-parse --show-toplevel 2>/dev/null || true)"
    if [[ -z "$repo_root" ]]; then
        handoff_err "parallel mode requires a git repository: $PWD is not inside one"
        handoff_err "run the orchestrator from inside the repo the agents should edit"
        return 1
    fi
    # Defence in depth: even with validated step ids, never act outside the
    # handoff root, so a future change to the id rule cannot turn this into an
    # arbitrary delete.
    case "$path" in
        "$ROOT"/*) : ;;
        *)
            handoff_err "refusing to prepare a worktree outside the handoff root: $path"
            return 1
            ;;
    esac
    if [[ "$path" =~ (^|/)\.\.(/|$) ]]; then
        handoff_err "refusing to prepare a worktree with a traversing path: $path"
        return 1
    fi
    # Reuse-safe: drop only a worktree this repository owns; never rm -rf a
    # directory we did not create.
    if [[ -e "$path" ]]; then
        if worktree_owned_by_repo "$repo_root" "$path"; then
            git -C "$repo_root" worktree remove --force "$path" 2>/dev/null || true
        else
            handoff_err "refusing to remove $path: not a worktree of $repo_root"
            return 1
        fi
    fi
    mkdir -p "$(dirname "$path")"
    git -C "$repo_root" worktree prune 2>/dev/null || true
    if ! git -C "$repo_root" worktree add --detach --quiet "$path" HEAD 2>/dev/null; then
        handoff_err "could not create git worktree at $path (from $repo_root)"
        return 1
    fi
    handoff_log "worktree ready at $path (from $repo_root)"
}

# ---------------------------------------------------------------------------
# parallel mode
# ---------------------------------------------------------------------------
run_parallel() {
    local count
    count="$(printf '%s\n' "$FLOW_JSON" | jq -r '.agents | length')"
    local i
    local pids=()
    local ids=()
    local fail=0
    local worktrees_created=0
    local work_base="$ROOT/work"
    mkdir -p "$work_base"

    for (( i=0; i<count; i++ )); do
        local id      runner prompt full_prompt workdir
        id="$(printf '%s\n' "$FLOW_JSON" | jq -r ".agents[$i].id")"
        runner="$(printf '%s\n' "$FLOW_JSON" | jq -r ".agents[$i].runner")"
        prompt="$(printf '%s\n' "$FLOW_JSON" | jq -r ".agents[$i].prompt // .task")"
        full_prompt="$(build_step_prompt "$i" "$id" "$prompt")"
        workdir="$work_base/$id"
        if [[ "$DRY_RUN" == "1" ]]; then
            mkdir -p "$workdir"
        elif ! prepare_step_worktree "$workdir"; then
            handoff_emit "$ROOT" "$id" "fail" "no worktree for step $id"
            handoff_set_state "$ROOT" "$id" "fail"
            fail=1
            continue
        fi
        worktrees_created=$(( worktrees_created + 1 ))
        handoff_send "$ROOT" "$id" \
            "$(jq -n --arg p "$full_prompt" --arg r "$runner" --arg w "$workdir" \
                '{prompt:$p,runner:$r,workdir:$w}')"
        handoff_log "[par] dispatching '$id' with runner '$runner' in $workdir"
        # Run in background; capture pid.
        (
            dispatch_step "$id" "$runner" "$full_prompt" "$workdir"
        ) &
        pids+=("$!")
        ids+=("$id")
    done

    local idx
    for idx in "${!pids[@]}"; do
        local pid="${pids[$idx]}"
        local id="${ids[$idx]}"
        if ! wait "$pid"; then
            handoff_warn "parallel step '$id' (pid $pid) failed"
            fail=1
        fi
    done
    if (( worktrees_created > 0 )); then
        handoff_log "worktrees kept under $work_base (fan-in is the caller's job; 'git worktree prune' to clean)"
    fi
    return $fail
}

# ---------------------------------------------------------------------------
# main
# ---------------------------------------------------------------------------
rc=0
case "$MODE" in
    sequential) run_sequential || rc=$? ;;
    parallel)   run_parallel   || rc=$? ;;
esac

if (( rc == 0 )); then
    mark_flow_status completed || true
    handoff_log "flow '$FLOW_ID' completed; root=$ROOT"
    printf '%s\n' "$ROOT"
    exit 0
fi

# Terminal state matters: without it a watcher cannot tell a failed flow from
# one that is still running.
mark_flow_status failed || true
handoff_err "flow '$FLOW_ID' failed (exit code $rc); state at $ROOT/state.json"
exit 12
