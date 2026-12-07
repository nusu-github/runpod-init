#!/usr/bin/env bash
# AI Agent CLIs module (40-agents): Node.js 22+ LTS, OpenAI Codex CLI, Claude Code, Antigravity CLI (agy).
set -euo pipefail

_MOD_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
_ROOT_DIR="$(cd "${_MOD_DIR}/.." && pwd)"
# shellcheck disable=SC1091
. "${_ROOT_DIR}/lib/common.sh"

TARGET_HOME="${TARGET_HOME:-${HOME:-/root}}"
resolve_persist_dir
ensure_persist_layout
prepend_path "${TARGET_HOME}/.local/bin"
prepend_path "${RUNPOD_PERSIST_DIR}/npm-global/bin"
prepend_path "${RUNPOD_PERSIST_DIR}/node/bin"
prepend_path "${RUNPOD_PERSIST_DIR}/bin"

export NPM_CONFIG_PREFIX="${NPM_CONFIG_PREFIX:-${RUNPOD_PERSIST_DIR}/npm-global}"
export NPM_CONFIG_CACHE="${NPM_CONFIG_CACHE:-${RUNPOD_PERSIST_DIR}/cache/npm}"

if [ "${RUNPOD_PERSIST_AGENT_CONFIG:-1}" = "1" ]; then
    if [[ "$RUNPOD_PERSIST_DIR" == /workspace* ]] || [ "${RUNPOD_FORCE_PERSIST_AGENT_CONFIG:-0}" = "1" ]; then
        link_persist_dotdir "${TARGET_HOME}/.claude" ".claude"
        link_persist_dotdir "${TARGET_HOME}/.codex" ".codex"
        link_persist_dotdir "${TARGET_HOME}/.gemini" ".gemini"
    fi
fi

_node_major_version() {
    if ! command -v node >/dev/null 2>&1; then
        echo "0"
        return 0
    fi
    local ver
    ver="$(node -v 2>/dev/null || echo "v0")"
    ver="${ver#v}"
    echo "${ver%%.*}"
}

_install_node_if_needed() {
    local major
    major="$(_node_major_version)"
    if [ "$major" -ge 22 ] && [ "${RUNPOD_SETUP_UPGRADE:-0}" != "1" ]; then
        return 0
    fi

    local raw_arch arch
    raw_arch="$(uname -m)"
    case "$raw_arch" in
        x86_64|amd64) arch="x64" ;;
        aarch64|arm64) arch="arm64" ;;
        *)
            log_warn "[40-agents] Unsupported architecture for Node.js binary: ${raw_arch}"
            return 1
            ;;
    esac

    local node_ver="${RUNPOD_NODE_VERSION:-latest-v22.x}"
    local base_url shasums_url tarball_pattern
    if [ "$node_ver" = "latest-v22.x" ]; then
        base_url="https://nodejs.org/dist/latest-v22.x"
        tarball_pattern="node-v22\\.[0-9]+\\.[0-9]+-linux-${arch}\\.tar\\.gz$"
    else
        local clean_ver="v${node_ver#v}"
        base_url="https://nodejs.org/dist/${clean_ver}"
        tarball_pattern="node-${clean_ver}-linux-${arch}\\.tar\\.gz$"
    fi
    shasums_url="${base_url}/SHASUMS256.txt"

    log_info "[40-agents] Resolving Node.js (${node_ver}, ${arch})..."
    local shasums_line expected_sha filename
    shasums_line="$(curl -fsSL "$shasums_url" | grep -E "$tarball_pattern" | head -n 1 || true)"
    if [ -z "$shasums_line" ]; then
        log_error "[40-agents] Could not find Node.js tarball matching ${tarball_pattern} in ${shasums_url}"
        return 1
    fi
    expected_sha="$(printf '%s' "$shasums_line" | awk '{print $1}')"
    filename="$(printf '%s' "$shasums_line" | awk '{print $2}')"

    local tmp_dir
    tmp_dir="$(mktemp -d)"
    # shellcheck disable=SC2064
    trap "rm -rf '$tmp_dir'" RETURN

    log_info "[40-agents] Downloading ${filename}..."
    curl -fsSL "${base_url}/${filename}" -o "${tmp_dir}/${filename}"

    local actual_sha
    actual_sha="$(sha256sum "${tmp_dir}/${filename}" | awk '{print $1}')"
    if [ "$actual_sha" != "$expected_sha" ]; then
        log_error "[40-agents] SHA256 mismatch for ${filename}: expected ${expected_sha}, got ${actual_sha}"
        return 1
    fi

    mkdir -p "${tmp_dir}/extract"
    tar -xzf "${tmp_dir}/${filename}" -C "${tmp_dir}/extract" --strip-components=1

    local node_dest="${RUNPOD_PERSIST_DIR}/node"
    local node_stage="${RUNPOD_PERSIST_DIR}/node.staging.$$"
    rm -rf "$node_stage"
    mv "${tmp_dir}/extract" "$node_stage"
    rm -rf "${node_dest}.old"
    if [ -d "$node_dest" ]; then
        mv "$node_dest" "${node_dest}.old"
    fi
    mv "$node_stage" "$node_dest"
    rm -rf "${node_dest}.old"

    prepend_path "${node_dest}/bin"
    log_info "[40-agents] Node.js installed: $(node -v)"
}

if [ "${RUNPOD_INSTALL_CODEX:-1}" = "1" ]; then
    _install_node_if_needed
    if ! command -v codex >/dev/null 2>&1 || [ "${RUNPOD_SETUP_UPGRADE:-0}" = "1" ]; then
        log_info "[40-agents] Installing @openai/codex..."
        npm install -g @openai/codex@latest --no-audit --no-fund
    fi
fi

if [ "${RUNPOD_INSTALL_CLAUDE:-1}" = "1" ]; then
    if ! command -v claude >/dev/null 2>&1 || [ "${RUNPOD_SETUP_UPGRADE:-0}" = "1" ]; then
        log_info "[40-agents] Installing Claude Code via official installer..."
        curl -fsSL https://claude.ai/install.sh | bash
    fi
    prepend_path "${TARGET_HOME}/.local/bin"
fi

if [ "${RUNPOD_INSTALL_ANTIGRAVITY:-1}" = "1" ]; then
    if [ "${RUNPOD_SETUP_UPGRADE:-0}" = "1" ] && [ -f "${RUNPOD_PERSIST_DIR}/bin/agy" ]; then
        rm -f "${RUNPOD_PERSIST_DIR}/bin/agy"
    fi
    if ! command -v agy >/dev/null 2>&1; then
        log_info "[40-agents] Installing Antigravity CLI (agy) to ${RUNPOD_PERSIST_DIR}/bin..."
        curl -fsSL https://antigravity.google/cli/install.sh | bash -s -- --dir "${RUNPOD_PERSIST_DIR}/bin"
    fi
fi

log_info "[40-agents] Done."
