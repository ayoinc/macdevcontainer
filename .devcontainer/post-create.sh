#!/usr/bin/env bash
# Runs once after the dev container is created (postCreateCommand).
# Prepares the persistent ~/.state volume, installs any project-level mise tools,
# and prints one line per prepackaged tool. --strict exits 1 if any tool is missing.
set -uo pipefail

strict=0
[[ "${1:-}" == "--strict" ]] && strict=1

# Targets of the ~/.<tool> symlinks created in the Dockerfile.
mkdir -p "$HOME"/.state/{omp,codex,gemini,copilot,aws,azure,kube,gcloud,gh,glab-cli,npm-global/bin,bun/bin}

# Local models: register the host's Ollama models with omp and llm (see README, "Local models").
ollama-sync

# Gemini CLI: no usage statistics or telemetry (only written if you have no settings yet).
[[ -f "$HOME/.gemini/settings.json" ]] \
    || echo '{"privacy":{"usageStatisticsEnabled":false},"telemetry":{"enabled":false}}' > "$HOME/.gemini/settings.json"

# Project-level tool versions (mise.toml or .tool-versions in the opened repository).
if [[ -f mise.toml || -f .mise.toml || -f .tool-versions ]]; then
    mise trust --yes && mise install
fi

tools=(
    "node --version" "bun --version" "deno --version" "python --version" "uv --version" "go version"
    "pnpm --version" "tsc --version" "tailscale version" "command -v vpn"
    "docker --version" "docker compose version" "docker buildx version"
    "podman --version" "buildah --version" "skopeo --version"
    "dive --version" "lazydocker --version" "hadolint --version" "container-structure-test version"
    "crane version" "oras version" "regctl version" "dagger version"
    "trivy --version" "grype version" "syft version" "cosign version"
    "kubectl version --client" "helm version --short" "helmfile --version" "kustomize version"
    "kind version" "k3d version" "k9s version --short" "kubectx --help" "kubens --help" "stern --version"
    "argocd version --client --short" "flux --version" "skaffold version" "tilt version"
    "kubeconform -v" "kube-linter version" "popeye version" "kubeseal --version" "kyverno version"
    "terraform version" "tofu version" "terragrunt --version" "tflint --version" "packer version"
    "pulumi version" "infracost --version" "conftest --version" "opa version" "checkov --version"
    "ansible --version"
    "aws --version" "az version" "gcloud --version" "gh --version" "glab version"
    "sops --version" "age --version" "vault version" "gitleaks version"
    "omp --version" "kiro-cli --version" "codex --version" "gemini --version" "copilot --version" "opencode --version"
    "aider --version" "llm --version" "hf version" "cdk --version"
    "act --version" "actionlint --version" "pre-commit --version" "shellcheck --version"
    "shfmt --version" "yamllint --version" "http --version"
    "jq --version" "yq --version" "just --version" "task --version" "direnv version" "fzf --version"
    "rg --version" "fd --version" "bat --version" "eza --version" "lazygit --version" "delta --version"
)

missing=()
for t in "${tools[@]}"; do
    if out=$(timeout 60 bash -c "$t" 2>&1 </dev/null); then
        printf '  ok       %-34s %s\n' "$t" "$(head -n1 <<<"$out" | cut -c1-70)"
    else
        printf '  MISSING  %-34s %s\n' "$t" "$(head -n1 <<<"$out" | cut -c1-70)"
        missing+=("$t")
    fi
done

if ((${#missing[@]})); then
    printf 'Failed version checks:\n'; printf '  %s\n' "${missing[@]}"
    ((strict)) && exit 1
else
    echo "All ${#tools[@]} tool checks passed."
fi
exit 0
