#!/usr/bin/env bash
# Lanza el contenedor sandbox. WORKSPACE = repo a montar en /workspace (por defecto: cwd).
set -euo pipefail

SANDBOX_ROOT="$(cd "$(dirname "$0")/.." && pwd)"

# Auto-load persisted config from installer
SANDBOX_ENV_FILE="${XDG_CONFIG_HOME:-$HOME/.config}/sandbox-agents/env"
if [[ -f "$SANDBOX_ENV_FILE" ]]; then
	set -a
	# shellcheck source=/dev/null
	source "$SANDBOX_ENV_FILE"
	set +a
fi

WORKSPACE="${WORKSPACE:-$(pwd)}"
WORKSPACE="$(cd "$WORKSPACE" && pwd)"

IMAGE="${IMAGE:-sandbox-agents:latest}"
CONTAINER_NAME="${CONTAINER_NAME:-sandbox-agents}"
GITHUB_TOKEN_FILE="${GITHUB_TOKEN_FILE:-$SANDBOX_ROOT/githubtoken}"
if [[ "$GITHUB_TOKEN_FILE" != /* ]]; then
	GITHUB_TOKEN_FILE="$SANDBOX_ROOT/$GITHUB_TOKEN_FILE"
fi
# The private key is never shipped to the container unless the operator opts in
# explicitly (repos that still push over SSH). Default: HTTPS + token only.
SANDBOX_SSH_KEY="${SANDBOX_SSH_KEY:-}"
SSH_KEY="${SSH_KEY:-$HOME/.ssh/id_rsa}"
# The GitHub token is handed over as a read-only file mount, never as -e, so it
# does not appear in `docker inspect` or in the host process argument list.
TOKEN_FILE="${SANDBOX_TOKEN_FILE:-${XDG_CONFIG_HOME:-$HOME/.config}/sandbox-agents/github_token}"
AUTH_JSON="${AUTH_JSON:-$HOME/.local/share/opencode/auth.json}"
QWEN_AUTH_DIR="${QWEN_AUTH_DIR:-$HOME/.qwen}"
FREEBUFF_CREDS="${FREEBUFF_CREDS:-$HOME/.config/manicode/credentials.json}"
VIBE_CONFIG="${VIBE_CONFIG:-$HOME/.vibe/config.toml}"
FREEPI_DIR="${FREEPI_DIR:-$HOME/.free-pi}"
OPENHANDS_DIR="${OPENHANDS_DIR:-$HOME/.openhands}"
AGY_CONFIG_DIR="${AGY_CONFIG_DIR:-$HOME/.gemini/antigravity-cli}"

SCRIPTS_VOL=(-v "$SANDBOX_ROOT/scripts:/opt/sandbox/scripts:ro")

check_docker() {
	command -v docker >/dev/null 2>&1 || {
		echo "Error: Docker no está instalado o no está en PATH"
		exit 1
	}
	docker info >/dev/null 2>&1 || {
		echo "Error: el daemon de Docker no responde"
		exit 1
	}
}

# Token GitHub (orden): GITHUB_TOKEN → gh auth token → archivo GITHUB_TOKEN_FILE
authenticate_github() {
	unset RESOLVED_GITHUB_TOKEN
	if [[ -n "${GITHUB_TOKEN:-}" ]]; then
		RESOLVED_GITHUB_TOKEN="$(printf '%s' "$GITHUB_TOKEN" | tr -d '\n\r')"
		return 0
	fi
	if command -v gh >/dev/null 2>&1; then
		local t
		t="$(gh auth token 2>/dev/null | tr -d '\n\r')" || true
		if [[ -n "$t" ]]; then
			RESOLVED_GITHUB_TOKEN="$t"
			return 0
		fi
	fi
	if [[ -f "$GITHUB_TOKEN_FILE" ]]; then
		RESOLVED_GITHUB_TOKEN="$(tr -d '\n\r' <"$GITHUB_TOKEN_FILE")"
		if [[ -n "$RESOLVED_GITHUB_TOKEN" ]]; then
			return 0
		fi
	fi
	echo "Error: sin token GitHub. Exporta GITHUB_TOKEN, ejecuta \`gh auth login\`, o crea el archivo $GITHUB_TOKEN_FILE" >&2
	return 1
}

require_openai() {
	[[ -n "${OPENAI_API_KEY:-}" ]] || {
		echo "Warning: exporta OPENAI_API_KEY en el host (necesario para OpenCode)"
		#exit 1
	}
}

maybe_require_openai_for_runner() {
	local r="${RUNNER:-opencode}"
	r="$(printf '%s' "$r" | tr '[:upper:]' '[:lower:]')"
	if [[ "$r" == "copilot" || "$r" == "gh-copilot" || "$r" == "github-copilot" ]]; then
		return 0
	fi
	require_openai
}

# write_token_file <token>
# Persists the resolved token with owner-only permissions so it can be mounted
# read-only into the container instead of being passed as an environment value.
write_token_file() {
	local token="$1"
	[[ -n "$token" ]] || return 1
	mkdir -p "$(dirname "$TOKEN_FILE")"
	( umask 077; printf '%s' "$token" > "$TOKEN_FILE" )
	chmod 600 "$TOKEN_FILE"
}

run_interactive() {
	authenticate_github || exit 1
	local -a auth=()
	local -a qwen_auth=()
	local -a freebuff_auth=()
	local -a vibe_auth=()
	local -a freepi_auth=()
	local -a openhands_auth=()
	local -a agy_auth=()
	local -a secret_mounts=()
	local -a cmd=("$@")
	if [[ ${#cmd[@]} -eq 0 ]]; then
		cmd=(bash)
	fi
	if [[ -f "$AUTH_JSON" ]]; then
		auth=(-v "$AUTH_JSON:/home/opencode/.local/share/opencode/auth.json:ro")
	fi
	if [[ -d "$QWEN_AUTH_DIR" ]]; then
		qwen_auth=(-v "$QWEN_AUTH_DIR:/home/opencode/.qwen:ro")
	fi
	if [[ -f "$FREEBUFF_CREDS" ]]; then
		freebuff_auth=(-v "$FREEBUFF_CREDS:/home/opencode/.config/manicode/credentials.json:ro")
	fi
	if [[ -f "$VIBE_CONFIG" ]]; then
		vibe_auth=(-v "$VIBE_CONFIG:/home/opencode/.vibe/config.toml:ro")
	fi
	if [[ -d "$FREEPI_DIR" ]]; then
		freepi_auth=(-v "$FREEPI_DIR:/home/opencode/.free-pi:ro")
	fi
	if [[ -d "$OPENHANDS_DIR" ]]; then
		openhands_auth=(-v "$OPENHANDS_DIR:/home/opencode/.openhands:ro")
	fi
	if [[ -d "$AGY_CONFIG_DIR" ]]; then
		agy_auth=(-v "$AGY_CONFIG_DIR:/home/opencode/.gemini/antigravity-cli:ro")
	fi
	if write_token_file "$RESOLVED_GITHUB_TOKEN"; then
		secret_mounts+=(-v "$TOKEN_FILE:/run/secrets/github_token:ro")
	fi
	if [[ -n "$SANDBOX_SSH_KEY" ]] && [[ -f "$SSH_KEY" ]]; then
		secret_mounts+=(-v "$SSH_KEY:/run/secrets/ssh_private_key:ro")
	fi
	exec docker run --rm -it \
		--name "$CONTAINER_NAME" \
		--cap-drop=ALL \
		--security-opt=no-new-privileges:true \
		--pids-limit=512 \
		--memory=4g \
		--cpus=2 \
		-e OPENAI_API_KEY="${OPENAI_API_KEY:-}" \
		-e OPENROUTER_API_KEY="${OPENROUTER_API_KEY:-}" \
		-e CURSOR_API_KEY="${CURSOR_API_KEY:-}" \
		-e ANTHROPIC_API_KEY="${ANTHROPIC_API_KEY:-}" \
		-e CODEX_API_KEY="${CODEX_API_KEY:-}" \
		-e DASHSCOPE_API_KEY="${DASHSCOPE_API_KEY:-}" \
		-e MISTRAL_API_KEY="${MISTRAL_API_KEY:-}" \
		-e DEVIN_API_KEY="${DEVIN_API_KEY:-}" \
		-e LLM_API_KEY="${LLM_API_KEY:-}" \
		-e GEMINI_API_KEY="${GEMINI_API_KEY:-}" \
		-e BAILIAN_CODING_PLAN_API_KEY="${BAILIAN_CODING_PLAN_API_KEY:-}" \
		-e OLLAMA_HOST="${OLLAMA_HOST:-http://host.docker.internal:11434}" \
		-e GIT_USER_NAME="${GIT_USER_NAME:-agent}" \
		-e GIT_USER_EMAIL="${GIT_USER_EMAIL:-yourmail@gmail.com}" \
		"${auth[@]}" \
		"${qwen_auth[@]}" \
		"${freebuff_auth[@]}" \
		"${vibe_auth[@]}" \
		"${freepi_auth[@]}" \
		"${openhands_auth[@]}" \
		"${agy_auth[@]}" \
		"${secret_mounts[@]}" \
		"${SCRIPTS_VOL[@]}" \
		-v "$WORKSPACE:/workspace" \
		-w /workspace \
		"$IMAGE" \
		"${cmd[@]}"
}

run_agent_task() {
	authenticate_github || exit 1
	# For OpenCode, only warn if there is neither a key nor a mounted auth.json.
	if [[ -n "${OPENCODE_KEY:-}" ]] || [[ "${RUNNER:-opencode}" == "copilot" || "${RUNNER:-opencode}" == "gh-copilot" ]]; then
		: # OK — using explicit key or copilot
	elif [[ ! -f "$AUTH_JSON" && -z "${OPENAI_API_KEY:-}" ]]; then
		echo "Warning: no OPENAI_API_KEY and no OpenCode auth.json. OpenCode may fail;" >&2
		echo "         export OPENAI_API_KEY or run 'opencode auth login' on the host." >&2
	fi
	local -a auth=()
	local -a qwen_auth=()
	local -a freebuff_auth=()
	local -a vibe_auth=()
	local -a freepi_auth=()
	local -a openhands_auth=()
	local -a agy_auth=()
	local -a secret_mounts=()
	if [[ -f "$AUTH_JSON" ]]; then
		auth=(-v "$AUTH_JSON:/home/opencode/.local/share/opencode/auth.json:ro")
	fi
	if [[ -d "$QWEN_AUTH_DIR" ]]; then
		qwen_auth=(-v "$QWEN_AUTH_DIR:/home/opencode/.qwen:ro")
	fi
	if [[ -f "$FREEBUFF_CREDS" ]]; then
		freebuff_auth=(-v "$FREEBUFF_CREDS:/home/opencode/.config/manicode/credentials.json:ro")
	fi
	if [[ -f "$VIBE_CONFIG" ]]; then
		vibe_auth=(-v "$VIBE_CONFIG:/home/opencode/.vibe/config.toml:ro")
	fi
	if [[ -d "$FREEPI_DIR" ]]; then
		freepi_auth=(-v "$FREEPI_DIR:/home/opencode/.free-pi:ro")
	fi
	if [[ -d "$OPENHANDS_DIR" ]]; then
		openhands_auth=(-v "$OPENHANDS_DIR:/home/opencode/.openhands:ro")
	fi
	if [[ -d "$AGY_CONFIG_DIR" ]]; then
		agy_auth=(-v "$AGY_CONFIG_DIR:/home/opencode/.gemini/antigravity-cli:ro")
	fi
	if write_token_file "$RESOLVED_GITHUB_TOKEN"; then
		secret_mounts+=(-v "$TOKEN_FILE:/run/secrets/github_token:ro")
	fi
	if [[ -n "$SANDBOX_SSH_KEY" ]] && [[ -f "$SSH_KEY" ]]; then
		secret_mounts+=(-v "$SSH_KEY:/run/secrets/ssh_private_key:ro")
	fi
	exec docker run --rm -t \
		--name "${CONTAINER_NAME}-task" \
		--cap-drop=ALL \
		--security-opt=no-new-privileges:true \
		--pids-limit=512 \
		--memory=4g \
		--cpus=2 \
		-e OPENCODE_KEY="${OPENCODE_KEY:-}" \
		-e OPENAI_API_KEY="${OPENAI_API_KEY:-}" \
		-e OPENROUTER_API_KEY="${OPENROUTER_API_KEY:-}" \
		-e ANTHROPIC_API_KEY="${ANTHROPIC_API_KEY:-}" \
		-e CODEX_API_KEY="${CODEX_API_KEY:-}" \
		-e DASHSCOPE_API_KEY="${DASHSCOPE_API_KEY:-}" \
		-e MISTRAL_API_KEY="${MISTRAL_API_KEY:-}" \
		-e DEVIN_API_KEY="${DEVIN_API_KEY:-}" \
		-e LLM_API_KEY="${LLM_API_KEY:-}" \
		-e GEMINI_API_KEY="${GEMINI_API_KEY:-}" \
		-e BAILIAN_CODING_PLAN_API_KEY="${BAILIAN_CODING_PLAN_API_KEY:-}" \
		-e OLLAMA_HOST="${OLLAMA_HOST:-http://host.docker.internal:11434}" \
		-e GIT_USER_NAME="${GIT_USER_NAME:-agent}" \
		-e GIT_USER_EMAIL="${GIT_USER_EMAIL:-agent.mendoza@gmail.com}" \
		-e TASK="$TASK" \
		-e CONTEXT="${CONTEXT:-}" \
		-e RUNNER="${RUNNER:-opencode}" \
		-e SANDBOX_SKIP_BRANCH="${SANDBOX_SKIP_BRANCH:-0}" \
		-e SANDBOX_SKIP_PR="${SANDBOX_SKIP_PR:-0}" \
		-e SANDBOX_MODEL="${SANDBOX_MODEL:-}" \
		-e MODEL="${MODEL:-}" \
		-e COPILOT_MODEL="${COPILOT_MODEL:-}" \
		"${auth[@]}" \
		"${qwen_auth[@]}" \
		"${freebuff_auth[@]}" \
		"${vibe_auth[@]}" \
		"${freepi_auth[@]}" \
		"${openhands_auth[@]}" \
		"${agy_auth[@]}" \
		"${secret_mounts[@]}" \
		"${SCRIPTS_VOL[@]}" \
		-v "$WORKSPACE:/workspace" \
		-w /workspace \
		"$IMAGE" \
		bash /opt/sandbox/scripts/agent-task.sh
}

run_agent_ui() {
	authenticate_github || exit 1
	local -a auth=()
	local -a qwen_auth=()
	local -a freebuff_auth=()
	local -a vibe_auth=()
	local -a freepi_auth=()
	local -a openhands_auth=()
	local -a agy_auth=()
	local -a secret_mounts=()
	if [[ -f "$AUTH_JSON" ]]; then
		auth=(-v "$AUTH_JSON:/home/opencode/.local/share/opencode/auth.json:ro")
	fi
	if [[ -d "$QWEN_AUTH_DIR" ]]; then
		qwen_auth=(-v "$QWEN_AUTH_DIR:/home/opencode/.qwen:ro")
	fi
	if [[ -f "$FREEBUFF_CREDS" ]]; then
		freebuff_auth=(-v "$FREEBUFF_CREDS:/home/opencode/.config/manicode/credentials.json:ro")
	fi
	if [[ -f "$VIBE_CONFIG" ]]; then
		vibe_auth=(-v "$VIBE_CONFIG:/home/opencode/.vibe/config.toml:ro")
	fi
	if [[ -d "$FREEPI_DIR" ]]; then
		freepi_auth=(-v "$FREEPI_DIR:/home/opencode/.free-pi:ro")
	fi
	if [[ -d "$OPENHANDS_DIR" ]]; then
		openhands_auth=(-v "$OPENHANDS_DIR:/home/opencode/.openhands:ro")
	fi
	if [[ -d "$AGY_CONFIG_DIR" ]]; then
		agy_auth=(-v "$AGY_CONFIG_DIR:/home/opencode/.gemini/antigravity-cli:ro")
	fi
	if write_token_file "$RESOLVED_GITHUB_TOKEN"; then
		secret_mounts+=(-v "$TOKEN_FILE:/run/secrets/github_token:ro")
	fi
	if [[ -n "$SANDBOX_SSH_KEY" ]] && [[ -f "$SSH_KEY" ]]; then
		secret_mounts+=(-v "$SSH_KEY:/run/secrets/ssh_private_key:ro")
	fi
	exec docker run --rm -it \
		--name "${CONTAINER_NAME}-ui" \
		--cap-drop=ALL \
		--security-opt=no-new-privileges:true \
		--pids-limit=512 \
		--memory=4g \
		--cpus=2 \
		-e OPENAI_API_KEY="${OPENAI_API_KEY:-}" \
		-e OPENROUTER_API_KEY="${OPENROUTER_API_KEY:-}" \
		-e ANTHROPIC_API_KEY="${ANTHROPIC_API_KEY:-}" \
		-e CODEX_API_KEY="${CODEX_API_KEY:-}" \
		-e DASHSCOPE_API_KEY="${DASHSCOPE_API_KEY:-}" \
		-e MISTRAL_API_KEY="${MISTRAL_API_KEY:-}" \
		-e DEVIN_API_KEY="${DEVIN_API_KEY:-}" \
		-e LLM_API_KEY="${LLM_API_KEY:-}" \
		-e GEMINI_API_KEY="${GEMINI_API_KEY:-}" \
		-e BAILIAN_CODING_PLAN_API_KEY="${BAILIAN_CODING_PLAN_API_KEY:-}" \
		-e OLLAMA_HOST="${OLLAMA_HOST:-http://host.docker.internal:11434}" \
		-e GIT_USER_NAME="${GIT_USER_NAME:-agent}" \
		-e GIT_USER_EMAIL="${GIT_USER_EMAIL:-agent.mendoza@gmail.com}" \
		"${auth[@]}" \
		"${qwen_auth[@]}" \
		"${freebuff_auth[@]}" \
		"${vibe_auth[@]}" \
		"${freepi_auth[@]}" \
		"${openhands_auth[@]}" \
		"${agy_auth[@]}" \
		"${secret_mounts[@]}" \
		"${SCRIPTS_VOL[@]}" \
		-v "$WORKSPACE:/workspace" \
		-w /workspace \
		"$IMAGE" \
		bash /opt/sandbox/scripts/agent-interactive.sh "$@"
}

usage() {
	echo "Uso: $0 run | agent-task | agent-ui"
	echo "  run         Shell interactivo (bash por defecto)"
	echo "  agent-task  Tarea no interactiva (OpenCode/Copilot vía env RUNNER)"
	echo "  agent-ui    Menú: ejecutor, modelo, tarea, rama/PR"
	echo ""
	echo "Token (host): GITHUB_TOKEN → gh auth token → GITHUB_TOKEN_FILE"
	echo "Variables útiles: WORKSPACE, IMAGE, GITHUB_TOKEN_FILE, AUTH_JSON, FREEBUFF_CREDS"
	echo "SSH (opt-in): SANDBOX_SSH_KEY=1 y SSH_KEY=ruta; token: SANDBOX_TOKEN_FILE=ruta"
}

main() {
	check_docker
	local sub="${1:-}"
	shift || true
	case "$sub" in
	run)
		run_interactive "$@"
		;;
	agent-task)
		run_agent_task
		;;
	agent-ui)
		run_agent_ui "$@"
		;;
	-h | --help | help)
		usage
		;;
	*)
		usage
		exit 1
		;;
	esac
}

main "$@"
