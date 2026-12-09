#!/usr/bin/env bash
# Ejecuta la tarea con opencode, copilot, hermes, ollama, claude-code, jules, qwen o codex (dentro del contenedor).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/workflow-instructions.sh
source "$SCRIPT_DIR/lib/workflow-instructions.sh"
# shellcheck source=lib/freebuff-orchestrator.sh
source "$SCRIPT_DIR/lib/freebuff-orchestrator.sh"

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
export FREEBUFF_ORDER="${FREEBUFF_ORDER:-ollama,openrouter}"
export FREEBUFF_MODEL="${FREEBUFF_MODEL:-}"
export FREEBUFF_BACKEND="${FREEBUFF_BACKEND:-}"
export FREEBUFF_CONFIG="${FREEBUFF_CONFIG:-/opt/sandbox/scripts/lib/freebuff-models.json}"
export FREEBUFF_ORCHESTRATE="${FREEBUFF_ORCHESTRATE:-auto}"
export FREEBUFF_AUTO="${FREEBUFF_AUTO:-0}"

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

run_freebuff() {
	echo ""
	echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
	echo "  🆓 Freebuff — Free AI Agent (zero cost)"
	echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
	echo ""

	# ── Orchestrator mode: decompose broad tasks into subtasks ──
	# FREEBUFF_ORCHESTRATE=auto (default) → orchestrator decides if task needs decomposition
	# FREEBUFF_ORCHESTRATE=1             → force orchestration (always plan)
	# FREEBUFF_ORCHESTRATE=0             → force single-shot (never plan)
	local orch_mode="${FREEBUFF_ORCHESTRATE:-auto}"
	if [[ "$orch_mode" == "1" || "$orch_mode" == "auto" ]]; then
		if command -v freebuff >/dev/null 2>&1 && [[ -f "$HOME/.config/manicode/credentials.json" ]]; then
			echo "🔑 Freebuff CLI credentials detected (mounted from host)."
		else
			echo "📡 No freebuff credentials — orchestrator will use curl mode (Ollama + OpenRouter)."
		fi
		if [[ "$orch_mode" == "auto" ]]; then
			echo "🧠 Orchestrator auto-mode (will decide if task needs decomposition)"
		else
			echo "🧠 Orchestrator mode enabled (FREEBUFF_ORCHESTRATE=1)"
		fi
		if [[ "${FREEBUFF_AUTO:-0}" == "1" ]]; then
			echo "🤖 Auto-approve mode enabled (FREEBUFF_AUTO=1)"
		fi
		echo ""
		run_orchestrator "$TASK"
		return $?
	fi

	# ── Single-shot mode (FREEBUFF_ORCHESTRATE=0) ──
	# Note: freebuff CLI is TUI-only (no -p/--prompt flag).
	# For task mode we always use curl-based Ollama/OpenRouter.
	# For interactive freebuff CLI, use: sandbox-docker.sh run → then type 'freebuff'

	if command -v freebuff >/dev/null 2>&1 && [[ -f "$HOME/.config/manicode/credentials.json" ]]; then
		echo "🔑 Freebuff CLI credentials detected (mounted from host)."
		echo "   Task mode uses curl (Ollama/OpenRouter). For interactive freebuff, use 'sandbox-docker.sh run'"
	else
		echo "📡 No freebuff credentials — using curl mode (Ollama + OpenRouter free models)."
		echo "   To enable freebuff CLI:"
		echo "     1. Run 'freebuff login' on the host"
		echo "     2. Set FREEBUFF_CREDS=~/.config/manicode/credentials.json"
		echo ""
		echo "   To enable orchestrator mode:"
		echo "     export FREEBUFF_ORCHESTRATE=1"
		echo "     export FREEBUFF_AUTO=1  # auto-approve plans (no TTY needed)"
	fi
	echo ""

	run_freebuff_curl
}

run_freebuff_curl() {
	local config_file="${FREEBUFF_CONFIG:-/opt/sandbox/scripts/lib/freebuff-models.json}"
	local order="${FREEBUFF_ORDER:-ollama,openrouter}"

	if [[ ! -f "$config_file" ]]; then
		echo "Error: Freebuff config not found at $config_file"
		exit 1
	fi

	command -v curl >/dev/null 2>&1 || { echo "Error: 'curl' no está instalado."; exit 1; }
	command -v jq >/dev/null 2>&1 || { echo "Error: 'jq' no está instalado."; exit 1; }

	echo "🔍 Detecting available backends..."

	local selected_backend=""
	local selected_model=""

	# Iterate backends by priority
	IFS=',' read -ra backends <<< "$order"
	for backend in "${backends[@]}"; do
		backend="${backend// /}"

		# If user forced a specific backend, skip others
		if [[ -n "${FREEBUFF_BACKEND:-}" ]] && [[ "$FREEBUFF_BACKEND" != "$backend" ]]; then
			continue
		fi

		if [[ "$backend" == "ollama" ]]; then
			if curl -s --max-time 2 "${OLLAMA_HOST}/api/tags" >/dev/null 2>&1; then
				echo "  ✅ Ollama at $OLLAMA_HOST"
				selected_backend="ollama"
				selected_model=$(jq -r '.backends.ollama.models[] | select(.default==true) | .id' "$config_file" | head -n1)
				[[ -z "$selected_model" ]] && selected_model=$(jq -r '.backends.ollama.models[0].id' "$config_file")
				break
			else
				echo "  ❌ Ollama not responding at $OLLAMA_HOST"
			fi
		elif [[ "$backend" == "openrouter" ]]; then
			if [[ -n "${OPENROUTER_API_KEY:-}" ]]; then
				echo "  ✅ OpenRouter (OPENROUTER_API_KEY set)"
				selected_backend="openrouter"
				selected_model=$(jq -r '.backends.openrouter.models[] | select(.default==true) | .id' "$config_file" | head -n1)
				[[ -z "$selected_model" ]] && selected_model=$(jq -r '.backends.openrouter.models[0].id' "$config_file")
				break
			else
				echo "  ❌ OPENROUTER_API_KEY not set"
			fi
		fi
	done

	if [[ -z "$selected_backend" ]]; then
		echo ""
		echo "⚠️  No free AI backend available!"
		echo ""
		echo "To fix this, do ONE of the following:"
		echo "  1. Start Ollama on the host: ollama serve &"
		echo "     Then pull a model: ollama pull qwen3"
		echo "  2. Get a free OpenRouter API key:"
		echo "     → Sign up at https://openrouter.ai/keys"
		echo "     → Export OPENROUTER_API_KEY=sk-or-..."
		echo "  3. Use freebuff CLI with login:"
		echo "     → Run 'freebuff login' on the host"
		echo "     → Set FREEBUFF_CREDS=~/.config/manicode/credentials.json"
		echo ""
		echo "Then try again."
		exit 1
	fi

	# Model override: FREEBUFF_MODEL > MODEL > default
	local user_model="${FREEBUFF_MODEL:-${MODEL:-}}"
	if [[ -n "$user_model" ]]; then
		local is_valid
		is_valid=$(jq --arg b "$selected_backend" --arg m "$user_model" \
			'.backends[$b].models[] | select(.id == $m) | .id' "$config_file")
		if [[ -z "$is_valid" ]]; then
			echo ""
			echo "❌ Model '$user_model' is not in the free models config for $selected_backend."
		echo "Available free models for $selected_backend:"
			jq -r --arg b "$selected_backend" '.backends[$b].models[] | "  - \(.id) — \(.description)"' "$config_file"
			exit 1
		fi
		selected_model="$user_model"
	fi

	echo ""
	echo "📡 Using: $selected_backend / $selected_model"

	# Build structured prompt with output format instructions
	local freebuff_prompt
	freebuff_prompt="${PROMPT}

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
git add -A
git commit -m \"feat: description\"
git push -u origin <branch>
<<<ENDCOMMAND>>>

Rules:
- Use <<<FILE:path>>> for new files or complete file rewrites
- Use <<<PATCH:path>>> for targeted edits (unified diff format)
- Use <<<COMMAND>>> for shell commands to execute (git, tests, etc.)
  - Put each command on a SEPARATE line (no &&, ||, ;, or | chaining)
  - Use double quotes only in commit messages; avoid single quotes and special characters
- Always include the git workflow commands (add, commit, push)
- Be precise with file paths relative to /workspace"

	local raw_output
	raw_output="$(mktemp -t freebuff_resp_XXXXXX.txt)"
	trap 'rm -f "$raw_output"' EXIT

	# Spinner while waiting for LLM
	spin() {
		local pid=$1
		local spin='⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏'
		local i=0
		while kill -0 "$pid" 2>/dev/null; do
			i=$(( (i+1) % ${#spin} ))
			printf "\r🆓 Freebuff → %s (%s) — generating... %s" "$selected_backend" "$selected_model" "${spin:$i:1}"
			sleep 0.1
		done
		printf "\r🆓 Freebuff → %s (%s) — generating... done!  \n" "$selected_backend" "$selected_model"
	}

	if [[ "$selected_backend" == "ollama" ]]; then
		local payload
		payload=$(jq -n --arg model "$selected_model" --arg content "$freebuff_prompt" '{
			"model": $model,
			"messages": [{"role": "user", "content": $content}],
			"stream": false,
			"options": {"temperature": 0.3, "num_predict": 16384}
		}')

		local raw_response
		raw_response="$(mktemp -t freebuff_ollama_XXXXXX.json)"
		curl -s -X POST "${OLLAMA_HOST}/api/chat" \
			-H "Content-Type: application/json" \
			-d "$payload" > "$raw_response" &
		local curl_pid=$!
		spin "$curl_pid"
		wait "$curl_pid" || true

		# Check for Ollama errors (no double-request)
		local err_msg
		err_msg=$(jq -r '.error // empty' "$raw_response" 2>/dev/null)
		if [[ -n "$err_msg" ]]; then
			echo "❌ Ollama error: $err_msg"
			if [[ "$err_msg" =~ "not found" ]]; then
				echo "⚠️  Model '$selected_model' not found in Ollama. Run: ollama pull $selected_model"
			fi
			rm -f "$raw_response"
			exit 1
		fi

		# Extract content from the saved response
		jq -r '.message.content // empty' "$raw_response" > "$raw_output"
		rm -f "$raw_response"

	elif [[ "$selected_backend" == "openrouter" ]]; then
		local payload
		payload=$(jq -n --arg model "$selected_model" --arg content "$freebuff_prompt" '{
			"model": $model,
			"messages": [
				{"role": "system", "content": "You are a precise coding assistant running in a sandbox. Follow the output format strictly."},
				{"role": "user", "content": $content}
			],
			"temperature": 0.3,
			"max_tokens": 16384
		}')

		local response
		response=$(curl -s -X POST "https://openrouter.ai/api/v1/chat/completions" \
			-H "Authorization: Bearer $OPENROUTER_API_KEY" \
			-H "Content-Type: application/json" \
			-H "HTTP-Referer: https://github.com/sandbox-agents" \
			-H "X-Title: Freebuff Sandbox Agent" \
			-d "$payload")

		# Check for errors / rate limits
		local err_msg
		err_msg=$(echo "$response" | jq -r '.error.message // empty')
		if [[ -n "$err_msg" ]]; then
			echo "❌ OpenRouter error: $err_msg"
			if echo "$response" | jq -r '.error.code // empty' | grep -q 429; then
				echo "⏳ Rate limit reached on OpenRouter. Free tier has request limits. Wait ~60s and retry."
			fi
			exit 1
		fi

		echo "$response" | jq -r '.choices[0].message.content // empty' > "$raw_output"

		# Check for truncated response
		local finish_reason
		finish_reason=$(echo "$response" | jq -r '.choices[0].finish_reason // empty')
		if [[ "$finish_reason" != "stop" ]]; then
			echo "⚠️  Response may be truncated (finish_reason: $finish_reason). Consider breaking the task into smaller pieces."
		fi
	fi

	if [[ ! -s "$raw_output" ]]; then
		echo "Error: Received empty response from $selected_backend / $selected_model."
		exit 1
	fi

	# Display the raw LLM response for user review
	echo ""
	echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
	echo "  LLM Response"
	echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
	cat "$raw_output"
	echo ""
	echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

	# Run post-processor
	bash /opt/sandbox/scripts/lib/freebuff-apply.sh "$raw_output"

	rm -f "$raw_output"
	echo ""
	echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
	echo "  🆓 Done — zero cost incurred"
	echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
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
	run_freebuff
	;;
*)
	echo "Error: RUNNER desconocido: $RUNNER (usa opencode, copilot, hermes, ollama, claude-code, jules, qwen, codex o freebuff)."
	exit 1
	;;
esac
