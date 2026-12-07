#!/usr/bin/env bash
# Main entrypoint for RunPod Pod setup.
# Usage: ./init.sh [OPTIONS] [--] [ENTRYPOINT_CMD...]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
. "${SCRIPT_DIR}/lib/common.sh"
# shellcheck source=modules/00-env.sh
. "${SCRIPT_DIR}/modules/00-env.sh"

_usage() {
    cat <<'EOF'
Usage: init.sh [OPTIONS] [--] [ENTRYPOINT_CMD...]

Options:
  --modules <csv>   Comma-separated modules: base,ml,llm,agents,all,none (default: all)
  --async           Sync env immediately, run modules in background, then exec entrypoint
  --sync            Run modules synchronously (default)
  --upgrade         Upgrade already-installed tools (uv tools, node, claude, codex, vllm)
  --check           Run verify.sh after setup (or standalone if no modules requested)
  -h, --help        Show this help message
EOF
}

_LOCK_HELD=0
_LOCK_DIR="/tmp/runpod-setup.lock.d"
_LOCK_FILE="/tmp/runpod-setup.lock"

_acquire_lock() {
    if command -v flock >/dev/null 2>&1; then
        exec 9>"$_LOCK_FILE"
        flock 9
        _LOCK_HELD=1
    else
        while ! mkdir "$_LOCK_DIR" 2>/dev/null; do
            sleep 0.2
        done
        _LOCK_HELD=2
    fi
}

_release_lock() {
    if [ "$_LOCK_HELD" -eq 1 ]; then
        flock -u 9 2>/dev/null || true
        exec 9>&- || true
        _LOCK_HELD=0
    elif [ "$_LOCK_HELD" -eq 2 ]; then
        rmdir "$_LOCK_DIR" 2>/dev/null || true
        _LOCK_HELD=0
    fi
}

trap '_release_lock' EXIT

_CLI_MODULES=""
_CLI_ASYNC=""
_CLI_UPGRADE=""
_CLI_CHECK=0

while [ "$#" -gt 0 ]; do
    case "$1" in
        --modules)
            if [ "$#" -lt 2 ]; then
                log_error "--modules requires an argument."
                exit 1
            fi
            _CLI_MODULES="$2"
            shift 2
            ;;
        --modules=*)
            _CLI_MODULES="${1#*=}"
            shift
            ;;
        --async)
            _CLI_ASYNC="1"
            shift
            ;;
        --sync)
            _CLI_ASYNC="0"
            shift
            ;;
        --upgrade)
            _CLI_UPGRADE="1"
            shift
            ;;
        --check)
            _CLI_CHECK=1
            shift
            ;;
        -h|--help)
            _usage
            exit 0
            ;;
        --)
            shift
            break
            ;;
        -*)
            log_error "Unknown option: $1"
            _usage
            exit 1
            ;;
        *)
            break
            ;;
    esac
done

_acquire_lock

# Phase 1: recover PID 1 env vars and initialize persistent layout
env_phase_load

if [ -n "$_CLI_MODULES" ]; then
    export RUNPOD_SETUP_MODULES="$_CLI_MODULES"
fi
if [ -n "$_CLI_ASYNC" ]; then
    export RUNPOD_SETUP_ASYNC="$_CLI_ASYNC"
fi
if [ -n "$_CLI_UPGRADE" ]; then
    export RUNPOD_SETUP_UPGRADE="$_CLI_UPGRADE"
fi

_resolve_modules() {
    local raw="${RUNPOD_SETUP_MODULES:-all}"
    local normalized="${raw//,/ }"
    local out=()
    local item
    for item in $normalized; do
        case "$item" in
            all)
                out+=(base ml llm agents)
                ;;
            none|env)
                ;;
            base|ml|llm|agents)
                out+=("$item")
                ;;
            *)
                log_warn "Unknown module '${item}' ignored."
                ;;
        esac
    done
    # Deduplicate preserving order
    local seen=" "
    local final=()
    for item in "${out[@]+"${out[@]}"}"; do
        case "$seen" in
            *" ${item} "*) ;;
            *)
                final+=("$item")
                seen="${seen}${item} "
                ;;
        esac
    done
    printf '%s\n' "${final[@]+"${final[@]}"}"
}

_MODULE_LIST=()
while IFS= read -r _m; do
    [ -n "$_m" ] || continue
    _MODULE_LIST+=("$_m")
done < <(_resolve_modules)

_RESOLVED_CSV=""
if [ "${#_MODULE_LIST[@]}" -gt 0 ]; then
    _RESOLVED_CSV="$(IFS=,; echo "${_MODULE_LIST[*]}")"
else
    _RESOLVED_CSV="none"
fi

# Async mode when wrapping an entrypoint command
if [ "${RUNPOD_SETUP_ASYNC:-0}" = "1" ] && [ "$#" -gt 0 ] && [ "${#_MODULE_LIST[@]}" -gt 0 ]; then
    log_info "Async mode: syncing env first, then running modules (${_RESOLVED_CSV}) in background..."
    env_phase_sync
    log_file="${RUNPOD_PERSIST_DIR}/setup.log"
    _release_lock
    setsid bash "${SCRIPT_DIR}/init.sh" --sync --modules "$_RESOLVED_CSV" > "$log_file" 2>&1 < /dev/null &
    log_info "Background setup started (log: ${log_file}). Executing entrypoint: $*"
    exec "$@"
fi

_run_module() {
    local mod_name="$1"
    local mod_script=""
    case "$mod_name" in
        base) mod_script="${SCRIPT_DIR}/modules/10-base.sh" ;;
        ml) mod_script="${SCRIPT_DIR}/modules/20-ml.sh" ;;
        llm) mod_script="${SCRIPT_DIR}/modules/30-llm.sh" ;;
        agents) mod_script="${SCRIPT_DIR}/modules/40-agents.sh" ;;
    esac

    if [ ! -f "$mod_script" ]; then
        log_warn "Module script not found: ${mod_script}"
        return 0
    fi

    if [ "$#" -gt 1 ] || [ "${_HAS_ENTRYPOINT:-0}" = "1" ]; then
        if [ "${RUNPOD_SETUP_STRICT:-0}" = "1" ]; then
            bash "$mod_script"
        else
            if ! bash "$mod_script"; then
                log_warn "Module '${mod_name}' failed, continuing so container entrypoint still starts."
            fi
        fi
    else
        bash "$mod_script"
    fi
}

_HAS_ENTRYPOINT=0
if [ "$#" -gt 0 ]; then
    _HAS_ENTRYPOINT=1
fi

for _m in "${_MODULE_LIST[@]+"${_MODULE_LIST[@]}"}"; do
    _run_module "$_m"
done

# Phase 2: sync env after all modules have installed tools and updated PATH
env_phase_sync

if [ "$_CLI_CHECK" -eq 1 ]; then
    bash "${SCRIPT_DIR}/verify.sh" || true
fi

_release_lock
log_info "Setup complete (modules=${_RESOLVED_CSV}, persist=${RUNPOD_PERSIST_DIR})."

if [ "$#" -gt 0 ]; then
    log_info "Executing entrypoint: $*"
    exec "$@"
fi
