# Platform engineering dev container

A VS Code dev container for DevOps and platform work, with AI coding agents, runtimes, Kubernetes, infrastructure as code, cloud and container tooling already installed. The only things the host needs are Docker and VS Code.

It builds natively on Apple Silicon (linux/arm64) and on Intel or AMD machines (linux/amd64). Nothing in the build hardcodes an architecture.

## Start it

1. Install a Docker engine: Docker Desktop, OrbStack, Colima or Rancher Desktop on a Mac; Docker Desktop or Docker Engine elsewhere. Give it at least 4 CPUs, 8 GB of memory and 32 GB of disk.
2. Install VS Code and the Dev Containers extension (`ms-vscode-remote.remote-containers`).
3. Open this folder in VS Code and run **Dev Containers: Reopen in Container**.

The first build downloads several gigabytes and takes a while. Later starts reuse the image.

When the container is created, `.devcontainer/post-create.sh` prints one line per tool. Run it again at any time with `bash .devcontainer/post-create.sh --strict`; it exits non-zero if any tool is missing.

## What is inside

| Area | Tools |
|---|---|
| Runtimes | Node LTS, pnpm, TypeScript, tsx, Bun, Deno, Python 3.13, uv, Go |
| AI agents | omp (oh-my-pi), OpenAI Codex CLI, Gemini CLI, GitHub Copilot CLI, opencode, Aider, llm, Hugging Face `hf` |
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

## Local models

Run Ollama on the Mac itself so it can use the GPU. Inside the container `OLLAMA_HOST` points at `http://host.docker.internal:11434`, so tools such as Aider and llm reach it without extra setup.

## Privacy: VPN, kill switch, no inbound access

- **No inbound access.** The container publishes and forwards no ports, and Tailscale runs with shields up, so nothing on the network or the tailnet can connect in. Containers started by the inner Docker engine are only reachable from inside this container.
- **All traffic through Mullvad.** Tailscale is installed in the container and routes everything, DNS included, through a Mullvad exit node. Someone watching the local network sees one encrypted WireGuard tunnel, not which sites you use. Mullvad exit nodes need the Mullvad add-on on your Tailscale account.
- **Kill switch.** Every time the container starts, `vpn start` blocks all outbound traffic that is not inside the tunnel, including traffic from inner Docker containers. Only Tailscale's own connection and the Docker host (for Ollama) are exempt. If the tunnel drops, the internet stops; nothing leaks.
- **Telemetry off.** Usage reporting is switched off for the tools that support an opt-out (HashiCorp, Azure, gcloud, Hugging Face, Aider, AWS CDK, Gemini CLI, Go, and anything honouring `DO_NOT_TRACK`). Also set `telemetry.telemetryLevel` to `off` in VS Code on the host; that setting cannot be applied from inside the container.

Setup (once per machine):

1. Copy `.devcontainer/.env.example` to `.devcontainer/.env` and put a Tailscale auth key in `TS_AUTH_KEY` (an ephemeral, reusable key is best). Optionally pin `TS_EXIT_NODE`; otherwise Tailscale's suggested exit node is used, which with the Mullvad add-on is the nearest Mullvad server. `.env` is git-ignored and must exist, or the container will not start.
2. Open the container. On every start `vpn start` turns the kill switch on first, logs in with the key, and selects the exit node, so the tunnel is up from the start with no manual step.
3. Run `vpn status`; `mullvad_exit_ip: true` confirms traffic leaves through Mullvad.

If the tailnet offers no exit node, the container stays offline (kill switch closed) and `vpn start` says so. `vpn up <node>` switches to a specific node at any time.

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
