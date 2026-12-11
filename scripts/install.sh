#!/usr/bin/env bash
# sandbox-agents installer
# Usage:
#   bash -c "$(curl -fsSL https://raw.githubusercontent.com/godie/sandbox-agents/main/scripts/install.sh)"
set -euo pipefail

# ── TTY check (piped curl | bash won't work for interactive prompts) ──────
if ! [[ -t 0 ]]; then
  echo "Error: this installer requires an interactive terminal." >&2
  echo "Use: bash -c \"\$(curl -fsSL https://raw.githubusercontent.com/godie/sandbox-agents/main/scripts/install.sh)\"" >&2
  exit 1
fi

# ── Configuration ──────────────────────────────────────────────────────────
APP_NAME="sandbox-agents"
REPO_URL="${SANDBOX_REPO_URL:-https://github.com/godie/sandbox-agents.git}"
INSTALL_ROOT="${SANDBOX_INSTALL_ROOT:-${XDG_DATA_HOME:-$HOME/.local/share}/sandbox-agents}"
CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/sandbox-agents"
ENV_FILE="$CONFIG_DIR/env"
INSTALL_BIN_DIR="${INSTALL_BIN_DIR:-$HOME/.local/bin}"
IMAGE_NAME="${IMAGE_NAME:-sandbox-agents:latest}"

# ── Terminal colors ────────────────────────────────────────────────────────
if [[ -n "${NO_COLOR:-}" ]] || ! [[ -t 1 ]]; then
  TTY_BLUE="" TTY_GREEN="" TTY_YELLOW="" TTY_RED="" TTY_BOLD="" TTY_RESET=""
else
  TTY_BLUE="$(printf '\033[34m')"
  TTY_GREEN="$(printf '\033[32m')"
  TTY_YELLOW="$(printf '\033[33m')"
  TTY_RED="$(printf '\033[31m')"
  TTY_BOLD="$(printf '\033[1m')"
  TTY_RESET="$(printf '\033[0m')"
fi

# ── Helpers ────────────────────────────────────────────────────────────────
say()   { echo "$*"; }
info()  { say "${TTY_BLUE}==>${TTY_RESET} $*"; }
ok()    { say "${TTY_GREEN}  ✓${TTY_RESET} $*"; }
warn()  { say "${TTY_YELLOW}  ⚠${TTY_RESET} $*"; }
err()   { say "${TTY_RED}  ✗${TTY_RESET} $*" >&2; }
die()   { err "$*"; exit 1; }

confirm() {
  local prompt="${1:-Continue?}"
  local default="${2:-Y}"
  local answer
  if [[ "$default" == "Y" ]]; then
    read -r -p "$prompt [Y/n] " answer || true
    [[ -z "$answer" || "$answer" =~ ^[Yy]$ ]]
  else
    read -r -p "$prompt [y/N] " answer || true
    [[ "$answer" =~ ^[Yy]$ ]]
  fi
}

prompt_secret() {
  # Usage: prompt_secret VAR_NAME "Prompt text"
  local var_name="$1"
  local prompt_text="$2"
  local value=""
  read -r -s -p "$prompt_text: " value || true
  echo ""
  if [[ -n "$value" ]]; then
    printf -v "$var_name" '%s' "$value"
  fi
}

prompt_value() {
  # Usage: prompt_value VAR_NAME "Prompt text" [default]
  local var_name="$1"
  local prompt_text="$2"
  local default="${3:-}"
  local value=""
  if [[ -n "$default" ]]; then
    read -r -p "$prompt_text [$default]: " value || true
    value="${value:-$default}"
  else
    read -r -p "$prompt_text: " value || true
  fi
  if [[ -n "$value" ]]; then
    printf -v "$var_name" '%s' "$value"
  fi
}

command_exists() { command -v "$1" >/dev/null 2>&1; }

ensure_dir() { mkdir -p "$1"; }

# ── Env file persistence ──────────────────────────────────────────────────
load_env_file() {
  if [[ -f "$ENV_FILE" ]]; then
    set -a
    # shellcheck source=/dev/null
    source "$ENV_FILE"
    set +a
  fi
}

save_env_var() {
  local key="$1"
  local value="$2"
  ensure_dir "$CONFIG_DIR"
  touch "$ENV_FILE"
  chmod 600 "$ENV_FILE"

  # Escape special characters in value for safe embedding in double-quoted bash string
  local escaped
  escaped="${value//\\/\\\\}"  # backslash first
  escaped="${escaped//\"/\\\"}"  # then double quote
  escaped="${escaped//\$/\\\$}"   # then dollar sign

  # Update or append
  if grep -q "^export ${key}=" "$ENV_FILE" 2>/dev/null; then
    local tmp
    tmp="$(mktemp "$CONFIG_DIR/.env_XXXXXX")"
    while IFS= read -r line; do
      if [[ "$line" == "export ${key}="* ]]; then
        printf 'export %s="%s"\n' "$key" "$escaped"
      else
        printf '%s\n' "$line"
      fi
    done < "$ENV_FILE" > "$tmp"
    mv "$tmp" "$ENV_FILE"
  else
    printf 'export %s="%s"\n' "$key" "$escaped" >> "$ENV_FILE"
  fi
}

# ── Checks ────────────────────────────────────────────────────────────────
check_docker() {
  command_exists docker || return 1
  docker info >/dev/null 2>&1 || return 1
  return 0
}

check_gh_token() {
  [[ -n "${GITHUB_TOKEN:-}" ]] && return 0
  if command_exists gh; then
    gh auth token >/dev/null 2>&1 && return 0
  fi
  return 1
}

check_ollama() {
  # Always use localhost for host-side check (host.docker.internal is Docker-only)
  local host="${OLLAMA_HOST:-http://localhost:11434}"
  host="${host//host.docker.internal/localhost}"
  curl -fsS --max-time 2 "$host/api/tags" >/dev/null 2>&1
}

check_qwen() {
  [[ -n "${DASHSCOPE_API_KEY:-}" || -n "${BAILIAN_CODING_PLAN_API_KEY:-}" ]] && return 0
  [[ -f "$HOME/.qwen/oauth_creds.json" ]] && return 0
  return 1
}

check_freebuff() {
  [[ -f "$HOME/.config/manicode/credentials.json" ]] && return 0
  return 1
}

# ── Agent status detection ────────────────────────────────────────────────
agent_status() {
  local agent="$1"
  case "$agent" in
    opencode)
      if [[ -n "${OPENAI_API_KEY:-}" ]]; then echo "✅ OPENAI_API_KEY detected"
      else echo "❌ OPENAI_API_KEY missing"; fi
      ;;
    copilot)
      if check_gh_token; then echo "✅ GitHub auth detected"
      else echo "❌ GITHUB_TOKEN / gh auth missing"; fi
      ;;
    hermes)
      if [[ -n "${OPENROUTER_API_KEY:-}" ]]; then echo "✅ OPENROUTER_API_KEY detected"
      else echo "❌ OPENROUTER_API_KEY missing"; fi
      ;;
    ollama)
      if check_ollama; then echo "✅ Ollama reachable"
      else echo "❌ Ollama not reachable"; fi
      ;;
    claude)
      if [[ -n "${ANTHROPIC_API_KEY:-}" ]]; then echo "✅ ANTHROPIC_API_KEY detected"
      else echo "❌ ANTHROPIC_API_KEY missing"; fi
      ;;
    vibe)
      if [[ -n "${MISTRAL_API_KEY:-}" ]]; then echo "✅ MISTRAL_API_KEY detected"
      else echo "⚠️  MISTRAL_API_KEY not set (vibe can log in interactively)"; fi
      ;;
    devin)
      if [[ -n "${DEVIN_API_KEY:-}" ]]; then echo "✅ DEVIN_API_KEY detected"
      else echo "⚠️  DEVIN_API_KEY not set (devin login happens at runtime)"; fi
      ;;
    openhands)
      if [[ -f "$HOME/.openhands/agent_settings.json" ]]; then echo "✅ OpenHands settings found"
      else echo "⚠️  no ~/.openhands/agent_settings.json (openhands will prompt)"; fi
      ;;
    freepi)
      if [[ -f "$HOME/.freepi/config.json" || -f "$HOME/.config/freepi/config.json" ]]; then echo "✅ Freepi session found"
      else echo "⚠️  no Freepi session (sign-in happens on first run)"; fi
      ;;
    qwen)
      if [[ -f "$HOME/.qwen/oauth_creds.json" ]]; then echo "✅ Qwen OAuth credentials found"
      elif [[ -n "${DASHSCOPE_API_KEY:-}" || -n "${BAILIAN_CODING_PLAN_API_KEY:-}" ]]; then echo "✅ Qwen API key detected"
      else echo "❌ Qwen auth missing"; fi
      ;;
    codex)
      if [[ -n "${CODEX_API_KEY:-}" || -n "${OPENAI_API_KEY:-}" ]]; then echo "✅ CODEX/OPENAI_API_KEY detected"
      else echo "❌ CODEX_API_KEY or OPENAI_API_KEY missing"; fi
      ;;
    freebuff)
      if check_freebuff; then echo "✅ freebuff credentials found (interactive TUI)"
      else echo "❌ freebuff credentials missing"; fi
      ;;
  esac
}

# ── Banner ─────────────────────────────────────────────────────────────────
print_banner() {
  echo ""
  echo "${TTY_BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${TTY_RESET}"
  echo "${TTY_BOLD}  sandbox-agents installer${TTY_RESET}"
  echo "${TTY_BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${TTY_RESET}"
  echo ""
  echo "This installer will:"
  echo "  • Clone or update sandbox-agents repo"
  echo "  • Install sandbox-* commands in $INSTALL_BIN_DIR"
  echo "  • Verify Docker and agent credentials"
  echo "  • Optionally prompt for missing API keys"
  echo "  • Build the Docker image"
  echo ""
  read -r -p "Press Enter to continue or Ctrl+C to cancel... " || true
}

# ── Prerequisites ──────────────────────────────────────────────────────────
check_base_requirements() {
  local missing=()
  command_exists bash  || missing+=("bash")
  command_exists git   || missing+=("git")
  command_exists curl  || missing+=("curl")

  if [[ ${#missing[@]} -gt 0 ]]; then
    die "Missing required tools: ${missing[*]}"
  fi
  ok "bash, git, curl available"

  if check_docker; then
    ok "Docker is running"
  else
    warn "Docker is not ready. Install will continue, but sandbox won't run until Docker works."
    if [[ "$(uname -s)" == "Darwin" ]]; then
      info "On macOS: install Docker Desktop from https://docker.com/products/docker-desktop"
    else
      info "On Linux: install Docker Engine from https://docs.docker.com/engine/install/"
    fi
  fi
}

# ── Clone / update repo ───────────────────────────────────────────────────
install_repo() {
  ensure_dir "$(dirname "$INSTALL_ROOT")"

  if [[ -d "$INSTALL_ROOT/.git" ]]; then
    info "Updating existing sandbox-agents repo in $INSTALL_ROOT"
    git -C "$INSTALL_ROOT" fetch --all --tags 2>/dev/null || true
    git -C "$INSTALL_ROOT" pull --ff-only 2>/dev/null || warn "Could not pull — may have local changes"
    ok "Repo updated"
  else
    info "Cloning sandbox-agents into $INSTALL_ROOT"
    git clone "$REPO_URL" "$INSTALL_ROOT"
    ok "Repo cloned"
  fi
}

# ── PATH setup ─────────────────────────────────────────────────────────────
detect_shell_rc() {
  if [[ -n "${ZSH_VERSION:-}" || "${SHELL:-}" == *zsh ]]; then
    echo "$HOME/.zshrc"
  elif [[ -n "${BASH_VERSION:-}" || "${SHELL:-}" == *bash ]]; then
    echo "$HOME/.bashrc"
  else
    echo "$HOME/.profile"
  fi
}

ensure_path_setup() {
  ensure_dir "$INSTALL_BIN_DIR"

  case ":$PATH:" in
    *":$INSTALL_BIN_DIR:"*)
      ok "$INSTALL_BIN_DIR already in PATH"
      return 0
      ;;
  esac

  warn "$INSTALL_BIN_DIR is not in your PATH"
  if confirm "Add it to your shell config automatically?" "Y"; then
    local rc
    rc="$(detect_shell_rc)"
    touch "$rc" 2>/dev/null || true
    if ! grep -Fq "$INSTALL_BIN_DIR" "$rc" 2>/dev/null; then
      printf '\nexport PATH="%s:$PATH"\n' "$INSTALL_BIN_DIR" >> "$rc"
      ok "Added PATH line to $rc"
      warn "Restart your shell or run: export PATH=\"$INSTALL_BIN_DIR:\$PATH\""
    else
      ok "PATH line already present in $rc"
    fi
  else
    warn "Add this manually:"
    echo "  export PATH=\"$INSTALL_BIN_DIR:\$PATH\""
  fi
}

# ── Agent menu ─────────────────────────────────────────────────────────────
ALL_AGENTS=(opencode copilot claude qwen codex vibe devin openhands agy hermes ollama freebuff freepi)

print_agent_menu() {
  echo ""
  echo "${TTY_BOLD}Select agents to install:${TTY_RESET}"
  echo ""
  echo "  [1] opencode   $(agent_status opencode)"
  echo "  [2] copilot    $(agent_status copilot)"
  echo "  [3] hermes     $(agent_status hermes)"
  echo "  [4] ollama     $(agent_status ollama)"
  echo "  [5] claude     $(agent_status claude)"
  echo "  [6] vibe       $(agent_status vibe)"
  echo "  [7] devin      $(agent_status devin)"
  echo "  [8] openhands  $(agent_status openhands)"
  echo "  [9] qwen       $(agent_status qwen)"
  echo "  [c] codex      $(agent_status codex)"
  echo "  [f] freebuff   $(agent_status freebuff)"
  echo "  [p] freepi     $(agent_status freepi)"
  echo ""
  echo "  Also available:"
  echo "  [a] sandbox-agent    interactive menu"
  echo "  [s] sandbox-shell    interactive shell"
  echo "  [*] all agents"
  echo ""
  echo "Examples: 1,2,7   *   Enter = menu+shell only"
}

SELECTED_AGENTS=()

parse_selection() {
  local raw="$1"
  SELECTED_AGENTS=()

  # Default: just menu + shell (no agent wrappers)
  if [[ -z "$raw" ]]; then
    return 0
  fi

  raw="${raw// /}"
  local IFS=','
  local tokens
  read -r -a tokens <<< "$raw"

  local token
  for token in "${tokens[@]}"; do
    case "$token" in
      1) SELECTED_AGENTS+=("opencode") ;;
      2) SELECTED_AGENTS+=("copilot") ;;
      3) SELECTED_AGENTS+=("hermes") ;;
      4) SELECTED_AGENTS+=("ollama") ;;
      5) SELECTED_AGENTS+=("claude") ;;
      6) SELECTED_AGENTS+=("vibe") ;;
      7) SELECTED_AGENTS+=("devin") ;;
      8) SELECTED_AGENTS+=("openhands") ;;
      9) SELECTED_AGENTS+=("qwen") ;;
      c) SELECTED_AGENTS+=("codex") ;;
      f) SELECTED_AGENTS+=("freebuff") ;;
      p) SELECTED_AGENTS+=("freepi") ;;
      a|s) ;;  # always installed, skip
      \*)
        SELECTED_AGENTS=("${ALL_AGENTS[@]}")
        break
        ;;
      *)
        warn "Ignoring unknown option: $token"
        ;;
    esac
  done

  # Deduplicate
  local deduped=() seen=":"
  local agent
  for agent in "${SELECTED_AGENTS[@]}"; do
    if [[ "$seen" != *":$agent:"* ]]; then
      deduped+=("$agent")
      seen="${seen}${agent}:"
    fi
  done
  SELECTED_AGENTS=("${deduped[@]+"${deduped[@]}"}")
}

# ── Per-agent configuration ───────────────────────────────────────────────
configure_agent() {
  local agent="$1"
  local value=""

  case "$agent" in
    opencode)
      if [[ -z "${OPENAI_API_KEY:-}" ]]; then
        if confirm "OPENAI_API_KEY missing. Enter it now?" "Y"; then
          prompt_secret value "OPENAI_API_KEY"
          if [[ -n "$value" ]]; then
            export OPENAI_API_KEY="$value"
            save_env_var OPENAI_API_KEY "$value"
            ok "Saved OPENAI_API_KEY"
          fi
        fi
      fi
      ;;
    copilot)
      if ! check_gh_token; then
        warn "Copilot needs GitHub auth"
        if command_exists gh; then
          info "Run 'gh auth login' later to enable Copilot"
        fi
        if confirm "Set GITHUB_TOKEN manually?" "N"; then
          prompt_secret value "GITHUB_TOKEN"
          if [[ -n "$value" ]]; then
            export GITHUB_TOKEN="$value"
            save_env_var GITHUB_TOKEN "$value"
            ok "Saved GITHUB_TOKEN"
          fi
        fi
      fi
      ;;
    hermes)
      if [[ -z "${OPENROUTER_API_KEY:-}" ]]; then
        if confirm "OPENROUTER_API_KEY missing. Enter it now?" "Y"; then
          prompt_secret value "OPENROUTER_API_KEY"
          if [[ -n "$value" ]]; then
            export OPENROUTER_API_KEY="$value"
            save_env_var OPENROUTER_API_KEY "$value"
            ok "Saved OPENROUTER_API_KEY"
          fi
        fi
      fi
      ;;
    ollama)
      if ! check_ollama; then
        warn "Ollama is not reachable at ${OLLAMA_HOST:-http://localhost:11434}"
        info "Start it with: ollama serve"
        info "Pull a model:  ollama pull qwen3"
      fi
      if [[ -z "${OLLAMA_HOST:-}" ]]; then
        prompt_value value "OLLAMA_HOST" "http://host.docker.internal:11434"
        if [[ -n "$value" ]]; then
          export OLLAMA_HOST="$value"
          save_env_var OLLAMA_HOST "$value"
          ok "Saved OLLAMA_HOST"
        fi
      fi
      ;;
    claude)
      if [[ -z "${ANTHROPIC_API_KEY:-}" ]]; then
        if confirm "ANTHROPIC_API_KEY missing. Enter it now?" "Y"; then
          prompt_secret value "ANTHROPIC_API_KEY"
          if [[ -n "$value" ]]; then
            export ANTHROPIC_API_KEY="$value"
            save_env_var ANTHROPIC_API_KEY "$value"
            ok "Saved ANTHROPIC_API_KEY"
          fi
        fi
      fi
      ;;
    vibe)
      if [[ -z "${MISTRAL_API_KEY:-}" ]]; then
        info "Vibe can sign in interactively with 'vibe --setup', or take MISTRAL_API_KEY."
        if confirm "Set MISTRAL_API_KEY now?" "N"; then
          prompt_secret value "MISTRAL_API_KEY"
          if [[ -n "$value" ]]; then
            export MISTRAL_API_KEY="$value"
            save_env_var MISTRAL_API_KEY "$value"
            ok "Saved MISTRAL_API_KEY"
          fi
        fi
      fi
      ;;
    devin)
      if [[ -z "${DEVIN_API_KEY:-}" ]]; then
        info "Devin CLI authenticates on first run; DEVIN_API_KEY is optional for automation."
      fi
      ;;
    agy)
      if [[ -n "${GEMINI_API_KEY:-}" ]]; then echo "✅ GEMINI_API_KEY detected"
      else echo "⚠️  GEMINI_API_KEY not set (agy falls back to keyring/browser login)"; fi
      ;;
    openhands)
      if [[ ! -f "$HOME/.openhands/agent_settings.json" ]]; then
        info "OpenHands reads its LLM settings from ~/.openhands/agent_settings.json on first run."
      fi
      ;;
    freepi)
      info "Freepi is interactive: it signs in on first run inside the container."
      ;;
    qwen)
      if [[ -f "$HOME/.qwen/oauth_creds.json" ]]; then
        ok "Qwen OAuth credentials already present"
      elif [[ -z "${DASHSCOPE_API_KEY:-}" && -z "${BAILIAN_CODING_PLAN_API_KEY:-}" ]]; then
        warn "Qwen auth missing"
        if confirm "Set DASHSCOPE_API_KEY now?" "Y"; then
          prompt_secret value "DASHSCOPE_API_KEY"
          if [[ -n "$value" ]]; then
            export DASHSCOPE_API_KEY="$value"
            save_env_var DASHSCOPE_API_KEY "$value"
            ok "Saved DASHSCOPE_API_KEY"
          fi
        else
          info "You can also run 'qwen auth' on the host later"
        fi
      fi
      ;;
    codex)
      if [[ -z "${CODEX_API_KEY:-}" && -z "${OPENAI_API_KEY:-}" ]]; then
        if confirm "CODEX_API_KEY missing. Enter it now?" "Y"; then
          prompt_secret value "CODEX_API_KEY"
          if [[ -n "$value" ]]; then
            export CODEX_API_KEY="$value"
            save_env_var CODEX_API_KEY "$value"
            ok "Saved CODEX_API_KEY"
          fi
        fi
      fi
      ;;
    freebuff)
      if check_freebuff; then
        ok "freebuff credentials found on host"
        info "freebuff is interactive only: use 'sandbox-freebuff' to open its TUI"
      else
        warn "freebuff credentials not found"
        info "Run 'freebuff login' on the host to enable the interactive TUI."
        info "For non-interactive tasks use opencode, copilot, claude, qwen, codex, hermes or ollama."
      fi
      ;;
  esac
}

# ── Install wrappers ──────────────────────────────────────────────────────
install_wrappers() {
  ensure_dir "$INSTALL_BIN_DIR"

  # Always install these three
  local always=(sandbox-agents sandbox-agent sandbox-shell)
  local wrappers=("${always[@]}")

  # Add selected agent wrappers
  local agent
  for agent in "${SELECTED_AGENTS[@]+"${SELECTED_AGENTS[@]}"}"; do
    wrappers+=("sandbox-$agent")
  done

  local name
  for name in "${wrappers[@]}"; do
    if [[ -f "$INSTALL_ROOT/bin/$name" ]]; then
      ln -snf "$INSTALL_ROOT/bin/$name" "$INSTALL_BIN_DIR/$name"
      chmod +x "$INSTALL_ROOT/bin/$name" 2>/dev/null || true
      ok "Installed $name → $INSTALL_ROOT/bin/$name"
    else
      warn "Wrapper missing in repo: bin/$name"
    fi
  done
}

# ── Build Docker image ────────────────────────────────────────────────────
build_image() {
  if ! check_docker; then
    warn "Skipping Docker build — Docker is not running"
    return 0
  fi

  # Check if image already exists
  if docker image inspect "$IMAGE_NAME" >/dev/null 2>&1; then
    if ! confirm "Docker image $IMAGE_NAME already exists. Rebuild?" "N"; then
      ok "Using existing Docker image"
      return 0
    fi
  fi

  info "Building Docker image: $IMAGE_NAME"
  info "This may take a few minutes on first build..."
  if docker build -t "$IMAGE_NAME" "$INSTALL_ROOT"; then
    ok "Docker image built: $IMAGE_NAME"
  else
    err "Docker build failed"
    warn "Fix the issue and rebuild later: docker build -t $IMAGE_NAME $INSTALL_ROOT"
  fi
}

# ── Final report ──────────────────────────────────────────────────────────
final_report() {
  echo ""
  echo "${TTY_BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${TTY_RESET}"
  echo "${TTY_BOLD}  Installation complete${TTY_RESET}"
  echo "${TTY_BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${TTY_RESET}"
  echo ""

  echo "Installed commands:"
  local cmd
  for cmd in sandbox-agents sandbox-agent sandbox-shell; do
    if [[ -L "$INSTALL_BIN_DIR/$cmd" || -x "$INSTALL_BIN_DIR/$cmd" ]]; then
      echo "  ✅ $cmd"
    fi
  done
  for agent in "${SELECTED_AGENTS[@]+"${SELECTED_AGENTS[@]}"}"; do
    if [[ -L "$INSTALL_BIN_DIR/sandbox-$agent" || -x "$INSTALL_BIN_DIR/sandbox-$agent" ]]; then
      echo "  ✅ sandbox-$agent"
    fi
  done

  echo ""
  echo "Agent readiness:"
  for agent in "${SELECTED_AGENTS[@]+"${SELECTED_AGENTS[@]}"}"; do
    echo "  $agent  $(agent_status "$agent")"
  done

  echo ""
  echo "Config saved to: $ENV_FILE"
  echo ""

  # Check if PATH needs refresh
  case ":$PATH:" in
    *":$INSTALL_BIN_DIR:"*)
      ;;
    *)
      warn "Run this to activate in current shell:"
      echo "  export PATH=\"$INSTALL_BIN_DIR:\$PATH\""
      echo ""
      ;;
  esac

  echo "Quick start:"
  echo "  sandbox-agent                    # interactive menu"
  echo "  TASK='Fix bug' sandbox-opencode  # run a task with OpenCode"
  echo "  TASK='Add tests' sandbox-qwen    # run a task with Qwen"
  echo ""
}

# ── Uninstall ──────────────────────────────────────────────────────────────
uninstall() {
  info "Uninstalling sandbox-agents..."

  local name
  for name in sandbox-agents sandbox-agent sandbox-shell; do
    if [[ -L "$INSTALL_BIN_DIR/$name" ]]; then
      rm -f "$INSTALL_BIN_DIR/$name"
      ok "Removed $name"
    fi
  done
  for agent in "${ALL_AGENTS[@]}"; do
    if [[ -L "$INSTALL_BIN_DIR/sandbox-$agent" ]]; then
      rm -f "$INSTALL_BIN_DIR/sandbox-$agent"
      ok "Removed sandbox-$agent"
    fi
  done

  if [[ -d "$INSTALL_ROOT" ]]; then
    if confirm "Remove repo at $INSTALL_ROOT?" "N"; then
      rm -rf "$INSTALL_ROOT"
      ok "Removed $INSTALL_ROOT"
    fi
  fi

  if [[ -f "$ENV_FILE" ]]; then
    warn "Config file kept: $ENV_FILE"
    warn "Remove manually if desired: rm -f $ENV_FILE"
  fi

  ok "Uninstall complete"
}

# ── Main ───────────────────────────────────────────────────────────────────
main() {
  # Handle --uninstall flag
  if [[ "${1:-}" == "--uninstall" ]]; then
    uninstall
    exit 0
  fi

  # Handle --help flag
  if [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]]; then
    echo "Usage: bash install.sh [--uninstall|--help]"
    echo ""
    echo "Interactive installer for sandbox-agents."
    echo "Clones repo, installs wrappers, verifies agents, builds Docker image."
    exit 0
  fi

  # Step 1: Banner + welcome
  print_banner

  # Step 2: Load existing config
  ensure_dir "$CONFIG_DIR"
  load_env_file

  # Step 3: Check prerequisites
  check_base_requirements

  # Step 4: Clone/update repo
  install_repo

  # Step 5: PATH setup
  ensure_path_setup

  # Step 6: Agent selection menu
  print_agent_menu
  local selection=""
  read -r -p "Choose agents: " selection || true
  parse_selection "$selection"

  # Step 7: Configure selected agents (prompt for missing keys)
  if [[ ${#SELECTED_AGENTS[@]} -gt 0 ]]; then
    echo ""
    info "Configuring selected agents..."
    local agent
    for agent in "${SELECTED_AGENTS[@]+"${SELECTED_AGENTS[@]}"}"; do
      echo ""
      info "Agent: $agent — $(agent_status "$agent")"
      configure_agent "$agent"
    done
  fi

  # Step 8: Install wrapper symlinks
  echo ""
  info "Installing wrapper commands..."
  install_wrappers

  # Step 9: Build Docker image
  echo ""
  build_image

  # Step 10: Final report
  final_report
}

main "$@"
