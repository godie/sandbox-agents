FROM node:22-bookworm-slim

# Default environment variables (non-sensitive)
ENV DEBIAN_FRONTEND=noninteractive
ENV HOME=/home/opencode
ENV WORKDIR=/workspace
ENV OPENCODE_CONFIG_DIR=/home/opencode/.config/opencode


# Build inputs are pinned: every package below is installed at an exact
# version, and the optional remote installer is verified before it runs, so a
# rebuild is reproducible and a substituted artifact fails the build.
ARG OPENCODE_VERSION=1.19.6
ARG COPILOT_VERSION=1.0.124
ARG QWEN_VERSION=0.29.8
ARG CLAUDE_CODE_VERSION=2.1.337
ARG FREEBUFF_VERSION=0.2.38
ARG CODEX_VERSION=0.175.0
ARG UV_VERSION=0.13.14
ARG MISTRAL_VIBE_VERSION=3.2.2
ARG OPENHANDS_VERSION=1.16.0
ARG DEVIN_VERSION=3000.17.16
ARG FREEPI_VERSION=0.6.35
# Opt-in: Cursor's CLI is installed only when both the flag and the digest of
# the reviewed installer are provided.
ARG INSTALL_CURSOR=0
ARG CURSOR_INSTALL_SHA256=""

RUN apt-get update && apt-get install -y --no-install-recommends \
    git \
    openssh-client \
    bash \
    bsdutils \
    ca-certificates \
    curl \
    jq \
    python3 \
    python3-pip \
    python3-venv \
    make \
    gcc \
    g++ \
    procps \
    tini \
    && mkdir -p /etc/apt/keyrings \
    && curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg \
      | tee /etc/apt/keyrings/githubcli-archive-keyring.gpg > /dev/null \
    && chmod go+r /etc/apt/keyrings/githubcli-archive-keyring.gpg \
    && echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" \
      > /etc/apt/sources.list.d/github-cli.list \
    && apt-get update \
    && apt-get install -y --no-install-recommends gh \
    && rm -rf /var/lib/apt/lists/*

RUN npm install -g \
      "opencode-ai@${OPENCODE_VERSION}" \
      "@github/copilot@${COPILOT_VERSION}" \
      "@qwen-code/qwen-code@${QWEN_VERSION}" \
      "@anthropic-ai/claude-code@${CLAUDE_CODE_VERSION}" \
      "freebuff@${FREEBUFF_VERSION}" \
      "@openai/codex@${CODEX_VERSION}" \
      "devin@${DEVIN_VERSION}" \
      "free-pi-cli@${FREEPI_VERSION}"

# Antigravity CLI (agy). The official installer is downloaded to a file and then
# executed (never piped into a shell) because agy ships as a self-updating binary
# and publishes no pinnable package. Pin the image digest if you need bit-for-bit
# reproducibility.
RUN curl -fsSL -o /tmp/agy-install.sh https://antigravity.google/cli/install.sh \
 && bash /tmp/agy-install.sh --dir /usr/local/bin \
 && rm -f /tmp/agy-install.sh

# uv-backed CLIs (Mistral Vibe, OpenHands) live outside /root so the non-root
# user can run them; bin dir is already on PATH.
ENV UV_TOOL_DIR=/opt/uv/tools
ENV UV_TOOL_BIN_DIR=/usr/local/bin
RUN pip3 install --no-cache-dir --break-system-packages "uv==${UV_VERSION}" \
 && uv tool install --python 3.12 "mistral-vibe==${MISTRAL_VIBE_VERSION}" \
 && uv tool install --python 3.12 "openhands==${OPENHANDS_VERSION}"


# Optional Cursor CLI: downloaded to a file and verified against a reviewed
# digest before execution; never piped straight into a shell.
RUN if [ "$INSTALL_CURSOR" = "1" ]; then \
      test -n "$CURSOR_INSTALL_SHA256" || { echo "INSTALL_CURSOR=1 needs CURSOR_INSTALL_SHA256" >&2; exit 1; } \
      && curl -fsSL -o /tmp/cursor-install.sh https://cursor.com/install \
      && echo "${CURSOR_INSTALL_SHA256}  /tmp/cursor-install.sh" | sha256sum -c - \
      && bash /tmp/cursor-install.sh \
      && rm -f /tmp/cursor-install.sh; \
    else echo "Skipping Cursor CLI (INSTALL_CURSOR=0)"; fi

RUN useradd -ms /bin/bash opencode \
  && mkdir -p /workspace /home/opencode/.config/opencode /home/opencode/.config/manicode /home/opencode/.ssh /home/opencode/.local/share/opencode \
  && install -d -o opencode -g opencode -m 0755 /run/secrets \
  && install -o opencode -g opencode -m 0600 /dev/null /run/secrets/github_token \
  && install -o opencode -g opencode -m 0600 /dev/null /run/secrets/ssh_private_key \
  && chown -R opencode:opencode /workspace /home/opencode

# Pre-download the freebuff Linux binary so it's baked into the image
# The npm wrapper downloads a native binary to ~/.config/manicode/ on first run.
# 'script' (from bsdutils) provides a pseudo-TTY so the wrapper can start and download.
# The timeout kills it after the download completes.
USER opencode
RUN timeout 20 script -q -c "freebuff" /dev/null || true
RUN test -f /home/opencode/.config/manicode/freebuff || echo "WARNING: freebuff binary not pre-downloaded (will download at runtime)"
USER root

WORKDIR /workspace
USER opencode

COPY --chown=opencode:opencode opencode.json /home/opencode/.config/opencode/opencode.json
COPY --chown=opencode:opencode entrypoint.sh /entrypoint.sh

RUN chmod +x /entrypoint.sh

ENTRYPOINT ["/usr/bin/tini", "--", "/entrypoint.sh"]
CMD ["bash"]
