# syntax=docker/dockerfile:1.7
# Platform engineering dev container: DevOps, Kubernetes, IaC, cloud and AI tooling.
# Multi-arch: every package below resolves to the native CPU (linux/arm64 on Apple Silicon,
# linux/amd64 on Intel/AMD). No step hardcodes an architecture.
FROM mcr.microsoft.com/devcontainers/base:ubuntu-24.04

ARG USERNAME=vscode
SHELL ["/bin/bash", "-o", "pipefail", "-c"]
ENV DEBIAN_FRONTEND=noninteractive

# Ubuntu mirrors over HTTPS: some networks (corporate proxies, filters) block or 403 plain-HTTP apt.
RUN sed -i -E 's#http://(archive|security|ports)\.ubuntu\.com#https://\1.ubuntu.com#g' \
        /etc/apt/sources.list.d/*.sources /etc/apt/sources.list 2>/dev/null; \
    grep -rh '^URIs' /etc/apt/sources.list.d/ | sort -u

# Corporate TLS inspection: trust the organisation's root certificates. Put PEM files (*.crt or
# *.pem, bundles allowed) in .devcontainer/certs/; each certificate is added to the system store
# before anything is downloaded. With no files, nothing changes.
COPY certs/ /tmp/certs/
RUN shopt -s nullglob; n=0; \
    for f in /tmp/certs/*.crt /tmp/certs/*.pem; do \
        awk -v base="/usr/local/share/ca-certificates/corp-$(basename "${f%.*}")" \
            '/BEGIN CERT/{i++; out=base "-" i ".crt"} out{print > out} /END CERT/{close(out); out=""}' "$f"; \
        n=$((n+1)); \
    done; \
    rm -rf /tmp/certs; update-ca-certificates >/dev/null; \
    echo "corporate certificate files: $n"
# Every tool (Node/npm/bun, Python/pip/uv, curl, git, Go, mise) uses the system bundle.
ENV SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt \
    NODE_EXTRA_CA_CERTS=/etc/ssl/certs/ca-certificates.crt \
    REQUESTS_CA_BUNDLE=/etc/ssl/certs/ca-certificates.crt \
    CURL_CA_BUNDLE=/etc/ssl/certs/ca-certificates.crt \
    UV_NATIVE_TLS=1

# OS packages: build toolchain, networking and debugging, rootless Podman/Buildah/Skopeo.
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        build-essential pkg-config libssl-dev \
        ca-certificates curl wget gnupg unzip zip xz-utils file \
        git git-lfs openssh-client rsync tree tmux htop vim less \
        dnsutils iputils-ping netcat-openbsd iproute2 traceroute socat \
        shellcheck make \
        podman buildah skopeo fuse-overlayfs uidmap slirp4netns \
    && rm -rf /var/lib/apt/lists/*

# Tailscale (private mode, see vpn.sh), native arm64 or amd64. Optional: on networks that block
# pkgs.tailscale.com the build continues without it and private mode stays offline.
ARG TARGETARCH
RUN mkdir -p /tmp/ts /var/lib/tailscale \
    && { curl -fsSL "https://pkgs.tailscale.com/stable/tailscale_latest_${TARGETARCH}.tgz" \
            | tar -xzf - --strip-components=1 -C /tmp/ts \
         && install -m 755 /tmp/ts/tailscale /usr/local/bin/tailscale \
         && install -m 755 /tmp/ts/tailscaled /usr/local/sbin/tailscaled \
         && tailscale version | head -n1; } \
    || echo "WARNING: Tailscale not installed (download blocked?); private mode unavailable"; \
    rm -rf /tmp/ts

# Google Cloud CLI from Google's apt repository (publishes amd64 and arm64).
RUN curl -fsSL https://packages.cloud.google.com/apt/doc/apt-key.gpg \
        | gpg --dearmor -o /usr/share/keyrings/cloud.google.gpg \
    && echo "deb [signed-by=/usr/share/keyrings/cloud.google.gpg] https://packages.cloud.google.com/apt cloud-sdk main" \
        > /etc/apt/sources.list.d/google-cloud-sdk.list \
    && apt-get update \
    && apt-get install -y --no-install-recommends google-cloud-cli google-cloud-cli-gke-gcloud-auth-plugin \
    && rm -rf /var/lib/apt/lists/*

# mise: one manager for runtimes and CLIs, downloading the right binary per architecture.
RUN curl -fsSL https://mise.run | MISE_INSTALL_PATH=/usr/local/bin/mise sh \
    && mise --version

# Rootless Podman for the non-root user.
RUN usermod --add-subuids 100000-165535 --add-subgids 100000-165535 "${USERNAME}"

USER ${USERNAME}
ENV PATH=/home/${USERNAME}/.local/share/mise/shims:/home/${USERNAME}/.local/bin:${PATH} \
    MISE_YES=1

COPY --chown=${USERNAME}:${USERNAME} mise.toml /home/${USERNAME}/.config/mise/config.toml

# Optional build secret github_token raises the GitHub API rate limit for release downloads.
RUN --mount=type=secret,id=github_token,uid=1000 \
    if [ -s /run/secrets/github_token ]; then export GITHUB_TOKEN="$(cat /run/secrets/github_token)"; fi \
    && mise install node python uv \
    && mise install \
    && mise reshim

# AI coding agents and JavaScript tooling (global npm packages on mise's Node).
# One install per package: a package a corporate proxy forbids (403) is skipped with a warning
# instead of failing the build; post-create.sh then lists it as missing.
RUN failed=(); \
    for p in @openai/codex @google/gemini-cli @github/copilot opencode-ai pnpm typescript tsx aws-cdk; do \
        npm install -g "$p" >/tmp/npm.log 2>&1 || { failed+=("$p"); tail -n 3 /tmp/npm.log; }; \
    done; \
    npm cache clean --force >/dev/null 2>&1; mise reshim; \
    if ((${#failed[@]})); then echo "WARNING: npm packages not installed: ${failed[*]}"; fi

# omp (oh-my-pi) coding agent: official installer, SHA-256 checked, native arm64 or x86_64 binary
# in ~/.local/bin. Skipped with a warning if the network blocks it.
RUN (curl -fsSL https://omp.sh/install | sh && omp --version) || echo "WARNING: omp not installed"

# Kiro CLI (AWS): official installer, checksum-verified, native arm64 or x86_64, into ~/.local/bin.
RUN (curl -fsSL https://cli.kiro.dev/install | bash -s -- --no-modify-path && kiro-cli --version) \
    || echo "WARNING: Kiro CLI not installed"

# Python CLIs as isolated uv tools: AI, cloud, config management, linting. Same skip-on-failure rule.
RUN failed=(); \
    tools=("--python 3.12 aider-chat" "--with llm-ollama llm" "huggingface_hub[cli]" "azure-cli" "--with ansible ansible-core" \
           "--python 3.12 checkov" "pre-commit" "yamllint" "httpie"); \
    for t in "${tools[@]}"; do \
        read -ra args <<<"$t"; \
        uv tool install "${args[@]}" >/tmp/uv.log 2>&1 || { failed+=("$t"); tail -n 3 /tmp/uv.log; }; \
    done; \
    uv cache clean; \
    if ((${#failed[@]})); then echo "WARNING: Python tools not installed: ${failed[*]}"; fi

# Shell setup plus a single state directory for logins and AI agent settings. A named volume is
# mounted on ~/.state (see devcontainer.json), so these survive container rebuilds.
RUN mkdir -p ~/.state ~/.config ~/.config/containers \
    && for d in .omp .codex .gemini .copilot .aws .azure .kube; do rm -rf "${HOME:?}/$d" && ln -s ".state/${d#.}" "$HOME/$d"; done \
    && for d in gcloud gh glab-cli; do ln -s "../.state/$d" "$HOME/.config/$d"; done \
    && printf '[storage]\ndriver = "overlay"\n\n[storage.options.overlay]\nmount_program = "/usr/bin/fuse-overlayfs"\n' \
        > ~/.config/containers/storage.conf \
    && { \
        echo ''; \
        echo '# platform devcontainer'; \
        echo 'eval "$(mise activate zsh)"'; \
        echo 'eval "$(direnv hook zsh)"'; \
        echo 'alias k=kubectl tf=terraform tg=terragrunt'; \
        echo 'export HISTFILE="$HOME/.state/zsh_history" SAVEHIST=100000 HISTSIZE=100000'; \
    } >> ~/.zshrc \
    && { \
        echo ''; \
        echo '# platform devcontainer'; \
        echo 'eval "$(mise activate bash)"'; \
        echo 'eval "$(direnv hook bash)"'; \
        echo 'alias k=kubectl tf=terraform tg=terragrunt'; \
        echo 'export HISTFILE="$HOME/.state/bash_history"'; \
    } >> ~/.bashrc

# Usage telemetry off for bundled tools that support an opt-out.
ENV DO_NOT_TRACK=1 \
    CHECKPOINT_DISABLE=1 \
    AZURE_CORE_COLLECT_TELEMETRY=0 \
    CLOUDSDK_CORE_DISABLE_USAGE_REPORTING=true \
    HF_HUB_DISABLE_TELEMETRY=1 \
    AIDER_ANALYTICS_DISABLE=true \
    CDK_DISABLE_CLI_TELEMETRY=true \
    NEXT_TELEMETRY_DISABLED=1 \
    GEMINI_TELEMETRY_ENABLED=false \
    npm_config_update_notifier=false
RUN go telemetry off

# VPN helper (Tailscale + Mullvad exit node + kill switch); see README.
COPY --chmod=755 vpn.sh /usr/local/bin/vpn
COPY --chmod=755 ollama-sync.sh /usr/local/bin/ollama-sync

# Your own global packages: `npm install -g` and `bun add -g` work without sudo and land in the
# persistent ~/.state volume, so they survive rebuilds. Set after the image's own npm installs.
ENV NPM_CONFIG_PREFIX=/home/vscode/.state/npm-global \
    BUN_INSTALL=/home/vscode/.state/bun
ENV PATH=/home/vscode/.local/share/mise/shims:/home/vscode/.state/npm-global/bin:/home/vscode/.state/bun/bin:/home/vscode/.local/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
