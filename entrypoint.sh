#!/usr/bin/env bash
set -euo pipefail

mkdir -p "$HOME/.ssh"
chmod 700 "$HOME/.ssh"

# Ensure freebuff config dir exists (credentials.json may be mounted read-only)
mkdir -p "$HOME/.config/manicode"

# Credentials arrive as read-only file mounts, never as `-e` values, so they do
# not show up in `docker inspect` or in the host process argument list.
#   /run/secrets/github_token     always when a token is available
#   /run/secrets/ssh_private_key  only when the operator opted in (SANDBOX_SSH_KEY)
# The image ships both paths as empty files so a bind mount replaces a file and
# not a missing path, so test -s (non-empty), never just -f.
if [[ -s /run/secrets/ssh_private_key ]]; then
  install -m 600 /run/secrets/ssh_private_key "$HOME/.ssh/id_ed25519"
  ssh-keyscan github.com >> "$HOME/.ssh/known_hosts" 2>/dev/null || true
fi

if [[ -z "${GH_TOKEN:-}" && -s /run/secrets/github_token ]]; then
  GH_TOKEN="$(cat /run/secrets/github_token)"
  export GH_TOKEN
fi
export GITHUB_TOKEN="${GITHUB_TOKEN:-${GH_TOKEN:-}}"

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
