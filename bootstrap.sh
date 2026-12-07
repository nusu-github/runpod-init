#!/usr/bin/env bash
# Self-contained bootstrap script for fresh RunPod Pods.
# Clones or updates RUNPOD_SETUP_REPO (or --repo) and execs init.sh with any entrypoint args.
set -euo pipefail

_log() {
    printf '[runpod-bootstrap] %s\n' "$*"
}

_usage() {
    cat <<'EOF'
Usage: bootstrap.sh [BOOTSTRAP_OPTIONS] [INIT_OPTIONS] [--] [ENTRYPOINT_CMD...]

Bootstrap options:
  --repo <url>      Git repository URL to clone (overrides RUNPOD_SETUP_REPO)
  --ref <ref>       Git branch or tag to clone (overrides RUNPOD_SETUP_REF, default: main)
  --dir <path>      Target directory for clone (overrides RUNPOD_SETUP_DIR)
  -h, --help        Show this help message

Init options (forwarded to init.sh):
  --modules <csv>   --async   --sync   --upgrade   --check
EOF
}

_load_pid1_var() {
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

for _v in GH_TOKEN GITHUB_TOKEN RUNPOD_SETUP_REPO RUNPOD_SETUP_REF RUNPOD_SETUP_DIR RUNPOD_SETUP_AUTO_UPDATE RUNPOD_SETUP_STRICT; do
    _load_pid1_var "$_v"
done

if [ -z "${GH_TOKEN:-}" ] && [ -n "${GITHUB_TOKEN:-}" ]; then
    export GH_TOKEN="$GITHUB_TOKEN"
fi

_CLI_REPO=""
_CLI_REF=""
_CLI_DIR=""
INIT_ARGS=()
ENTRYPOINT_ARGS=()

while [ "$#" -gt 0 ]; do
    case "$1" in
        --repo)
            if [ "$#" -lt 2 ]; then
                _log "ERROR: --repo requires an argument."
                exit 1
            fi
            _CLI_REPO="$2"
            shift 2
            ;;
        --repo=*)
            _CLI_REPO="${1#*=}"
            shift
            ;;
        --ref)
            if [ "$#" -lt 2 ]; then
                _log "ERROR: --ref requires an argument."
                exit 1
            fi
            _CLI_REF="$2"
            shift 2
            ;;
        --ref=*)
            _CLI_REF="${1#*=}"
            shift
            ;;
        --dir)
            if [ "$#" -lt 2 ]; then
                _log "ERROR: --dir requires an argument."
                exit 1
            fi
            _CLI_DIR="$2"
            shift 2
            ;;
        --dir=*)
            _CLI_DIR="${1#*=}"
            shift
            ;;
        --modules)
            if [ "$#" -lt 2 ]; then
                _log "ERROR: --modules requires an argument."
                exit 1
            fi
            INIT_ARGS+=("$1" "$2")
            shift 2
            ;;
        --modules=*|--async|--sync|--upgrade|--check)
            INIT_ARGS+=("$1")
            shift
            ;;
        -h|--help)
            _usage
            exit 0
            ;;
        --)
            shift
            ENTRYPOINT_ARGS=("$@")
            if [ "${#ENTRYPOINT_ARGS[@]}" -gt 0 ]; then
                INIT_ARGS+=(-- "${ENTRYPOINT_ARGS[@]}")
            fi
            break
            ;;
        -*)
            _log "ERROR: Unknown option: $1"
            _usage
            exit 1
            ;;
        *)
            ENTRYPOINT_ARGS=("$@")
            INIT_ARGS+=("${ENTRYPOINT_ARGS[@]}")
            break
            ;;
    esac
done

SETUP_REPO="${_CLI_REPO:-${RUNPOD_SETUP_REPO:-}}"
SETUP_REF="${_CLI_REF:-${RUNPOD_SETUP_REF:-main}}"
AUTO_UPDATE="${RUNPOD_SETUP_AUTO_UPDATE:-0}"

if [ -n "${_CLI_DIR:-}" ]; then
    SETUP_DIR="$_CLI_DIR"
elif [ -n "${RUNPOD_SETUP_DIR:-}" ]; then
    SETUP_DIR="$RUNPOD_SETUP_DIR"
elif [ -d /workspace ] && [ -w /workspace ]; then
    SETUP_DIR="/workspace/runpod-setup"
else
    SETUP_DIR="/tmp/runpod-setup"
fi

_run_bootstrap() {
    if ! command -v git >/dev/null 2>&1 || ! command -v curl >/dev/null 2>&1; then
        if command -v apt-get >/dev/null 2>&1; then
            _log "Installing git/curl/ca-certificates..."
            apt-get update -qq
            DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends git curl ca-certificates
        fi
    fi

    local git_auth_args=()
    if [ -n "${GH_TOKEN:-}" ]; then
        local basic_auth
        basic_auth="$(printf 'x-access-token:%s' "$GH_TOKEN" | base64 | tr -d '\n')"
        git_auth_args=(-c "http.https://github.com/.extraheader=AUTHORIZATION: basic ${basic_auth}")
    fi

    if [ ! -d "${SETUP_DIR}/.git" ]; then
        if [ -z "$SETUP_REPO" ]; then
            _log "ERROR: --repo / RUNPOD_SETUP_REPO is not set and ${SETUP_DIR} is not a git repository."
            return 1
        fi
        mkdir -p "$(dirname "$SETUP_DIR")"
        _log "Cloning ${SETUP_REPO} (ref: ${SETUP_REF}) into ${SETUP_DIR}..."
        git "${git_auth_args[@]}" clone --depth 1 --branch "$SETUP_REF" "$SETUP_REPO" "$SETUP_DIR"
    elif [ "$AUTO_UPDATE" = "1" ]; then
        _log "Updating ${SETUP_DIR}..."
        git "${git_auth_args[@]}" -C "$SETUP_DIR" pull --ff-only || _log "WARN: git pull failed; using existing checkout."
    fi

    if [ ! -x "${SETUP_DIR}/init.sh" ] && [ -f "${SETUP_DIR}/init.sh" ]; then
        chmod +x "${SETUP_DIR}/init.sh"
    fi
}

if ! _run_bootstrap; then
    if [ "${#ENTRYPOINT_ARGS[@]}" -gt 0 ] && [ "${RUNPOD_SETUP_STRICT:-0}" != "1" ]; then
        _log "WARN: Bootstrap failed, continuing to entrypoint: ${ENTRYPOINT_ARGS[*]}"
        exec "${ENTRYPOINT_ARGS[@]}"
    fi
    exit 1
fi

if [ -f "${SETUP_DIR}/init.sh" ]; then
    exec bash "${SETUP_DIR}/init.sh" "${INIT_ARGS[@]+"${INIT_ARGS[@]}"}"
else
    _log "ERROR: ${SETUP_DIR}/init.sh not found."
    if [ "${#ENTRYPOINT_ARGS[@]}" -gt 0 ] && [ "${RUNPOD_SETUP_STRICT:-0}" != "1" ]; then
        exec "${ENTRYPOINT_ARGS[@]}"
    fi
    exit 1
fi
