#!/bin/bash
# One image, three agents. AGENT_MODE picks what owns $PORT:
#   opencode (default) - opencode serve: native API+web, password via
#                        OPENCODE_SERVER_PASSWORD (basic auth user "opencode")
#   ttyd               - browser terminal running $AGENT_CMD (pi|omp|bash...),
#                        basic auth via TTYD_USER/TTYD_PASSWORD
# Persistence: HOME must be on the persistent disk (/data/home on Render).
# Workspace:   $GIT_REPO_URL is cloned into /data/workspace on first boot.
set -euo pipefail

PORT="${PORT:-10000}"
WORKSPACE="${WORKSPACE:-/data/workspace}"
mkdir -p "$HOME" "$WORKSPACE"

if [ -n "${GIT_REPO_URL:-}" ]; then
  if [ -z "$(ls -A "$WORKSPACE" 2>/dev/null)" ]; then
    echo "[entrypoint] cloning $GIT_REPO_URL -> $WORKSPACE"
    git clone --branch "${GIT_BRANCH:-main}" "$GIT_REPO_URL" "$WORKSPACE/.clone-tmp"
    shopt -s dotglob nullglob
    entries=("$WORKSPACE"/.clone-tmp/*)
    mv "${entries[@]}" "$WORKSPACE"/ 2>/dev/null || true
    rm -rf "$WORKSPACE/.clone-tmp"
    # Keep .git too (dotglob above includes it)
  else
    echo "[entrypoint] workspace non-empty, skipping clone"
  fi
fi
cd "$WORKSPACE"

case "${AGENT_MODE:-opencode}" in
  opencode)
    export OPENCODE_PASSWORD="${OPENCODE_PASSWORD:-${OPENCODE_SERVER_PASSWORD:-}}"
    if [ -z "${OPENCODE_SERVER_PASSWORD:-}" ]; then
      echo "[entrypoint] WARNING: OPENCODE_SERVER_PASSWORD unset; /api will reject unauthenticated callers only if unset means open in this build - set it." >&2
    fi
    exec opencode serve --hostname 0.0.0.0 --port "$PORT"
    ;;
  ttyd)
    AGENT_CMD="${AGENT_CMD:-pi}"
    echo "[entrypoint] ttyd :$PORT -> tmux session '$AGENT_CMD' ($AGENT_CMD)"
    # tmux keeps the agent alive across browser disconnects; reattach by name.
    tmux new-session -d -s agent -c "$WORKSPACE" "$AGENT_CMD" 2>/dev/null || true
    TTYD_ARGS=(--port "$PORT" --writable --interface 0.0.0.0)
    if [ -n "${TTYD_USER:-}" ] && [ -n "${TTYD_PASSWORD:-}" ]; then
      TTYD_ARGS+=(--credential "$TTYD_USER:$TTYD_PASSWORD")
    else
      echo "[entrypoint] WARNING: TTYD_USER/TTYD_PASSWORD unset - terminal is UNAUTHENTICATED." >&2
    fi
    exec ttyd "${TTYD_ARGS[@]}" tmux attach -t agent
    ;;
  *)
    echo "[entrypoint] unknown AGENT_MODE=${AGENT_MODE:-} (want opencode|ttyd)" >&2
    exit 1
    ;;
esac
