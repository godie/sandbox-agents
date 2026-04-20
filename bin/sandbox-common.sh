#!/usr/bin/env bash
# Shared argument parser for sandbox-* CLI wrappers.
# Source this file, then call sandbox_parse_args "$@"
#
# After calling, these variables are set:
#   WORKSPACE  — project directory (default: pwd)
#   TASK       — task description (required for agent-task wrappers)
#   MODEL      — model override (optional, via -m)
#   CONTEXT    — extra context (optional, via -c)

sandbox_usage_agent() {
    local runner="$1"
    cat <<EOF
Usage: sandbox-${runner} "task description"
       sandbox-${runner} -w /path/to/project "task description"

Options:
  -w, --workspace DIR   Project directory (default: current dir)
  -m, --model MODEL     Override the default model
  -c, --context TEXT    Extra context to include with the task
  -h, --help            Show this help

Examples:
  sandbox-${runner} "revisa el codigo y genera audit.md"
  sandbox-${runner} -w ~/myproject "add error handling to auth module"
  sandbox-${runner} -m qwen3:latest "optimize the database queries"
EOF
    # Show freebuff-specific env vars only for the freebuff runner
    if [[ "$runner" == "freebuff" ]]; then
        cat <<EOF

Environment:
  FREEBUFF_ORCHESTRATE=auto|1|0   Orchestrator mode (default: auto)
  FREEBUFF_AUTO=1                 Auto-approve plans (no TTY needed)
EOF
    fi
}

sandbox_usage_interactive() {
    local name="$1"
    local desc="$2"
    cat <<EOF
Usage: sandbox-${name}
       sandbox-${name} -w /path/to/project

${desc}

Options:
  -w, --workspace DIR   Project directory (default: current dir)
  -h, --help            Show this help
EOF
}

# Parse arguments for agent-task wrappers (require TASK).
# Usage: sandbox_parse_agent_args RUNNER_NAME "$@"
# Sets: WORKSPACE, TASK, MODEL, CONTEXT
sandbox_parse_agent_args() {
    local runner="$1"
    shift

    WORKSPACE=""
    TASK=""
    MODEL=""
    CONTEXT=""

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -w|--workspace)
                if [[ $# -lt 2 || "$2" == -* ]]; then
                    echo "Error: --workspace requires a directory argument." >&2
                    echo "Usage: sandbox-${runner} -w /path/to/project \"your task\"" >&2
                    exit 1
                fi
                WORKSPACE="$2"
                shift 2
                ;;
            -m|--model)
                if [[ $# -lt 2 || "$2" == -* ]]; then
                    echo "Error: --model requires a model argument." >&2
                    echo "Usage: sandbox-${runner} -m model-name \"your task\"" >&2
                    exit 1
                fi
                # shellcheck disable=SC2034  # set for caller use
                MODEL="$2"
                shift 2
                ;;
            -c|--context)
                if [[ $# -lt 2 ]]; then
                    echo "Error: --context requires a text argument." >&2
                    echo "Usage: sandbox-${runner} -c \"extra context\" \"your task\"" >&2
                    exit 1
                fi
                # shellcheck disable=SC2034  # set for caller use
                CONTEXT="$2"
                shift 2
                ;;
            -h|--help)
                sandbox_usage_agent "$runner"
                exit 0
                ;;
            *)
                if [[ -n "$TASK" ]]; then
                    echo "Error: unexpected argument '$1'. Task must be quoted as a single argument." >&2
                    echo "Usage: sandbox-${runner} \"your task\"" >&2
                    exit 1
                fi
                TASK="$1"
                shift
                ;;
        esac
    done

    WORKSPACE="${WORKSPACE:-$(pwd)}"

    # Migration hint: if TASK looks like a directory, the old API used $1 as WORKSPACE
    if [[ -z "$TASK" ]]; then
        echo "Error: provide a task description as argument." >&2
        echo "Usage: sandbox-${runner} \"your task\"" >&2
        echo "       sandbox-${runner} -w /path/to/project \"your task\"" >&2
        exit 1
    fi

    if [[ -d "$TASK" ]]; then
        echo "⚠️  Breaking change: the first argument is now the TASK, not the workspace." >&2
        echo "   Use -w to specify the workspace:" >&2
        echo "   sandbox-${runner} -w \"$TASK\" \"your task description\"" >&2
        echo "" >&2
        echo "   (Proceeding with workspace=$TASK, but please update your scripts)" >&2
        WORKSPACE="$TASK"
        TASK=""
        if [[ -t 0 ]]; then
            echo "" >&2
            read -r -p "Enter task description: " TASK
        fi
        if [[ -z "$TASK" ]]; then
            echo "Error: no task provided." >&2
            exit 1
        fi
    fi
}

# Parse arguments for interactive wrappers (no TASK required).
# Usage: sandbox_parse_interactive_args NAME DESCRIPTION "$@"
# Sets: WORKSPACE
sandbox_parse_interactive_args() {
    local name="$1"
    local desc="$2"
    shift 2

    WORKSPACE=""

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -w|--workspace)
                if [[ $# -lt 2 || "$2" == -* ]]; then
                    echo "Error: --workspace requires a directory argument." >&2
                    echo "Usage: sandbox-${name} -w /path/to/project" >&2
                    exit 1
                fi
                WORKSPACE="$2"
                shift 2
                ;;
            -h|--help)
                sandbox_usage_interactive "$name" "$desc"
                exit 0
                ;;
            *)
                echo "Error: unknown argument '$1'" >&2
                echo "Usage: sandbox-${name} [-w /path/to/project]" >&2
                exit 1
                ;;
        esac
    done

    WORKSPACE="${WORKSPACE:-$(pwd)}"
}
