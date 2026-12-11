---
name: sandbox-git-agent-workflow
description: >-
  Standard workflow for agents in the Docker sandbox (git fetch, optional branch,
  commit, push, optional PR with gh). Use when running isolated code tasks
  with OpenCode, GitHub Copilot CLI, Claude Code, Qwen Code, Codex, Mistral Vibe,
  Devin, OpenHands or other agents
  on /workspace.
---

# Sandbox: Git Workflow and Pull Request

## When to Apply

When working in **sandbox-agents** (container) with the repo mounted at **`/workspace`**, follow this workflow unless the user or **`SANDBOX_SKIP_BRANCH`** / **`SANDBOX_SKIP_PR`** variables indicate otherwise.

## Steps

1. **`git fetch origin`** and detect the default branch (`main`, `master` or other repo convention).
2. **New branch** (if not disabled): create from the default branch with a short, descriptive name (e.g. `agent/task-summary`).
3. Implement the task with **minimal**, reviewable changes.
4. **`git add`** and **`git commit`** with a clear message.
5. **`git push -u origin <branch>`** when appropriate (SSH/HTTPS according to `origin`).
6. **Pull request** (if not disabled): `gh pr create --base <default> --head <branch> --title "..." --body "..."` non-interactively if possible.

## Sandbox Flags

| Variable / Flag | Effect |
|-----------------|--------|
| `SANDBOX_SKIP_BRANCH=1` | Do not create new branch; work on the current branch |
| `SANDBOX_SKIP_PR=1` | Do not open PR |
| `agent-interactive.sh --no-branch` | Same effect as skip branch before menu |
| `agent-interactive.sh --no-pr` | Same effect as skip PR before menu |

## Notes

- If something is ambiguous, document assumptions in the PR body or commit message.
- **`gh`** and **`git`** must respect the container's global configuration (user, SSH, `GH_TOKEN`).

## Available Executors

The sandbox supports the following executors:

| Executor | Command | Description |
|----------|---------|-------------|
| opencode | `sandbox-opencode` | OpenCode AI CLI |
| agy | `sandbox-agy` | Antigravity CLI (Google) |
| freepi | `sandbox-freepi` | Freepi TUI (interactive only) |
| copilot | `sandbox-copilot` | GitHub Copilot CLI |
| hermes | `sandbox-hermes` | Hermes via OpenRouter |
| ollama | `sandbox-ollama` | Ollama local models |
| claude | `sandbox-claude` | Claude Code (Anthropic) |
| vibe | `sandbox-vibe` | Mistral Vibe |
| devin | `sandbox-devin` | Devin CLI |
| openhands | `sandbox-openhands` | OpenHands |
| codex | `sandbox-codex` | Codex (OpenAI) |

## Implementation in the Repo

The operational text received by the model is generated in:

- `scripts/lib/workflow-instructions.sh` (snippet included in the prompt)
- `scripts/run-task.sh` (assembles task + context + workflow)

When adding new executors (the roster is now opencode, copilot, claude, qwen, codex, vibe, devin, openhands, agy + hermes/ollama HTTP and the freebuff/freepi TUIs), extend the `case` in `run-task.sh`, `KNOWN_RUNNERS` in `multiagent-orchestrator.sh`, and the lists in `agent-interactive.sh` plus `ALL_AGENTS` in `install.sh`.
