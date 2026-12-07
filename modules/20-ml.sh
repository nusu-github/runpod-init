#!/usr/bin/env bash
# PyTorch / ML development environment module (20-ml).
set -euo pipefail

_MOD_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
_ROOT_DIR="$(cd "${_MOD_DIR}/.." && pwd)"
# shellcheck disable=SC1091
. "${_ROOT_DIR}/lib/common.sh"

resolve_persist_dir
ensure_persist_layout
prepend_path "${RUNPOD_PERSIST_DIR}/bin"

if ! command -v uv >/dev/null 2>&1; then
    log_info "[20-ml] Installing uv to ${RUNPOD_PERSIST_DIR}/bin..."
    curl -LsSf https://astral.sh/uv/install.sh | env UV_INSTALL_DIR="${RUNPOD_PERSIST_DIR}/bin" UV_NO_MODIFY_PATH=1 sh
elif [ "${RUNPOD_SETUP_UPGRADE:-0}" = "1" ]; then
    uv self update >/dev/null 2>&1 || true
fi

if [ "${RUNPOD_PIP_BREAK_SYSTEM_PACKAGES:-1}" = "1" ]; then
    export PIP_BREAK_SYSTEM_PACKAGES=1
fi

mkvenv_path="${RUNPOD_PERSIST_DIR}/bin/mkvenv"
cat > "$mkvenv_path" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

target="${1:-/workspace/.venv}"
if ! command -v uv >/dev/null 2>&1; then
    echo "Error: uv is not installed." >&2
    exit 1
fi

echo "[mkvenv] Creating venv with --system-site-packages at: ${target}"
uv venv --system-site-packages "$target"
echo "[mkvenv] Activate with: source ${target}/bin/activate"
EOF
chmod +x "$mkvenv_path"

log_info "[20-ml] Done."
