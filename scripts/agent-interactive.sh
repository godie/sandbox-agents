#!/usr/bin/env bash
# Menú interactivo: ejecutor, modelo, tarea, rama/PR opcionales.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

SANDBOX_SKIP_BRANCH="${SANDBOX_SKIP_BRANCH:-0}"
SANDBOX_SKIP_PR="${SANDBOX_SKIP_PR:-0}"

usage() {
	echo "Uso: $0 [--no-branch] [--no-pr]"
	echo "  --no-branch   No pedir rama nueva; instruye al agente en consecuencia"
	echo "  --no-pr       No abrir pull request"
}

while [[ $# -gt 0 ]]; do
	case "$1" in
	--no-branch)
		SANDBOX_SKIP_BRANCH=1
		;;
	--no-pr)
		SANDBOX_SKIP_PR=1
		;;
	-h | --help)
		usage
		exit 0
		;;
	*)
		echo "Opción desconocida: $1"
		usage
		exit 1
		;;
	esac
	shift
done

export SANDBOX_SKIP_BRANCH SANDBOX_SKIP_PR

echo ""
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "  Sandbox de agentes — /workspace"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo ""
echo "Ejecutores disponibles:"
echo "  1) opencode   — opencode run (modelo: -m provider/model; vacío = predeterminado de OpenCode)"
echo "  2) copilot    — GitHub Copilot CLI (copilot -p; modelo: --model o \$COPILOT_MODEL)"
echo "  3) hermes     — Hermes vía OpenRouter (modelo: openrouter/nousresearch/hermes-3-llama-3.1-405b por defecto)"
echo "  4) ollama     — Ollama local (modelo: qwen3:latest por defecto)"
echo "  5) claude     — Claude Code (Anthropic) — requiere ANTHROPIC_API_KEY"
echo "  6) jules      — Jules (Google) — requiere GOOGLE_CLOUD_PROJECT"
echo "  7) codex      — Codex (OpenAI) — requiere CODEX_API_KEY"
echo "  8) qwen       — Qwen Code (Alibaba Cloud) — requiere DASHSCOPE_API_KEY"
echo "  9) freebuff   — Free AI (Ollama + OpenRouter free models, zero cost)"
echo ""
echo "Modelos de ejemplo (Copilot): gpt-5.3-codex, claude-sonnet-4.5, claude-haiku-4.5"
echo "Modelos OpenCode: ejecuta 'opencode models' en otra terminal o revisa tu proveedor."
echo "Modelos Hermes: openrouter/nousresearch/hermes-3-llama-3.1-405b, openrouter/nousresearch/hermes-3-llama-3.1-70b"
echo "Modelos Ollama: qwen3:latest, llama3.2:3b, codellama:7b, phi4:latest"
echo "Modelos Claude Code: claude-opus-4, claude-sonnet-4, claude-haiku-3"
echo "Modelos Freebuff Ollama: qwen3:latest, codellama:7b, llama3.2:3b, phi4:latest"
echo "Modelos Freebuff OpenRouter: deepseek/deepseek-chat-v3-0324:free, google/gemma-3-27b-it:free"
echo ""

read -r -p "Elige ejecutor [1-9] (1): " choice
choice="${choice:-1}"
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
5 | claude | claude-code)
	export RUNNER=claude
	;;
6 | jules)
	export RUNNER=jules
	;;
7 | codex)
	export RUNNER=codex
	;;
8 | qwen)
	export RUNNER=qwen
	;;
9 | freebuff | free)
	export RUNNER=freebuff
	;;
*)
	echo "Opción no válida."
	exit 1
	;;
esac

read -r -p "Modelo (Enter = predeterminado del ejecutor): " model_input
if [[ -n "${model_input// /}" ]]; then
	export SANDBOX_MODEL="$model_input"
	export MODEL="$model_input"
	if [[ "$RUNNER" == "copilot" ]]; then
		export COPILOT_MODEL="$model_input"
	fi
else
	unset SANDBOX_MODEL MODEL COPILOT_MODEL 2>/dev/null || true
fi

echo ""
if [[ "$RUNNER" == "hermes" ]]; then
	if [[ -z "${OPENROUTER_API_KEY:-}" ]]; then
		echo "⚠️  ADVERTENCIA: OPENROUTER_API_KEY no está configurada."
		echo "   Exporta OPENROUTER_API_KEY antes de ejecutar o la tarea fallará."
		echo ""
	fi
fi
if [[ "$RUNNER" == "ollama" ]]; then
	if [[ -z "${OLLAMA_HOST:-}" ]]; then
		echo "⚠️  ADVERTENCIA: OLLAMA_HOST no está configurada (por defecto: http://host.docker.internal:11434)."
		echo "   Asegúrate que Ollama esté corriendo en el host."
		echo ""
	fi
fi
if [[ "$RUNNER" == "freebuff" ]]; then
	if [[ -f "$HOME/.config/manicode/credentials.json" ]]; then
		echo "🔑 Freebuff CLI credentials found (mounted from host)."
		echo "   Task mode uses curl (Ollama/OpenRouter). For interactive freebuff, use 'sandbox-docker.sh run'"
	else
		echo "⚠️  No freebuff credentials found."
		echo "   Curl mode will be used (Ollama + OpenRouter free models)."
		if [[ -z "${OPENROUTER_API_KEY:-}" ]]; then
			echo "   OPENROUTER_API_KEY not set — only Ollama will be available."
			echo "   To enable freebuff CLI:"
			echo "     1. Run 'freebuff login' on the host"
			echo "     2. Set FREEBUFF_CREDS=~/.config/manicode/credentials.json"
		fi
	fi
	echo ""
	echo "🧠 Orchestrator: auto-mode (decides if task needs decomposition)"
	read -r -p "   Change mode? [A]uto/[1]force/[0]off (A): " orch_choice
	orch_choice="${orch_choice:-A}"
	case "$orch_choice" in
		1)
			export FREEBUFF_ORCHESTRATE=1
			echo "   ✅ Force orchestration (always plan)"
			;;
		0)
			export FREEBUFF_ORCHESTRATE=0
			echo "   ✅ Single-shot only (no planning)"
			;;
		*)
			export FREEBUFF_ORCHESTRATE=auto
			echo "   ✅ Auto-mode (orchestrator decides)"
			;;
	esac
	read -r -p "   Auto-approve plans (no TTY needed)? [y/N]: " yn_auto
	if [[ "${yn_auto:-}" =~ ^[Yy] ]]; then
		export FREEBUFF_AUTO=1
		echo "   ✅ Auto-approve enabled."
	fi
	echo ""
fi

echo ""
echo "Describe la tarea (una línea). Para varias líneas, termina con una línea vacía:"
TASK_LINES=()
while IFS= read -r line; do
	[[ -z "$line" && ${#TASK_LINES[@]} -gt 0 ]] && break
	TASK_LINES+=("$line")
done
if [[ ${#TASK_LINES[@]} -eq 0 ]]; then
	echo "Error: la tarea no puede estar vacía."
	exit 1
fi
TASK="$(printf '%s\n' "${TASK_LINES[@]}")"
export TASK

echo ""
read -r -p "Contexto adicional (opcional, Enter para omitir): " CONTEXT
export CONTEXT="${CONTEXT:-}"

if [[ "$SANDBOX_SKIP_BRANCH" != "1" ]]; then
	read -r -p "¿Crear rama nueva para esta tarea? [S/n]: " yn_branch
	case "${yn_branch:-s}" in
	n | N | no | No)
		export SANDBOX_SKIP_BRANCH=1
		;;
	esac
fi

if [[ "$SANDBOX_SKIP_PR" != "1" ]]; then
	read -r -p "¿Abrir pull request al terminar (si aplica)? [S/n]: " yn_pr
	case "${yn_pr:-s}" in
	n | N | no | No)
		export SANDBOX_SKIP_PR=1
		;;
	esac
fi

echo ""
echo "→ RUNNER=$RUNNER  SKIP_BRANCH=${SANDBOX_SKIP_BRANCH:-0}  SKIP_PR=${SANDBOX_SKIP_PR:-0}"
echo ""

exec "$SCRIPT_DIR/run-task.sh"
