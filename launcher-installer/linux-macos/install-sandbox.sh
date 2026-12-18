#!/usr/bin/env bash
set -euo pipefail

# Set full Artifactory image references here (without https://).
BASE_IMAGE_URL="alpertk0/opencode-sandbox-base:latest"
CODER_IMAGE_URL="alpertk0/opencode-sandbox-coder:latest"

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

SANDBOX_CONFIG_DIR="${SANDBOX_CONFIG_DIR:-$HOME/.config/opencode-sandbox}"
ENV_FILE="${SANDBOX_CONFIG_DIR}/.env"

DOCKER_OK=1
if ! command -v docker >/dev/null 2>&1 || ! docker info >/dev/null 2>&1; then
  DOCKER_OK=0
  echo "WARNING: Docker kurulumu tespit edilemedi." >&2
  echo "         Sisteminizde Docker'ın kurulu ve açık olduğundan emin olunuz." >&2
fi

seed_global_config() {
  mkdir -p "${SANDBOX_CONFIG_DIR}/agents" \
           "${SANDBOX_CONFIG_DIR}/skills/example-skill"

  local _file
  _file="${SANDBOX_CONFIG_DIR}/opencode.jsonc"
  if [[ -f "${_file}" ]]; then
    echo "${_file} already present, skipped."
  else
    cat > "${_file}" <<'EOF'
{
  "$schema": "https://opencode.ai",
  "model": "local-provider/Qwen4-35b",
  "provider": {
    "local-provider": {
      "npm": "@ai-sdk/openai-compatible",
      "name": "Local Provider",
      "options": {
        "baseURL": "http://host.docker.internal:9005/v1",
        "apiKey": "${OPENCODE_API_KEY}"
      },
      "models": {
        "Qwen4-35b": {
          "name": "Qwen4-35b",
          "attachment": true,
          "modalities": {
            "input": ["text", "image"],
            "output": ["text"]
          },
          "limit": {
            "context": 200000,
            "output": 32000
          }
        }
      }
    }
  }
}
EOF
    echo "Seeded ${_file}."
  fi

  _file="${SANDBOX_CONFIG_DIR}/agents/example-agent.md"
  if [[ -f "${_file}" ]]; then
    echo "${_file} already present, skipped."
  else
    cat > "${_file}" <<'EOF'
---
name: example-agent
description: Example agent template seeded by install-sandbox. Disabled by default.
mode: subagent
disable: true
---

# Example Agent (template, DISABLED)

Seeded into ${SANDBOX_CONFIG_DIR}/agents/ so you can see where custom agents live.
Disabled via the 'disable: true' frontmatter field, so OpenCode will NOT activate it.
To make it an active agent, remove the 'disable: true' line and edit this body.
EOF
    echo "Seeded ${_file}."
  fi

  _file="${SANDBOX_CONFIG_DIR}/skills/example-skill/SKILL.md"
  if [[ -f "${_file}" ]]; then
    echo "${_file} already present, skipped."
  else
    cat > "${_file}" <<'EOF'
<!--
Example Skill (template, DISABLED). Seeded into ${SANDBOX_CONFIG_DIR}/skills/example-skill/.
Intentionally NOT active because this file has NO YAML frontmatter.
To enable it, replace the top with real frontmatter:

    ---
    name: example-skill
    description: One-line description of what this skill does
    ---

Then edit the body below with your skill's instructions/workflow.
-->

# Example Skill (template, DISABLED)

Replace this body with your skill's instructions. Add the frontmatter shown above
to activate this skill in your global sandbox configuration.
EOF
    echo "Seeded ${_file}."
  fi
}

handle_api_key() {
  if [[ ! -t 0 ]]; then
    echo "Non-interactive run: skipping API key prompt; existing value preserved."
    return 0
  fi
  local _api_key
  printf 'OpenCode API key (leave blank to keep current value): '
  if ! IFS= read -r -s _api_key; then
    printf '\nInput cancelled; existing value preserved.\n'
    return 0
  fi
  printf '\n'
  if [[ -z "${_api_key}" ]]; then
    echo "Existing API key preserved."
    return 0
  fi
  mkdir -p "$(dirname -- "${ENV_FILE}")"
  # Apply permissions to existing files too; umask alone only affects new files.
  (
    umask 077
    touch "${ENV_FILE}"
    chmod 600 "${ENV_FILE}"
    printf 'OPENCODE_API_KEY=%s\n' "${_api_key}" > "${ENV_FILE}"
  )
  export OPENCODE_API_KEY="${_api_key}"
  echo "API key updated in ${ENV_FILE} (mode 600)."
  echo "The parent terminal environment is unchanged; an old exported key there may override this file."
}

open_config_dir() {
  mkdir -p "${SANDBOX_CONFIG_DIR}"
  echo "Global config dir: ${SANDBOX_CONFIG_DIR}"
  if command -v xdg-open >/dev/null 2>&1; then
    xdg-open "${SANDBOX_CONFIG_DIR}" || true
  elif command -v open >/dev/null 2>&1; then
    open "${SANDBOX_CONFIG_DIR}" || true
  else
    echo "No GUI opener found (xdg-open/open unavailable); open the directory manually."
  fi
}

# Full Docker image references, e.g. registry.example.com/docker-local/image:tag.
# Authenticate beforehand with: docker login registry.example.com
pull_image() {
  local _variant="$1" _image _target
  if ! command -v docker >/dev/null 2>&1 || ! docker info >/dev/null 2>&1; then
    echo "Docker unavailable; installation skipped." >&2
    return 1
  fi
  if [[ "${_variant}" == "base" ]]; then
    _image="${BASE_IMAGE_URL}"
    _target="opencode-sandbox-base:latest"
  else
    _image="${CODER_IMAGE_URL}"
    _target="opencode-sandbox:latest"
  fi
  if [[ -z "${_image}" ]]; then
    echo "Set BASE_IMAGE_URL / CODER_IMAGE_URL at the top of this script first." >&2
    return 1
  fi
  if [[ -z "${_image}" || "${_image}" == -* || "${_image}" == *://* || "${_image}" != */* || "${_image}" =~ [[:space:]] ]]; then
    echo "Invalid image reference; enter registry/repository/image:tag without https://." >&2
    return 1
  fi
  if ! docker pull "${_image}"; then
    echo "Pull failed. Check image path, tag, permissions and docker login." >&2
    return 1
  fi
  if ! docker tag "${_image}" "${_target}"; then
    echo "Local image tagging failed; launcher unchanged." >&2
    return 1
  fi
  echo "Image ready: ${_image} -> ${_target}"
}

# Install the Linux/macOS launcher into ~/.local/bin.
install_launcher() {
  local _src="$1"
  local _dst="${HOME}/.local/bin/opencode-sandbox"
  if [[ ! -f "${_src}" ]]; then
    echo "error: launcher not found: ${_src}" >&2
    exit 1
  fi
  mkdir -p "${HOME}/.local/bin"
  cp -f "${_src}" "${_dst}"
  chmod +x "${_dst}"
  echo "Installed launcher: ${_dst} <- ${_src}"
}

show_menu() {
  local _choice
  while true; do
    echo
    echo "Sandbox Kur / Güncelle"
    echo "1: Sandbox Temel Versiyon      (OpenCode)"
    echo "2: Sandbox Kodlama Versiyon    (OpenCode + Graphify + Serena + Memory)"
    echo "3: Api Key Güncelle"
    echo "4: Global Ayar Klasörünü Aç"
    echo "0: İptal Et"
    printf 'Seçim: '
    read -r _choice || _choice=""
    case "${_choice}" in
      1)
        if pull_image "base"; then
          seed_global_config
          install_launcher "${SCRIPT_DIR}/launchers/opencode-sandbox-base"
        fi
        ;;
      2)
        if pull_image "coder"; then
          seed_global_config
          install_launcher "${SCRIPT_DIR}/launchers/opencode-sandbox-coder"
        fi
        ;;
      3) handle_api_key ;;
      4) open_config_dir ;;
      0|'') break ;;
      *) echo "Geçersiz seçim: ${_choice}" ;;
    esac
  done
  echo "İptal edildi."
}

if [[ -t 0 ]]; then
  show_menu
else
  echo "Non-interactive run: menu and launcher installation skipped."
  handle_api_key
  exit 0
fi
