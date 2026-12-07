#!/usr/bin/env bash
# Standalone idempotent installer for vLLM in an isolated venv.
set -euo pipefail

_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
_ROOT_DIR="$(cd "${_SCRIPT_DIR}/.." && pwd)"
# shellcheck disable=SC1091
. "${_ROOT_DIR}/lib/common.sh"

resolve_persist_dir
ensure_persist_layout
prepend_path "${RUNPOD_PERSIST_DIR}/bin"

export UV_CACHE_DIR="${UV_CACHE_DIR:-${RUNPOD_PERSIST_DIR}/cache/uv}"

if ! command -v uv >/dev/null 2>&1; then
    log_info "[install_vllm] Installing uv..."
    curl -LsSf https://astral.sh/uv/install.sh | env UV_INSTALL_DIR="${RUNPOD_PERSIST_DIR}/bin" UV_NO_MODIFY_PATH=1 sh
fi

vllm_venv="${RUNPOD_PERSIST_DIR}/venvs/vllm"
if [ ! -x "${vllm_venv}/bin/python" ]; then
    log_info "[install_vllm] Creating isolated venv at ${vllm_venv}..."
    uv venv "$vllm_venv"
fi

pkg_spec="vllm"
if [ -n "${VLLM_VERSION:-}" ]; then
    pkg_spec="vllm==${VLLM_VERSION}"
fi

if [ ! -x "${vllm_venv}/bin/vllm" ] || [ "${RUNPOD_SETUP_UPGRADE:-0}" = "1" ]; then
    log_info "[install_vllm] Installing ${pkg_spec} into ${vllm_venv}..."
    uv pip install --python "${vllm_venv}/bin/python" "$pkg_spec"
fi

wrapper_path="${RUNPOD_PERSIST_DIR}/bin/vllm"
cat > "$wrapper_path" <<EOF
#!/usr/bin/env bash
exec "${vllm_venv}/bin/vllm" "\$@"
EOF
chmod +x "$wrapper_path"

log_info "[install_vllm] Done. Wrapper ready at ${wrapper_path}"
