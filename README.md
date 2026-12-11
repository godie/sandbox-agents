# sandbox-agents

**Quick install:**

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/godie/sandbox-agents/main/scripts/install.sh)"
```

Isolated Docker environment for running code agents ([**OpenCode**](https://opencode.ai/), [**Copilot**](https://docs.github.com/en/copilot), [**Claude Code**](https://docs.anthropic.com/en/docs/claude-code), [**Qwen Code**](https://github.com/QwenLM/qwen-code), [**Codex**](https://github.com/openai/codex), [**Mistral Vibe**](https://github.com/mistralai/mistral-vibe), [**Devin**](https://github.com/CognitionAI/devin-cli), [**OpenHands**](https://github.com/All-Hands-AI/OpenHands), [**Antigravity CLI**](https://github.com/google-antigravity/antigravity-cli), **Hermes**, **Ollama**, plus the **freebuff** and **Freepi** TUIs) on a real repository: `git`, `gh`, optional branch, commit, push, and optional pull request.

## Available Executors

The sandbox supports **thirteen** executors: eleven that run a task and exit, and two interactive TUIs.

| Executor | CLI | Task mode | Key / auth variable |
|----------|-----|-----------|---------------------|
| **[opencode](https://opencode.ai/)** | `opencode run` | `opencode ... "<prompt>"` | `OPENAI_API_KEY` (or an `opencode auth login` session) |
| **[copilot](https://docs.github.com/en/copilot)** | `copilot -p` | `copilot -p ... --no-ask-user` | `GITHUB_TOKEN` |
| **[claude](https://docs.anthropic.com/en/docs/claude-code)** | `claude --print` | `claude --print "<prompt>"` | `ANTHROPIC_API_KEY` |
| **[qwen](https://github.com/QwenLM/qwen-code)** | `qwen -p` | `qwen -p "<prompt>"` | `DASHSCOPE_API_KEY` / `BAILIAN_CODING_PLAN_API_KEY`, or `qwen auth` OAuth |
| **[codex](https://github.com/openai/codex)** | `codex --prompt` | `codex --prompt "<prompt>"` | `CODEX_API_KEY` or `OPENAI_API_KEY` |
| **[vibe](https://github.com/mistralai/mistral-vibe)** | `vibe --prompt` | `vibe --prompt "<prompt>" --auto-approve` | `MISTRAL_API_KEY` (or `vibe --setup`) |
| **[devin](https://github.com/CognitionAI/devin-cli)** | `devin -p` | `devin -p "<prompt>"` | Devin sign-in on first run (`DEVIN_API_KEY` optional) |
| **[openhands](https://github.com/All-Hands-AI/OpenHands)** | `openhands --headless` | `openhands --headless -t "<prompt>"` | `~/.openhands/agent_settings.json` or `LLM_MODEL` + `LLM_API_KEY` |
| **[agy](https://github.com/google-antigravity/antigravity-cli)** | `agy --print` | `agy --print "<prompt>"` | `GEMINI_API_KEY`, or keyring / browser sign-in |
| **hermes** | `curl` → [OpenRouter](https://openrouter.ai/) | one-shot completion | `OPENROUTER_API_KEY` |
| **ollama** | `curl` → local [Ollama](https://ollama.com/) | one-shot completion | `OLLAMA_HOST` (default `http://host.docker.internal:11434`) |
| **freebuff** | `freebuff` | — (TUI only) | `FREEBUFF_CREDS` |
| **freepi** | `free-pi-cli` | — (TUI only) | Freepi sign-in on first run |

> `hermes` and `ollama` are plain one-shot HTTP calls: they print a response but cannot edit files or push. Use them for drafts and questions, not for the git workflow.
> `freebuff` and `freepi` are interactive TUIs with their own agents and no non-interactive mode; open them with `sandbox-freebuff` / `sandbox-freepi` (or `make freebuff` / `make freepi`).

Having a **reproducible sandbox** where an agent:

1. Operates only inside the container, with resource limits and reduced privileges.
2. Sees code in **`/workspace`** (your chosen host directory).
3. Can **fetch**, (optionally) create **branch**, **commit**, **push** and (optionally) open a **PR** to the default branch of `origin`.

## Available Executors (Details)

The last column is what `scripts/run-task.sh` actually does when you pass no model: a model id means it is passed explicitly, "none" means the CLI's own default is used and nothing is passed.

| Executor | Pinned CLI version (image) | Default model in code |
|----------|---------------------------|-----------------------|
| opencode | `1.19.6` — GitHub release tarball, sha256-pinned | none — opencode's configured model; override with `-m provider/model` |
| copilot | `1.0.124` — GitHub release tarball, sha256-pinned | none — Copilot's default; override with `--model` |
| claude | `2.1.341` — native binary from downloads.claude.ai, sha256-pinned | none — Claude Code's default; override with `MODEL` |
| qwen | `0.29.9` — standalone tarball (bundles its own node), sha256-pinned | `qwen3.6-plus` |
| codex | `0.177.1` — GitHub release tarball (musl), sha256-pinned | none — Codex's default; override with `MODEL` |
| vibe | `mistral-vibe 3.2.2` | none — `active_model` from `~/.vibe/config.toml`; override with `MODEL` (alias) |
| devin | `devin 3000.17.16` | none — session default; override with `MODEL` |
| openhands | `openhands 1.16.0` | `~/.openhands/agent_settings.json`; `MODEL` sets `LLM_MODEL` via `--override-with-envs` |
| agy | `1.5.28` — GitHub release tarball, sha256-pinned | none — session default; override with `MODEL` (`--model`) |
| hermes | — (HTTP) | `openrouter/nousresearch/hermes-3-llama-3.1-405b` |
| ollama | — (HTTP) | `qwen3:latest` |
| freebuff / freepi | `freebuff 0.2.38` / `free-pi-cli 0.6.35` | whatever you pick inside the TUI |

Sources: `claude`, `codex`, `copilot`, `opencode`, `qwen` **and `agy`** are installed from official release archives, pinned by version and verified against a sha256 before unpacking (`Dockerfile`, stage `tools`); `gh` comes from the checksummed cli/cli release tarball and the base image is pinned by digest. `devin`, `free-pi-cli` and `freebuff` still come from npm (pinned).

## Requirements

### System Requirements

- **Docker** running
- **Git** installed on the host
- **GitHub token** for push and PR (`gh auth token`); no SSH key is needed by default

### API Keys (depending on executor)

| Executor | Required | How to Get |
|----------|----------|------------|
| `OPENAI_API_KEY` | For OpenCode | [platform.openai.com](https://platform.openai.com/api-keys) or [opencode.ai](https://opencode.ai/) |
| `OPENROUTER_API_KEY` | For Hermes/OpenRouter | [openrouter.ai/keys](https://openrouter.ai/keys) |
| `ANTHROPIC_API_KEY` | For Claude Code | [console.anthropic.com](https://console.anthropic.com/settings/keys) |
| `CODEX_API_KEY` | For Codex | [platform.openai.com](https://platform.openai.com/api-keys) |
| `GITHUB_TOKEN` | For Copilot, push, and PR | `gh auth token` or create manually |
| `MISTRAL_API_KEY` | For Vibe | [console.mistral.ai](https://console.mistral.ai) (or `vibe --setup`) |
| `DEVIN_API_KEY` | For Devin (optional) | Devin sign-in on first run |
| `GEMINI_API_KEY` | For Antigravity CLI (headless) | [aistudio.google.com](https://aistudio.google.com/apikey) (otherwise keyring / browser login) |
| `DASHSCOPE_API_KEY` | For Qwen Code | [Alibaba Cloud ModelStudio](https://modelstudio.console.alibabacloud.com/) |
| `BAILIAN_CODING_PLAN_API_KEY` | For Qwen Code (Coding Plan) | [Alibaba Cloud Coding Plan](https://modelstudio.console.alibabacloud.com/?tab=coding-plan#/efm/coding-plan-index) |
| `OLLAMA_HOST` | For Ollama | Default: `http://host.docker.internal:11434` |
| `FREEBUFF_CREDS` | For Freebuff (interactivo) | `~/.config/manicode/credentials.json` |

### Additional Requirements by Executor

- **Hermes**: Ollama running on the host (default at `http://localhost:11434`). If Docker cannot use `localhost`, use the special name `host.docker.internal` which Docker for Mac/Windows resolves to the host. For Linux: `--network=host` or `-e OLLAMA_HOST=http://172.17.0.1:11434`.
- **Ollama**: Ollama must be running on the host with the desired model downloaded (e.g. `ollama pull qwen3`).

### GitHub Token Resolution Order

The token is resolved in this order:

1. Environment variable `GITHUB_TOKEN`
2. Output of `gh auth token`
3. File `githubtoken` in the sandbox-agents root (useful for testing; do not commit this to git)

### SSH Configuration

- Optional: only if your repo pushes over SSH, opt in with `SANDBOX_SSH_KEY=1` (key path in `SSH_KEY`, default `~/.ssh/id_rsa`)
- Optional: `~/.local/share/opencode/auth.json` for reusing OpenCode session (read-only mount)

### Qwen Code Authentication

Qwen Code supports two authentication methods:

#### OAuth (Free - 100 requests/day)

If you've authenticated locally with `qwen auth`, your credentials are automatically reused in the sandbox via a read-only mount of `~/.qwen`.

```bash
# Local setup (one-time)
qwen auth  # Opens browser for login with your qwen.ai account

# Then use in sandbox - credentials are automatically mounted
sandbox-qwen "Your task"
```

The OAuth credentials are stored in `~/.qwen/oauth_creds.json` and mounted to the container automatically (read-only).

#### API Key (Higher quotas)

For higher request quotas, use Alibaba Cloud API keys:

```bash
# Dashscope API
export DASHSCOPE_API_KEY=sk-...
sandbox-qwen "Your task"

# Or Coding Plan API (recommended for heavy usage)
export BAILIAN_CODING_PLAN_API_KEY=sk-...
sandbox-qwen "Your task"
```

Get your API keys at:
- [Alibaba Cloud ModelStudio](https://modelstudio.console.alibabacloud.com/)
- [Alibaba Cloud Coding Plan](https://modelstudio.console.alibabacloud.com/?tab=coding-plan#/efm/coding-plan-index)

## Installation

### 1. Clone the Repository

```bash
git clone https://github.com/your-org/sandbox-agents.git
cd sandbox-agents
```

### 2. Build the Docker Image

```bash
export OPENAI_API_KEY=sk-...   # unless using Copilot exclusively
make build
```

Optional build flags (all off by default):

| Flag | Effect |
|------|--------|
| `INSTALL_OPENHANDS=1` | Install OpenHands (~600 MB more; opt-in because it pulls ~171 packages) |
| `INSTALL_BUILD_TOOLS=1` | Keep gcc/g++/make/python3-pip in the runtime image (for projects that compile native modules) |
| `INSTALL_CURSOR=1` + `CURSOR_INSTALL_SHA256=...` | Install the Cursor CLI after verifying the installer digest |
| `INSTALL_FREEBUFF_PREBINARY=1` | Pre-download the freebuff native binary at build time (opt-in because that download cannot be checksum-verified; with `0` it downloads on first use at runtime) |

The image is a multi-stage build: caches and build tooling stay in the builder stage. Without the optional flags it comes out at ~4.8 GB (down from ~7.1 GB).

### 3. Verify Docker is Running

```bash
make check-docker
```

### 4. Install Wrapper Scripts (Recommended)

For convenience, install the wrapper scripts that allow parallel execution:

```bash
# Create a symlink or copy to a directory in PATH
mkdir -p ~/.local/bin
ln -s /path/to/sandbox-agents/bin/* ~/.local/bin/

# Or copy them
cp /path/to/sandbox-agents/bin/* ~/.local/bin/
chmod +x ~/.local/bin/sandbox-*
```

Make sure `~/.local/bin` is in your `PATH`:

```bash
export PATH="$HOME/.local/bin:$PATH"

# Add to ~/.zshrc or ~/.bashrc for persistence
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.zshrc
```

### Available Wrapper Commands

| Command | Executor | Description |
|---------|----------|-------------|
| `sandbox-opencode "task"` | [OpenCode AI](https://opencode.ai/) | Run task with OpenCode |
| `sandbox-copilot "task"` | [GitHub Copilot](https://github.com/features/copilot) | Run task with Copilot CLI |
| `sandbox-hermes "task"` | Hermes (OpenRouter) | Run task with Hermes |
| `sandbox-ollama "task"` | Ollama local | Run task with local Ollama |
| `sandbox-claude "task"` | Claude Code (Anthropic) | Run task with Claude Code |
| `sandbox-vibe "task"` | [Mistral Vibe](https://github.com/mistralai/mistral-vibe) | Run task with Vibe |
| `sandbox-devin "task"` | [Devin CLI](https://github.com/CognitionAI/devin-cli) | Run task with Devin |
| `sandbox-openhands "task"` | [OpenHands](https://github.com/All-Hands-AI/OpenHands) | Run task with OpenHands |
| `sandbox-agy "task"` | [Antigravity CLI](https://github.com/google-antigravity/antigravity-cli) | Run task with `agy` |
| `sandbox-freepi` | [Freepi](https://freepi.ai) TUI | Open the Freepi CLI |
| `sandbox-qwen "task"` | [Qwen Code](https://github.com/QwenLM/qwen-code) | Run task with Qwen Code |
| `sandbox-codex "task"` | Codex (OpenAI) | Run task with Codex |
| `sandbox-freebuff` | Freebuff TUI (zero cost) | Open the Freebuff TUI inside the container |
| `sandbox-agent` | Interactive menu | Interactive TTY menu |
| `sandbox-shell` | Interactive shell | Interactive bash shell |
| `sandbox-multiagent` | Multi-agent orchestrator | Run several agents sequentially or in parallel (see [Multi-Agent Orchestration](#multi-agent-orchestration)) |

Each command uses a unique container name (with timestamp) allowing parallel execution on the same repo.

### CLI Flags

All task-based wrappers (`sandbox-opencode`, `sandbox-copilot`, etc.) accept these flags:

| Flag | Description |
|------|-------------|
| `-w, --workspace DIR` | Project directory (default: current directory) |
| `-m, --model MODEL` | Override the default model |
| `-c, --context TEXT` | Extra context to include with the task |
| `-h, --help` | Show usage information |

Interactive wrappers (`sandbox-agent`, `sandbox-shell`) accept only `-w` and `-h`.

### Using Wrapper Commands

```bash
# Navigate to your repo
cd ~/my-project

# Run a task with OpenCode (creates agent/task-opencode branch)
sandbox-opencode "Fix authentication bug"

# Run another task in parallel with Copilot (creates agent/task-copilot branch)
sandbox-copilot "Add unit tests"

# Run with Hermes in another terminal
sandbox-hermes "Refactor user module"

# Run with local Ollama
sandbox-ollama "Optimize queries"

# Run with Claude Code (Anthropic)
sandbox-claude "Add new API endpoint"

# Run with Mistral Vibe
sandbox-vibe "Write unit tests"

# Run with Devin / OpenHands
sandbox-devin "Fix the flaky test"
sandbox-openhands "Add missing type hints"

# Run with Antigravity CLI (Google)
sandbox-agy "Explain this module and add tests"

# Run with Qwen Code (Alibaba Cloud)
sandbox-qwen "Optimize database queries"

# Run with Codex (OpenAI)
sandbox-codex "Refactor auth module"

# Open the Freebuff TUI (zero cost — its own agents, interactive only)
sandbox-freebuff

# Interactive menu
sandbox-agent
```

### Advanced CLI Examples

```bash
# Specify a different workspace directory
sandbox-opencode -w ~/other-project "Fix the build error"

# Override the model
sandbox-opencode -m gpt-4o "Refactor the API handlers"
sandbox-ollama -m codellama:7b "Write unit tests for utils"

# Add extra context for better results
sandbox-claude -c "We use ESLint with @typescript-eslint/recommended" "Fix linting errors"

# Combine flags
sandbox-copilot -w ~/myproject -m claude-sonnet-4 -c "Focus on auth module" "Add error handling"

# Show help for any wrapper
sandbox-opencode --help
sandbox-agent -h
```

Each wrapper automatically:
- Creates a unique container name (with timestamp)
- Creates a new branch for the task
- Mounts the current directory as workspace

> **⚠️ Breaking change (v2)**:
> 1. The task description is now a **positional argument**: `sandbox-opencode "task"` instead of `TASK='task' sandbox-opencode`.
> 2. The first positional argument is now the **task**, not the workspace. Use `-w` for workspace: `sandbox-opencode -w /path/to/project "task"`.
>
> If you accidentally pass a directory path as the first argument, the wrapper will detect it and offer a migration hint.

## Usage

### Interactive Shell

From the `sandbox-agents` directory:

```bash
make run
```

This opens an interactive bash shell inside the sandbox with scripts available at `/opt/sandbox/scripts`.

### Interactive Menu (`agent-ui`)

From the **root of the repo you want to modify**:

```bash
cd /path/to/your-repo
export OPENAI_API_KEY=sk-...   # if using OpenCode
make -f /path/to/sandbox-agents/makefile agent-ui
```

The script asks: **executor** (OpenCode, Copilot, Hermes, or Ollama), **model** (empty = CLI default), **task**, **context**, and whether you want a **new branch** and **PR**.

Flags **before** the menu (also via Make):

```bash
make -f /path/to/sandbox-agents/makefile agent-ui AGENT_UI_FLAGS='--no-branch'
make -f /path/to/sandbox-agents/makefile agent-ui AGENT_UI_FLAGS='--no-branch --no-pr'
```

Or directly:

```bash
WORKSPACE=/path/to/your-repo /path/to/sandbox-agents/scripts/sandbox-docker.sh agent-ui --no-pr
```

### Single Task Invocation (`agent-task`)

```bash
cd /path/to/your-repo
make -f /path/to/sandbox-agents/makefile agent-task TASK='Describe the task'
```

See [Environment Variables](#environment-variables) for all available options.

Examples:

```bash
RUNNER=copilot make -f /path/to/sandbox-agents/makefile agent-task TASK='Fix the warning in X'
RUNNER=hermes make -f /path/to/sandbox-agents/makefile agent-task TASK='Refactor function Y'
RUNNER=ollama make -f /path/to/sandbox-agents/makefile agent-task TASK='Create tests'
SANDBOX_SKIP_BRANCH=1 SANDBOX_SKIP_PR=1 make -f /path/to/sandbox-agents/makefile agent-task TASK='Local commit only'
```

### Custom Workspace

```bash
WORKSPACE=/path/to/repo /path/to/sandbox-agents/scripts/sandbox-docker.sh run
```

## Environment Variables

### Runner Variables

| Variable | Default | Description |
|----------|---------|-------------|
| `RUNNER` | `opencode` | Agent executor: `opencode`, `copilot`, `claude`, `qwen`, `codex`, `vibe`, `devin`, `openhands`, `agy`, `hermes`, `ollama` (TUI only: `freebuff`, `freepi`) |
| `MODEL` | executor default | Model to use for the executor |
| `SANDBOX_MODEL` | - | Model passed to OpenCode `-m` or Copilot `--model` |
| `CONTEXT` | - | Additional context appended to the task prompt |

### API Keys

| Variable | Required | Description |
|----------|----------|-------------|
| `OPENAI_API_KEY` | For OpenCode | OpenAI API key for OpenCode executor |
| `ANTHROPIC_API_KEY` | For Claude Code | Anthropic API key for Claude Code executor |
| `OPENROUTER_API_KEY` | For Hermes | OpenRouter API key for Hermes executor |
| `CODEX_API_KEY` | For Codex | OpenAI API key for Codex executor |
| `GITHUB_TOKEN` | For Copilot & PR | GitHub token for Copilot CLI and push/PR operations |
| `MISTRAL_API_KEY` | For Vibe | Mistral API key (`vibe --setup` also works) |
| `DEVIN_API_KEY` | For Devin | Optional; Devin signs in on first run |
| `DASHSCOPE_API_KEY` | For Qwen Code | Alibaba Cloud ModelStudio API key |
| `BAILIAN_CODING_PLAN_API_KEY` | For Qwen Code (Coding Plan) | Alibaba Cloud Coding Plan API key |
| `CURSOR_API_KEY` | Optional | API key for Cursor agent |
| `OLLAMA_HOST` | For Ollama | Ollama server URL (default: `http://host.docker.internal:11434`) |

### Git Configuration

| Variable | Default | Description |
|----------|---------|-------------|
| `GIT_USER_NAME` | `agent` | Git user name for commits |
| `GIT_USER_EMAIL` | `agent@example.com` | Git user email for commits |
| `SANDBOX_SSH_KEY` | unset | Set to `1` to mount the SSH private key (read-only, opt-in) |
| `SSH_KEY` | `~/.ssh/id_rsa` | SSH private key path, used only when `SANDBOX_SSH_KEY=1` |
| `SANDBOX_TOKEN_FILE` | `~/.config/sandbox-agents/github_token` | Where the token is written for the read-only mount |

### Sandbox Configuration

| Variable | Default | Description |
|----------|---------|-------------|
| `WORKSPACE` | current directory | Path to mount as `/workspace` in the container |
| `IMAGE` | `sandbox-agents:latest` | Docker image to use |
| `CONTAINER_NAME` | `sandbox-agents` | Name for the Docker container |
| `GITHUB_TOKEN_FILE` | `./githubtoken` | Path to GitHub token file fallback |
| `AUTH_JSON` | `~/.local/share/opencode/auth.json` | OpenCode session file (read-only mount) |
| `QWEN_AUTH_DIR` | `~/.qwen` | Qwen Code OAuth credentials directory (read-only mount) |
| `SANDBOX_SKIP_BRANCH` | `0` | Set to `1` to skip branch creation |
| `SANDBOX_SKIP_PR` | `0` | Set to `1` to skip PR creation |
| `COPILOT_MODEL` | - | Specific model for Copilot CLI |

### Example: All Environment Variables

```bash
# API Keys
export OPENAI_API_KEY=sk-...
export ANTHROPIC_API_KEY=sk-ant-...
export OPENROUTER_API_KEY=sk-or-...
export CODEX_API_KEY=sk-...
export GITHUB_TOKEN=ghp_...
export MISTRAL_API_KEY=your-mistral-key
export DASHSCOPE_API_KEY=sk-...
export BAILIAN_CODING_PLAN_API_KEY=sk-...

# Ollama
export OLLAMA_HOST=http://host.docker.internal:11434

# Git Configuration
export GIT_USER_NAME="Agent Bot"
export GIT_USER_EMAIL="agent@example.com"
export SSH_KEY=~/.ssh/id_rsa

# Sandbox Options
export WORKSPACE=/path/to/repo
export RUNNER=opencode
export SANDBOX_SKIP_BRANCH=0
export SANDBOX_SKIP_PR=0
export MODEL=gpt-4o
```

## Scripts (Mounted)

The host mounts **`scripts/`** to **`/opt/sandbox/scripts`**. No need to copy scripts to the product repo.

| Script | Usage |
|--------|-------|
| `agent-interactive.sh` | Interactive TTY menu |
| `agent-task.sh` | Minimal input → `run-task.sh` |
| `run-task.sh` | Assembles prompt + executes all executors |
| `lib/workflow-instructions.sh` | Git/PR workflow text (optional branch/PR) |

## Adding New Agents

To add a new agent/executor, follow these steps:

### Step 1: Implement the Runner Function

Add a new runner function in `scripts/run-task.sh`:

```bash
run_newagent() {
    # Verify required tools
    command -v curl >/dev/null 2>&1 || {
        echo "Error: 'curl' not installed."
        exit 1
    }
    
    local model="${MODEL:-default-model}"
    local prompt="${1:-$PROMPT}"
    
    # Prepare API call or command
    local json_payload
    json_payload=$(jq -n \
        --arg model "$model" \
        --arg prompt "$prompt" \
        '{
            "model": $model,
            "messages": [
                {"role": "user", "content": $prompt}
            ],
            "stream": false
        }')
    
    echo "Using NewAgent with model: $model"
    
    local response
    response=$(curl -s -X POST "https://api.newagent.example.com/chat" \
        -H "Authorization: Bearer $NEWAGENT_API_KEY" \
        -H "Content-Type: application/json" \
        -d "$json_payload")
    
    if [[ -z "$response" ]]; then
        echo "Error: No response received from NewAgent."
        exit 1
    fi
    
    echo "$response" | jq -r '.choices[0].message.content // "Error: could not extract response"'
}
```

### Step 2: Add Case Statement

Add the new agent to the case statement in `scripts/run-task.sh`:

```bash
case "$(printf '%s' "$RUNNER" | tr '[:upper:]' '[:lower:]')" in
opencode | code)
    run_opencode
    ;;
copilot | gh-copilot | github-copilot)
    run_copilot
    ;;
hermes | openrouter)
    run_hermes
    ;;
ollama | local)
    run_ollama
    ;;
newagent)  # NEW: Add your new agent here
    run_newagent
    ;;
*)
    echo "Error: Unknown RUNNER: $RUNNER"
    exit 1
    ;;
esac
```

### Step 3: Update Interactive Menu

Add the new agent option in `scripts/agent-interactive.sh`:

```bash
echo "Executors available:"
echo "  1) opencode   — OpenCode AI CLI"
echo "  2) copilot    — GitHub Copilot CLI"
echo "  3) hermes     — Hermes via OpenRouter"
echo "  4) ollama      — Ollama local"
echo "  5) newagent   — New Agent"  # NEW

read -r -p "Choose executor [1-5] (1): " choice
case "$choice" in
1 | opencode | "")
    export RUNNER=opencode
    ;;
2 | copilot)
    export RUNNER=copilot
    ;;
3 | hermes)
    export RUNNER=hermes
    ;;
4 | ollama)
    export RUNNER=ollama
    ;;
5 | newagent)  # NEW
    export RUNNER=newagent
    ;;
*)
    echo "Invalid option."
    exit 1
    ;;
esac
```

### Step 4: Add Environment Variable Handling

In `scripts/sandbox-docker.sh`, add environment variable passing to the Docker container if needed:

```bash
-e NEWAGENT_API_KEY="${NEWAGENT_API_KEY:-}" \
```

### Step 5: Document the New Agent

Update the table in this README.md with the new agent information.

## Cursor Skill

**`.cursor/skills/sandbox-git-agent-workflow/SKILL.md`** describes the standard workflow (fetch, optional branch, commit, push, optional PR) for the agent to replicate when working outside the container or extending the sandbox.

## Notes

- **Copilot** in non-interactive mode uses limited permissions (`shell(git:*)`, `shell(gh:*)`, `read`, `write`). Adjust in `run-task.sh` if you need more tools.
- **Hermes** via OpenRouter uses Nous Research models. Available models: `openrouter/nousresearch/hermes-3-llama-3.1-405b`, `openrouter/nousresearch/hermes-3-llama-3.1-70b`, `openrouter/nousresearch/hermes-2-pro-llama-3-8b`.
- **Ollama** uses Ollama's local API. Requires Ollama running on the host with the model downloaded (e.g. `ollama pull qwen3`). For Linux, you may need `--network=host` or use `OLLAMA_HOST=http://172.17.0.1:11434` instead of `host.docker.internal`.
- Copilot models: see `copilot help` or [documentation](https://docs.github.com/en/copilot/reference/copilot-cli-reference/cli-programmatic-reference). OpenCode: `opencode models`.
- `origin` must exist and the token/key must allow push and PRs if not using `SANDBOX_SKIP_*`.

## Multi-Agent Orchestration

`sandbox-agents` ships an orchestrator that chains several executors over
the same task. Each step communicates with the next through a
filesystem-based handoff bus under `.sandbox/handoff/<flow-id>/`.

See [`docs/MULTIAGENT_AUDIT.md`](docs/MULTIAGENT_AUDIT.md) for the
architectural rationale and the list of bottlenecks that motivated this
design.

### Quick start

```bash
# Sequential pipeline: claude plans, opencode implements, qwen reviews.
sandbox-multiagent \
  --task='Add CHANGELOG entry for new feature' \
  --agents=claude,opencode,qwen \
  --mode=sequential

# Parallel fan-out: each agent works in its own .sandbox/handoff/<id>/work/<step>
sandbox-multiagent \
  --task='Triage open issues' \
  --agents=claude,qwen \
  --mode=parallel

# Or describe the flow declaratively (see tests/fixtures/example-flow.json)
sandbox-multiagent --flow=tests/fixtures/example-flow.json
```

The orchestrator writes the flow definition, all per-step inboxes/outboxes,
and a `state.json` with cumulative progress under
`.sandbox/handoff/<flow-id>/`.

### Validating the integration

A health-check script aggregates the integration test suite:

```bash
./validate_multiagent.sh             # human-readable report
./validate_multiagent.sh --json      # machine-readable JSON
./validate_multiagent.sh --suite=02  # run a single suite
```

Tests live under `tests/integration/` and cover:

1. `01_executors_init` — every documented executor wrapper exists, is
   executable, and is dispatchable from `run-task.sh`.
2. `02_handoff_message_passing` — round-trip handoffs, locking, and the
   sequential / parallel orchestrator modes (dry-run).
3. `03_filesystem_persistence` — files written by step *N* survive for
   step *N+1*, parallel steps work in isolated directories, failures
   abort the flow.

The suite uses a self-contained bash harness (no `bats`/Python deps), so
it runs in CI without Docker. To exercise the real Docker dispatch use
`MULTIAGENT_DISPATCH=` to override the per-step command.

## Project Structure

| Path | Role |
|------|------|
| `Dockerfile` | Sandbox image definition |
| `opencode.json` | OpenCode permissions |
| `entrypoint.sh` | SSH + `git config` setup |
| `bin/sandbox-common.sh` | Shared argument parser for all `sandbox-*` CLI wrappers |
| `scripts/sandbox-docker.sh` | `docker run` host script: `run`, `agent-task`, `agent-ui` |
| `scripts/run-task.sh` | Prompt assembly + executor execution |
| `scripts/multiagent-orchestrator.sh` | Multi-agent flow driver (sequential / parallel) |
| `scripts/lib/handoff.sh` | Filesystem-based handoff bus library |
| `tests/integration/` | Bash integration test suite |
| `validate_multiagent.sh` | Health-check entrypoint for the multi-agent layer |
| `docs/MULTIAGENT_AUDIT.md` | Code-review notes and architectural rationale |
| `makefile` | `build`, `run`, `agent-ui`, `agent-task` targets |
| `.cursor/skills/sandbox-git-agent-workflow/` | Git/PR workflow skill |

## Container Resources

The sandbox runs with limited resources for safety:

- **Memory**: 4GB limit
- **CPUs**: 2 cores
- **PIDs**: 512 process limit
- **Capabilities**: Dropped all (`--cap-drop=ALL`)
- **Security**: No new privileges (`--security-opt=no-new-privileges:true`)

## Configuration Examples

### Environment File (.env)

Create a `.env` file in your project root for common settings:

```bash
# API Keys
OPENAI_API_KEY=sk-...
OPENROUTER_API_KEY=sk-or-...
GITHUB_TOKEN=ghp_...

# Ollama (if using local models)
OLLAMA_HOST=http://host.docker.internal:11434

# Git Configuration
GIT_USER_NAME=Your Name
GIT_USER_EMAIL=your.email@example.com

# SSH Key (if pushing via SSH)
SSH_KEY=~/.ssh/id_rsa

# Claude Code (Anthropic)
ANTHROPIC_API_KEY=sk-ant-...

# Mistral Vibe
MISTRAL_API_KEY=your-mistral-key

# Antigravity CLI (headless)
GEMINI_API_KEY=your-gemini-key

# Qwen Code (Alibaba Cloud)
DASHSCOPE_API_KEY=sk-...
# Or use Coding Plan for higher quotas
BAILIAN_CODING_PLAN_API_KEY=sk-...

# Codex (OpenAI)
CODEX_API_KEY=sk-...
```

Load the environment before running commands:

```bash
set -a && source .env && set +a
make -f /path/to/sandbox-agents/makefile agent-task TASK='Your task'
```

### Makefile Wrapper

Create a `Makefile` in your project to simplify sandbox usage:

```makefile
SANDBOX_DIR = /path/to/sandbox-agents

.PHONY: agent
agent:
	@export OPENAI_API_KEY=$$OPENAI_API_KEY && \
	export GITHUB_TOKEN=$$GITHUB_TOKEN && \
	make -f $(SANDBOX_DIR)/makefile agent-ui

.PHONY: agent-task
agent-task:
	@test -n "$(TASK)" || { echo "Usage: make agent-task TASK='Your task'"; exit 1; }
	@export OPENAI_API_KEY=$$OPENAI_API_KEY && \
	export GITHUB_TOKEN=$$GITHUB_TOKEN && \
	make -f $(SANDBOX_DIR)/makefile agent-task TASK='$(TASK)'
```

### Docker Configuration

For Linux hosts where `host.docker.internal` doesn't work, create a custom network:

```bash
docker network create sandbox-net 2>/dev/null || true

# Get host gateway IP
HOST_IP=$(ip route | grep default | awk '{print $3}')

# Run with custom network and host IP
docker run --rm -it \
  --network sandbox-net \
  -e OLLAMA_HOST=http://$HOST_IP:11434 \
  -v /path/to/repo:/workspace \
  sandbox-agents:latest bash
```

## Examples

### Basic Task Execution

```bash
# Wrapper CLI (recommended)
sandbox-opencode "Add input validation to login form"
sandbox-copilot -m claude-sonnet-4.5 "Refactor user auth module"
sandbox-hermes "Write unit tests for calculator"
sandbox-qwen "Fix authentication bug"
DASHSCOPE_API_KEY=sk-... sandbox-qwen "Add new feature"

# Makefile (also valid — useful in scripts or CI)
make -f /path/to/sandbox-agents/makefile agent-task TASK='Add input validation to login form'
RUNNER=copilot SANDBOX_MODEL=claude-sonnet-4.5 make -f /path/to/sandbox-agents/makefile agent-task TASK='Refactor user auth module'
RUNNER=hermes make -f /path/to/sandbox-agents/makefile agent-task TASK='Write unit tests for calculator'
```

### Development Workflow

```bash
# 1. Start with interactive menu
make -f /path/to/sandbox-agents/makefile agent-ui

# 2. Or chain multiple tasks
make -f /path/to/sandbox-agents/makefile agent-task TASK='Create feature branch for user dashboard'

# 3. Make changes, then commit
make -f /path/to/sandbox-agents/makefile agent-task TASK='Implement dashboard UI components'

# 4. Open PR
make -f /path/to/sandbox-agents/makefile agent-task TASK='Create pull request with changelog'
```

### Batch Processing

```bash
# Process multiple files
sandbox-opencode "Fix TypeScript errors in src/utils/*.ts"

# Add context for better results
sandbox-opencode -c "We use ESLint with @typescript-eslint/recommended" "Fix linting errors"

# Makefile equivalents
make -f /path/to/sandbox-agents/makefile agent-task TASK='Fix TypeScript errors in src/utils/*.ts'
CONTEXT='We use ESLint with @typescript-eslint/recommended' \
make -f /path/to/sandbox-agents/makefile agent-task TASK='Fix linting errors'
```

### Local Model Usage

```bash
# Ensure Ollama is running
ollama serve

# Pull a coding model
ollama pull codellama:7b
ollama pull qwen2.5-coder:7b

# Use with wrapper CLI
sandbox-ollama -m codellama:7b "Optimize database queries"

# Or via Makefile
RUNNER=ollama MODEL=codellama:7b \
make -f /path/to/sandbox-agents/makefile agent-task TASK='Optimize database queries'
```

### CI/CD Integration

```bash
# GitHub Actions example
- name: Run sandbox agent
  env:
    GITHUB_TOKEN: ${{ secrets.GITHUB_TOKEN }}
    OPENAI_API_KEY: ${{ secrets.OPENAI_API_KEY }}
  run: |
    docker run --rm \
      -e GITHUB_TOKEN \
      -e OPENAI_API_KEY \
      -v ${{ github.workspace }}:/workspace \
      sandbox-agents:latest \
      bash /opt/sandbox/scripts/agent-task.sh
```

## Troubleshooting

### Docker Issues

**"Docker daemon is not running"**
```bash
# macOS
open -a Docker

# Linux
sudo systemctl start docker

# Verify
docker info
```

**"Cannot connect to Docker daemon"**
```bash
# Add your user to docker group
sudo usermod -aG docker $USER
newgrp docker
```

### Git/GitHub Issues

**"Permission denied (publickey)"**
```bash
# Verify SSH key is configured
ssh -T git@github.com

# Check which key is being used
GIT_SSH_COMMAND='ssh -v' git fetch origin

# Set correct SSH key
export SSH_KEY=~/.ssh/id_rsa  # or your key path
```

**"Authentication failed"**
```bash
# Verify GitHub token
gh auth status

# Re-authenticate if needed
gh auth login

# Or export token directly
export GITHUB_TOKEN=$(gh auth token)
```

**"fatal: could not read Username"**
```bash
# Ensure HTTPS is used instead of SSH
git config --global url."https://github.com/".insteadOf git@github.com:

# Or use token in URL
git remote set-url origin https://x-access-token:$GITHUB_TOKEN@github.com/user/repo.git
```

### API Key Issues

**"OpenAI API key not valid"**
```bash
# Verify key is set
echo $OPENAI_API_KEY | head -c 10

# Check format (should start with sk-)
# Export correct key
export OPENAI_API_KEY=sk-...
```

**"OpenRouter quota exceeded"**
```bash
# Check usage at https://openrouter.ai/keys
# Generate new key if needed
export OPENROUTER_API_KEY=sk-or-...
```

### Qwen Code Issues

**"Authentication required" or browser login prompt**
```bash
# Option 1: Use OAuth (free tier - 100 requests/day)
# First authenticate locally:
qwen auth

# Your credentials (~/.qwen) are automatically mounted to the container

# Option 2: Use API key (higher quotas)
export DASHSCOPE_API_KEY=sk-...
# or
export BAILIAN_CODING_PLAN_API_KEY=sk-...
```

**"OAuth credentials not found"**
```bash
# Ensure ~/.qwen directory exists and is accessible
ls -la ~/.qwen/

# If you haven't authenticated yet, run:
qwen auth
```

**"API key not valid"**
```bash
# Verify your API key is set correctly
echo $DASHSCOPE_API_KEY | head -c 10

# Check at Alibaba Cloud ModelStudio
# https://modelstudio.console.alibabacloud.com/
```

### Ollama Issues

**"connection refused" on Linux**
```bash
# Option 1: Use host network
docker run --network=host ...

# Option 2: Set explicit host IP
export OLLAMA_HOST=http://$(hostname -I | awk '{print $1}'):11434

# Option 3: For Docker Desktop, use host.docker.internal
# Already configured by default
```

**"model not found"**
```bash
# Pull the model
ollama pull qwen3:latest

# List available models
ollama list

# Create custom model
ollama create my-code-model -f Modelfile
```

### Resource Issues

**"Cannot allocate memory"**
```bash
# Increase Docker memory in Docker Desktop > Settings > Resources
# Or limit sandbox usage:
docker run --memory=2g --cpus=1 ...
```

**"too many open files"**
```bash
# Check current limits
ulimit -n

# Temporarily increase
ulimit -n 4096

# Permanently (macOS)
echo "ulimit -n 4096" >> ~/.zshrc
```

### Permission Issues

**"Permission denied" in workspace**
```bash
# Check directory permissions
ls -la /path/to/workspace

# Fix ownership
sudo chown -R $(id -u):$(id -g) /path/to/workspace

# Or use a directory you own
WORKSPACE=~/projects/my-repo make -f /path/to/sandbox-agents/makefile agent-task TASK='...'
```

### General Debugging

**Enable verbose output**
```bash
# Run with bash -x
bash -x /path/to/sandbox-agents/scripts/sandbox-docker.sh agent-task

# Or check Docker logs
docker logs <container-id>
```

**Verify sandbox setup**
```bash
# Run interactive shell
make run

# Inside container, verify:
git status
gh auth status
opencode --version  # or copilot --version
```
