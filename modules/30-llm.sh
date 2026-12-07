#!/usr/bin/env bash
# LLM tooling module (30-llm).
set -euo pipefail

_MOD_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
_ROOT_DIR="$(cd "${_MOD_DIR}/.." && pwd)"
# shellcheck disable=SC1091
. "${_ROOT_DIR}/lib/common.sh"

resolve_persist_dir
ensure_persist_layout
prepend_path "${RUNPOD_PERSIST_DIR}/bin"

export UV_CACHE_DIR="${UV_CACHE_DIR:-${RUNPOD_PERSIST_DIR}/cache/uv}"
export UV_TOOL_DIR="${UV_TOOL_DIR:-${RUNPOD_PERSIST_DIR}/uv-tools}"
export UV_TOOL_BIN_DIR="${UV_TOOL_BIN_DIR:-${RUNPOD_PERSIST_DIR}/bin}"

if ! command -v uv >/dev/null 2>&1; then
    log_info "[30-llm] uv not found; invoking 20-ml.sh..."
    bash "${_MOD_DIR}/20-ml.sh"
fi

upgrade_flag=()
if [ "${RUNPOD_SETUP_UPGRADE:-0}" = "1" ]; then
    upgrade_flag=(--upgrade)
fi

if ! command -v hf >/dev/null 2>&1 || [ "${RUNPOD_SETUP_UPGRADE:-0}" = "1" ]; then
    log_info "[30-llm] Installing huggingface_hub CLI (hf)..."
    uv tool install "${upgrade_flag[@]}" "huggingface_hub[cli]"
fi

if [ "${RUNPOD_INSTALL_WANDB:-1}" = "1" ]; then
    if ! command -v wandb >/dev/null 2>&1 || [ "${RUNPOD_SETUP_UPGRADE:-0}" = "1" ]; then
        log_info "[30-llm] Installing wandb CLI..."
        uv tool install "${upgrade_flag[@]}" wandb
    fi
fi

if [ "${RUNPOD_INSTALL_VLLM:-0}" = "1" ]; then
    log_info "[30-llm] Installing isolated vLLM environment..."
    bash "${_ROOT_DIR}/scripts/install_vllm.sh"
fi

log_info "[30-llm] Done."
