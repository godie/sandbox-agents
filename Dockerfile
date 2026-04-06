FROM node:22-bookworm-slim


ENV DEBIAN_FRONTEND=noninteractive
ENV HOME=/home/opencode
ENV WORKDIR=/workspace
ENV OPENCODE_CONFIG_DIR=/home/opencode/.config/opencode
ENV CURSOR_API_KEY=
ENV ANTHROPIC_API_KEY=
ENV GOOGLE_CLOUD_PROJECT=
ENV CODEX_API_KEY=


RUN apt-get update && apt-get install -y --no-install-recommends \
    git \
    openssh-client \
    bash \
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


RUN useradd -ms /bin/bash opencode \
  && mkdir -p /workspace /home/opencode/.config/opencode /home/opencode/.ssh /home/opencode/.local/share/opencode \
  && chown -R opencode:opencode /workspace /home/opencode

WORKDIR /workspace
USER opencode

COPY --chown=opencode:opencode opencode.json /home/opencode/.config/opencode/opencode.json
COPY --chown=opencode:opencode entrypoint.sh /entrypoint.sh

RUN chmod +x /entrypoint.sh

ENTRYPOINT ["/usr/bin/tini", "--", "/entrypoint.sh"]
CMD ["bash"]
