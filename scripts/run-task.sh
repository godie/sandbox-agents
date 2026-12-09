#!/usr/bin/env bash
# Ejecuta la tarea con opencode, copilot, hermes, ollama, claude-code, jules, qwen o codex (dentro del contenedor).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/workflow-instructions.sh
source "$SCRIPT_DIR/lib/workflow-instructions.sh"

: "${TASK:?Falta TASK}"

RUNNER="${RUNNER:-opencode}"
export GH_TOKEN="${GITHUB_TOKEN:-${GH_TOKEN:-}}"
export COPILOT_GITHUB_TOKEN="${COPILOT_GITHUB_TOKEN:-$GH_TOKEN}"
export OPENROUTER_API_KEY="${OPENROUTER_API_KEY:-}"
export OLLAMA_HOST="${OLLAMA_HOST:-http://host.docker.internal:11434}"
export ANTHROPIC_API_KEY="${ANTHROPIC_API_KEY:-}"
export GOOGLE_CLOUD_PROJECT="${GOOGLE_CLOUD_PROJECT:-}"
export CODEX_API_KEY="${CODEX_API_KEY:-}"
export DASHSCOPE_API_KEY="${DASHSCOPE_API_KEY:-}"
export BAILIAN_CODING_PLAN_API_KEY="${BAILIAN_CODING_PLAN_API_KEY:-}"

SANDBOX_SKIP_BRANCH="${SANDBOX_SKIP_BRANCH:-0}"
SANDBOX_SKIP_PR="${SANDBOX_SKIP_PR:-0}"
MODEL="${SANDBOX_MODEL:-${MODEL:-}}"
CONTEXT="${CONTEXT:-}"
if [[ -z "$MODEL" && -n "${COPILOT_MODEL:-}" ]] && [[ "$(printf '%s' "${RUNNER:-opencode}" | tr '[:upper:]' '[:lower:]')" == "copilot" ]]; then
	MODEL="$COPILOT_MODEL"
fi

cd /workspace

if ! git rev-parse --git-dir >/dev/null 2>&1; then
	echo "Error: /workspace no es un repositorio git."
	exit 1
fi

REMOTE_URL="$(git remote get-url origin 2>/dev/null || true)"
if [[ -z "$REMOTE_URL" ]]; then
	echo "Error: no hay remote 'origin'."
	exit 1
fi

BRANCH_NOW="$(git branch --show-current 2>/dev/null || echo "(detached)")"

PROMPT="$(cat <<EOF
You are in a coding agent sandbox. Working directory: /workspace.
Git remote origin: ${REMOTE_URL}
Current branch: ${BRANCH_NOW}

## Task
${TASK}
EOF
)"

if [[ -n "$CONTEXT" ]]; then
	PROMPT+="$(cat <<EOF

## Extra context
${CONTEXT}
EOF
)"
fi

PROMPT+=$'\n\n'
PROMPT+="$(workflow_instructions)"

run_opencode() {
	local -a args=(run)
	if [[ -n "$MODEL" ]]; then
		args+=(-m "$MODEL")
	fi
	args+=("$PROMPT")
	exec opencode "${args[@]}"
}

run_copilot() {
	command -v copilot >/dev/null 2>&1 || {
		echo "Error: 'copilot' no está en PATH."
		exit 1
	}
	local -a cargs=(
		-p "$PROMPT"
		-s
		--no-ask-user
		--allow-tool='shell(git:*),shell(gh:*),write,read'
	)
	if [[ -n "$MODEL" ]]; then
		cargs+=(--model="$MODEL")
	fi
	exec copilot "${cargs[@]}"
}

run_hermes() {
	[[ -n "$OPENROUTER_API_KEY" ]] || {
		echo "Error: se requiere OPENROUTER_API_KEY para usar Hermes."
		exit 1
	}
	command -v curl >/dev/null 2>&1 || {
		echo "Error: 'curl' no está instalado."
		exit 1
	}
	command -v jq >/dev/null 2>&1 || {
		echo "Error: 'jq' no está instalado."
		exit 1
	}
	
	local model="${MODEL:-openrouter/nousresearch/hermes-3-llama-3.1-405b}"
	local prompt="${1:-$PROMPT}"
	
	# Prepare the conversation
	local json_payload
	json_payload=$(jq -n \
		--arg model "$model" \
		--arg prompt "$prompt" \
		'{
			"model": $model,
			"messages": [
				{"role": "system", "content": "You are a helpful coding assistant. You can use git and gh commands."},
				{"role": "user", "content": $prompt}
			],
			"temperature": 0.7,
			"max_tokens": 8192
		}')
	
	echo "🤖 Consultando a Hermes ($model)..."
	echo ""
	
	local response
	response=$(curl -s -X POST "https://openrouter.ai/api/v1/chat/completions" \
		-H "Authorization: Bearer $OPENROUTER_API_KEY" \
		-H "Content-Type: application/json" \
		-H "HTTP-Referer: https://github.com/opencode/sandbox-agents" \
		-H "X-Title: Sandbox Agents" \
		-d "$json_payload" 2>/dev/null)
	
	if [[ -z "$response" ]]; then
		echo "Error: No se recibió respuesta de OpenRouter."
		exit 1
	fi
	
	local error_msg
	error_msg=$(echo "$response" | jq -r '.error.message // empty')
	if [[ -n "$error_msg" ]]; then
		echo "Error de OpenRouter: $error_msg"
		exit 1
	fi
	
	echo "$response" | jq -r '.choices[0].message.content // "Error: no se pudo extraer la respuesta"'
}

run_ollama() {
	command -v curl >/dev/null 2>&1 || {
		echo "Error: 'curl' no está instalado."
		exit 1
	}
	command -v jq >/dev/null 2>&1 || {
		echo "Error: 'jq' no está instalado."
		exit 1
	}
	
	local model="${MODEL:-qwen3:latest}"
	local prompt="${1:-$PROMPT}"
	local ollama_host="${OLLAMA_HOST:-http://host.docker.internal:11434}"
	
	# Prepare the conversation for Ollama API
	local json_payload
	json_payload=$(jq -n \
		--arg model "$model" \
		--arg prompt "$prompt" \
		'{
			"model": $model,
			"messages": [
				{"role": "user", "content": $prompt}
			],
			"stream": false,
			"options": {
				"temperature": 0.7,
				"num_predict": 8192
			}
		}')
	
	echo "🤖 Consultando a Ollama en $ollama_host (modelo: $model)..."
	echo ""
	
	local response
	response=$(curl -s -X POST "$ollama_host/api/chat" \
		-H "Content-Type: application/json" \
		-d "$json_payload" 2>/dev/null)
	
	if [[ -z "$response" ]]; then
		echo "Error: No se recibió respuesta de Ollama en $ollama_host."
		exit 1
	fi
	
	local error_msg
	error_msg=$(echo "$response" | jq -r '.error // empty')
	if [[ -n "$error_msg" ]]; then
		echo "Error de Ollama: $error_msg"
		exit 1
	fi
	
	echo "$response" | jq -r '.message.content // "Error: no se pudo extraer la respuesta"'
}

run_claude_code() {
	[[ -n "$ANTHROPIC_API_KEY" ]] || {
		echo "Error: ANTHROPIC_API_KEY is required for Claude Code."
		exit 1
	}
	
	export CLAUDE_API_KEY="$ANTHROPIC_API_KEY"
	
	command -v claude >/dev/null 2>&1 || {
		echo "Error: 'claude' not found. Install Claude Code from https://docs.anthropic.com/en/docs/claude-code"
		exit 1
	}
	
	local model_arg=""
	if [[ -n "$MODEL" ]]; then
		model_arg="--model=$MODEL"
	fi
	
	exec claude --print --no-input $model_arg "$PROMPT"
}

run_jules() {
	command -v jules >/dev/null 2>&1 || {
		echo "Error: 'jules' not found. Install Jules from Google's jules-cli package."
		exit 1
	}
	
	[[ -n "$GOOGLE_CLOUD_PROJECT" ]] || {
		echo "Warning: GOOGLE_CLOUD_PROJECT not set. Jules may require it."
	}
	
	exec jules --task="$PROMPT" --skip-confirmation 2>/dev/null || {
		echo "Error running Jules. Ensure Jules is properly configured."
		exit 1
	}
}

run_codex() {
	[[ -n "$CODEX_API_KEY" ]] || [[ -n "$OPENAI_API_KEY" ]] || {
		echo "Error: CODEX_API_KEY or OPENAI_API_KEY is required for Codex."
		exit 1
	}
	
	export OPENAI_API_KEY="${CODEX_API_KEY:-$OPENAI_API_KEY}"
	
	command -v codex >/dev/null 2>&1 || {
		echo "Error: 'codex' not found."
		exit 1
	}
	
	local model="${MODEL:-claude-sonnet-4-20250514}"
	
	exec codex --model "$model" --prompt "$PROMPT"
}

run_qwen() {
	command -v qwen >/dev/null 2>&1 || {
		echo "Error: 'qwen' not found. Install Qwen Code from https://github.com/QwenLM/qwen-code"
		exit 1
	}

	local model="${MODEL:-qwen3.6-plus}"
	local -a args=(-p "$PROMPT")

	if [[ -n "$DASHSCOPE_API_KEY" ]]; then
		export DASHSCOPE_API_KEY="$DASHSCOPE_API_KEY"
		args+=(--api-key "$DASHSCOPE_API_KEY")
	elif [[ -n "$BAILIAN_CODING_PLAN_API_KEY" ]]; then
		export BAILIAN_CODING_PLAN_API_KEY="$BAILIAN_CODING_PLAN_API_KEY"
		args+=(--api-key "$BAILIAN_CODING_PLAN_API_KEY")
	fi

	echo "🤖 Ejecutando Qwen Code (modelo: $model)..."
	exec qwen "${args[@]}"
}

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
claude | claude-code | anthropic)
	run_claude_code
	;;
jules | google | google-jules)
	run_jules
	;;
qwen | qwen-code)
	run_qwen
	;;
codex | openai-codex)
	run_codex
	;;
freebuff | free)
	echo "Error: freebuff es interactivo (TUI), no tiene modo no interactivo." >&2
	echo "Úsalo así:  sandbox-freebuff        (abre el TUI dentro del contenedor)" >&2
	echo "Para tareas no interactivas: RUNNER=opencode|copilot|claude|qwen|codex|hermes|ollama" >&2
	exit 1
	;;
*)
	echo "Error: RUNNER desconocido: $RUNNER (usa opencode, copilot, hermes, ollama, claude-code, jules, qwen o codex)."
	exit 1
	;;
esac
