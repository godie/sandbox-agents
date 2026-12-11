# syntax=docker/dockerfile:1
# ---------------------------------------------------------------------------
# sandbox-agents image
#
# Stage `tools` fetches every agent CLI and keeps the package-manager caches and
# any build tooling out of the shipped image. The final stage only receives the
# resulting /opt trees plus the runtime packages, so no npm cache, no uv cache
# and no compiler ends up in the image the sandbox runs.
# ---------------------------------------------------------------------------

# ===========================================================================
# Stage 1: fetch CLIs
# ===========================================================================
FROM node:22-bookworm-slim@sha256:bb1bfa8eeb0ecbb463fc52f1b689d147b73f53cc57ab6cf0d22eb27504e27070 AS tools

# Every artifact below is pinned. Official release archives are verified against
# a sha256 before they are unpacked, so a substituted download fails the build.
ARG OPENCODE_VERSION=1.19.6
ARG COPILOT_VERSION=1.0.124
ARG QWEN_VERSION=0.29.9
ARG CLAUDE_CODE_VERSION=2.1.341
ARG FREEBUFF_VERSION=0.2.38
ARG CODEX_VERSION=0.177.1
ARG UV_VERSION=0.13.14
ARG MISTRAL_VIBE_VERSION=3.2.2
ARG OPENHANDS_VERSION=1.16.0
ARG DEVIN_VERSION=3000.17.16
ARG FREEPI_VERSION=0.6.35
ARG AGY_VERSION=1.5.28
ARG GH_VERSION=2.107.0

# OpenHands pulls ~171 packages; it is opt-in so the default image stays small.
ARG INSTALL_OPENHANDS=0

ENV npm_config_prefix=/opt/npm
ENV UV_TOOL_DIR=/opt/uv/tools \
    UV_TOOL_BIN_DIR=/opt/uv/bin \
    UV_PYTHON_INSTALL_DIR=/opt/uv/python \
    UV_CACHE_DIR=/tmp/uv-cache

RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates \
    curl \
    python3 \
    python3-venv \
    xz-utils \
    && rm -rf /var/lib/apt/lists/*

# Official CLIs that publish a checksummed release archive. Each install checks
# the digest of the artifact before unpacking it into /opt/agents/bin.
RUN set -eu; \
    arch="$(dpkg --print-architecture)"; \
    case "$arch" in \
      amd64) \
        OPENCODE_SHA=47734e08968b30cc22a0bffb6d9feeed76ad4aa743213a12122040392d09a057; \
        COPILOT_SHA=144d5c25764c14ee4b43ce821da5078952e126be15bcdc5ccb67d13f04a2e080; \
        QWEN_SHA=f09c17f2746dba66dcfa6376958a9b351fbe62f01967f0940e3debcc79117301; \
        CODEX_SHA=adddda54e486a41e38b700771d4bb0da1a1d51cc77a2b57dbd0ebfb08f06abf3; \
        CLAUDE_SHA=7ed575937424744e244f16560d71438c1f4e77f3d1487b24d153d2750eb4baaa; \
        AGY_SHA=b648a39bbab6d15c9b8516395cc59a14e39ae6c3ead23dc7f9d98cfe37371613; \
        GH_SHA=3ff57ee1d323cf8ccb836f8fa4e59b9490aec0ebf596478e90f2ddd796bbb270; \
        CLAUDE_PLATFORM=linux-x64; \
        ARCH_RELEASE=x64; \
        ARCH_GH=amd64; \
        ARCH_RUST=x86_64; \
        ;;\
      arm64) \
        OPENCODE_SHA=5b68c1f4c5e75b4134e664cc8f36d634d64208d4fcfe5bcf3b48bab699c2dbac; \
        COPILOT_SHA=907e281424fec5e6cf892a814aef4389a997cf329a36252aed2e7accc4ff0c4a; \
        QWEN_SHA=a3b123113fe75358a699307b5b774d86a4ada76b859a34f98de2dbea81a75ac0; \
        CODEX_SHA=0524f51c4a8a70af7d34b233fe637fb766283b6aa9803f73d4d9bbf0d8cde305; \
        CLAUDE_SHA=b406fb810df10643416b6699bcab0c64a4bb6c7a766b5c09a591ae0f7d3f6b91; \
        AGY_SHA=5080e164544c0fd2f94bb2734e8a510d93793f0d7f0a58e62e5b9542540d7479; \
        GH_SHA=2aa49071b5cc4665ae6f3af7d513f874fa9a648daf0aa4107f0630444ffbca1f; \
        CLAUDE_PLATFORM=linux-arm64; \
        ARCH_RELEASE=arm64; \
        ARCH_GH=arm64; \
        ARCH_RUST=aarch64; \
        ;;\
      *) echo "unsupported architecture: $arch" >&2; exit 1 ;; \
    esac; \
    mkdir -p /opt/agents/bin /tmp/dl; \
    fetch() { curl -fsSL -o "$2" "$1"; echo "$3  $2" | sha256sum -c -; }; \
    fetch "https://github.com/sst/opencode/releases/download/v${OPENCODE_VERSION}/opencode-linux-${ARCH_RELEASE}.tar.gz" \
          /tmp/dl/opencode.tar.gz "$OPENCODE_SHA"; \
    tar -xzf /tmp/dl/opencode.tar.gz -C /opt/agents/bin; \
    fetch "https://github.com/github/copilot-cli/releases/download/v${COPILOT_VERSION}/copilot-linux-${ARCH_RELEASE}.tar.gz" \
          /tmp/dl/copilot.tar.gz "$COPILOT_SHA"; \
    tar -xzf /tmp/dl/copilot.tar.gz -C /opt/agents/bin; \
    fetch "https://qwen-code-assets.oss-cn-hangzhou.aliyuncs.com/releases/qwen-code/v${QWEN_VERSION}/qwen-code-linux-${ARCH_RELEASE}.tar.gz" \
          /tmp/dl/qwen.tar.gz "$QWEN_SHA"; \
    tar -xzf /tmp/dl/qwen.tar.gz -C /opt; \
    printf '#!/bin/sh\nexec /opt/qwen-code/node/bin/node /opt/qwen-code/lib/cli-entry.js "$@"\n' \
      > /opt/agents/bin/qwen; \
    fetch "https://github.com/openai/codex/releases/download/rust-v${CODEX_VERSION}/codex-package-${ARCH_RUST}-unknown-linux-musl.tar.gz" \
          /tmp/dl/codex.tar.gz "$CODEX_SHA"; \
    tar -xzf /tmp/dl/codex.tar.gz -C /opt/agents; \
    fetch "https://downloads.claude.ai/claude-code-releases/${CLAUDE_CODE_VERSION}/${CLAUDE_PLATFORM}/claude" \
          /opt/agents/bin/claude "$CLAUDE_SHA"; \
    fetch "https://github.com/google-antigravity/antigravity-cli/releases/download/${AGY_VERSION}/agy_cli_linux_${ARCH_RELEASE}.tar.gz" \
          /tmp/dl/agy.tar.gz "$AGY_SHA"; \
    tar -xzf /tmp/dl/agy.tar.gz -C /opt/agents/bin; \
    # the 1.5.28 tarball ships a single top-level 'antigravity' binary; if a
    # future release changes that layout, fail the build instead of guessing.
    mv /opt/agents/bin/antigravity /opt/agents/bin/agy; \
    fetch "https://github.com/cli/cli/releases/download/v${GH_VERSION}/gh_${GH_VERSION}_linux_${ARCH_GH}.tar.gz" \
          /tmp/dl/gh.tar.gz "$GH_SHA"; \
    tar -xzf /tmp/dl/gh.tar.gz -C /tmp/dl; \
    cp /tmp/dl/gh_${GH_VERSION}_linux_${ARCH_GH}/bin/gh /opt/agents/bin/gh; \
    chmod 0755 /opt/agents/bin/*; \
    rm -rf /tmp/dl /opt/qwen-code/node/include

# Remaining npm-only CLIs. The cache is removed in the same layer so it never
# reaches the final image.
RUN npm install -g \
      "devin@${DEVIN_VERSION}" \
      "free-pi-cli@${FREEPI_VERSION}" \
      "freebuff@${FREEBUFF_VERSION}" \
 && npm cache clean --force \
 && rm -rf /root/.npm

# uv-backed CLIs. uv manages its own CPython under /opt/uv/python so the tool
# venvs keep working after the tree is copied into the final stage.
RUN python3 -m venv /opt/uv/python-base \
 && /opt/uv/python-base/bin/pip install --no-cache-dir "uv==${UV_VERSION}" \
 && mkdir -p /opt/uv/bin \
 && cp /opt/uv/python-base/bin/uv /opt/uv/bin/uv \
 && rm -rf /opt/uv/python-base \
 && /opt/uv/bin/uv tool install --python 3.12 "mistral-vibe==${MISTRAL_VIBE_VERSION}" \
 && if [ "${INSTALL_OPENHANDS}" = "1" ]; then \
      /opt/uv/bin/uv tool install --python 3.12 "openhands==${OPENHANDS_VERSION}"; \
    else echo "Skipping OpenHands (INSTALL_OPENHANDS=0)"; fi \
 && rm -rf /tmp/uv-cache

# ===========================================================================
# Stage 2: runtime image
# ===========================================================================
FROM node:22-bookworm-slim@sha256:bb1bfa8eeb0ecbb463fc52f1b689d147b73f53cc57ab6cf0d22eb27504e27070

ENV DEBIAN_FRONTEND=noninteractive
ENV HOME=/home/opencode
ENV WORKDIR=/workspace
ENV OPENCODE_CONFIG_DIR=/home/opencode/.config/opencode
ENV UV_TOOL_DIR=/opt/uv/tools \
    UV_TOOL_BIN_DIR=/opt/uv/bin \
    UV_PYTHON_INSTALL_DIR=/opt/uv/python \
    UV_CACHE_DIR=/tmp/uv-cache
ENV PATH="/opt/npm/bin:/opt/agents/bin:/opt/uv/bin:${PATH}"

ARG INSTALL_CURSOR=0
ARG CURSOR_INSTALL_SHA256=""
# Opt-in: native module builds inside the sandbox (gcc/g++/make). Off by
# default because every agent above ships a prebuilt binary.
ARG INSTALL_BUILD_TOOLS=0

# Runtime packages only: no gcc/g++/make, no pip, no npm cache.
RUN apt-get update && apt-get install -y --no-install-recommends \
    git \
    openssh-client \
    bash \
    bsdutils \
    ca-certificates \
    curl \
    jq \
    python3 \
    procps \
    tini \
    && if [ "$INSTALL_BUILD_TOOLS" = "1" ]; then \
         apt-get install -y --no-install-recommends gcc g++ make python3-pip; \
       fi \
    && rm -rf /var/lib/apt/lists/*

COPY --from=tools /opt/npm /opt/npm
COPY --from=tools /opt/agents /opt/agents
COPY --from=tools /opt/uv /opt/uv
COPY --from=tools /opt/qwen-code /opt/qwen-code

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

# Optional: pre-download the freebuff Linux binary so it's baked into the image.
# The npm wrapper downloads a native binary to ~/.config/manicode/ on first run;
# that download is not checksum-verifiable, so it is opt-in (with 0 the binary
# still downloads on first use at runtime).
# 'script' (from bsdutils) provides a pseudo-TTY so the wrapper can start and download.
ARG INSTALL_FREEBUFF_PREBINARY=0
USER opencode
RUN if [ "$INSTALL_FREEBUFF_PREBINARY" = "1" ]; then \
      timeout 20 script -q -c "freebuff" /dev/null || true; \
      test -f /home/opencode/.config/manicode/freebuff \
        || echo "WARNING: freebuff binary not pre-downloaded (will download at runtime)"; \
    else echo "Skipping freebuff pre-download (INSTALL_FREEBUFF_PREBINARY=0)"; fi
USER root

WORKDIR /workspace
USER opencode

COPY --chown=opencode:opencode opencode.json /home/opencode/.config/opencode/opencode.json
COPY --chown=opencode:opencode entrypoint.sh /entrypoint.sh

RUN chmod +x /entrypoint.sh

ENTRYPOINT ["/usr/bin/tini", "--", "/entrypoint.sh"]
CMD ["bash"]
