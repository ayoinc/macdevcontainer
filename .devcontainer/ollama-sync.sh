#!/usr/bin/env bash
# ollama-sync: use the Ollama server on the host (the Mac) as the default local model.
#
# omp and llm discover Ollama's models themselves (OLLAMA_HOST). This checks that Ollama is
# reachable, lists its models, and sets the default model for omp and llm: OLLAMA_MODEL from
# .devcontainer/.env, else the first model. Runs on container create; rerun after `ollama pull`.
set -uo pipefail

host="${OLLAMA_HOST:-http://host.docker.internal:11434}"
config_yml="$HOME/.omp/agent/config.yml"

if ! tags=$(curl -fsS --max-time 5 "$host/api/tags"); then
    echo "ollama-sync: no Ollama at $host. Start Ollama on the host, then rerun ollama-sync."
    exit 0
fi
mapfile -t models < <(jq -r '.models[].name' <<<"$tags")
if ((${#models[@]} == 0)); then
    echo "ollama-sync: Ollama is running but has no models. On the host: ollama pull <model>"
    exit 0
fi
default="${OLLAMA_MODEL:-${models[0]}}"

# omp default model, unless you already chose one (/model in omp writes the same setting).
mkdir -p "$(dirname "$config_yml")"
if grep -q '^modelRoles:' "$config_yml" 2>/dev/null; then
    echo "ollama-sync: omp already has a default model in $config_yml; left unchanged."
else
    printf 'modelRoles:\n  default: ollama/%s\n' "$default" >>"$config_yml"
fi
# llm-ollama names its models "ollama/<name>"; older plugin versions use the bare name.
llm models default "ollama/$default" >/dev/null 2>&1 || llm models default "$default" >/dev/null 2>&1 || true

echo "ollama-sync: ${#models[@]} model(s) at $host; default $default"
printf '  %s\n' "${models[@]}"
