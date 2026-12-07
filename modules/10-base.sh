#!/usr/bin/env bash
# Base CLI tools module (10-base).
set -euo pipefail

_MOD_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
_ROOT_DIR="$(cd "${_MOD_DIR}/.." && pwd)"
# shellcheck disable=SC1091
. "${_ROOT_DIR}/lib/common.sh"

TARGET_HOME="${TARGET_HOME:-${HOME:-/root}}"
resolve_persist_dir
ensure_persist_layout
prepend_path "${RUNPOD_PERSIST_DIR}/bin"

log_info "[10-base] Checking base CLI packages..."
apt_install_if_missing \
    git curl ca-certificates gnupg tmux ripgrep fd-find jq htop less unzip openssh-client procps

if ! command -v gh >/dev/null 2>&1; then
    if command -v apt-get >/dev/null 2>&1; then
        log_info "[10-base] Installing GitHub CLI (gh)..."
        mkdir -p /etc/apt/keyrings
        chmod 755 /etc/apt/keyrings
        curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg \
            -o /etc/apt/keyrings/githubcli-archive-keyring.gpg
        chmod go+r /etc/apt/keyrings/githubcli-archive-keyring.gpg
        printf 'deb [arch=%s signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main\n' \
            "$(dpkg --print-architecture)" \
            > /etc/apt/sources.list.d/github-cli.list
        export RUNPOD_APT_UPDATED=0
        apt_update_once
        DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends gh
    else
        log_warn "[10-base] apt-get unavailable; skipping gh installation."
    fi
fi

if command -v fdfind >/dev/null 2>&1 && ! command -v fd >/dev/null 2>&1; then
    ln -sf "$(command -v fdfind)" "${RUNPOD_PERSIST_DIR}/bin/fd"
fi

if [ ! -f "${TARGET_HOME}/.tmux.conf" ] && [ -f "${_ROOT_DIR}/config/tmux.conf" ]; then
    cp "${_ROOT_DIR}/config/tmux.conf" "${TARGET_HOME}/.tmux.conf"
fi

log_info "[10-base] Done."
