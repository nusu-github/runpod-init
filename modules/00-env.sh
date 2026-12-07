#!/usr/bin/env bash
# Core environment variable recovery and propagation module (00-env).

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    set -euo pipefail
fi

_ENV_MODULE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
_ENV_ROOT_DIR="$(cd "${_ENV_MODULE_DIR}/.." && pwd)"
# shellcheck disable=SC1091
. "${_ENV_ROOT_DIR}/lib/common.sh"

TARGET_HOME="${TARGET_HOME:-${HOME:-/root}}"
RUNPOD_ETC_ENVIRONMENT="${RUNPOD_ETC_ENVIRONMENT:-/etc/environment}"
RUNPOD_PROFILE_D_DIR="${RUNPOD_PROFILE_D_DIR:-/etc/profile.d}"
RUNPOD_SSHD_CONFIG="${RUNPOD_SSHD_CONFIG:-/etc/ssh/sshd_config}"
RUNPOD_SKIP_SSHD="${RUNPOD_SKIP_SSHD:-0}"

_RUNPOD_BASE_ENV_VARS=(
    GH_TOKEN
    GITHUB_TOKEN
    GH_PROMPT_DISABLED
    GIT_TERMINAL_PROMPT
    GIT_CONFIG_COUNT
    GIT_AUTHOR_NAME
    GIT_AUTHOR_EMAIL
    GIT_COMMITTER_NAME
    GIT_COMMITTER_EMAIL
    HF_TOKEN
    HUGGING_FACE_HUB_TOKEN
    WANDB_API_KEY
    WANDB_ENTITY
    WANDB_PROJECT
    OPENAI_API_KEY
    ANTHROPIC_API_KEY
    GEMINI_API_KEY
    OPENROUTER_API_KEY
    RUNPOD_API_KEY
    RUNPOD_SETUP_MODULES
    RUNPOD_SETUP_ASYNC
    RUNPOD_SETUP_STRICT
    RUNPOD_SETUP_UPGRADE
    RUNPOD_EXTRA_ENV_VARS
    RUNPOD_PERSIST_DIR
    RUNPOD_PIP_BREAK_SYSTEM_PACKAGES
    RUNPOD_INSTALL_WANDB
    RUNPOD_INSTALL_VLLM
    RUNPOD_INSTALL_CLAUDE
    RUNPOD_INSTALL_CODEX
    RUNPOD_INSTALL_ANTIGRAVITY
    RUNPOD_PERSIST_AGENT_CONFIG
    RUNPOD_NODE_VERSION
)

_parse_extra_env_vars() {
    local raw="${RUNPOD_EXTRA_ENV_VARS:-}"
    local normalized item
    normalized="${raw//,/ }"
    for item in $normalized; do
        if [[ "$item" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]]; then
            printf '%s\n' "$item"
        else
            log_warn "Ignoring invalid variable name in RUNPOD_EXTRA_ENV_VARS: ${item}"
        fi
    done
}

env_phase_load() {
    local v
    for v in "${_RUNPOD_BASE_ENV_VARS[@]}"; do
        load_from_pid1 "$v"
    done

    local extra_var
    while IFS= read -r extra_var; do
        [ -n "$extra_var" ] || continue
        load_from_pid1 "$extra_var"
    done < <(_parse_extra_env_vars)

    local count="${GIT_CONFIG_COUNT:-0}"
    if ! [[ "$count" =~ ^[0-9]+$ ]]; then
        log_warn "GIT_CONFIG_COUNT ('${count}') is not a non-negative integer; treating as 0."
        count=0
    fi

    local i
    for (( i = 0; i < count; i++ )); do
        load_from_pid1 "GIT_CONFIG_KEY_${i}"
        load_from_pid1 "GIT_CONFIG_VALUE_${i}"
    done

    # Mutual token aliasing
    if [ -n "${GH_TOKEN:-}" ] && [ -z "${GITHUB_TOKEN:-}" ]; then
        export GITHUB_TOKEN="$GH_TOKEN"
    elif [ -n "${GITHUB_TOKEN:-}" ] && [ -z "${GH_TOKEN:-}" ]; then
        export GH_TOKEN="$GITHUB_TOKEN"
    fi

    if [ -n "${HF_TOKEN:-}" ] && [ -z "${HUGGING_FACE_HUB_TOKEN:-}" ]; then
        export HUGGING_FACE_HUB_TOKEN="$HF_TOKEN"
    elif [ -n "${HUGGING_FACE_HUB_TOKEN:-}" ] && [ -z "${HF_TOKEN:-}" ]; then
        export HF_TOKEN="$HUGGING_FACE_HUB_TOKEN"
    fi

    # Non-interactive defaults for agent/autonomous runs
    export GH_PROMPT_DISABLED="${GH_PROMPT_DISABLED:-1}"
    export GIT_TERMINAL_PROMPT="${GIT_TERMINAL_PROMPT:-0}"

    resolve_persist_dir
    ensure_persist_layout

    # Persistent tool and cache directories (respecting explicit user overrides)
    export HF_HOME="${HF_HOME:-${RUNPOD_PERSIST_DIR}/cache/hf}"
    export UV_CACHE_DIR="${UV_CACHE_DIR:-${RUNPOD_PERSIST_DIR}/cache/uv}"
    export PIP_CACHE_DIR="${PIP_CACHE_DIR:-${RUNPOD_PERSIST_DIR}/cache/pip}"
    export TORCH_HOME="${TORCH_HOME:-${RUNPOD_PERSIST_DIR}/cache/torch}"
    export XDG_CACHE_HOME="${XDG_CACHE_HOME:-${RUNPOD_PERSIST_DIR}/cache/xdg}"
    export UV_TOOL_DIR="${UV_TOOL_DIR:-${RUNPOD_PERSIST_DIR}/uv-tools}"
    export UV_TOOL_BIN_DIR="${UV_TOOL_BIN_DIR:-${RUNPOD_PERSIST_DIR}/bin}"
    export NPM_CONFIG_PREFIX="${NPM_CONFIG_PREFIX:-${RUNPOD_PERSIST_DIR}/npm-global}"
    export NPM_CONFIG_CACHE="${NPM_CONFIG_CACHE:-${RUNPOD_PERSIST_DIR}/cache/npm}"

    # Prepend persistent and local bin directories to PATH
    prepend_path "${TARGET_HOME}/.local/bin"
    prepend_path "${RUNPOD_PERSIST_DIR}/npm-global/bin"
    prepend_path "${RUNPOD_PERSIST_DIR}/node/bin"
    prepend_path "${RUNPOD_PERSIST_DIR}/bin"
}

_validate_sshd_config() {
    local sshd_bin="$1"
    mkdir -p /run/sshd
    if compgen -G "/etc/ssh/ssh_host_*_key" >/dev/null; then
        "$sshd_bin" -t 2>/dev/null
        return $?
    fi
    local tmp_dir
    tmp_dir="$(mktemp -d)"
    ssh-keygen -q -t ed25519 -N "" -f "${tmp_dir}/hk"
    if "$sshd_bin" -t -h "${tmp_dir}/hk" 2>/dev/null; then
        rm -rf "$tmp_dir"
        return 0
    fi
    rm -rf "$tmp_dir"
    return 1
}

_configure_sshd() {
    if [ "${RUNPOD_SKIP_SSHD:-0}" = "1" ] || [ ! -f "$RUNPOD_SSHD_CONFIG" ]; then
        return 0
    fi

    if ! grep -Eq '^[[:space:]]*PermitUserEnvironment[[:space:]]+yes([[:space:]]|$)' "$RUNPOD_SSHD_CONFIG"; then
        local backup_file="${RUNPOD_SSHD_CONFIG}.bak.runpod-setup"
        if [ ! -f "$backup_file" ]; then
            cp "$RUNPOD_SSHD_CONFIG" "$backup_file"
        fi

        local tmp_sshd
        tmp_sshd="$(mktemp)"
        {
            # Insert at line 1 so it stays outside any Match blocks
            printf 'PermitUserEnvironment yes\n'
            cat "$RUNPOD_SSHD_CONFIG"
        } > "$tmp_sshd"
        cat "$tmp_sshd" > "$RUNPOD_SSHD_CONFIG"
        rm -f "$tmp_sshd"

        if command -v sshd >/dev/null 2>&1 || [ -x /usr/sbin/sshd ]; then
            local sshd_bin
            sshd_bin="$(command -v sshd || echo /usr/sbin/sshd)"
            if ! _validate_sshd_config "$sshd_bin"; then
                log_warn "sshd_config validation failed; rolling back."
                cat "$backup_file" > "$RUNPOD_SSHD_CONFIG"
                return 0
            fi
        fi
    fi

    if command -v pgrep >/dev/null 2>&1 && pgrep -x sshd >/dev/null 2>&1; then
        pkill -HUP -x sshd || true
    elif [ -f /run/sshd.pid ]; then
        kill -HUP "$(cat /run/sshd.pid)" 2>/dev/null || true
    fi
}

env_phase_sync() {
    resolve_persist_dir

    local count="${GIT_CONFIG_COUNT:-0}"
    if ! [[ "$count" =~ ^[0-9]+$ ]]; then
        count=0
    fi

    local has_cred_helper=0
    local i key_var
    for (( i = 0; i < count; i++ )); do
        key_var="GIT_CONFIG_KEY_${i}"
        if [ "${!key_var:-}" = "credential.helper" ]; then
            has_cred_helper=1
        fi
    done

    if [ -n "${GH_TOKEN:-}" ] && [ "$has_cred_helper" -eq 0 ]; then
        local gh_bin="gh"
        if command -v gh >/dev/null 2>&1; then
            gh_bin="$(command -v gh)"
        fi
        export "GIT_CONFIG_KEY_${count}=credential.helper"
        export "GIT_CONFIG_VALUE_${count}=!${gh_bin} auth git-credential"
        count=$((count + 1))
    fi

    if [ "$count" -gt 0 ]; then
        export GIT_CONFIG_COUNT="$count"
    fi

    local candidate_vars=(
        GH_TOKEN
        GITHUB_TOKEN
        GH_PROMPT_DISABLED
        GIT_TERMINAL_PROMPT
        GIT_AUTHOR_NAME
        GIT_AUTHOR_EMAIL
        GIT_COMMITTER_NAME
        GIT_COMMITTER_EMAIL
        HF_TOKEN
        HUGGING_FACE_HUB_TOKEN
        WANDB_API_KEY
        WANDB_ENTITY
        WANDB_PROJECT
        OPENAI_API_KEY
        ANTHROPIC_API_KEY
        GEMINI_API_KEY
        OPENROUTER_API_KEY
        RUNPOD_API_KEY
        HF_HOME
        UV_CACHE_DIR
        PIP_CACHE_DIR
        TORCH_HOME
        XDG_CACHE_HOME
        UV_TOOL_DIR
        UV_TOOL_BIN_DIR
        NPM_CONFIG_PREFIX
        NPM_CONFIG_CACHE
        RUNPOD_PERSIST_DIR
        PIP_BREAK_SYSTEM_PACKAGES
    )

    if [ "$count" -gt 0 ]; then
        candidate_vars+=("GIT_CONFIG_COUNT")
        local k_var v_var
        for (( i = 0; i < count; i++ )); do
            k_var="GIT_CONFIG_KEY_${i}"
            v_var="GIT_CONFIG_VALUE_${i}"
            if [ -n "${!k_var:-}" ]; then
                candidate_vars+=("$k_var" "$v_var")
            fi
        done
    fi

    local extra_var
    while IFS= read -r extra_var; do
        [ -n "$extra_var" ] || continue
        candidate_vars+=("$extra_var")
    done < <(_parse_extra_env_vars)

    # Deduplicate and keep only non-empty vars
    local export_vars=()
    local seen_list=" "
    local var
    for var in "${candidate_vars[@]}"; do
        if [ -n "${!var:-}" ]; then
            case "$seen_list" in
                *" ${var} "*) ;;
                *)
                    export_vars+=("$var")
                    seen_list="${seen_list}${var} "
                    ;;
            esac
        fi
    done

    # (A) Shell env file (~/.runpod_env)
    local shell_env_file="${TARGET_HOME}/.runpod_env"
    mkdir -p "$TARGET_HOME"
    {
        printf '# Generated by runpod-setup (00-env.sh)\n'
        local val escaped_sh
        for var in "${export_vars[@]}"; do
            val="${!var:-}"
            escaped_sh="$(printf '%s' "$val" | sed "s/'/'\"'\"'/g")"
            printf "export %s='%s'\n" "$var" "$escaped_sh"
        done
        cat <<EOF
for _rp_dir in "${TARGET_HOME}/.local/bin" "${RUNPOD_PERSIST_DIR}/npm-global/bin" "${RUNPOD_PERSIST_DIR}/node/bin" "${RUNPOD_PERSIST_DIR}/bin"; do
    case ":\${PATH:-}:" in
        *":\${_rp_dir}:"*) ;;
        *) export PATH="\${_rp_dir}\${PATH:+:\$PATH}" ;;
    esac
done
unset _rp_dir
EOF
    } > "$shell_env_file"
    chmod 600 "$shell_env_file"

    # Backward compatibility symlink ~/.antigravity_env -> ~/.runpod_env
    local compat_file="${TARGET_HOME}/.antigravity_env"
    if [ -L "$compat_file" ]; then
        ln -sfn "$shell_env_file" "$compat_file"
    elif [ ! -e "$compat_file" ] || grep -q "^# Generated by " "$compat_file" 2>/dev/null; then
        rm -f "$compat_file"
        ln -s "$shell_env_file" "$compat_file"
    fi

    local hook_line="[ -f \"${shell_env_file}\" ] && . \"${shell_env_file}\""
    prepend_line_if_missing "${TARGET_HOME}/.bashrc" "$shell_env_file" "$hook_line"

    if [ -d "$RUNPOD_PROFILE_D_DIR" ] && [ -w "$RUNPOD_PROFILE_D_DIR" ]; then
        printf '%s\n' "$hook_line" > "${RUNPOD_PROFILE_D_DIR}/99-runpod-setup.sh"
        chmod 644 "${RUNPOD_PROFILE_D_DIR}/99-runpod-setup.sh"
    fi

    # (B) OpenSSH (~/.ssh/environment) — raw KEY=VALUE without quotes
    local ssh_dir="${TARGET_HOME}/.ssh"
    mkdir -p "$ssh_dir"
    chmod 700 "$ssh_dir"
    local ssh_env_lines=""
    for var in "${export_vars[@]}"; do
        val="${!var:-}"
        if [[ "$val" == *$'\n'* ]]; then
            log_warn "Skipping ${var} for .ssh/environment (contains newline)."
            continue
        fi
        ssh_env_lines+="${var}=${val}"$'\n'
    done
    if [[ "${PATH:-}" != *$'\n'* ]] && [ -n "${PATH:-}" ]; then
        ssh_env_lines+="PATH=${PATH}"$'\n'
    fi
    update_managed_block "${ssh_dir}/environment" 600 "runpod-setup-env" "${ssh_env_lines%$'\n'}"

    # (C) PAM (/etc/environment) — no backslash unescaping, '#' starts a comment
    local etc_env_dir
    etc_env_dir="$(dirname "$RUNPOD_ETC_ENVIRONMENT")"
    if { [ -e "$RUNPOD_ETC_ENVIRONMENT" ] && [ -w "$RUNPOD_ETC_ENVIRONMENT" ]; } || { [ ! -e "$RUNPOD_ETC_ENVIRONMENT" ] && [ -w "$etc_env_dir" ]; }; then
        local pam_env_lines=""
        for var in "${export_vars[@]}"; do
            val="${!var:-}"
            if [[ "$val" == *$'\n'* ]] || [[ "$val" == *'#'* ]] || [[ "$val" == *'"'* ]]; then
                log_info "Skipping ${var} in ${RUNPOD_ETC_ENVIRONMENT} (contains newline, #, or \"; still available in ~/.runpod_env and ~/.ssh/environment)."
                continue
            fi
            if [[ "$val" == *[[:space:]]* ]]; then
                pam_env_lines+="${var}=\"${val}\""$'\n'
            else
                pam_env_lines+="${var}=${val}"$'\n'
            fi
        done
        update_managed_block "$RUNPOD_ETC_ENVIRONMENT" 600 "runpod-setup-env" "${pam_env_lines%$'\n'}"
    fi

    # (D) sshd_config PermitUserEnvironment yes
    _configure_sshd
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    case "${1:-all}" in
        load)
            env_phase_load
            ;;
        sync)
            env_phase_sync
            ;;
        all)
            env_phase_load
            env_phase_sync
            ;;
        *)
            log_error "Usage: $0 [load|sync|all]"
            exit 1
            ;;
    esac
fi
