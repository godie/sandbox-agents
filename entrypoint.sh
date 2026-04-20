#!/usr/bin/env bash
set -euo pipefail

mkdir -p "$HOME/.ssh"
chmod 700 "$HOME/.ssh"

# Ensure freebuff config dir exists (credentials.json may be mounted read-only)
mkdir -p "$HOME/.config/manicode"

if [[ -n "${GIT_SSH_PRIVATE_KEY:-}" ]]; then
  echo "$GIT_SSH_PRIVATE_KEY" > "$HOME/.ssh/id_ed25519"
  chmod 600 "$HOME/.ssh/id_ed25519"
  ssh-keyscan github.com >> "$HOME/.ssh/known_hosts" 2>/dev/null || true
fi

git config --global user.name "${GIT_USER_NAME:-OpenCode Bot}"
git config --global user.email "${GIT_USER_EMAIL:-opencode-bot@example.com}"
git config --global init.defaultBranch main
git config --global safe.directory '*'

if [[ -n "${GH_TOKEN:-}" || -n "${GITHUB_TOKEN:-}" ]]; then
  # Nos aseguramos de usar HTTPS para evitar problemas de SSH keys en la PoC
  git config --global hub.protocol https
  gh auth setup-git
fi

exec "$@"
