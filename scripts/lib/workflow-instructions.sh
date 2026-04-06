#!/usr/bin/env bash
# Fragmento reutilizable: instrucciones de flujo git/gh para el prompt del agente.
# Variables: SANDBOX_SKIP_BRANCH (1 = no crear rama), SANDBOX_SKIP_PR (1 = no abrir PR).

workflow_instructions() {
	local skip_branch="${SANDBOX_SKIP_BRANCH:-0}"
	local skip_pr="${SANDBOX_SKIP_PR:-0}"

	cat <<'HEADER'
## Git / GitHub workflow (sandbox)

You are in /workspace (a git repository mounted from the host). Use `git` and `gh` as needed.
Respect minimal, focused changes. If something is ambiguous, state assumptions in the commit message or PR body.

HEADER

	if [[ "$skip_branch" != "1" ]]; then
		cat <<'BRANCH'
- `git fetch origin` and determine the default branch (main, master, or repo convention).
- Create a new descriptive branch from that default branch (e.g. `agent/short-summary`).

BRANCH
	else
		cat <<'NOBRANCH'
- Do **not** create a new branch unless required to recover from a detached HEAD. Work on the current branch unless the user context says otherwise.

NOBRANCH
	fi

	cat <<'MID'
- Implement the task with small, reviewable commits.
- Stage changes and commit with a clear message.

MID

	if [[ "$skip_pr" != "1" ]]; then
		cat <<'PR'
- Push the branch: `git push -u origin <branch>` (use SSH/HTTPS as configured for `origin`).
- Open a pull request to the default branch with `gh`, non-interactively when possible, e.g.:
  `gh pr create --base <default-branch> --head <branch> --title "..." --body "..."`

PR
	else
		cat <<'NOPR'
- Do **not** open a pull request unless the user explicitly asks in the task. Pushing is optional; follow the task wording.

NOPR
	fi
}
