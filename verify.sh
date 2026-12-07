#!/usr/bin/env bash
# Post-boot verification script for RunPod setup.
set -euo pipefail

TARGET_HOME="${TARGET_HOME:-${HOME:-/root}}"
if [ -f "${TARGET_HOME}/.runpod_env" ]; then
    # shellcheck disable=SC1091
    . "${TARGET_HOME}/.runpod_env"
fi

_ok()   { printf '[OK]   %s\n' "$*"; }
_warn() { printf '[WARN] %s\n' "$*"; }
_miss() { printf '[MISS] %s\n' "$*"; }

_check_secret() {
    local name="$1"
    if [ -n "${!name:-}" ]; then
        _ok "${name}: set (masked)"
    else
        _miss "${name}: unset"
    fi
}

_check_cmd() {
    local cmd="$1"
    local label="${2:-$1}"
    if command -v "$cmd" >/dev/null 2>&1; then
        _ok "${label}: $(command -v "$cmd")"
    else
        _miss "${label}: not found"
    fi
}

printf '=== 1. Environment Variables (Masked) ===\n'
for _v in GH_TOKEN GITHUB_TOKEN HF_TOKEN WANDB_API_KEY OPENAI_API_KEY ANTHROPIC_API_KEY GEMINI_API_KEY; do
    _check_secret "$_v"
done
printf '       RUNPOD_PERSIST_DIR=%s\n' "${RUNPOD_PERSIST_DIR:-unset}"
printf '       HF_HOME=%s\n' "${HF_HOME:-unset}"
printf '       UV_CACHE_DIR=%s\n' "${UV_CACHE_DIR:-unset}"
printf '       PIP_BREAK_SYSTEM_PACKAGES=%s\n' "${PIP_BREAK_SYSTEM_PACKAGES:-unset}"

printf '\n=== 2. Git & GitHub CLI ===\n'
if author_ident="$(git var GIT_AUTHOR_IDENT 2>/dev/null)"; then
    _ok "GIT_AUTHOR_IDENT: ${author_ident}"
else
    _miss "GIT_AUTHOR_IDENT: not configured"
fi
if committer_ident="$(git var GIT_COMMITTER_IDENT 2>/dev/null)"; then
    _ok "GIT_COMMITTER_IDENT: ${committer_ident}"
else
    _miss "GIT_COMMITTER_IDENT: not configured"
fi
if cred_helper="$(git config --get credential.helper 2>/dev/null)"; then
    _ok "credential.helper: ${cred_helper}"
else
    _miss "credential.helper: unset"
fi
if command -v gh >/dev/null 2>&1; then
    if gh auth status >/dev/null 2>&1; then
        _ok "gh auth status: authenticated"
    else
        _warn "gh installed, but 'gh auth status' failed (check GH_TOKEN)"
    fi
else
    _miss "gh: not installed"
fi

printf '\n=== 3. Env Propagation Targets ===\n'
if [ -f "${TARGET_HOME}/.runpod_env" ]; then
    _ok "${TARGET_HOME}/.runpod_env exists"
else
    _miss "${TARGET_HOME}/.runpod_env missing"
fi
if [ -f "${TARGET_HOME}/.bashrc" ] && head -n 1 "${TARGET_HOME}/.bashrc" | grep -qF ".runpod_env"; then
    _ok "${TARGET_HOME}/.bashrc line 1 sources .runpod_env"
else
    _warn "${TARGET_HOME}/.bashrc line 1 does not source .runpod_env"
fi
if [ -f /etc/profile.d/99-runpod-setup.sh ]; then
    _ok "/etc/profile.d/99-runpod-setup.sh exists"
else
    _warn "/etc/profile.d/99-runpod-setup.sh missing"
fi
if [ -f "${TARGET_HOME}/.ssh/environment" ]; then
    _ok "${TARGET_HOME}/.ssh/environment exists"
else
    _miss "${TARGET_HOME}/.ssh/environment missing"
fi
if [ -f /etc/environment ] && grep -qF "runpod-setup-env" /etc/environment; then
    _ok "/etc/environment has managed block"
else
    _warn "/etc/environment missing managed block"
fi
if [ -f /etc/ssh/sshd_config ] && grep -Eq '^[[:space:]]*PermitUserEnvironment[[:space:]]+yes([[:space:]]|$)' /etc/ssh/sshd_config; then
    _ok "sshd_config: PermitUserEnvironment yes"
else
    _warn "sshd_config: PermitUserEnvironment yes not detected"
fi

printf '\n=== 4. Disk Usage ===\n'
df -h / /workspace 2>/dev/null || df -h /

printf '\n=== 5. Base CLIs ===\n'
for _c in git gh tmux rg fd jq htop; do
    _check_cmd "$_c"
done

printf '\n=== 6. Python / PyTorch / CUDA ===\n'
_check_cmd python3
_check_cmd uv
_check_cmd mkvenv
if command -v python3 >/dev/null 2>&1; then
    if torch_info="$(python3 -c 'import torch; print(f"torch={torch.__version__}, cuda_available={torch.cuda.is_available()}")' 2>/dev/null)"; then
        _ok "PyTorch: ${torch_info}"
    else
        _warn "PyTorch: not installed in active python3"
    fi
fi
if command -v nvidia-smi >/dev/null 2>&1; then
    gpu_line="$(nvidia-smi --query-gpu=name,memory.total --format=csv,noheader 2>/dev/null | head -n 1 || true)"
    if [ -n "$gpu_line" ]; then
        _ok "GPU: ${gpu_line}"
    else
        _warn "nvidia-smi present, no GPU reported"
    fi
else
    _warn "nvidia-smi: not found"
fi

printf '\n=== 7. LLM CLIs ===\n'
_check_cmd hf "hf (huggingface_hub)"
_check_cmd wandb
_check_cmd vllm "vllm (isolated)"

printf '\n=== 8. AI Agent CLIs ===\n'
if command -v node >/dev/null 2>&1; then
    _ok "node: $(node -v) ($(command -v node))"
else
    _miss "node: not found"
fi
_check_cmd npm
_check_cmd claude
_check_cmd codex
_check_cmd agy "agy (Antigravity CLI)"
