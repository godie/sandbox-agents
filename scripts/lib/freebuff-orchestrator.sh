#!/usr/bin/env bash
# scripts/lib/freebuff-orchestrator.sh
# Freebuff Orchestrator — decomposes broad tasks into subtasks,
# generates a plan JSON, and dispatches each subtask to the best runner.
set -euo pipefail

readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# ── Helpers ──────────────────────────────────────────────

error() { echo -e "❌ $1" >&2; }
warn()  { echo -e "⚠️  $1" >&2; }
ok()    { echo -e "✅ $1"; }
info()  { echo -e "📌 $1"; }

# ── Plan File ────────────────────────────────────────────

PLAN_FILE="/workspace/.freebuff-plan.json"

# ── Available Runners Detection ──────────────────────────

detect_available_runners() {
    local -a available=()

    # freebuff is always available (curl-based)
    available+=("freebuff")

    # opencode — needs auth.json
    if [[ -f "${HOME}/.local/share/opencode/auth.json" ]] || [[ -n "${OPENAI_API_KEY:-}" ]]; then
        available+=("opencode")
    fi

    # copilot — needs OPENAI_API_KEY
    if [[ -n "${OPENAI_API_KEY:-}" ]]; then
        available+=("copilot")
    fi

    # hermes — needs OPENROUTER_API_KEY
    if [[ -n "${OPENROUTER_API_KEY:-}" ]]; then
        available+=("hermes")
    fi

    # ollama — needs running Ollama
    if curl -s --max-time 2 "${OLLAMA_HOST:-http://host.docker.internal:11434}/api/tags" >/dev/null 2>&1; then
        available+=("ollama")
    fi

    # claude-code — needs ANTHROPIC_API_KEY
    if [[ -n "${ANTHROPIC_API_KEY:-}" ]] && command -v claude >/dev/null 2>&1; then
        available+=("claude-code")
    fi

    # qwen — needs DASHSCOPE_API_KEY
    if [[ -n "${DASHSCOPE_API_KEY:-}" ]] || [[ -n "${BAILIAN_CODING_PLAN_API_KEY:-}" ]]; then
        available+=("qwen")
    fi

    # codex — needs CODEX_API_KEY or OPENAI_API_KEY
    if [[ -n "${CODEX_API_KEY:-}" ]] || [[ -n "${OPENAI_API_KEY:-}" ]]; then
        available+=("codex")
    fi

    # jules — needs GOOGLE_CLOUD_PROJECT
    if [[ -n "${GOOGLE_CLOUD_PROJECT:-}" ]] && command -v jules >/dev/null 2>&1; then
        available+=("jules")
    fi

    # Build JSON array
    local json_arr
    json_arr=$(printf '%s\n' "${available[@]}" | jq -R . | jq -s .)
    echo "$json_arr"
}

# ── Planning Prompt ──────────────────────────────────────

build_planning_prompt() {
    local task="$1"
    local available_runners="$2"
    local remote_url="$3"
    local branch_now="$4"

    cat <<PROMPT_EOF
You are a task orchestrator running in a coding sandbox. Working directory: /workspace.
Git remote origin: ${remote_url}
Current branch: ${branch_now}

## Original Task
${task}

## Available Runners
${available_runners}

## Your Job
Analyze the task above. If it can be done in a single focused step, produce a plan with exactly 1 subtask.
If the task is broad or complex, decompose it into 2-6 specific, actionable subtasks.

For each subtask:
- Write a clear, specific description (what to do, which files, what changes)
- Assign the best runner from the available list based on task type:
  - "freebuff" for simple file edits, boilerplate, refactoring, or when no paid API keys exist
  - "claude-code" or "opencode" for complex logic, architectural changes, multi-file reasoning
  - "copilot" for GitHub-centric tasks (issues, PRs, simple git work)
  - "qwen" for code generation when DASHSCOPE_API_KEY is available
  - "ollama" for local-only tasks when no API keys are available
  - "hermes" for OpenRouter-based tasks
  - "codex" for OpenAI-powered tasks
- Define dependencies (which subtasks must complete before this one can start)

## Output Format
You MUST respond with ONLY a JSON object (no markdown, no explanation). The schema:

{
  "original_task": "<the original task>",
  "needs_orchestration": true,
  "rationale": "<why this needs multiple subtasks or not>",
  "subtasks": [
    {
      "id": "1",
      "description": "Specific description of what to do",
      "runner": "freebuff",
      "dependencies": [],
      "status": "pending"
    },
    {
      "id": "2",
      "description": "Another specific subtask",
      "runner": "claude-code",
      "dependencies": ["1"],
      "status": "pending"
    }
  ]
}

Rules:
- IDs must be sequential strings: "1", "2", "3", ...
- dependencies is an array of subtask IDs that must complete first
- Only use runners from the available list
- Each description must be specific enough for a coding agent to execute autonomously
- Prefer fewer subtasks — only decompose when genuinely needed
- If the task is simple, set needs_orchestration to false and provide exactly 1 subtask
PROMPT_EOF
}

# ── LLM Call for Planning ────────────────────────────────

call_llm_for_plan() {
    local prompt="$1"
    local config_file="${FREEBUFF_CONFIG:-/opt/sandbox/scripts/lib/freebuff-models.json}"
    local order="${FREEBUFF_ORDER:-ollama,openrouter}"
    local selected_backend=""
    local selected_model=""

    # Detect backend (same logic as run_freebuff_curl)
    IFS=',' read -ra backends <<< "$order"
    for backend in "${backends[@]}"; do
        backend="${backend// /}"
        if [[ -n "${FREEBUFF_BACKEND:-}" ]] && [[ "$FREEBUFF_BACKEND" != "$backend" ]]; then
            continue
        fi
        if [[ "$backend" == "ollama" ]]; then
            if curl -s --max-time 2 "${OLLAMA_HOST}/api/tags" >/dev/null 2>&1; then
                selected_backend="ollama"
                selected_model=$(jq -r '.backends.ollama.models[] | select(.default==true) | .id' "$config_file" | head -n1)
                [[ -z "$selected_model" ]] && selected_model=$(jq -r '.backends.ollama.models[0].id' "$config_file")
                break
            fi
        elif [[ "$backend" == "openrouter" ]]; then
            if [[ -n "${OPENROUTER_API_KEY:-}" ]]; then
                selected_backend="openrouter"
                selected_model=$(jq -r '.backends.openrouter.models[] | select(.default==true) | .id' "$config_file" | head -n1)
                [[ -z "$selected_model" ]] && selected_model=$(jq -r '.backends.openrouter.models[0].id' "$config_file")
                break
            fi
        fi
    done

    if [[ -z "$selected_backend" ]]; then
        error "No free AI backend available for planning!"
        return 1
    fi

    info "Planning with: $selected_backend / $selected_model"

    local raw_response
    raw_response="$(mktemp -t freebuff_plan_XXXXXX.json)"

    # Spinner
    local spin='⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏'
    local i=0

    if [[ "$selected_backend" == "ollama" ]]; then
        local payload
        payload=$(jq -n --arg model "$selected_model" --arg content "$prompt" '{
            "model": $model,
            "messages": [{"role": "user", "content": $content}],
            "stream": false,
            "options": {"temperature": 0.3, "num_predict": 4096}
        }')

        curl -s -X POST "${OLLAMA_HOST}/api/chat" \
            -H "Content-Type: application/json" \
            -d "$payload" > "$raw_response" &
        local pid=$!
        while kill -0 "$pid" 2>/dev/null; do
            i=$(( (i+1) % ${#spin} ))
            printf "\r🧠 Orchestrator → %s (%s) — planning... %s" "$selected_backend" "$selected_model" "${spin:$i:1}"
            sleep 0.1
        done
        printf "\r🧠 Orchestrator → %s (%s) — planning... done!  \n" "$selected_backend" "$selected_model"
        wait "$pid" || true

        # Check errors
        local err_msg
        err_msg=$(jq -r '.error // empty' "$raw_response" 2>/dev/null)
        if [[ -n "$err_msg" ]]; then
            error "Ollama error during planning: $err_msg"
            rm -f "$raw_response"
            return 1
        fi

        jq -r '.message.content // empty' "$raw_response" 2>/dev/null
        rm -f "$raw_response"

    elif [[ "$selected_backend" == "openrouter" ]]; then
        local payload
        payload=$(jq -n --arg model "$selected_model" --arg content "$prompt" '{
            "model": $model,
            "messages": [
                {"role": "system", "content": "You are a task orchestrator. Output ONLY valid JSON, no markdown."},
                {"role": "user", "content": $content}
            ],
            "temperature": 0.3,
            "max_tokens": 4096
        }')

        local response
        response=$(curl -s -X POST "https://openrouter.ai/api/v1/chat/completions" \
            -H "Authorization: Bearer $OPENROUTER_API_KEY" \
            -H "Content-Type: application/json" \
            -H "HTTP-Referer: https://github.com/sandbox-agents" \
            -H "X-Title: Freebuff Orchestrator" \
            -d "$payload")

        local err_msg
        err_msg=$(echo "$response" | jq -r '.error.message // empty')
        if [[ -n "$err_msg" ]]; then
            error "OpenRouter error during planning: $err_msg"
            return 1
        fi

        echo "$response" | jq -r '.choices[0].message.content // empty'
    fi
}

# ── Plan Parsing ─────────────────────────────────────────

parse_plan() {
    local raw_json="$1"

    # Strategy 1: Try parsing the entire output as JSON directly
    local clean_json
    clean_json=$(echo "$raw_json" | jq . 2>/dev/null) && {
        echo "$clean_json"
        return 0
    }

    # Strategy 2: Strip markdown code fences (```json ... ```)
    local stripped
    stripped=$(echo "$raw_json" | sed -n '/^```json/,/^```/p; /^```/,/^```/p' | sed '1d;$d')
    clean_json=$(echo "$stripped" | jq . 2>/dev/null) && {
        echo "$clean_json"
        return 0
    }

    # Strategy 3: Find first { and extract from there to the end
    # (jq will ignore trailing non-JSON text)
    local from_brace
    from_brace=$(echo "$raw_json" | sed -n '/{/,$p' | jq . 2>/dev/null) && {
        echo "$from_brace"
        return 0
    }

    # All strategies failed
    error "LLM did not return valid JSON for the plan."
    error "Raw output (first 30 lines):"
    echo "$raw_json" | head -30 >&2
    return 1
}

# ── Plan Display ─────────────────────────────────────────

display_plan() {
    local plan_file="$1"

    echo ""
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo "  🧠 Freebuff Orchestrator — Task Plan"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo ""

    local original_task
    original_task=$(jq -r '.original_task' "$plan_file")
    echo "📋 Original task: $original_task"
    echo ""

    local needs_orch
    needs_orch=$(jq -r '.needs_orchestration' "$plan_file")
    if [[ "$needs_orch" == "true" ]]; then
        local rationale
        rationale=$(jq -r '.rationale' "$plan_file")
        echo "💡 Rationale: $rationale"
        echo ""
    fi

    echo "📝 Subtasks:"
    local n_subtasks
    n_subtasks=$(jq '.subtasks | length' "$plan_file")

    for ((i=0; i<n_subtasks; i++)); do
        local sid desc runner deps
        sid=$(jq -r ".subtasks[$i].id" "$plan_file")
        desc=$(jq -r ".subtasks[$i].description" "$plan_file")
        runner=$(jq -r ".subtasks[$i].runner" "$plan_file")
        deps=$(jq -r ".subtasks[$i].dependencies | join(\", \")" "$plan_file")

        if [[ -n "$deps" ]]; then
            echo "  [$sid] 🏃 $runner — $desc"
            echo "       ⤷ depends on: $deps"
        else
            echo "  [$sid] 🏃 $runner — $desc"
        fi
    done
    echo ""
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
}

# ── User Approval ────────────────────────────────────────

approve_plan() {
    local plan_file="$1"
    local auto="${FREEBUFF_AUTO:-0}"

    if [[ "$auto" == "1" ]]; then
        ok "FREEBUFF_AUTO=1 — auto-approving plan"
        return 0
    fi

    # Non-interactive safety: require FREEBUFF_AUTO=1 if there's no real human
    # to approve the plan. Since docker run -it always provides a TTY,
    # we also check for CI/automation signals (no terminal at all).
    if [[ "${FREEBUFF_AUTO:-0}" != "1" ]] && [[ ! -t 0 ]]; then
        error "Task requires orchestration but no TTY detected for approval."
        error "Set FREEBUFF_AUTO=1 to approve plans automatically."
        return 1
    fi

    echo ""
    read -r -p "Plan options: [A]ccept, [E]dit, [R]eject (A): " choice
    choice="${choice:-A}"

    case "$choice" in
        A | a | "")
            ok "Plan accepted"
            return 0
            ;;
        E | e)
            # Open editor on the plan file
            local editor="${EDITOR:-vi}"
            info "Opening plan in $editor..."
            "$editor" "$plan_file"
            # Re-validate after edit
            if ! jq . "$plan_file" >/dev/null 2>&1; then
                error "Invalid JSON after edit. Fix and try again."
                return 1
            fi
            ok "Plan updated"
            return 0
            ;;
        R | r)
            warn "Plan rejected by user"
            return 1
            ;;
        *)
            warn "Invalid option. Rejecting plan."
            return 1
            ;;
    esac
}

# ── Branch Strategy ──────────────────────────────────────

setup_branch() {
    local skip_branch="${SANDBOX_SKIP_BRANCH:-0}"

    if [[ "$skip_branch" != "1" ]]; then
        local default_branch
        default_branch=$(git remote show origin 2>/dev/null | grep 'HEAD branch' | awk '{print $NF}')
        default_branch="${default_branch:-main}"

        git fetch origin >/dev/null 2>&1 || true
        local branch_name="agent/freebuff-$(date +%Y%m%d-%H%M%S)"
        git checkout -b "$branch_name" "origin/$default_branch" 2>/dev/null || \
            git checkout -b "$branch_name" >/dev/null 2>&1 || true
        ok "Created branch: $branch_name"
    fi
}

# ── Subtask Execution ────────────────────────────────────

execute_subtasks() {
    local plan_file="$1"
    local script_dir="$2"
    local n_subtasks
    n_subtasks=$(jq '.subtasks | length' "$plan_file")

    echo ""
    echo "🚀 Executing $n_subtasks subtask(s)..."
    echo ""

    local completed_ids=""

    # Simple dependency resolution: iterate until all are done or stuck
    local remaining=$n_subtasks
    local max_rounds=$((n_subtasks + 1))
    local round=0

    while [[ "$remaining" -gt 0 && "$round" -lt "$max_rounds" ]]; do
        ((round++)) || true
        local progress_this_round=0

        for ((i=0; i<n_subtasks; i++)); do
            local sid status runner desc deps
            sid=$(jq -r ".subtasks[$i].id" "$plan_file")
            status=$(jq -r ".subtasks[$i].status" "$plan_file")

            # Skip already completed or failed
            [[ "$status" == "completed" || "$status" == "failed" || "$status" == "in-progress" ]] && continue

            # Check dependencies
            deps=$(jq -r ".subtasks[$i].dependencies[]" "$plan_file" 2>/dev/null || true)
            local deps_met=1
            for dep in $deps; do
                if ! echo "$completed_ids" | grep -qw "$dep"; then
                    deps_met=0
                    break
                fi
            done

            if [[ "$deps_met" -eq 0 ]]; then
                continue  # Skip, dependencies not yet met
            fi

            # Execute this subtask
            desc=$(jq -r ".subtasks[$i].description" "$plan_file")
            runner=$(jq -r ".subtasks[$i].runner" "$plan_file")

            # Update status to in-progress
            jq --arg sid "$sid" '(.subtasks[] | select(.id == $sid)).status = "in-progress"' "$plan_file" > "${plan_file}.tmp" && mv "${plan_file}.tmp" "$plan_file"

            echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
            echo "  ▶ Subtask [$sid] — $runner"
            echo "    $desc"
            echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
            echo ""

            # Execute via run-task.sh with the subtask description as TASK
            # Force SKIP_BRANCH and SKIP_PR so subtasks don't branch/PR individually
            local exit_code=0
            env RUNNER="$runner" \
                TASK="$desc" \
                CONTEXT="" \
                SANDBOX_SKIP_BRANCH=1 \
                SANDBOX_SKIP_PR=1 \
                FREEBUFF_ORCHESTRATE=0 \
                bash "$script_dir/run-task.sh" || exit_code=$?

            if [[ "$exit_code" -eq 0 ]]; then
                # Update status to completed
                jq --arg sid "$sid" '(.subtasks[] | select(.id == $sid)).status = "completed"' "$plan_file" > "${plan_file}.tmp" && mv "${plan_file}.tmp" "$plan_file"
                ok "Subtask [$sid] completed"
                completed_ids="$completed_ids $sid"
                ((progress_this_round++)) || true
            else
                # Update status to failed
                jq --arg sid "$sid" '(.subtasks[] | select(.id == $sid)).status = "failed"' "$plan_file" > "${plan_file}.tmp" && mv "${plan_file}.tmp" "$plan_file"
                error "Subtask [$sid] failed (exit code: $exit_code)"
                warn "Continuing with remaining subtasks..."
            fi

            echo ""
        done

        # Update remaining count
        remaining=$(jq '[.subtasks[] | select(.status == "pending")] | length' "$plan_file")

        if [[ "$progress_this_round" -eq 0 && "$remaining" -gt 0 ]]; then
            error "Cannot resolve dependencies for remaining $remaining subtask(s). Circular dependency?"
            break
        fi
    done

    # Summary
    local completed failed
    completed=$(jq '[.subtasks[] | select(.status == "completed")] | length' "$plan_file")
    failed=$(jq '[.subtasks[] | select(.status == "failed")] | length' "$plan_file")

    echo ""
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo "  🧠 Orchestration Complete"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo "  ✅ Completed: $completed"
    echo "  ❌ Failed:    $failed"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
}

# ── Final PR ─────────────────────────────────────────────

create_final_pr() {
    local summary_json="$1"
    local skip_pr="${SANDBOX_SKIP_PR:-0}"
    if [[ "$skip_pr" == "1" ]]; then
        return 0
    fi

    # Only create PR if we made changes
    if git diff --staged --quiet 2>/dev/null && git diff --quiet 2>/dev/null; then
        info "No uncommitted changes — skipping PR"
        return 0
    fi

    # Stage any remaining changes (plan file already cleaned up)
    git add -A 2>/dev/null || true

    # Check if there's anything to commit
    if git diff --staged --quiet 2>/dev/null; then
        return 0
    fi

    # Commit with orchestration summary
    local original_task n_completed
    original_task=$(echo "$summary_json" | jq -r '.original_task')
    n_completed=$(echo "$summary_json" | jq '[.subtasks[] | select(.status == "completed")] | length')

    git commit -m "feat: $original_task (orchestrated: $n_completed subtasks)" 2>/dev/null || true

    local branch
    branch=$(git branch --show-current 2>/dev/null || echo "")

    if [[ -n "$branch" ]]; then
        git push -u origin "$branch" 2>/dev/null || true

        # Create PR with subtask summary
        local pr_body
        pr_body=$(echo "$summary_json" | jq -r '
            "## Orchestrated by Freebuff\n\n**Original task:** \(.original_task)\n\n### Subtasks\n" +
            (.subtasks | map(" - [\(.status)] \(.runner): \(.description)") | join("\n"))
        ' 2>/dev/null || echo "Orchestrated task")

        gh pr create \
            --title "feat: $original_task" \
            --body "$pr_body" 2>/dev/null && ok "PR created" || \
            warn "PR creation failed. Create manually with: gh pr create"
    fi
}

# ── Main Orchestrator Entry Point ────────────────────────

# Heuristic: quickly assess if a task looks simple enough to skip planning.
# Returns 0 (simple, skip planning) or 1 (complex, need planning).
is_task_simple() {
    local task="$1"
    local word_count
    word_count=$(echo "$task" | wc -w | tr -d ' ')

    # Very short tasks (≤12 words) with no multi-step indicators → likely simple
    if [[ "$word_count" -le 12 ]]; then
        # Check for indicators of complexity even in short tasks
        # Note: use [[:space:]] instead of \b (not portable on BSD grep/macOS)
        if echo "$task" | grep -qiE '(and |, |; |then |also |refactor[[:space:]]|migrate[[:space:]]|test[[:space:]]|tests[[:space:]]|testing[[:space:]]|y |también|luego|después|pruebas|prob[[:space:]])'; then
            return 1  # Complex indicator found
        fi
        return 0  # Short + no complexity indicators → simple
    fi

    # Medium tasks (13-25 words) — check for multi-step indicators
    if [[ "$word_count" -le 25 ]]; then
        # English + Spanish multi-step indicators
        # (avoid \b — not supported by BSD grep on macOS)
        if echo "$task" | grep -qiE '(and[[:space:]]+.*and[[:space:]]|; |then |also |first.*then|multiple|several|each|steps|y[[:space:]]+.*y[[:space:]]|luego|primero.*después|varios|varias|cada)'; then
            return 1  # Multi-step indicators
        fi
        # Single clear action in medium task → probably simple
        return 0
    fi

    # Long tasks (>25 words) — assume complex
    return 1
}

run_orchestrator() {
    local task="$1"
    local orch_mode="${FREEBUFF_ORCHESTRATE:-auto}"

    echo ""
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo "  🧠 Freebuff Orchestrator — Decomposing task"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo ""

    cd /workspace

    # 0. In auto mode: quick heuristic check — skip planning for obviously simple tasks
    if [[ "$orch_mode" == "auto" ]] && is_task_simple "$task"; then
        info "Task looks simple (heuristic) — skipping planning, using single-shot mode"
        echo ""
        # run_freebuff_curl is defined in run-task.sh (which sources this file)
        if declare -f run_freebuff_curl >/dev/null 2>&1; then
            run_freebuff_curl
            return $?
        else
            error "run_freebuff_curl not available — cannot use single-shot fallback"
            return 1
        fi
    fi

    # 1. Detect available runners
    local available_runners
    available_runners=$(detect_available_runners)
    info "Available runners: $(echo "$available_runners" | jq -r 'join(", ")')"

    # 2. Get repo info for prompt context
    local remote_url branch_now
    remote_url=$(git remote get-url origin 2>/dev/null || echo "unknown")
    branch_now=$(git branch --show-current 2>/dev/null || echo "(detached)")

    # 3. Build planning prompt
    local planning_prompt
    planning_prompt=$(build_planning_prompt "$task" "$available_runners" "$remote_url" "$branch_now")

    # 4. Call LLM for plan
    local raw_plan
    raw_plan=$(call_llm_for_plan "$planning_prompt") || {
        error "Planning failed. Falling back to single-shot mode."
        return 1
    }

    if [[ -z "$raw_plan" ]]; then
        error "Empty plan response from LLM. Falling back to single-shot mode."
        return 1
    fi

    # 5. Parse plan JSON
    local clean_plan
    clean_plan=$(parse_plan "$raw_plan") || {
        error "Failed to parse plan. Falling back to single-shot mode."
        return 1
    }

    # Save plan to file
    echo "$clean_plan" > "$PLAN_FILE"

    # 6. Check if orchestration is needed
    local needs_orch
    needs_orch=$(jq -r '.needs_orchestration' "$PLAN_FILE")
    local n_subtasks
    n_subtasks=$(jq '.subtasks | length' "$PLAN_FILE")

    if [[ "$needs_orch" == "false" || "$n_subtasks" -le 1 ]]; then
        info "Task is simple enough for single-shot execution (1 subtask)"
        display_plan "$PLAN_FILE"

        # Auto-approve single subtask plans
        local single_desc single_runner
        single_desc=$(jq -r '.subtasks[0].description' "$PLAN_FILE")
        single_runner=$(jq -r '.subtasks[0].runner' "$PLAN_FILE")

        ok "Executing as single task with runner: $single_runner"

        # Route to the suggested runner (not orchestrator, to avoid infinite loop)
        env RUNNER="$single_runner" \
            TASK="$single_desc" \
            CONTEXT="" \
            FREEBUFF_ORCHESTRATE=0 \
            bash "$SCRIPT_DIR/../run-task.sh"
        return $?
    fi

    # 7. Multi-subtask orchestration
    display_plan "$PLAN_FILE"

    # 8. Get user approval (or auto-approve)
    approve_plan "$PLAN_FILE" || {
        warn "Plan not approved. Exiting."
        return 1
    }

    # 9. Setup branch (once for all subtasks)
    setup_branch

    # 10. Execute subtasks
    execute_subtasks "$PLAN_FILE" "$SCRIPT_DIR/.."

    # 11. Save summary data before cleanup (needed for PR body)
    local summary_json
    summary_json=$(cat "$PLAN_FILE")

    # 12. Check for failures — keep plan file on failure for resumption
    local n_failed
    n_failed=$(jq '[.subtasks[] | select(.status == "failed")] | length' "$PLAN_FILE")
    if [[ "$n_failed" -gt 0 ]]; then
        warn "Some subtasks failed. Plan file kept for resumption: $PLAN_FILE"
    else
        # Cleanup plan file BEFORE creating PR (so it's never accidentally committed)
        git reset HEAD "$PLAN_FILE" 2>/dev/null || true
        rm -f "$PLAN_FILE"
    fi

    # 13. Create final PR with summary
    create_final_pr "$summary_json"

    echo ""
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo "  🆓 Done — zero cost incurred"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
}


