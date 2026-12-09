FROM node:22-bookworm-slim

# Default environment variables (non-sensitive)
ENV DEBIAN_FRONTEND=noninteractive
ENV HOME=/home/opencode
ENV WORKDIR=/workspace
ENV OPENCODE_CONFIG_DIR=/home/opencode/.config/opencode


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

#RUN pip3 install --no-cache-dir --upgrade pip setuptools
RUN npm install -g opencode-ai
RUN npm install -g @github/copilot
RUN npm install -g @qwen-code/qwen-code@latest
RUN curl https://cursor.com/install -fsS | bash

# Install Claude Code (Anthropic)
RUN npm install -g @anthropic-ai/claude-code || true

# Install Jules (Google)
RUN pip3 install --no-cache-dir --break-system-packages jules-cli || true

# Install Codex (OpenAI)
RUN npm install -g openai-codex || true

# Install Freebuff (Codebuff free tier)
RUN npm install -g freebuff || true

RUN useradd -ms /bin/bash opencode \
  && mkdir -p /workspace /home/opencode/.config/opencode /home/opencode/.config/manicode /home/opencode/.ssh /home/opencode/.local/share/opencode \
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
