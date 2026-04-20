# Freebuff Runner — Specification

## Overview

**Freebuff** is a new executor/runner for sandbox-agents that uses **only free (zero-cost) AI services** to perform coding tasks. It joins the existing roster of runners (opencode, copilot, hermes, ollama, claude, jules, qwen, codex) as `RUNNER=freebuff`.

The goal is to provide a fully-functional coding agent experience at zero cost, leveraging local models via Ollama and free-tier cloud models via OpenRouter's `:free` tagged models.

---

## Architecture

### Two-Phase Design

Freebuff operates in two distinct phases:

1. **Generation Phase** — Calls a free LLM API (Ollama or OpenRouter `:free`) with a structured prompt. The LLM returns code changes in a parseable format. This phase is **read-only** — no commands are executed, no files are modified.

2. **Post-Processing Phase** — A bash script parses the LLM's structured output, extracts file edits, applies them to the workspace, and executes the full git workflow (branch, commit, push, PR) using the existing `workflow-instructions.sh` patterns.

### Service Orchestration

Freebuff supports two backends, selected by configurable priority:

| Backend | Type | API Key Required | Default Models |
|---------|------|-------------------|----------------|
| **Ollama** | Local | No | `qwen3:latest`, `codellama:7b`, `llama3.2:3b` |
| **OpenRouter :free** | Cloud | Yes (`OPENROUTER_API_KEY`, free signup) | Models tagged `:free` (e.g. `deepseek/deepseek-chat-v3-0324:free`) |

**Selection logic:**

1. Read priority order from `FREEBUFF_ORDER` env var (default: `ollama,openrouter`)
2. For each backend in priority order:
   - Check availability (Ollama: ping health endpoint; OpenRouter: check `OPENROUTER_API_KEY` is set)
   - If available, use it; if not, try next
3. If no backend is available → **error with clear instructions** on how to start Ollama or get an OpenRouter API key

**Fallback chain example:**
```
FREEBUFF_ORDER=ollama,openrouter
→ Try Ollama first
  → If Ollama not running, try to auto-start (ollama serve)
  → If still unavailable, try OpenRouter
    → If no OPENROUTER_API_KEY, show error + instructions
```

---

## Configuration

### Config File: `scripts/lib/freebuff-models.json`

A JSON file listing available free models per backend. Users can edit this file to add/remove models without touching code.

```json
{
  "backends": {
    "ollama": {
      "host": "http://host.docker.internal:11434",
      "models": [
        {
          "id": "qwen3:latest",
          "description": "Qwen3 — general coding, good balance",
          "default": true
        },
        {
          "id": "codellama:7b",
          "description": "CodeLlama 7B — code-focused, lightweight"
        },
        {
          "id": "llama3.2:3b",
          "description": "Llama 3.2 3B — fast, small footprint"
        },
        {
          "id": "phi4:latest",
          "description": "Phi-4 — compact, efficient"
        }
      ]
    },
    "openrouter": {
      "models": [
        {
          "id": "deepseek/deepseek-chat-v3-0324:free",
          "description": "DeepSeek Chat V3 — strong coding, free tier",
          "default": true
        },
        {
          "id": "google/gemma-3-27b-it:free",
          "description": "Gemma 3 27B — Google open model, free tier"
        },
        {
          "id": "meta-llama/llama-4-maverick:free",
          "description": "Llama 4 Maverick — Meta open model, free tier"
        }
      ]
    }
  },
  "priority": ["ollama", "openrouter"]
}
```

### Environment Variables

| Variable | Default | Description |
|----------|---------|-------------|
| `FREEBUFF_ORDER` | `ollama,openrouter` | Comma-separated backend priority order |
| `FREEBUFF_MODEL` | (from config default) | Override model selection |
| `FREEBUFF_BACKEND` | (auto-detected) | Force a specific backend: `ollama` or `openrouter` |
| `FREEBUFF_CONFIG` | `/opt/sandbox/scripts/lib/freebuff-models.json` | Path to config file |
| `OPENROUTER_API_KEY` | — | Required for OpenRouter backend (free signup at openrouter.ai) |
| `OLLAMA_HOST` | `http://host.docker.internal:11434` | Ollama server URL |

### Model Selection Logic

1. If `FREEBUFF_MODEL` is set → validate it exists in config as a free model → use it
2. If `FREEBUFF_BACKEND` is set → use the default model for that backend
3. Otherwise → iterate backends by priority, use the first available's default model
4. If `MODEL` env var is also set → validate and use (consistent with other runners)

**Validation rule**: If a user specifies a model, it must appear in `freebuff-models.json`. If not, reject with error listing available free models. This prevents accidental paid usage.

---

## Generation Phase (LLM Call)

### Structured Prompt

The prompt sent to the LLM instructs it to return code changes in a structured, parseable format:

```
You are a coding assistant running in a sandbox. Working directory: /workspace.
Git remote origin: <REMOTE_URL>
Current branch: <BRANCH>

## Task
<TASK>

## Extra context
<CONTEXT>

## Output Format

You MUST respond using the following structured format. Each file change must be enclosed in a tagged code block:

<<<FILE:path/to/file.py>>>
<complete new content of the file>
<<<ENDFILE>>>

<<<PATCH:path/to/file.py>>>
--- original
+++ modified
@@ ... @@
 context line
-removed line
+added line
<<<ENDPATCH>>>

<<<COMMAND>>>
git add -A && git commit -m "feat: description"
<<<ENDCOMMAND>>>

Rules:
- Use <<<FILE:path>>> for new files or complete file rewrites
- Use <<<PATCH:path>>> for targeted edits (unified diff format)
- Use <<<COMMAND>>> for shell commands to execute (git, tests, etc.)
- Always include the git workflow commands (add, commit, push)
- Be precise with file paths relative to /workspace

## Git / GitHub workflow (sandbox)
<workflow_instructions output>
```

### API Calls

#### Ollama (local)

```bash
curl -s -X POST "$OLLAMA_HOST/api/chat" \
  -H "Content-Type: application/json" \
  -d '{
    "model": "<MODEL>",
    "messages": [{"role": "user", "content": "<PROMPT>"}],
    "stream": false,
    "options": {"temperature": 0.3, "num_predict": 16384}
  }'
```

#### OpenRouter (cloud, free models)

```bash
curl -s -X POST "https://openrouter.ai/api/v1/chat/completions" \
  -H "Authorization: Bearer $OPENROUTER_API_KEY" \
  -H "Content-Type: application/json" \
  -H "HTTP-Referer: https://github.com/sandbox-agents" \
  -H "X-Title: Freebuff Sandbox Agent" \
  -d '{
    "model": "<MODEL>",
    "messages": [
      {"role": "system", "content": "You are a coding assistant..."},
      {"role": "user", "content": "<PROMPT>"}
    ],
    "temperature": 0.3,
    "max_tokens": 16384
  }'
```

### Progress Indicator

While waiting for the LLM response, show a progress indicator:

```
🆓 Freebuff → Ollama (qwen3:latest) — generating...
```

Or for OpenRouter:

```
🆓 Freebuff → OpenRouter (deepseek/deepseek-chat-v3-0324:free) — generating...
```

Use a simple spinner or dots animation while waiting (e.g., `⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏`).

### Output Display

Once the response arrives, display:
1. The full LLM text output (for user review)
2. A summary of detected file changes and commands

```
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
📄 Detected changes:
  - EDIT: src/auth.py (patch, 12 lines changed)
  - NEW:  tests/test_auth.py (45 lines)
  - CMD:  git add -A && git commit -m "feat: add auth validation"
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
```

### Rate Limit Handling

When a rate limit is hit (HTTP 429 or OpenRouter error):
- Display a clear, informative error message
- Include: which service, what limit was hit, suggested wait time
- Do NOT retry automatically (user chose "informative error")
- Example: `⏳ Rate limit reached on OpenRouter. Free tier allows X requests/minute. Wait ~60s and retry.`

---

## Post-Processing Phase

### Parser Script: `scripts/lib/freebuff-apply.sh`

A new script that:

1. Takes the LLM response text as input (via stdin or file)
2. Parses `<<<FILE:path>>>...<<<ENDFILE>>>` blocks → writes complete files
3. Parses `<<<PATCH:path>>>...<<<ENDPATCH>>>` blocks → applies unified diffs via `patch` command
4. Parses `<<<COMMAND>>>...<<<ENDCOMMAND>>>` blocks → queues shell commands
5. Applies all file changes first
6. Then executes queued commands in order (git add, commit, push, PR creation)
7. Reports success/failure at each step

### Post-Processing Flow

```
LLM Response
  ↓
freebuff-apply.sh parses structured output
  ↓
Apply FILE blocks (create/overwrite files)
  ↓
Apply PATCH blocks (targeted edits via patch)
  ↓
Verify changes compile/lint (optional, if configured)
  ↓
Execute COMMAND blocks:
  1. git add -A
  2. git commit -m "..."
  3. git push -u origin <branch>
  4. gh pr create ... (if SANDBOX_SKIP_PR != 1)
  ↓
Report results
```

### Error Handling in Post-Processing

- If a `patch` fails → show the failed hunk, ask user to review
- If a file path is outside `/workspace` → reject with error (security)
- If `git push` fails → show error, don't continue to PR
- If `gh pr create` fails → show error, suggest manual PR creation

---

## Ollama Auto-Start

When Ollama is selected but not responding:

1. Check if `ollama` binary exists in the container (it won't — Ollama runs on host)
2. Ping `$OLLAMA_HOST/api/tags` with 2s timeout
3. If no response, print:
   ```
   ⚠️  Ollama not responding at $OLLAMA_HOST
   Attempting to start Ollama on the host...
   ```
4. Try: `curl -s --max-time 5 http://host.docker.internal:11434/api/tags`
5. If host Ollama is accessible after a brief wait → proceed
6. If still unavailable → fall through to next backend in priority

**Note**: Since the container cannot start Ollama on the host directly, the "auto-start" is limited to:
- Detecting the issue
- Waiting a few seconds in case it's starting up
- Providing exact commands the user should run on the host: `ollama serve &` or `ollama pull qwen3`

---

## Integration Points

### 1. New Runner Function in `scripts/run-task.sh`

```bash
run_freebuff() {
    # Source config and helper functions
    # Detect available backends
    # Select backend and model
    # Build structured prompt
    # Call LLM API
    # Parse response
    # Apply changes via freebuff-apply.sh
}
```

### 2. Case Statement Addition in `scripts/run-task.sh`

```bash
freebuff | free)
    run_freebuff
    ;;
```

### 3. Interactive Menu Update in `scripts/agent-interactive.sh`

```
  9) freebuff  — Free AI (Ollama + OpenRouter free models, zero cost)
```

### 4. Docker Environment Variables in `scripts/sandbox-docker.sh`

Add to both `run_agent_task` and `run_agent_ui`:
```bash
-e FREEBUFF_ORDER="${FREEBUFF_ORDER:-ollama,openrouter}" \
-e FREEBUFF_MODEL="${FREEBUFF_MODEL:-}" \
-e FREEBUFF_BACKEND="${FREEBUFF_BACKEND:-}" \
-e FREEBUFF_CONFIG="${FREEBUFF_CONFIG:-}" \
```

### 5. New Wrapper: `bin/sandbox-freebuff`

Following the exact same pattern as `bin/sandbox-claude`:
```bash
#!/usr/bin/env bash
# Sandbox agent wrapper for Freebuff (free AI runner)
set -e

SOURCE="${BASH_SOURCE[0]}"
while [[ -L "$SOURCE" ]]; do
    SOURCE="$(readlink "$SOURCE")"
    [[ $SOURCE != /* ]] && SOURCE="$(dirname "$SOURCE")/$SOURCE"
done
SANDBOX_DIR="${SANDBOX_DIR:-$(cd "$(dirname "$SOURCE")/.." && pwd)}"
WORKSPACE="${1:-$(pwd)}"
TIMESTAMP=$(date +%s)

exec make -f "$SANDBOX_DIR/makefile" \
  WORKSPACE="$WORKSPACE" \
  CONTAINER_NAME="sandbox-freebuff-$TIMESTAMP" \
  RUNNER=freebuff \
  agent-task
```

### 6. Dockerfile Changes

Add Python client libraries for cleaner API integration:
```dockerfile
RUN pip3 install --no-cache-dir --break-system-packages requests || true
```

This is minimal — the core API calls use `curl` + `jq` (already installed). Python `requests` is only a convenience for more complex parsing if needed later.

### 7. New Files

| File | Purpose |
|------|---------|
| `scripts/lib/freebuff-models.json` | Config file listing free models per backend |
| `scripts/lib/freebuff-apply.sh` | Post-processing parser and applier |
| `bin/sandbox-freebuff` | CLI wrapper script |

### 8. Modified Files

| File | Changes |
|------|---------|
| `scripts/run-task.sh` | Add `run_freebuff()` function + case entry |
| `scripts/agent-interactive.sh` | Add option 9 for freebuff |
| `scripts/sandbox-docker.sh` | Add FREEBUFF_* env vars to docker run commands |
| `Dockerfile` | Add `pip3 install requests` (optional) |
| `README.md` | Document freebuff executor |

---

## Git Workflow Integration (Critical)

Freebuff **must** integrate with the existing sandbox git workflow. The integration happens in two places:

1. **Prompt** — The `workflow_instructions()` output from `scripts/lib/workflow-instructions.sh` is included in the structured prompt, so the LLM generates the appropriate git commands (branch, commit, push, PR) as `<<<COMMAND>>>` blocks.

2. **Post-Processing** — The `freebuff-apply.sh` script executes these git commands, respecting `SANDBOX_SKIP_BRANCH` and `SANDBOX_SKIP_PR` flags:
   - If `SANDBOX_SKIP_BRANCH != 1`: Create a branch before applying changes
   - If `SANDBOX_SKIP_PR != 1`: Create a PR after push

The branch naming convention follows the existing pattern: `agent/freebuff-<short-summary>`.

---

## User Experience Flow

### Example: Using freebuff wrapper

```bash
cd ~/my-project
TASK='Add input validation to the login form' sandbox-freebuff
```

### Expected output:

```
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  🆓 Freebuff — Free AI Agent (zero cost)
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

🔍 Detecting available backends...
  ✅ Ollama (qwen3:latest) at http://host.docker.internal:11434
  ✅ OpenRouter (OPENROUTER_API_KEY set)

📡 Using: Ollama / qwen3:latest
🆓 Freebuff → Ollama (qwen3:latest) — generating... ⣾

[LLM response displayed here]

━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
📄 Detected changes:
  - EDIT: src/auth/login.py (patch, 18 lines changed)
  - EDIT: src/auth/validators.py (patch, 5 lines changed)
  - NEW:  tests/test_login_validation.py (67 lines)
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

🔨 Applying changes...
  ✅ Patched: src/auth/login.py
  ✅ Patched: src/auth/validators.py
  ✅ Created: tests/test_login_validation.py

📌 Git workflow:
  ✅ Branch: agent/freebuff-login-validation
  ✅ Committed: "feat: add input validation to login form"
  ✅ Pushed to origin
  ✅ PR #42 created: https://github.com/user/repo/pull/42

━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  🆓 Done — zero cost incurred
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
```

### Example: Using RUNNER=freebuff

```bash
RUNNER=freebuff make -f /path/to/sandbox-agents/makefile agent-task TASK='Fix the warning in X'
```

### Example: With model override

```bash
FREEBUFF_MODEL=codellama:7b sandbox-freebuff
```

### Example: No services available

```
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  🆓 Freebuff — Free AI Agent (zero cost)
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

🔍 Detecting available backends...
  ❌ Ollama not responding at http://host.docker.internal:11434
  ❌ OPENROUTER_API_KEY not set

⚠️  No free AI backend available!

To fix this, do ONE of the following:

1. Start Ollama on the host:
   $ ollama serve &
   $ ollama pull qwen3

2. Get a free OpenRouter API key:
   → Sign up at https://openrouter.ai/keys
   → Export OPENROUTER_API_KEY=sk-or-...

Then try again.
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
```

---

## Single-Shot Interaction Mode

Freebuff operates in **single-shot** mode:

1. One LLM call with the full task prompt
2. LLM generates all changes + git commands in one response
3. Post-processor applies everything
4. Done — no multi-turn conversation

This is simpler than interactive runners but sufficient for most tasks. If the result is unsatisfactory, the user runs freebuff again with a more specific task.

---

## Constraints & Edge Cases

### Security
- File paths in `<<<FILE>>>` and `<<<PATCH>>>` blocks must be within `/workspace` — reject any path starting with `..` or absolute paths outside workspace
- Commands in `<<<COMMAND>>>` blocks are limited to: `git *`, `gh *`, `npm *`, `pip *`, `make *`, `pytest *`, `node *`, `npx *` — reject anything else for safety
- No `rm -rf`, no network commands beyond git/gh

### Model Validation
- When user specifies `FREEBUFF_MODEL`, validate it exists in `freebuff-models.json`
- If model not found, show list of available free models and exit
- This prevents accidental paid model usage on OpenRouter

### Large Outputs
- Set `num_predict` / `max_tokens` to 16384 for sufficient code generation
- If response is truncated (finish_reason != "stop"), warn the user and suggest breaking the task into smaller pieces

### Ollama Model Missing
- If Ollama responds but the requested model isn't pulled, show: `⚠️ Model 'codellama:7b' not found in Ollama. Run: ollama pull codellama:7b`

### Empty LLM Response
- If the LLM returns no structured blocks, show the raw text and warn: `⚠️ No parseable code changes detected. The LLM response may need manual application.`

---

## Testing Strategy

The sandbox-agents project currently has **no test suite**. Freebuff should introduce a testing foundation that future runners can also adopt.

### Testing Framework: [Bats](https://github.com/bats-core/bats-core)

**Bats** (Bash Automated Testing System) is the de-facto standard for testing shell scripts. It integrates naturally with the bash-heavy codebase and requires no compilation or runtime dependencies beyond bash itself.

- **Installation**: Bats is included as a git submodule or downloaded as a single static binary to `tests/bats/bin/bats`
- **Test location**: `tests/` directory at project root
- **Runner**: `make test` target added to the `makefile`
- **CI integration**: Bats outputs TAP format, compatible with most CI systems

### Directory Structure

```
tests/
├── bats/                          # Bats framework (git submodule or vendored)
├── fixtures/                      # Test input files
│   ├── freebuff/
│   │   ├── response-file-blocks.txt      # Sample LLM output with <<<FILE>>> blocks
│   │   ├── response-patch-blocks.txt     # Sample LLM output with <<<PATCH>>> blocks
│   │   ├── response-mixed.txt            # Sample LLM output with all block types
│   │   ├── response-commands-only.txt    # Sample LLM output with <<<COMMAND>>> blocks
│   │   ├── response-empty.txt            # LLM output with no structured blocks
│   │   ├── response-malformed.txt        # Incomplete/garbled structured blocks
│   │   ├── response-path-traversal.txt   # Blocks with paths outside /workspace
│   │   ├── response-dangerous-commands.txt # Blocks with disallowed commands
│   │   └── sample-models.json            # Test config file for model validation
│   └── workspace/                 # Temporary workspace for file-apply tests
│       └── src/
│           └── sample.py          # Pre-existing file for patch tests
├── freebuff-apply.bats            # Tests for freebuff-apply.sh
├── freebuff-model-validation.bats # Tests for model validation logic
├── freebuff-backend-detection.bats # Tests for backend availability checks
└── run.bats                       # Test runner helper
```

### Test Suite 1: `freebuff-apply.sh` Post-Processor

This is the most critical component to test because it modifies files and executes commands.

#### Parsing Tests

| Test Case | Input Fixture | Expected Behavior |
|-----------|--------------|-------------------|
| Parse single `<<<FILE>>>` block | `response-file-blocks.txt` | File created at correct path with exact content |
| Parse multiple `<<<FILE>>>` blocks | `response-file-blocks.txt` | All files created, none overwritten incorrectly |
| Parse `<<<PATCH>>>` block (simple hunk) | `response-patch-blocks.txt` | `patch` applies cleanly, file content matches expected |
| Parse `<<<PATCH>>>` block (multi-hunk) | `response-patch-blocks.txt` | All hunks applied in order |
| Parse `<<<COMMAND>>>` block | `response-commands-only.txt` | Command queued (not executed in parsing phase) |
| Parse mixed output (FILE + PATCH + COMMAND) | `response-mixed.txt` | All block types detected and categorized correctly |
| Parse empty response | `response-empty.txt` | Warning emitted, no files touched, exit code 0 |
| Parse malformed/incomplete blocks | `response-malformed.txt` | Error reported for unclosed blocks, parseable blocks still processed |
| Handle nested code blocks inside FILE | `response-mixed.txt` | Inner code fences don't break parsing |
| Handle special characters in content | Custom fixture | Unicode, spaces, quotes in file content preserved exactly |

#### Security Tests

| Test Case | Input Fixture | Expected Behavior |
|-----------|--------------|-------------------|
| Path traversal (`../../../etc/passwd`) | `response-path-traversal.txt` | Block rejected with error, no file written outside `/workspace` |
| Absolute path outside workspace (`/etc/shadow`) | `response-path-traversal.txt` | Block rejected with error |
| Valid absolute path inside workspace (`/workspace/src/x.py`) | Custom fixture | Block accepted, file written |
| Dangerous command (`rm -rf /`) | `response-dangerous-commands.txt` | Command rejected with error |
| Network command (`curl evil.com`) | `response-dangerous-commands.txt` | Command rejected |
| Allowed command (`git add -A`) | `response-commands-only.txt` | Command accepted and queued |
| Allowed command (`pytest tests/`) | `response-commands-only.txt` | Command accepted and queued |

#### Application Tests (require temp workspace)

| Test Case | Setup | Expected Behavior |
|-----------|-------|-------------------|
| Apply FILE block creates new file | Empty workspace | File exists with correct content and permissions |
| Apply FILE block overwrites existing | Workspace with pre-existing file | File replaced entirely with new content |
| Apply PATCH block modifies existing | Workspace with `src/sample.py` | Only changed lines differ, context lines preserved |
| Apply PATCH on non-existent file | Empty workspace | Error reported, patch skipped, other blocks continue |
| Apply commands after file changes | Files applied first | Commands run after all file changes applied |
| Git workflow commands execute | Applied changes + git repo | Branch created, commit made, push attempted |
| Partial failure recovery | One bad patch among good ones | Good patches applied, bad patch reported, script continues |
| Idempotency — re-run on same output | Already-applied changes | Detects no-op or handles cleanly (doesn't double-commit) |

### Test Suite 2: Model Validation Logic

Tests for the model selection and validation functions that will live in `run_freebuff()` or a shared lib.

#### Validation Against Config

| Test Case | Config | Input Model | Expected Result |
|-----------|--------|-------------|----------------|
| Valid Ollama model in config | `sample-models.json` | `qwen3:latest` | Accepted, backend = ollama |
| Valid OpenRouter model in config | `sample-models.json` | `deepseek/deepseek-chat-v3-0324:free` | Accepted, backend = openrouter |
| Invalid model not in config | `sample-models.json` | `gpt-4` | Rejected with error + list of available models |
| Empty model string | `sample-models.json` | `""` | Falls through to default model selection |
| Model in wrong backend | `sample-models.json` | Ollama model when `FREEBUFF_BACKEND=openrouter` | Rejected (not in that backend's list) |

#### Config File Handling

| Test Case | Config File | Expected Result |
|-----------|------------|----------------|
| Well-formed config | `sample-models.json` | Parsed correctly, all models loaded |
| Missing config file | Non-existent path | Error with message, exit 1 |
| Malformed JSON | Invalid JSON fixture | Error with parse message, exit 1 |
| Config with empty model list | Empty `models: []` | Error: no models configured for backend |
| Config with no default model | Valid JSON but no `"default": true` | First model in list used as fallback default |
| Config with multiple defaults | Two models with `"default": true` | Warning: multiple defaults, first one used |

#### Default Model Selection

| Test Case | Env Vars | Config | Expected Model |
|-----------|----------|--------|---------------|
| No overrides, Ollama available | None | Default config | Ollama default (`qwen3:latest`) |
| `FREEBUFF_BACKEND=openrouter` | Backend forced | Default config | OpenRouter default model |
| `FREEBUFF_MODEL` set and valid | Model override | Default config | Specified model |
| `FREEBUFF_MODEL` set but invalid | Model override | Default config | Error + available models list |
| `MODEL` env var set and valid | `MODEL=qwen3:latest` | Default config | Specified model (consistent with other runners) |
| `MODEL` and `FREEBUFF_MODEL` both set | Both set | Default config | `FREEBUFF_MODEL` takes precedence |

### Test Suite 3: Backend Detection

Tests for the availability check logic (Ollama ping, OpenRouter key check).

| Test Case | Environment | Expected Result |
|-----------|-------------|----------------|
| Ollama responding | `OLLAMA_HOST` points to running mock | Backend available, health check passes |
| Ollama not responding | `OLLAMA_HOST` points to nothing | Backend unavailable, fallthrough to next |
| Ollama responding but model missing | Ollama up, model not pulled | Error with `ollama pull` instruction |
| `OPENROUTER_API_KEY` set | Valid key env var | Backend available |
| `OPENROUTER_API_KEY` empty | Empty string | Backend unavailable |
| `OPENROUTER_API_KEY` unset | Not in env | Backend unavailable |
| All backends unavailable | Neither available | Error with instructions (as per spec) |
| Custom `FREEBUFF_ORDER=openrouter,ollama` | Both available | OpenRouter selected first |
| `FREEBUFF_ORDER` with invalid backend | `FREEBUFF_ORDER=invalid,ollama` | Warning for unknown backend, Ollama used |

### Test Infrastructure Details

#### Mocking Strategy

- **Ollama API**: Mock with a simple HTTP server using `nc` (netcat) or Python's `http.server` that returns canned responses. The test fixture returns a valid Ollama chat completion response.
- **OpenRouter API**: Same approach — mock server on localhost returning canned OpenRouter-format responses, including rate-limit (429) and error (500) scenarios.
- **Git commands**: Use a temporary git repo (`mktemp -d && git init`) as the test workspace. Cleanup after each test.
- **File system**: Each test gets a fresh temp directory via `setup()` and removes it in `teardown()`.

#### Bats Test Template

```bash
#!/usr/bin/env bats
# tests/freebuff-apply.bats

setup() {
    # Create temp workspace
    WORKSPACE="$(mktemp -d)"
    export WORKSPACE
    mkdir -p "$WORKSPACE/src"
    cp tests/fixtures/workspace/src/sample.py "$WORKSPACE/src/"
    cd "$WORKSPACE"
    git init
    git add -A && git commit -m "init"
}

teardown() {
    rm -rf "$WORKSPACE"
}

# --- FILE block parsing ---

@test "parse single FILE block creates file" {
    run bash /opt/sandbox/scripts/lib/freebuff-apply.sh \
        < tests/fixtures/freebuff/response-file-blocks.txt
    [ "$status" -eq 0 ]
    [ -f "$WORKSPACE/src/new_file.py" ]
    grep -q "def hello" "$WORKSPACE/src/new_file.py"
}

@test "reject path traversal in FILE block" {
    run bash /opt/sandbox/scripts/lib/freebuff-apply.sh \
        < tests/fixtures/freebuff/response-path-traversal.txt
    [ "$status" -ne 0 ]
    # Verify no file was created outside workspace
    [ ! -f "/tmp/should_not_exist" ]
}

# --- PATCH block parsing ---

@test "apply PATCH block to existing file" {
    run bash /opt/sandbox/scripts/lib/freebuff-apply.sh \
        < tests/fixtures/freebuff/response-patch-blocks.txt
    [ "$status" -eq 0 ]
    grep -q "new_function" "$WORKSPACE/src/sample.py"
}

# --- Security ---

@test "reject dangerous command block" {
    run bash /opt/sandbox/scripts/lib/freebuff-apply.sh \
        < tests/fixtures/freebuff/response-dangerous-commands.txt
    # Script should report the rejected command
    grep -q "rejected" <<< "$output"
}
```

#### Running Tests

```bash
# Add to makefile:
test: check-docker
	@echo "Running freebuff test suite..."
	tests/bats/bin/bats tests/

# Or inside the Docker container:
docker run --rm sandbox-agents:latest tests/bats/bin/bats /opt/sandbox/tests/
```

#### Test Execution Environments

Tests should be runnable in two contexts:

1. **Host machine** — For pure parsing and validation logic (no API calls, no Docker). Requires `bash` and `jq`.
2. **Docker container** — For integration tests that need the full environment (git repo, file system, mock API servers). Run via `make test` which builds + runs inside the container.

#### Coverage Goals

| Component | Target Coverage | Priority |
|-----------|----------------|----------|
| `freebuff-apply.sh` parsing | 100% of block types | 🔴 Critical |
| `freebuff-apply.sh` security checks | 100% of rejection rules | 🔴 Critical |
| `freebuff-apply.sh` application logic | 80%+ of happy paths | 🟡 High |
| Model validation | 100% of validation paths | 🔴 Critical |
| Backend detection | 80%+ of availability scenarios | 🟡 High |
| Full integration (LLM → apply → git) | Smoke test per backend | 🟢 Medium |

### Integration / Smoke Tests

Beyond unit tests, include **end-to-end smoke tests** that call a real (or mock) LLM and verify the full flow:

```bash
@test "full flow: mock Ollama → apply → git commit" {
    # Start mock Ollama server on random port
    MOCK_PORT="$(python3 tests/helpers/mock-ollama.py &)"
    OLLAMA_HOST="http://127.0.0.1:$MOCK_PORT"

    # Run freebuff with a simple task
    FREEBUFF_ORDER=ollama OLLAMA_HOST="$OLLAMA_HOST" \
        run bash /opt/sandbox/scripts/run-task.sh freebuff "Add hello world"

    [ "$status" -eq 0 ]
    # Verify git commit was made
    git log --oneline -1 | grep -q "hello"
}
```

---

## Implementation Order

1. Create `scripts/lib/freebuff-models.json` (config file)
2. Create `scripts/lib/freebuff-apply.sh` (post-processor)
3. Add `run_freebuff()` function to `scripts/run-task.sh`
4. Update `scripts/agent-interactive.sh` with option 9
5. Update `scripts/sandbox-docker.sh` with FREEBUFF_* env vars
6. Create `bin/sandbox-freebuff` wrapper
7. Update `Dockerfile` (optional: `pip3 install requests`)
8. Update `README.md` with freebuff documentation
9. Test with Ollama local
10. Test with OpenRouter free models

---

## Summary Table

| Aspect | Decision |
|--------|----------|
| **Name** | `freebuff` (definitive) |
| **Type** | New runner/executor |
| **Backends** | Ollama (local) + OpenRouter `:free` models |
| **API Keys** | Best with `OPENROUTER_API_KEY` (free), works without (Ollama only) |
| **Orchestration** | Configurable priority via `FREEBUFF_ORDER` |
| **Execution** | Text generation only — post-processor applies changes |
| **Git Workflow** | Critical — full integration via structured prompt + post-processor |
| **Interaction** | Single-shot (one LLM call per task) |
| **Config** | JSON file at `scripts/lib/freebuff-models.json` |
| **Model Selection** | User chooses, validated against config |
| **Rate Limits** | Informative error (no auto-retry) |
| **Ollama Auto-Start** | Attempt detection + wait, show host commands if unavailable |
| **Output Style** | Progress indicator while generating, then full response + change summary |
| **Wrapper** | `bin/sandbox-freebuff` |
| **Post-Processor** | `scripts/lib/freebuff-apply.sh` parses structured output, applies files/patches/commands |
| **Fallback (all down)** | Error with clear instructions |
