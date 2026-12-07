#!/usr/bin/env bash
# Shared helper functions for RunPod setup scripts.

if [ -n "${_RUNPOD_COMMON_SH_LOADED:-}" ]; then
    return 0
fi
_RUNPOD_COMMON_SH_LOADED=1

log_info() {
    printf '[runpod-setup] %s\n' "$*"
}

log_warn() {
    printf '[runpod-setup] WARN: %s\n' "$*" >&2
}

log_error() {
    printf '[runpod-setup] ERROR: %s\n' "$*" >&2
}

resolve_persist_dir() {
    if [ -n "${RUNPOD_PERSIST_DIR:-}" ]; then
        export RUNPOD_PERSIST_DIR
        return 0
    fi
    if [ -d /workspace ] && [ -w /workspace ]; then
        RUNPOD_PERSIST_DIR="/workspace/.runpod-env"
    else
        RUNPOD_PERSIST_DIR="/opt/runpod-env"
    fi
    export RUNPOD_PERSIST_DIR
}

ensure_persist_layout() {
    resolve_persist_dir
    mkdir -p \
        "${RUNPOD_PERSIST_DIR}/bin" \
        "${RUNPOD_PERSIST_DIR}/cache/hf" \
        "${RUNPOD_PERSIST_DIR}/cache/uv" \
        "${RUNPOD_PERSIST_DIR}/cache/pip" \
        "${RUNPOD_PERSIST_DIR}/cache/torch" \
        "${RUNPOD_PERSIST_DIR}/cache/xdg" \
        "${RUNPOD_PERSIST_DIR}/cache/npm" \
        "${RUNPOD_PERSIST_DIR}/uv-tools" \
        "${RUNPOD_PERSIST_DIR}/npm-global/bin" \
        "${RUNPOD_PERSIST_DIR}/venvs" \
        "${RUNPOD_PERSIST_DIR}/home"
}

prepend_path() {
    local dir="$1"
    [ -n "$dir" ] || return 0
    case ":${PATH:-}:" in
        *":${dir}:"*) ;;
        *)
            if [ -n "${PATH:-}" ]; then
                export PATH="${dir}:${PATH}"
            else
                export PATH="${dir}"
            fi
            ;;
    esac
}

load_from_pid1() {
    local var_name="$1"
    local environ_file="${RUNPOD_PID1_ENVIRON:-/proc/1/environ}"

    if [ -z "${!var_name:-}" ] && [ -r "$environ_file" ]; then
        local val
        val="$(tr '\0' '\n' < "$environ_file" | awk -v k="$var_name" '
            index($0, k "=") == 1 && !found {
                print substr($0, length(k) + 2)
                found = 1
            }
        ' || true)"
        if [ -n "$val" ]; then
            export "${var_name}=${val}"
        fi
    fi
}

update_managed_block() {
    local file="$1"
    local mode="$2"
    local marker_id="$3"
    local content="$4"
    local begin_marker="# --- begin ${marker_id} ---"
    local end_marker="# --- end ${marker_id} ---"

    mkdir -p "$(dirname "$file")"
    touch "$file"

    local tmp_file
    tmp_file="$(mktemp)"

    awk -v b="$begin_marker" -v e="$end_marker" '
        $0 == b { skip = 1; next }
        $0 == e { skip = 0; next }
        !skip { print }
    ' "$file" > "$tmp_file"

    {
        printf '%s\n' "$begin_marker"
        if [ -n "$content" ]; then
            printf '%s\n' "$content"
        fi
        printf '%s\n' "$end_marker"
    } >> "$tmp_file"

    cat "$tmp_file" > "$file"
    rm -f "$tmp_file"
    chmod "$mode" "$file"
}

prepend_line_if_missing() {
    local file="$1"
    local match_pattern="$2"
    local line="$3"

    mkdir -p "$(dirname "$file")"
    touch "$file"

    if ! grep -qF "$match_pattern" "$file"; then
        local tmp_file
        tmp_file="$(mktemp)"
        {
            printf '%s\n' "$line"
            cat "$file"
        } > "$tmp_file"
        cat "$tmp_file" > "$file"
        rm -f "$tmp_file"
    fi
}

apt_update_once() {
    if [ "${RUNPOD_APT_UPDATED:-0}" = "1" ]; then
        return 0
    fi
    if ! command -v apt-get >/dev/null 2>&1; then
        return 1
    fi
    log_info "Updating apt package index..."
    apt-get update -qq
    export RUNPOD_APT_UPDATED=1
}

apt_install_if_missing() {
    if ! command -v apt-get >/dev/null 2>&1; then
        log_warn "apt-get not found; skipping package installation: $*"
        return 0
    fi

    local missing=()
    local pkg
    for pkg in "$@"; do
        if ! dpkg -s "$pkg" >/dev/null 2>&1; then
            missing+=("$pkg")
        fi
    done

    if [ "${#missing[@]}" -eq 0 ]; then
        return 0
    fi

    apt_update_once
    log_info "Installing packages: ${missing[*]}"
    DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends "${missing[@]}"
}

link_persist_dotdir() {
    local home_path="$1"
    local persist_subpath="$2"

    resolve_persist_dir
    local target_dir="${RUNPOD_PERSIST_DIR}/home/${persist_subpath}"
    mkdir -p "$target_dir"
    mkdir -p "$(dirname "$home_path")"

    if [ -L "$home_path" ]; then
        local current_target
        current_target="$(readlink "$home_path" || true)"
        if [ "$current_target" = "$target_dir" ]; then
            return 0
        fi
        rm -f "$home_path"
    elif [ -d "$home_path" ]; then
        if [ -z "$(ls -A "$target_dir" 2>/dev/null)" ] && [ -n "$(ls -A "$home_path" 2>/dev/null)" ]; then
            cp -a "${home_path}/." "${target_dir}/"
        fi
        rm -rf "$home_path"
    elif [ -e "$home_path" ]; then
        log_warn "${home_path} exists as a regular file; skipping dotdir symlink."
        return 0
    fi

    ln -s "$target_dir" "$home_path"
}
