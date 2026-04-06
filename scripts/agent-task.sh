#!/usr/bin/env bash
# Entrada no interactiva (make agent-task). Reusa run-task.sh.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

export RUNNER="${RUNNER:-opencode}"
export SANDBOX_SKIP_BRANCH="${SANDBOX_SKIP_BRANCH:-0}"
export SANDBOX_SKIP_PR="${SANDBOX_SKIP_PR:-0}"

exec "$SCRIPT_DIR/run-task.sh"
