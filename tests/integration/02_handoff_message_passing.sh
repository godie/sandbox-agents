#!/usr/bin/env bash
# tests/integration/02_handoff_message_passing.sh
#
# Validates the handoff library + orchestrator's inter-agent messaging
# behaviour without invoking Docker. Uses --dry-run so that each "agent
# step" emits a stub outbox; we then assert the on-disk artifacts.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/test-helpers.sh
source "$SCRIPT_DIR/../lib/test-helpers.sh"

ORCH="$REPO_ROOT/scripts/multiagent-orchestrator.sh"
# shellcheck source=../../scripts/lib/handoff.sh
source "$REPO_ROOT/scripts/lib/handoff.sh"

test_handoff_init_creates_layout() {
    local tmp; tmp="$(mktempdir)"
    local root
    root="$(handoff_init "demo-flow" "$tmp")"
    assert_dir_exists  "$root/inbox"      || return 1
    assert_dir_exists  "$root/outbox"     || return 1
    assert_dir_exists  "$root/log"        || return 1
    assert_file_exists "$root/state.json" || return 1
    assert_json_eq "$root/state.json" '.flow_id' "demo-flow" || return 1
    assert_json_eq "$root/state.json" '.status'  "initialized" || return 1
}

test_handoff_send_and_receive_roundtrip() {
    local tmp; tmp="$(mktempdir)"
    local root
    root="$(handoff_init "rt" "$tmp")"
    handoff_send "$root" "step1" '{"prompt":"hello","runner":"opencode"}'
    local back
    back="$(handoff_receive "$root" "step1")"
    assert_contains "$back" '"prompt"'  || return 1
    assert_contains "$back" 'hello'     || return 1
    assert_contains "$back" 'opencode'  || return 1
}

test_handoff_emit_writes_outbox() {
    local tmp; tmp="$(mktempdir)"
    local root
    root="$(handoff_init "emit" "$tmp")"
    handoff_emit "$root" "stepA" "ok" "did the thing" '{"runner":"claude"}'
    assert_file_exists "$root/outbox/stepA.json"          || return 1
    assert_json_eq "$root/outbox/stepA.json" '.step'   "stepA" || return 1
    assert_json_eq "$root/outbox/stepA.json" '.status' "ok"    || return 1
    assert_json_eq "$root/outbox/stepA.json" '.summary' "did the thing" || return 1
    assert_json_eq "$root/outbox/stepA.json" '.extra.runner' "claude"   || return 1
}

test_malformed_message_does_not_corrupt_bus() {
    local tmp; tmp="$(mktempdir)"
    local root
    root="$(handoff_init "atomic" "$tmp")"
    handoff_emit "$root" "stepA" "ok" "first" '{"n":1}' || return 1
    local before
    before="$(cat "$root/outbox/stepA.json")"

    # A malformed payload must be rejected and leave the previous file intact.
    if handoff_emit "$root" "stepA" "ok" "overwrite" "not-json" 2>/dev/null; then
        fail "handoff_emit accepted malformed extra JSON"
        return 1
    fi
    assert_eq "$before" "$(cat "$root/outbox/stepA.json")" "outbox was rewritten" || return 1

    # No temp files may be left behind next to the message.
    local leftovers
    leftovers="$(find "$root/inbox" "$root/outbox" -name '*.json.*' | wc -l | tr -d ' ')"
    assert_eq "0" "$leftovers" "temp files left in the bus" || return 1
}

test_handoff_lock_is_exclusive() {
    local tmp; tmp="$(mktempdir)"
    local root; root="$(handoff_init "locked" "$tmp")"
    handoff_lock "$root" 5 || return 1
    # Second lock attempt with short timeout must fail.
    if handoff_lock "$root" 2 2>/dev/null; then
        fail "second handoff_lock should have timed out"
        return 1
    fi
    handoff_unlock "$root"
    # Now it should succeed.
    handoff_lock "$root" 5 || return 1
    handoff_unlock "$root"
}

test_orchestrator_dryrun_sequential_pipeline() {
    local tmp; tmp="$(mktempdir)"
    local root
    root="$(
        cd "$tmp" && \
        DRY_RUN=1 "$ORCH" \
            --task='Pipeline test' \
            --agents=claude,opencode,qwen \
            --mode=sequential \
            --flow-id=seq-pipeline \
            --handoff-root="$tmp/handoff" \
            --context='shared' \
            2>/dev/null | tail -1
    )"
    [[ -n "$root" ]] || { fail "orchestrator did not print root"; return 1; }
    assert_dir_exists  "$root"                       || return 1
    assert_file_exists "$root/flow.json"             || return 1
    assert_json_eq "$root/flow.json" '.agents | length' "3" || return 1
    assert_file_exists "$root/inbox/step1.json"      || return 1
    assert_file_exists "$root/inbox/step2.json"      || return 1
    assert_file_exists "$root/inbox/step3.json"      || return 1
    assert_file_exists "$root/outbox/step1.json"     || return 1
    assert_file_exists "$root/outbox/step2.json"     || return 1
    assert_file_exists "$root/outbox/step3.json"     || return 1
    # Each step's status must be ok in dry-run mode
    assert_json_eq "$root/outbox/step1.json" '.status' "ok" || return 1
    assert_json_eq "$root/outbox/step2.json" '.status' "ok" || return 1
    assert_json_eq "$root/outbox/step3.json" '.status' "ok" || return 1
    assert_json_eq "$root/state.json" '.status' "completed" || return 1

    # Step 2's inbox prompt must reference upstream output from step1.
    local prompt2
    prompt2="$(jq -r '.prompt' "$root/inbox/step2.json")"
    assert_contains "$prompt2" "Upstream agent outputs" || return 1
    assert_contains "$prompt2" "step1"                  || return 1
}

test_orchestrator_dryrun_parallel_fanout() {
    local tmp; tmp="$(mktempdir)"
    local root
    root="$(
        cd "$tmp" && \
        DRY_RUN=1 "$ORCH" \
            --task='Parallel test' \
            --agents=claude,opencode \
            --mode=parallel \
            --flow-id=par-pipeline \
            --handoff-root="$tmp/handoff" \
            2>/dev/null | tail -1
    )"
    assert_file_exists "$root/outbox/step1.json" || return 1
    assert_file_exists "$root/outbox/step2.json" || return 1
    assert_dir_exists  "$root/work/step1"        || return 1
    assert_dir_exists  "$root/work/step2"        || return 1
    assert_json_eq "$root/state.json" '.status' "completed" || return 1
}

test_handoff_rejects_path_traversal_flow_id() {
    local tmp; tmp="$(mktempdir)"
    local outside="$tmp/../escaped-$$"
    rm -rf "$outside"
    if handoff_init "../../escaped-$$" "$tmp/base" 2>/dev/null; then
        fail "handoff_init accepted a traversal flow_id"
        return 1
    fi
    [[ ! -d "$outside" ]] || { fail "traversal flow_id created $outside"; rm -rf "$outside"; return 1; }
    # A slug that is already strange-but-legal must still work.
    local root
    root="$(handoff_init "ok.flow_1-2" "$tmp/base")" || return 1
    assert_eq "ok.flow_1-2" "$(jq -r '.flow_id' "$root/state.json")" "flow_id roundtrip" || return 1
}

test_orchestrator_rejects_bad_flow_id() {
    local tmp; tmp="$(mktempdir)"
    local flow="$tmp/flow.json"
    printf '{"flow_id":"../pwn","task":"t","agents":[{"id":"s1","runner":"claude"}]}\n' > "$flow"
    local rc=0
    ( cd "$tmp" && "$ORCH" --flow="$flow" --handoff-root="$tmp/h" >/dev/null 2>&1 ) || rc=$?
    assert_eq "10" "$rc" "orchestrator must exit 10 on a malformed flow id" || return 1
    [[ ! -d "$tmp/pwn" ]] || { fail "orchestrator wrote outside the handoff root"; return 1; }
}

test_inbox_mirrors_dispatched_prompt() {
    # Contract: the prompt an agent receives is exactly what the orchestrator
    # recorded in inbox/<step>.json, and it carries the upstream summary
    # (the handoff root itself is not mounted into the container).
    local tmp; tmp="$(mktempdir)"
    local root
    root="$(
        cd "$tmp" && \
        DRY_RUN=1 "$ORCH" \
            --task='mirror test' \
            --agents=claude,opencode \
            --mode=sequential \
            --flow-id=mirror \
            --handoff-root="$tmp/handoff" \
            2>/dev/null | tail -1
    )"
    local recorded
    recorded="$(jq -r '.prompt' "$root/inbox/step2.json")"
    assert_contains "$recorded" "Step: step2"   || return 1
    assert_contains "$recorded" "mirror test"   || return 1
    assert_contains "$recorded" "step1" "upstream summary missing from prompt" || return 1
}

test_orchestrator_rejects_unknown_runner() {
    local tmp; tmp="$(mktempdir)"
    if (
        cd "$tmp" && \
        DRY_RUN=1 "$ORCH" \
            --task='bad' \
            --agents=does-not-exist \
            --flow-id=bad-flow \
            --handoff-root="$tmp/handoff" \
            >/dev/null 2>&1
    ); then
        fail "orchestrator accepted unknown runner"
        return 1
    fi
}

test_orchestrator_rejects_invalid_mode() {
    local tmp; tmp="$(mktempdir)"
    if (
        cd "$tmp" && \
        "$ORCH" \
            --task='bad' \
            --agents=claude \
            --mode=upside-down \
            --handoff-root="$tmp/handoff" \
            >/dev/null 2>&1
    ); then
        fail "orchestrator accepted invalid --mode"
        return 1
    fi
}

main() {
    printf '\n=== 02: handoff & message-passing ===\n'
    test_case "handoff_init creates inbox/outbox/log + state.json" \
        test_handoff_init_creates_layout
    test_case "send → receive roundtrip preserves payload" \
        test_handoff_send_and_receive_roundtrip
    test_case "emit writes a well-formed outbox JSON" \
        test_handoff_emit_writes_outbox
    test_case "a malformed message cannot corrupt the bus" \
        test_malformed_message_does_not_corrupt_bus
    test_case "handoff_lock prevents concurrent lock acquisition" \
        test_handoff_lock_is_exclusive
    test_case "sequential dry-run pipeline produces inboxes & outboxes" \
        test_orchestrator_dryrun_sequential_pipeline
    test_case "parallel dry-run fan-out produces per-step worktrees" \
        test_orchestrator_dryrun_parallel_fanout
    test_case "handoff_init rejects path-traversal flow ids" \
        test_handoff_rejects_path_traversal_flow_id
    test_case "orchestrator rejects a flow file with a bad flow_id" \
        test_orchestrator_rejects_bad_flow_id
    test_case "inbox mirrors the dispatched prompt (prompt is the channel)" \
        test_inbox_mirrors_dispatched_prompt
    test_case "orchestrator rejects unknown runner" \
        test_orchestrator_rejects_unknown_runner
    test_case "orchestrator rejects invalid --mode" \
        test_orchestrator_rejects_invalid_mode
    test_summary
}
main "$@"
