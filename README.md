# Platform engineering dev container

A VS Code dev container for DevOps and platform work, with AI coding agents, runtimes, Kubernetes, infrastructure as code, cloud and container tooling already installed. The only things the host needs are Docker and VS Code.

It builds natively on Apple Silicon (linux/arm64) and on Intel or AMD machines (linux/amd64). Nothing in the build hardcodes an architecture.

## Start it

1. Install a Docker engine: Docker Desktop, OrbStack, Colima or Rancher Desktop on a Mac; Docker Desktop or Docker Engine elsewhere. Give it at least 4 CPUs, 6 GB of memory (12 GB or more recommended if you run kind or k3d clusters) and 32 GB of disk. In Docker Desktop: Settings, Resources.
2. Install VS Code and the Dev Containers extension (`ms-vscode-remote.remote-containers`).
3. Open this folder in VS Code and run **Dev Containers: Reopen in Container**.

The first build downloads several gigabytes and takes a while. Later starts reuse the image.

When the container is created, `.devcontainer/post-create.sh` prints one line per tool. Run it again at any time with `bash .devcontainer/post-create.sh --strict`; it exits non-zero if any tool is missing.

## What is inside

| Area | Tools |
|---|---|
| Runtimes | Node LTS, pnpm, TypeScript, tsx, Bun, Deno, Python 3.13, uv, Go |
| AI agents | omp (oh-my-pi), Kiro CLI, OpenAI Codex CLI, Gemini CLI, GitHub Copilot CLI, opencode, Aider, llm, Hugging Face `hf` |
| Containers | Docker engine (docker-in-docker) with buildx and compose, Podman, Buildah, Skopeo, dive, lazydocker, hadolint, container-structure-test, crane, oras, regctl, Dagger |
| Supply chain | Trivy, Grype, Syft, Cosign, Gitleaks |
| Kubernetes | kubectl, Helm, helmfile, Kustomize, kind, k3d, k9s, kubectx, kubens, stern, Argo CD CLI, Flux, Skaffold, Tilt, kubeconform, kube-linter, Popeye, kubeseal, Kyverno CLI |
| Infrastructure as code | Terraform, OpenTofu, Terragrunt, TFLint, Packer, Pulumi, AWS CDK, Ansible, Checkov, Infracost, Conftest, OPA |
| Cloud and Git hosting | AWS CLI v2, Azure CLI, Google Cloud CLI (with the GKE auth plugin), GitHub CLI, GitLab CLI |
| Secrets | SOPS, age, Vault |
| CI and utilities | act, actionlint, pre-commit, ShellCheck, shfmt, yamllint, HTTPie, jq, yq, just, Task, direnv, fzf, ripgrep, fd, bat, eza, lazygit, delta |

VS Code extensions for Docker, Kubernetes, Terraform, YAML, Ansible, GitHub Actions, Copilot, Codex, Gemini, Python, Go, Bun, Deno and shell scripts are installed in the container automatically.

## Logins persist across rebuilds

A named Docker volume, `platform-devcontainer-state`, is mounted at `~/.state`. The config folders for omp, Codex, Gemini, Copilot, AWS, Azure, gcloud, gh, glab and kubectl point into it, along with shell history. Sign in once and the login survives a rebuild. The volume is shared by every copy of this container on the machine; delete it with `docker volume rm platform-devcontainer-state` to sign everything out.

The inner Docker engine keeps its images in a second volume, so pulled images and kind or k3d clusters' images survive rebuilds too.

## AI models

The agents use hosted frontier models, configured in `.devcontainer/.env` (git-ignored; copy it from `.env.example`). Put in the keys for the providers you use; every agent in the container picks them up on the next rebuild:

| Variable | Used by |
|---|---|
| `ANTHROPIC_API_KEY` | omp, Aider, opencode |
| `OPENAI_API_KEY` | omp, Codex, Aider, opencode, llm |
| `GEMINI_API_KEY` | omp, Gemini CLI, Aider, opencode |
| `OPENROUTER_API_KEY` | omp, Aider, opencode (one key, many providers' models) |

Any other variable you add to `.env` (for example a provider's base URL) is passed into the container the same way.

Default models, also in `.env`: `AIDER_MODEL` (Aider), `GEMINI_MODEL` (Gemini CLI). omp and Codex keep their model choice in their own settings (`/model` in omp, `~/.codex/config.toml`), which live in the persistent `~/.state` volume. Subscription logins (`codex login`, `gemini` Google sign-in, `copilot` GitHub sign-in, `omp` `/login`) work too and survive rebuilds.

### Local models (Ollama)

Run [Ollama](https://ollama.com) on the Mac itself, so models use the Apple GPU, and pull the models you want, for example `ollama pull qwen3-coder`. Nothing leaves the machine, so this also works on networks that block hosted AI providers.

- The container reaches it at `http://host.docker.internal:11434` (`OLLAMA_HOST`; override it in `.env` to use an Ollama server elsewhere).
- omp and `llm` find Ollama's models through `OLLAMA_HOST` (omp's built-in `ollama` provider, `llm`'s Ollama plugin). On container create, `ollama-sync` checks Ollama is reachable and sets the default model for both to `OLLAMA_MODEL` from `.env`, or the first model Ollama lists; it leaves an omp default you chose yourself alone. Run `ollama-sync` again after pulling new models.
- Aider: `aider --model ollama_chat/<model>`, or set `AIDER_MODEL=ollama_chat/<model>` in `.env`.
- Context length: coding agents send long prompts (omp's alone is about 16,000 tokens), and Ollama's default context window is smaller. Raise it on the Mac, for example the **Context length** slider in Ollama's settings, or `OLLAMA_CONTEXT_LENGTH=32768 ollama serve`, and use a model built for at least that, such as `qwen3-coder` or `gpt-oss:20b`.
- In private mode the kill switch still lets the container reach Ollama on the host (port 11434 only).

## Installing your own packages

`npm install -g` and `bun add -g` work as the normal user, with no `sudo`. Global packages go to `~/.state/npm-global` and `~/.state/bun`, both on `PATH` and kept in the persistent volume, so they survive rebuilds. Project installs (`npm install`, `bun install`, `pnpm install`) work as usual in the workspace. In private mode the package registries are reached through the Mullvad tunnel like everything else.

## Privacy: VPN, kill switch, no inbound access

The dev container is the `dev` service of the Compose stack in `.devcontainer/compose.yaml`; add other services there and they start with it. The network mode is chosen on every container start by `.devcontainer/.env` (git-ignored, optional; copy it from `.env.example`). No `.env` means normal mode:

| `TS_AUTH_KEY` | Mode | Behaviour |
|---|---|---|
| empty (default) | Normal | Ordinary networking. No VPN, no kill switch. |
| set | Private | Kill switch on, Tailscale logs in with the key, and a **Mullvad** exit node is mandatory. With no Mullvad node, the container stays offline rather than leak. |

Change the key, then run **Dev Containers: Rebuild Container** to switch modes.

- **No inbound access (both modes).** The container publishes and forwards no ports. In private mode Tailscale also runs with shields up, so nothing on the tailnet can connect in.
- **All traffic through Mullvad (private mode).** Everything, DNS included, goes through a Mullvad exit node; non-Mullvad exit nodes are refused. Someone watching the local network sees one encrypted WireGuard tunnel, not which sites you use. Mullvad nodes need the Mullvad add-on on your Tailscale account.
- **Kill switch (private mode).** `vpn start` blocks all outbound traffic that is not inside the tunnel, including traffic from inner Docker containers. Only Tailscale's own connection is exempt. If the tunnel drops, the internet stops.
- **Telemetry off (both modes).** Usage reporting is switched off for the tools that support an opt-out (HashiCorp, Azure, gcloud, Hugging Face, Aider, AWS CDK, Gemini CLI, Go, and anything honouring `DO_NOT_TRACK`). Also set `telemetry.telemetryLevel` to `off` in VS Code on the host; that setting cannot be applied from inside the container.

Private mode setup:

1. Put a Tailscale auth key (ephemeral, reusable) in `TS_AUTH_KEY` in `.devcontainer/.env`. Optionally pin a node in `TS_EXIT_NODE`, for example `gb-lon-wg-001.mullvad.ts.net`; otherwise the node in use, Tailscale's suggestion, or the first Mullvad node offered is used.
2. Give the container's Tailscale nodes Mullvad access through the tailnet policy file. Ephemeral nodes get a new identity on every start, so ticking a device on the **Configure Mullvad VPN** page does not stick. Instead, on the [Access controls](https://console.tailscale.com/admin/acls) page, add a `nodeAttrs` rule that matches every node the auth key creates: a tag the key applies (`tag:devcontainer`, declared in `tagOwners`) or the key owner's login:

   ```json
   "nodeAttrs": [
     { "target": ["tag:devcontainer"], "attr": ["mullvad"] }
   ]
   ```

   Tailscale then allocates Mullvad licences to matching nodes as they join, first come first served, from the add-on's pool (five in the base plan).
3. Rebuild the container, then run `vpn status`; `mullvad_exit_ip: true` confirms traffic leaves through Mullvad. `vpn up <node>` switches Mullvad node at any time.

This setting hides your traffic from the local network. It does not make the work invisible to the organisation: check that tunnelling traffic is allowed under the project's security policy before using it on a DWP network or device.

## Changing the toolset

- Runtimes and CLIs are managed by [mise](https://mise.jdx.dev) in `.devcontainer/mise.toml`. Most are on `latest`; pin one by giving a version (for example `kubectl = "1.31"`) and rebuild. A repository you open can add its own `mise.toml`; `post-create.sh` installs it automatically.
- npm-based agents are in the `npm install -g` step of `.devcontainer/Dockerfile`; Python CLIs are `uv tool install` lines in the same file.
- Run `mise ls` inside the container to see installed versions.

## GitHub rate limits

mise downloads many tools from GitHub releases. If a build fails with a GitHub rate-limit error, pass a token as a build secret. Outside VS Code:

```sh
GITHUB_TOKEN=$(gh auth token) docker build --secret id=github_token,env=GITHUB_TOKEN .devcontainer
```

## Building for both architectures

To publish one image for both Apple Silicon and Intel machines:

```sh
docker buildx build --platform linux/arm64,linux/amd64 -t <registry>/platform-devcontainer:latest --push .devcontainer
```
