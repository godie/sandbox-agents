# Manual Testing Plan — sandbox-agents

## Overview

**Purpose**: Create a technical testing document with test scenarios and expected results for manual testing of the sandbox-agents project.

**Scope**: Test the complete flow (task → code → git → PR) for configured executors using simple task scenarios.

**Audience**: Technical developers familiar with CLI tools, git, and Docker.

---

## Context

### Environment
- **Host OS**: macOS (Darwin)
- **Container Runtime**: Docker Desktop
- **Test Repository**: `sandbox-agents` (the project itself)
- **Project Path**: `/Users/diegomendozasalas/repos/sandbox-agents`

### Configured Executors
> **Nota**: este plan se escribió con los 3 ejecutores originales. El roster
> actual es de 12 (ver README §Available Executors); los tests de fase 1-2
> aplican igual a cualquier runner no interactivo cambiando `RUNNER`.

The following executors are available and configured:
1. **OpenCode** — Uses `OPENCODE_KEY` (own API key)
2. **OpenRouter** — Uses `OPENROUTER_API_KEY` (free tier models)
3. **Ollama** — Local models (e.g., `qwen3:latest`)

### Available Commands

| Command | Path | Purpose |
|---------|------|---------|
| `sandbox-opencode` | `bin/sandbox-opencode` | OpenCode AI CLI |
| `sandbox-copilot` | `bin/sandbox-copilot` | GitHub Copilot CLI |
| `sandbox-claude` | `bin/sandbox-claude` | Claude Code (Anthropic) |
| `sandbox-qwen` | `bin/sandbox-qwen` | Qwen Code |
| `sandbox-codex` | `bin/sandbox-codex` | Codex (OpenAI) |
| `sandbox-vibe` | `bin/sandbox-vibe` | Mistral Vibe |
| `sandbox-devin` | `bin/sandbox-devin` | Devin CLI |
| `sandbox-openhands` | `bin/sandbox-openhands` | OpenHands |
| `sandbox-agy` | `bin/sandbox-agy` | Antigravity CLI (Google) |
| `sandbox-hermes` | `bin/sandbox-hermes` | Hermes via OpenRouter (HTTP, sin edición) |
| `sandbox-ollama` | `bin/sandbox-ollama` | Ollama local (HTTP, sin edición) |
| `sandbox-freebuff` | `bin/sandbox-freebuff` | Freebuff TUI — interactive only, no task mode |
| `sandbox-freepi` | `bin/sandbox-freepi` | Freepi TUI — interactive only, no task mode |
| `sandbox-multiagent` | `bin/sandbox-multiagent` | Orquestador multi-agente |

---

## Special Test Flags

Some tests require special setup or multi-terminal execution:

| Test | Flag | Requirement |
|------|------|-------------|
| Test 6 | ⚠️ MANUAL | Requires stopping/starting Ollama process |
| Test 12 | ⚠️ MULTI-TERMINAL | Requires 2-3 terminal windows |
| Test 5 | ⚠️ DISRUPTIVE | Temporarily unsets API key |

---

## Pre-Test Verification Commands

Run these BEFORE starting any tests to verify your environment:

```bash
# 1. Verify Docker is running
docker info | head -5
# Expected: Shows Docker version and configuration

# 2. Verify executors are on PATH (or use absolute paths)
which sandbox-opencode sandbox-freebuff sandbox-ollama sandbox-hermes
# Expected: Shows paths to each binary

# 3. Verify API keys are set (don't echo the actual values!)
[ -n "$OPENCODE_KEY" ] && echo "OpenCode: ✓" || echo "OpenCode: ✗"
[ -n "$OPENROUTER_API_KEY" ] && echo "OpenRouter: ✓" || echo "OpenRouter: ✗"
# Expected: Each configured key shows ✓

# 4. Verify Ollama is running (if using local models)
curl -s --max-time 2 http://host.docker.internal:11434/api/tags | jq -r '.[0].name' 2>/dev/null || echo "Ollama not responding"
# Expected: Shows model name or "ollama" if running

# 5. Verify repository is clean
cd /Users/diegomendozasalas/repos/sandbox-agents
git status --short
# Expected: No output (clean) or only untracked files
```

---

## Test Scenarios

### Phase 1: Happy Flows (Everything Works)

---

#### Test 1: OpenCode — Simple Bug Fix

| Field | Value |
|-------|-------|
| **Executor** | OpenCode |
| **Task** | Add a TODO comment to `bin/sandbox-opencode` explaining its purpose |
| **Expected Outcome** | Branch created, file modified with TODO comment, commit created, pushed |
| **Pass Criteria** | `git log` shows new commit, `git branch` shows new branch |

**Setup Commands** (run in host terminal BEFORE test):
```bash
cd /Users/diegomendozasalas/repos/sandbox-agents

# Verify we're on main and it's clean
git checkout main 2>/dev/null || git checkout master 2>/dev/null
git status --short
# Expected: empty or only untracked files
```

**Execution Command**:
```bash
cd /Users/diegomendozasalas/repos/sandbox-agents

sandbox-opencode -w . "Add a TODO comment to bin/sandbox-opencode explaining its purpose"
```

**Verification Commands** (run AFTER test completes):
```bash
# Check branch was created
git branch | grep agent/task-opencode
# Expected: Shows the new branch

# Check commit was made
git log --oneline -3
# Expected: New commit at top

# Check file was modified
git diff main -- bin/sandbox-opencode | head -20
# Expected: Shows the TODO comment addition

# Verify push succeeded
git log origin/main --oneline -3
# Expected: If SANDBOX_SKIP_PR=1, commit NOT in origin/main
# Expected: If SANDBOX_SKIP_PR=0, commit IS in origin/main
```

**Cleanup Commands** (run AFTER verification):
```bash
cd /Users/diegomendozasalas/repos/sandbox-agents

# Delete test branch
git checkout main
git branch -D $(git branch | grep 'agent/task-opencode' | head -1)

# Reset any modified files
git checkout -- bin/sandbox-opencode

# Verify clean state
git status --short
```

---

#### Test 2: OpenRouter (Hermes) — Small Feature

| Field | Value |
|-------|-------|
| **Executor** | OpenRouter via `sandbox-hermes` |
| **Task** | Add error handling to `scripts/lib/workflow-instructions.sh` if workspace dir missing |
| **Expected Outcome** | Appropriate error message, script exits non-zero, no partial state |
| **Pass Criteria** | Graceful error message, exit code != 0, no corrupted state |

**Setup Commands**:
```bash
cd /Users/diegomendozasalas/repos/sandbox-agents

git checkout main
git status --short
```

**Execution Command**:
```bash
cd /Users/diegomendozasalas/repos/sandbox-agents

# Using sandbox-hermes (OpenRouter)
sandbox-hermes -w . "Add error handling to scripts/lib/workflow-instructions.sh to check if /workspace directory exists and exit gracefully with a clear message if it doesn't"
```

**Verification Commands**:
```bash
# Check the file was modified
git diff main -- scripts/lib/workflow-instructions.sh | grep -A5 'workspace'
# Expected: Shows new error handling code

# Check commit
git log --oneline -2
# Expected: New commit

# Verify branch
git branch | grep 'agent/task-'
# Expected: Shows the branch created
```

**Cleanup Commands**:
```bash
cd /Users/diegomendozasalas/repos/sandbox-agents

git checkout main
git branch -D $(git branch | grep 'agent/task-' | grep -v main | head -1)
git checkout -- scripts/lib/workflow-instructions.sh
git status --short
```

---

#### Test 3: Ollama — Documentation Task

| Field | Value |
|-------|-------|
| **Executor** | Ollama (local model) |
| **Task** | Add usage examples to README.md for sandbox-qwen |
| **Expected Outcome** | New section added to README, examples valid, committed and pushed |
| **Pass Criteria** | README contains new section, no formatting broken, push succeeded |

**Setup Commands**:
```bash
cd /Users/diegomendozasalas/repos/sandbox-agents

git checkout main
git status --short

# Verify Ollama is running
curl -s --max-time 2 http://host.docker.internal:11434/api/tags | jq -r '.[0].name' 2>/dev/null && echo "Ollama: running" || echo "Ollama: not running"
```

**Execution Command**:
```bash
cd /Users/diegomendozasalas/repos/sandbox-agents

sandbox-ollama -w . "Add a '## Usage Examples' section to README.md with 3 examples showing how to use sandbox-qwen with different flags like -w for workspace and custom model selection"
```

**Verification Commands**:
```bash
# Check README was modified
git diff main -- README.md | grep -A10 '## Usage Examples'
# Expected: Shows new section

# Verify markdown is valid
cat README.md | grep -A5 '## Usage Examples'
# Expected: Properly formatted markdown

# Check git state
git log --oneline -2
git branch | grep 'agent/task-'
```

**Cleanup Commands**:
```bash
cd /Users/diegomendozasalas/repos/sandbox-agents

git checkout main
git branch -D $(git branch | grep 'agent/task-' | grep -v main | head -1)
git checkout -- README.md
git status --short
```

---

#### Test 4: OpenCode — Multi-File Change

| Field | Value |
|-------|-------|
| **Executor** | OpenCode |
| **Task** | Add `--help` flag handling to sandbox-opencode and sandbox-anthropic wrappers |
| **Expected Outcome** | Both wrapper scripts handle -h/--help and display usage |
| **Pass Criteria** | Both --help work and exit cleanly |

**Setup Commands**:
```bash
cd /Users/diegomendozasalas/repos/sandbox-agents

git checkout main
git status --short
```

**Execution Command**:
```bash
cd /Users/diegomendozasalas/repos/sandbox-agents

sandbox-opencode -w . "Add --help and -h flag handling to both bin/sandbox-codex and bin/sandbox-opencode. When either flag is passed, display a usage message explaining the available flags (-w for workspace, -m for model, etc.) and exit cleanly with code 0"
```

**Verification Commands**:
```bash
# Check both files were modified
git diff main -- bin/sandbox-codex bin/sandbox-opencode
# Expected: Shows case statement additions for -h/--help

# Test help output on host (before container runs)
# Note: This tests the wrapper script, not the container execution
bash bin/sandbox-codex --help 2>&1 | head -5
bash bin/sandbox-opencode --help 2>&1 | head -5
# Expected: Usage message or error (depends on implementation)

# Check git state
git log --oneline -2
```

**Cleanup Commands**:
```bash
cd /Users/diegomendozasalas/repos/sandbox-agents

git checkout main
git branch -D $(git branch | grep 'agent/task-' | grep -v main | head -1)
git checkout -- bin/sandbox-codex bin/sandbox-opencode
git status --short
```

---

### Phase 2: Error Cases (Graceful Failures)

---

#### Test 5: Missing API Key

⚠️ **DISRUPTIVE TEST** — Temporarily unsets API key

| Field | Value |
|-------|-------|
| **Scenario** | Run sandbox with unset `OPENCODE_KEY` for OpenCode |
| **Expected Outcome** | Clear error message indicating which env var is missing |
| **Pass Criteria** | Error mentions OPENCODE_KEY, exit code != 0, no Docker container left |

**Setup Commands**:
```bash
cd /Users/diegomendozasalas/repos/sandbox-agents

# Save current API key
OLD_OPENCODE_KEY="$OPENCODE_KEY"

# Unset the API key
unset OPENCODE_KEY

# Verify it's unset
echo "OPENCODE_KEY is now: ${OPENCODE_KEY:-<unset>}"
```

**Execution Command**:
```bash
cd /Users/diegomendozasalas/repos/sandbox-agents

# Run without API key - should fail gracefully
sandbox-opencode -w . "Add a comment to README.md" 2>&1
EXIT_CODE=$?
echo "Exit code: $EXIT_CODE"
```

**Verification Commands**:
```bash
# Check error message mentions OPENCODE_KEY (check output above)
echo "Looking for OPENCODE_KEY mention in error output..."

# Check no container was left behind
docker ps -a | grep sandbox-opencode
# Expected: empty (no container)

# Check exit code
echo "Exit code was non-zero: $EXIT_CODE"
# Expected: non-zero
```

**Cleanup Commands**:
```bash
# Restore API key only if it was originally set
if [[ -n "${OLD_OPENCODE_KEY:-}" ]]; then
    export OPENCODE_KEY="$OLD_OPENCODE_KEY"
    echo "OPENCODE_KEY restored: ✓"
else
    unset OPENCODE_KEY
    echo "OPENCODE_KEY cleared (was empty)"
fi

# Clean up any containers that might have been created
docker rm -f $(docker ps -a --filter name=sandbox-opencode --format '{{.Names}}') 2>/dev/null || true

# Verify restore
echo "OPENCODE_KEY now: ${OPENCODE_KEY:+set} / ${OPENCODE_KEY:-unset}"
```

---

#### Test 6: Ollama Not Running

⚠️ **MANUAL TEST** — Requires external Ollama process management

| Field | Value |
|-------|-------|
| **Scenario** | Run `sandbox-ollama` while `ollama serve` is not running |
| **Expected Outcome** | Clear error naming `OLLAMA_HOST` and how to start Ollama |
| **Pass Criteria** | Non-zero exit and an actionable message pointing at `ollama serve` / `OLLAMA_HOST` |

**Setup Commands** (manual):
```bash
# 1. Stop Ollama (depends on how it was installed):
# Option A: Homebrew
#   launchctl unload ~/Library/LaunchAgents/homebrew.mxcl.ollama.plist

# Option B: Direct process
#   pkill -f ollama

# 2. Verify Ollama is stopped
curl -s --max-time 2 http://host.docker.internal:11434/api/tags
# Expected: Connection refused or timeout
```

**Execution Command**:
```bash
cd /Users/diegomendozasalas/repos/sandbox-agents
git checkout main

# Should fail with a clear error (no fallback runner involved)
sandbox-ollama -w . "Add a line to README.md" 2>&1
```

**Verification Commands**:
```bash
# Check output for a clear error message
# Expected: an error naming OLLAMA_HOST (e.g. http://host.docker.internal:11434)
#           and hinting at 'ollama serve' on the host
```

**Cleanup Commands** (manual):
```bash
# Restart Ollama:
# Option A: Homebrew
#   launchctl load ~/Library/LaunchAgents/homebrew.mxcl.ollama.plist

# Option B: Direct start
#   ollama serve &

# Verify Ollama is back
sleep 3
curl -s --max-time 3 http://host.docker.internal:11434/api/tags | jq -r '.[0].name'
```

---

#### Test 7: Invalid Workspace Path

| Field | Value |
|-------|-------|
| **Scenario** | Run with `-w /nonexistent/path` |
| **Expected Outcome** | Error message before container starts |
| **Pass Criteria** | Error displayed on host, no Docker pull/run attempted, exit code != 0 |

**Setup Commands**:
```bash
cd /Users/diegomendozasalas/repos/sandbox-agents

# Create a path that definitely doesn't exist
INVALID_PATH="/tmp/sandbox-test-nonexistent-$(date +%s)"
echo "Testing with invalid path: $INVALID_PATH"
[ ! -d "$INVALID_PATH" ] && echo "Path verified: does not exist"
```

**Execution Command**:
```bash
cd /Users/diegomendozasalas/repos/sandbox-agents

# Run with invalid workspace - should fail fast
sandbox-opencode -w "$INVALID_PATH" "Add a comment to README.md" 2>&1
EXIT_CODE=$?
echo "Exit code: $EXIT_CODE"
```

**Verification Commands**:
```bash
# Check no Docker image was pulled
docker images | grep sandbox
# Expected: empty or only base images

# Check no container was created
docker ps -a | grep sandbox-opencode
# Expected: empty

# Check error message is helpful
echo "Error message should explain the path issue"
```

**Cleanup Commands**:
```bash
# Nothing to cleanup - the path doesn't exist
# But verify state
docker ps -a | grep sandbox
git status --short
```

---

#### Test 8: Git Not Initialized

| Field | Value |
|-------|-------|
| **Scenario** | Run in a directory without `.git` |
| **Expected Outcome** | Branch creation skipped or errored gracefully, clear message |
| **Pass Criteria** | Error message explains issue, no corrupted git state |

**Setup Commands**:
```bash
# Create a temporary non-git directory
TEST_DIR="/tmp/sandbox-no-git-$(date +%s)"
mkdir -p "$TEST_DIR"
echo "test file" > "$TEST_DIR/test.txt"
cd "$TEST_DIR"

# Verify there's no .git
git status 2>&1 | head -1
# Expected: "fatal: not a git repository"
```

**Execution Command**:
```bash
cd "$TEST_DIR"

# Run in non-git directory - should handle gracefully
sandbox-opencode -w . "Add a line to test.txt" 2>&1
EXIT_CODE=$?
echo "Exit code: $EXIT_CODE"
```

**Verification Commands**:
```bash
# Check error message is clear
# Look for: "not a git repository" or "git init" or similar guidance

# Check no .git was accidentally created
[ -d ".git" ] && echo "ERROR: .git was created" || echo "OK: no .git created"
```

**Cleanup Commands**:
```bash
# Remove test directory
rm -rf "$TEST_DIR"

# Return to project directory
cd /Users/diegomendozasalas/repos/sandbox-agents
git status --short
```

---

#### Test 9: Network Error (Push Fails)

| Field | Value |
|-------|-------|
| **Scenario** | Network disconnected after commit but before push |
| **Expected Outcome** | Clear error message, commit remains locally, no orphaned container |
| **Pass Criteria** | Error mentions push/network, git status shows uncommitted changes, container cleaned |

**Setup Commands**:
```bash
cd /Users/diegomendozasalas/repos/sandbox-agents

git checkout main
git status --short

# Simulate network issue by using a fake remote
FAKE_ORIGIN="/tmp/fake-origin-$(date +%s)"
mkdir -p "$FAKE_ORIGIN"
cd "$FAKE_ORIGIN"
git init --bare
cd /Users/diegomendozasalas/repos/sandbox-agents
```

**Execution Command**:
```bash
cd /Users/diegomendozasalas/repos/sandbox-agents

# Run a sandbox task first (to ensure there's something to push)
sandbox-opencode -w . "Add 'network-test' to README.md" 2>&1 &
AGENT_PID=$!
echo "Started agent PID: $AGENT_PID"

# Wait for commit to be made (poll for up to 120 seconds)
echo "Waiting for agent to make a commit..."
TIMEOUT=120
INTERVAL=10
ELAPSED=0
while [[ $ELAPSED -lt $TIMEOUT ]]; do
    if git log --oneline -1 2>/dev/null | grep -qi "network-test\|test"; then
        echo "Commit detected after ${ELAPSED}s"
        break
    fi
    echo "  Still waiting... ($ELAPSED/${TIMEOUT}s)"
    sleep $INTERVAL
    ELAPSED=$((ELAPSED + INTERVAL))
done

if [[ $ELAPSED -ge $TIMEOUT ]]; then
    echo "WARNING: No commit detected. Proceeding anyway..."
fi

# Now simulate network failure by using a fake remote
# (The agent already committed, now we test if push fails gracefully)

# Create fake remote
FAKE_DIR="/tmp/fake-origin-$(date +%s)"
mkdir -p "$FAKE_DIR"
git init --bare "$FAKE_DIR"

# Add fake remote
git remote add test-fail "$FAKE_DIR"

# Try to push - should fail with network/path error
git push test-fail main 2>&1
PUSH_EXIT=$?
echo "Push exit code: $PUSH_EXIT"

# Clean up
git remote remove test-fail
rm -rf "$FAKE_DIR"

# Wait for agent to complete
wait $AGENT_PID 2>/dev/null || true
```

**Verification Commands**:
```bash
# Check commit is still there locally
git log --oneline -2
# Expected: commit exists

# Check git state is consistent
git status
# Expected: clean or with untracked files only
```

**Cleanup Commands**:
```bash
cd /Users/diegomendozasalas/repos/sandbox-agents

git checkout main
git branch -D $(git branch | grep 'agent/task-' | grep -v main | tr -d ' ') 2>/dev/null
git status --short
```

---

### Phase 3: Edge Cases

---

#### Test 10: Empty Task Description

| Field | Value |
|-------|-------|
| **Scenario** | Run with empty or whitespace-only task |
| **Expected Outcome** | Validation error before calling LLM, usage/help displayed |
| **Pass Criteria** | No API call made, error message shown, exit code != 0 |

**Setup Commands**:
```bash
cd /Users/diegomendozasalas/repos/sandbox-agents

git checkout main
```

**Execution Commands** (run each one):
```bash
cd /Users/diegomendozasalas/repos/sandbox-agents

# Test 10a: Empty string
sandbox-opencode -w . "" 2>&1

# Test 10b: Whitespace only
sandbox-opencode -w . "   " 2>&1

# Test 10c: Newline only
sandbox-opencode -w . $'\n\n' 2>&1
```

**Verification Commands**:
```bash
# Check no API call was made (no network activity logged)
# Check error message mentions validation
# Check exit code is non-zero
```

**Cleanup Commands**:
```bash
cd /Users/diegomendozasalas/repos/sandbox-agents
docker rm -f $(docker ps -a --filter name=sandbox-opencode --format '{{.Names}}') 2>/dev/null || true
git status --short
```

---

#### Test 11: Very Long Task Description

| Field | Value |
|-------|-------|
| **Scenario** | Task with 5000+ characters |
| **Expected Outcome** | Task truncated or handled gracefully, no crash/hang |
| **Pass Criteria** | Doesn't crash, either truncates or shows limit message |

**Setup Commands**:
```bash
cd /Users/diegomendozasalas/repos/sandbox-agents

git checkout main

# Create a very long task string (5000+ chars)
LONG_TASK=$(printf 'x%.0s' {1..5500})
LONG_TASK="Add the following text to README: $LONG_TASK"
echo "Task length: ${#LONG_TASK} characters"
```

**Execution Command**:
```bash
cd /Users/diegomendozasalas/repos/sandbox-agents

# Run with very long task - should handle gracefully
sandbox-opencode -w . "$LONG_TASK" 2>&1 | head -50
EXIT_CODE=$?
echo "Exit code: $EXIT_CODE"
```

**Verification Commands**:
```bash
# Check it didn't hang
# Check for truncation message or limit message
# Check exit code
echo "Script completed: $EXIT_CODE"
```

**Cleanup Commands**:
```bash
cd /Users/diegomendozasalas/repos/sandbox-agents
docker rm -f $(docker ps -a --filter name=sandbox-opencode --format '{{.Names}}') 2>/dev/null || true
git status --short
```

---

#### Test 12: Concurrent Execution (Parallel Runs)

⚠️ **MULTI-TERMINAL TEST** — Requires 2-3 terminal windows

| Field | Value |
|-------|-------|
| **Scenario** | Run two sandbox commands simultaneously in different terminals |
| **Expected Outcome** | Both run without conflict, different container names, no corruption |
| **Pass Criteria** | Both complete successfully, no race conditions |

**Setup Commands** (Terminal A — execution):
```bash
cd /Users/diegomendozasalas/repos/sandbox-agents

git checkout main
git status --short
```

**Setup Commands** (Terminal B — execution):
```bash
cd /Users/diegomendozasalas/repos/sandbox-agents

git checkout main
git status --short
```

**Execution Command** (Terminal A):
```bash
cd /Users/diegomendozasalas/repos/sandbox-agents

# Run first task
sandbox-opencode -w . "Add 'CONCURRENT-TEST-1' as a new line at the end of README.md" 2>&1 &
PID1=$!
echo "[Terminal A] Started sandbox-opencode PID: $PID1"
```

**Execution Command** (Terminal B — start immediately after A):
```bash
cd /Users/diegomendozasalas/repos/sandbox-agents

# Run second task immediately (within 5 seconds of A)
sandbox-ollama -w . "Add 'CONCURRENT-TEST-2' as a new line at the end of README.md" 2>&1 &
PID2=$!
echo "[Terminal B] Started sandbox-ollama PID: $PID2"
```

**Verification Commands** (Terminal C — monitoring, or after both finish):
```bash
# Check both containers were created with different names
docker ps --format 'table {{.Names}}\t{{.Status}}' | grep sandbox
# Expected: Two different container names, both "Up"

# Check container names are unique
echo "Container names:"
docker ps --format '{{.Names}}' | grep sandbox | sort

# Wait for both to complete
wait $PID1 2>/dev/null; echo "[PID1] Exit code: $?"
wait $PID2 2>/dev/null; echo "[PID2] Exit code: $?"

# Check git state after both complete
git status --short
git log --oneline -5
```

**Cleanup Commands** (run in any terminal):
```bash
cd /Users/diegomendozasalas/repos/sandbox-agents

# Remove all test containers
docker rm -f $(docker ps -a --filter name=sandbox --format '{{.Names}}') 2>/dev/null || true
echo "Containers cleaned"

# Reset to clean state
git checkout main
for branch in $(git branch | grep 'agent/task-' | grep -v 'main\|master'); do
    git branch -D "$branch" 2>/dev/null && echo "Deleted: $branch" || true
done
git checkout -- README.md
git status --short
```

---

## Master Cleanup Script

Run this between ALL tests to ensure clean state:

```bash
#!/usr/bin/env bash
# reset-test-state.sh - Reset to clean state between tests

cd /Users/diegomendozasalas/repos/sandbox-agents

# 1. Switch to main branch
echo "→ Checking out main branch..."
git checkout main 2>/dev/null || git checkout master 2>/dev/null || echo "Warning: could not switch to main"

# 2. Delete all test branches
echo "→ Cleaning up test branches..."
for branch in $(git branch | grep 'agent/task-' | grep -v 'main\|master'); do
    git branch -D "$branch" 2>/dev/null && echo "  Deleted: $branch" || true
done

# 3. Reset all modified files
echo "→ Resetting modified files..."
git checkout -- . 2>/dev/null && echo "  All files reset" || true

# 4. Clean untracked files (except .env, .DS_Store, etc.)
echo "→ Cleaning untracked files..."
git clean -fd -e .env -e '.env*' -e '.DS_Store' 2>/dev/null && echo "  Untracked files cleaned" || true

# 5. Remove orphaned Docker containers
echo "→ Cleaning Docker containers..."
ORPHANS=$(docker ps -a --filter name=sandbox --format '{{.Names}}')
if [ -n "$ORPHANS" ]; then
    echo "  Found: $ORPHANS"
    docker rm -f $ORPHANS 2>/dev/null && echo "  Containers removed" || true
else
    echo "  No orphaned containers"
fi

# 6. Final status check
echo ""
echo "═══════════════════════════════════════════"
echo "Final State:"
echo "═══════════════════════════════════════════"
git status --short
echo ""
echo "Docker containers:"
docker ps -a --filter name=sandbox --format '{{.Names}}' 2>/dev/null || echo "  (none)"
echo "═══════════════════════════════════════════"
```

---

## Documentation Output Format

For each test, document in a separate file (e.g., `test-results/test-01.md`):

```markdown
# Test 01: OpenCode — Simple Bug Fix

**Date**: YYYY-MM-DD HH:MM  
**Executor**: opencode  
**Duration**: ~X minutes

## Command Executed

```bash
sandbox-opencode -w . "Add a TODO comment to bin/sandbox-opencode explaining its purpose"
```

## Setup State

```bash
$ git status --short
(empty - clean)

$ git branch
* main
```

## Output

```
[... full output of the command ...]
```

## Pass Criteria Verification

| Criterion | Result | Evidence |
|-----------|--------|----------|
| Branch created: `agent/task-opencode-*` | ✅ PASS | `git branch` shows `agent/task-opencode-20241115-123456` |
| File modified with TODO comment | ✅ PASS | `git diff main -- bin/sandbox-opencode` shows new comment |
| Commit created | ✅ PASS | `git log --oneline -1` shows commit |
| Pushed to origin | ⚠️ SKIPPED | SANDBOX_SKIP_PR=1 set |

## Cleanup Verification

```bash
$ git status --short
(empty - clean)

$ docker ps -a --filter name=sandbox
(empty)
```

## Notes

[Any observations, unexpected behaviors, or improvement ideas]

---

## Result: ✅ PASS
```

---

## Expected Results Summary

| Test # | Executor | Scenario | Expected Result | Priority | Key Required |
|--------|----------|----------|-----------------|----------|--------------|
| 1 | OpenCode | Simple TODO | Branch + commit + push | HIGH | `OPENCODE_KEY` |
| 2 | OpenRouter | Error handling | Graceful error message | HIGH | `OPENROUTER_API_KEY` |
| 3 | Ollama | Documentation | New README section | MEDIUM | (local) |
| 4 | OpenCode | Multi-file | Both files modified | HIGH | `OPENCODE_KEY` |
| 5 | OpenCode | Missing API key | Clear error | HIGH | `OPENCODE_KEY` |
| 6 | Freebuff | Ollama down | Fallback or instructions | MEDIUM | `OPENROUTER_API_KEY` |
| 7 | Any | Invalid path | Pre-flight error | HIGH | - |
| 8 | Any | No git repo | Clear error | HIGH | - |
| 9 | OpenCode | Network error | Push error message | MEDIUM | `OPENCODE_KEY` |
| 10 | Any | Empty task | Validation error | MEDIUM | - |
| 11 | OpenCode | Long task | Truncated or limit | LOW | `OPENCODE_KEY` |
| 12 | OpenCode+Ollama | Parallel runs | No conflicts | LOW | mixed |

---

## Success Criteria

- All HIGH priority tests: **PASS** (required)
- All MEDIUM priority tests: **PASS** (required)
- All LOW priority tests: **PASS** or **ACCEPTABLE** (document if minor issues)

---

## Post-Testing Actions

1. Run master cleanup script
2. Document any failures or unexpected behaviors
3. Create issues for any bugs found
4. Update this plan if edge cases reveal new scenarios to test
5. Archive test results in `test-results/` directory