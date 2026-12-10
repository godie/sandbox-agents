#!/usr/bin/env bash
# tests/integration/03_filesystem_persistence.sh
#
# Validates that the multiagent orchestrator persists artifacts in a way
# that survives across "agent" invocations — i.e. that a follow-up step
# can read what a previous step wrote, and that the bus is durable.
#
# We use a custom MULTIAGENT_DISPATCH that simulates an agent writing to
# the workspace and to its outbox. This exercises the same code paths as
# the real Docker dispatch but without needing a daemon.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/test-helpers.sh
source "$SCRIPT_DIR/../lib/test-helpers.sh"

ORCH="$REPO_ROOT/scripts/multiagent-orchestrator.sh"

# A fake agent dispatcher: writes a file in $STEP_WORKDIR named after the
# step, and emits an outbox referencing the path. The orchestrator wraps
# the dispatcher in step_dispatch_real, which already writes outbox.
make_fake_agent() {
    local script_path="$1"
    cat >"$script_path" <<'FAKE'
#!/usr/bin/env bash
set -euo pipefail
: "${STEP_ID:?}"
: "${STEP_WORKDIR:?}"
: "${STEP_HANDOFF_ROOT:?}"
mkdir -p "$STEP_WORKDIR"
echo "wrote by $STEP_ID at $(date -u +%FT%TZ)" > "$STEP_WORKDIR/$STEP_ID.artifact"
echo "fake agent $STEP_ID OK"
FAKE
    chmod +x "$script_path"
}

test_persistence_files_survive_between_steps() {
    local tmp; tmp="$(mktempdir)"
    local fake="$tmp/fake-agent.sh"
    make_fake_agent "$fake"

    local root
    root="$(
        cd "$tmp" && \
        MULTIAGENT_DISPATCH="bash $fake" \
        "$ORCH" \
            --task='persistence test' \
            --agents=claude,opencode \
            --mode=sequential \
            --flow-id=persist-flow \
            --handoff-root="$tmp/handoff" \
            2>/dev/null | tail -1
    )"

    assert_dir_exists "$root" || return 1
    # Sequential mode writes both artifacts to $PWD (cwd of orchestrator),
    # because step_dispatch_real passes workdir=$PWD.
    assert_file_exists "$tmp/step1.artifact" || return 1
    assert_file_exists "$tmp/step2.artifact" || return 1

    local s1 s2
    s1="$(cat "$tmp/step1.artifact")"
    s2="$(cat "$tmp/step2.artifact")"
    assert_contains "$s1" "wrote by step1" || return 1
    assert_contains "$s2" "wrote by step2" || return 1
}

test_parallel_steps_have_isolated_worktrees() {
    local tmp; tmp="$(mktempdir)"
    local fake="$tmp/fake-agent.sh"
    make_fake_agent "$fake"

    # Parallel mode needs a repository: each step gets a real git worktree.
    local repo="$tmp/repo"
    mkdir -p "$repo"
    (
        cd "$repo" || exit 1
        git init -q .
        git config user.email "test@example.com"
        git config user.name "sandbox tests"
        : > README.md
        git add README.md
        git commit -qm "init"
    ) || { fail "could not prepare git repo for parallel test"; return 1; }

    local root
    root="$(
        cd "$repo" && \
        MULTIAGENT_DISPATCH="bash $fake" \
        "$ORCH" \
            --task='parallel persistence' \
            --agents=claude,opencode,qwen \
            --mode=parallel \
            --flow-id=parallel-iso \
            --handoff-root="$tmp/handoff" \
            2>/dev/null | tail -1
    )"

    # Each parallel step works in its own git worktree under <root>/work/<step>.
    local step
    for step in step1 step2 step3; do
        assert_dir_exists  "$root/work/$step"          || return 1
        assert_file_exists "$root/work/$step/.git"     || return 1
        assert_file_exists "$root/work/$step/$step.artifact" || return 1
    done

    # The worktree must contain the tracked file, i.e. it is a real checkout.
    assert_file_exists "$root/work/step1/README.md" || return 1

    # No artifact should leak into another step's workdir.
    [[ ! -f "$root/work/step1/step2.artifact" ]] \
        || { fail "step2 artifact leaked into step1 workdir"; return 1; }
    [[ ! -f "$root/work/step2/step1.artifact" ]] \
        || { fail "step1 artifact leaked into step2 workdir"; return 1; }
}

test_logs_are_captured_per_step() {
    local tmp; tmp="$(mktempdir)"
    local fake="$tmp/fake-agent.sh"
    make_fake_agent "$fake"

    local root
    root="$(
        cd "$tmp" && \
        MULTIAGENT_DISPATCH="bash $fake" \
        "$ORCH" \
            --task='log capture' \
            --agents=claude,opencode \
            --mode=sequential \
            --flow-id=log-test \
            --handoff-root="$tmp/handoff" \
            2>/dev/null | tail -1
    )"

    assert_file_exists "$root/log/step1.log" || return 1
    assert_file_exists "$root/log/step2.log" || return 1
    local l1 l2
    l1="$(cat "$root/log/step1.log")"
    l2="$(cat "$root/log/step2.log")"
    assert_contains "$l1" "fake agent step1 OK" || return 1
    assert_contains "$l2" "fake agent step2 OK" || return 1
}

test_failed_step_aborts_sequential_flow() {
    local tmp; tmp="$(mktempdir)"
    local fake="$tmp/fake-agent.sh"
    cat >"$fake" <<'FAKE'
#!/usr/bin/env bash
set -euo pipefail
if [[ "$STEP_ID" == "step2" ]]; then
    echo "boom from $STEP_ID" >&2
    exit 7
fi
echo "ok from $STEP_ID"
FAKE
    chmod +x "$fake"

    local rc=0
    local root
    root="$(
        cd "$tmp" && \
        MULTIAGENT_DISPATCH="bash $fake" \
        "$ORCH" \
            --task='abort test' \
            --agents=claude,opencode,qwen \
            --mode=sequential \
            --flow-id=abort-flow \
            --handoff-root="$tmp/handoff" \
            2>/dev/null | tail -1
    )" || rc=$?
    # Orchestrator should exit non-zero (12) when a step fails.
    if (( rc == 0 )); then
        fail "orchestrator should exit non-zero when a step fails"
        return 1
    fi
    # The handoff root is still printed before the failure check; recover it.
    root="$tmp/handoff/abort-flow"
    assert_file_exists "$root/outbox/step1.json" || return 1
    assert_file_exists "$root/outbox/step2.json" || return 1
    [[ ! -f "$root/outbox/step3.json" ]] \
        || { fail "step3 outbox should not exist after step2 failure"; return 1; }
    assert_json_eq "$root/outbox/step2.json" '.status' "fail" || return 1
    # The flow itself must reach a terminal state, not stay "running".
    assert_json_eq "$root/state.json" '.status' "failed" || return 1
    [[ "$(jq -r '.failed_at // empty' "$root/state.json")" != "" ]] \
        || { fail "failed flow must stamp failed_at"; return 1; }
}

test_state_json_is_incrementally_updated() {
    local tmp; tmp="$(mktempdir)"
    local fake="$tmp/fake-agent.sh"
    make_fake_agent "$fake"

    local root
    root="$(
        cd "$tmp" && \
        MULTIAGENT_DISPATCH="bash $fake" \
        "$ORCH" \
            --task='state test' \
            --agents=claude,opencode \
            --mode=sequential \
            --flow-id=state-flow \
            --handoff-root="$tmp/handoff" \
            2>/dev/null | tail -1
    )"
    assert_json_eq "$root/state.json" '.steps.step1' "ok"        || return 1
    assert_json_eq "$root/state.json" '.steps.step2' "ok"        || return 1
    assert_json_eq "$root/state.json" '.status'      "completed" || return 1
}

test_state_json_records_every_parallel_step() {
    local tmp; tmp="$(mktempdir)"
    # Every step finishes at roughly the same moment: state.json used to lose
    # updates here because the read-modify-write was not serialised.
    local fake="$tmp/slow-agent.sh"
    cat >"$fake" <<'FAKE'
#!/usr/bin/env bash
sleep 0.4
echo "done $STEP_ID"
FAKE
    chmod +x "$fake"

    local repo="$tmp/repo"
    mkdir -p "$repo"
    (
        cd "$repo" || exit 1
        git init -q .
        git config user.email "test@example.com"
        git config user.name "sandbox tests"
        : > README.md
        git add README.md
        git commit -qm "init"
    ) || { fail "could not prepare git repo"; return 1; }

    local root
    root="$(
        cd "$repo" && \
        MULTIAGENT_DISPATCH="bash $fake" \
        "$ORCH" \
            --task='state race' \
            --agents=claude,opencode,qwen,codex,copilot,hermes,jules,ollama \
            --mode=parallel \
            --flow-id=state-race \
            --handoff-root="$tmp/handoff" \
            2>/dev/null | tail -1
    )"

    local recorded
    recorded="$(jq -r '.steps | keys | length' "$root/state.json")"
    assert_eq "8" "$recorded" "state.json must record all 8 parallel steps" || return 1
    assert_json_eq "$root/state.json" '.steps.step8' "ok" || return 1
}

test_real_wrapper_branch_is_used_when_no_dispatch_override() {
    # The untested branch: no MULTIAGENT_DISPATCH, so step_dispatch_real calls
    # bin/sandbox-<runner> with the step workdir. Stub wrappers stand in for the
    # real ones (no Docker), and each records the git state of what it got.
    local tmp; tmp="$(mktempdir)"
    local fixtures="$tmp/fixtures"
    mkdir -p "$fixtures/bin"

    local runner
    for runner in claude opencode; do
        cat >"$fixtures/bin/sandbox-$runner" <<'STUB'
#!/usr/bin/env bash
# stub wrapper: records the workspace it was handed, like the real ones mount it
workdir="$1"
out="${STEP_RECORD_DIR:?}/$(basename "$0").record"
if git -C "$workdir" rev-parse --git-dir >/dev/null 2>&1; then
    echo "git-repo $workdir" > "$out"
else
    echo "not-a-repo $workdir" > "$out"
    exit 1
fi
STUB
        chmod +x "$fixtures/bin/sandbox-$runner"
    done

    local repo="$tmp/repo"
    mkdir -p "$repo"
    (
        cd "$repo" || exit 1
        git init -q .
        git config user.email "test@example.com"
        git config user.name "sandbox tests"
        : > README.md
        git add README.md
        git commit -qm "init"
    ) || { fail "could not prepare git repo"; return 1; }

    local records="$tmp/records"
    mkdir -p "$records"

    local root
    root="$(
        cd "$repo" && \
        SANDBOX_ROOT="$fixtures" \
        STEP_RECORD_DIR="$records" \
        "$ORCH" \
            --task='wrapper branch' \
            --agents=claude,opencode \
            --mode=parallel \
            --flow-id=wrapper-branch \
            --handoff-root="$tmp/handoff" \
            2>/dev/null | tail -1
    )"

    assert_file_exists "$records/sandbox-claude.record" || return 1
    assert_file_exists "$records/sandbox-opencode.record" || return 1
    local rec
    rec="$(cat "$records/sandbox-claude.record")"
    assert_contains "$rec" "git-repo" "wrapper got a non-repo workdir" || return 1
    assert_json_eq "$root/outbox/step1.json" '.status' "ok" || return 1
    assert_json_eq "$root/state.json" '.status' "completed" || return 1
}

test_step_id_traversal_is_rejected() {
    # A flow id is a slug; a step id becomes a path component too, so it must
    # obey the same rule. Regression for the rm -rf escape.
    local tmp; tmp="$(mktempdir)"
    local repo="$tmp/repo"
    mkdir -p "$repo"
    (
        cd "$repo" || exit 1
        git init -q .
        git config user.email "test@example.com"
        git config user.name "sandbox tests"
        : > README.md && git add README.md && git commit -qm init
    ) || { fail "could not prepare git repo"; return 1; }

    local victim="$tmp/victim"
    mkdir -p "$victim/sub"
    : > "$victim/sub/keep.txt"

    local flow="$tmp/flow.json"
    printf '{"flow_id":"probe","task":"t","agents":[{"id":"../../../victim","runner":"claude"}]}\n' > "$flow"

    local rc=0
    ( cd "$repo" && MULTIAGENT_DISPATCH=true "$ORCH" --flow="$flow" \
        --mode=parallel --handoff-root="$tmp/handoff" >/dev/null 2>&1 ) || rc=$?
    assert_eq "10" "$rc" "a traversing step id must exit 10" || return 1
    assert_file_exists "$victim/sub/keep.txt" "traversing step id deleted data" || return 1
    [[ ! -f "$tmp/victim.json" ]] || { fail "step id escaped the handoff root"; return 1; }
    [[ ! -f "$tmp/handoff/probe/inbox/../../../victim.json" ]] || return 1
}

test_existing_foreign_dir_is_not_deleted() {
    # Even inside the handoff root, the orchestrator may only remove worktrees
    # it owns, never an unrelated directory that happens to sit at that path.
    local tmp; tmp="$(mktempdir)"
    local repo="$tmp/repo"
    mkdir -p "$repo"
    (
        cd "$repo" || exit 1
        git init -q .
        git config user.email "test@example.com"
        git config user.name "sandbox tests"
        : > README.md && git add README.md && git commit -qm init
    ) || { fail "could not prepare git repo"; return 1; }

    mkdir -p "$tmp/handoff/probe/work/step1"
    : > "$tmp/handoff/probe/work/step1/precious.txt"
    local flow="$tmp/flow.json"
    printf '{"flow_id":"probe","task":"t","agents":[{"id":"step1","runner":"claude"}]}\n' > "$flow"

    local rc=0
    ( cd "$repo" && MULTIAGENT_DISPATCH=true "$ORCH" --flow="$flow" \
        --mode=parallel --handoff-root="$tmp/handoff" >/dev/null 2>&1 ) || rc=$?
    [[ "$rc" != "0" ]] || { fail "orchestrator should refuse a non-worktree directory"; return 1; }
    assert_file_exists "$tmp/handoff/probe/work/step1/precious.txt" \
        "an unrelated directory was removed" || return 1
}

test_parallel_flow_is_rerunnable() {
    # The worktree ownership check must survive symlinked temp paths (macOS
    # reports /tmp as /private/tmp), so the same flow can run twice.
    local tmp; tmp="$(mktempdir)"
    local repo="$tmp/repo"
    mkdir -p "$repo"
    (
        cd "$repo" || exit 1
        git init -q .
        git config user.email "test@example.com"
        git config user.name "sandbox tests"
        : > README.md && git add README.md && git commit -qm init
    ) || { fail "could not prepare git repo"; return 1; }

    local flow="$tmp/flow.json"
    printf '{"flow_id":"rerun","task":"t","agents":[{"id":"step1","runner":"claude"},{"id":"step2","runner":"opencode"}]}\n' > "$flow"

    local run
    for run in 1 2; do
        local rc=0
        ( cd "$repo" && MULTIAGENT_DISPATCH=true "$ORCH" --flow="$flow" \
            --mode=parallel --handoff-root="$tmp/handoff" >/dev/null 2>&1 ) || rc=$?
        assert_eq "0" "$rc" "parallel run $run must succeed" || return 1
    done
    assert_json_eq "$tmp/handoff/rerun/state.json" '.status' "completed" || return 1
}

main() {
    printf '\n=== 03: filesystem persistence ===\n'
    test_case "files written by step N persist for step N+1" \
        test_persistence_files_survive_between_steps
    test_case "parallel steps work in isolated directories" \
        test_parallel_steps_have_isolated_worktrees
    test_case "per-step logs are captured under log/" \
        test_logs_are_captured_per_step
    test_case "a failed step aborts the sequential flow" \
        test_failed_step_aborts_sequential_flow
    test_case "a traversing step id is rejected (exit 10, nothing deleted)" \
        test_step_id_traversal_is_rejected
    test_case "a pre-existing foreign directory is never removed" \
        test_existing_foreign_dir_is_not_deleted
    test_case "a parallel flow can be re-run over its own worktrees" \
        test_parallel_flow_is_rerunnable
    test_case "real wrapper branch gets a git workdir" \
        test_real_wrapper_branch_is_used_when_no_dispatch_override
    test_case "state.json records every parallel step (no lost updates)" \
        test_state_json_records_every_parallel_step
    test_case "state.json is incrementally updated per step" \
        test_state_json_is_incrementally_updated
    test_summary
}
main "$@"
