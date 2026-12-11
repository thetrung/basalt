#!/usr/bin/env bash
# run.sh — start/stop/status the Basalt server (Qwen4-35B-A3B, 1M context).
#
# Usage:
#   ./run.sh start      launch in the background and wait until the model is loaded
#   ./run.sh stop       graceful stop (SIGTERM, then SIGKILL)
#   ./run.sh restart    stop + start
#   ./run.sh status     print /health as JSON
#
# Settings live in basalt_config.json beside this script (models + server.port).
# Server log: /tmp/opencode/basalt.log (override with BASALT_LOG).
# Engine log: ~/.cache/basalt/<id>/engine.log (named by the server at start).
#
# The C++ engine is spawned by `basalt serve` as a child (bin/basalt --serve)
# under the Python server (python3 -m serve.server); stop kills the whole tree.

set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
cd "$HERE"

CONFIG="${BASALT_CONFIG:-basalt_config.json}"
LOG="${BASALT_LOG:-/tmp/opencode/basalt.log}"

# Port from the config ("port": N), else the default 8080.
PORT="$(sed -n 's/.*"port"[[:space:]]*:[[:space:]]*\([0-9]\+\).*/\1/p' "$CONFIG" 2>/dev/null | head -1)"
[ -n "$PORT" ] || PORT=8080

# pkill patterns for the three processes of the tree.
PAT_SERVE="bin/basalt serve"
PAT_PY="serve.server"
PAT_ENGINE="bin/basalt --serve"

is_running() {
  pgrep -f "$PAT_PY" >/dev/null 2>&1 || pgrep -f "$PAT_ENGINE" >/dev/null 2>&1
}

health() {
  curl -sf --max-time 5 "http://127.0.0.1:$PORT/health" 2>/dev/null || true
}

# loaded -> true once /health reports the model loaded and not loading.
is_loaded() {
  local h
  h="$(health)"
  [ -n "$h" ] || return 1
  case "$h" in
    *'"loading": true'*) return 1 ;;
  esac
  case "$h" in
    *'"loaded": true'*) return 0 ;;
    *) return 1 ;;
  esac
}

do_stop() {
  if ! is_running; then
    echo "basalt server is not running"
    return 0
  fi
  echo "stopping basalt server (SIGTERM)..."
  pkill -TERM -f "$PAT_PY" 2>/dev/null || true
  pkill -TERM -f "$PAT_SERVE" 2>/dev/null || true
  local _
  for _ in $(seq 1 20); do
    is_running || break
    sleep 1
  done
  if is_running; then
    echo "still alive after SIGTERM; sending SIGKILL" >&2
    pkill -KILL -f "$PAT_PY" 2>/dev/null || true
    pkill -KILL -f "$PAT_ENGINE" 2>/dev/null || true
    pkill -KILL -f "$PAT_SERVE" 2>/dev/null || true
    for _ in $(seq 1 15); do
      is_running || break
      sleep 1
    done
  fi
  if is_running; then
    echo "ERROR: basalt server did not stop" >&2
    return 1
  fi
  echo "basalt server stopped"
}

do_start() {
  [ -f "$CONFIG" ] || { echo "missing config: $CONFIG" >&2; return 1; }
  if is_running; then
    echo "basalt server is already running (use ./run.sh restart to reload settings)"
    return 0
  fi
  mkdir -p "$(dirname "$LOG")"
  echo "starting basalt serve --config $CONFIG (port $PORT, log: $LOG)"
  nohup uv run bin/basalt serve --config "$CONFIG" > "$LOG" 2>&1 &
  local pid=$!
  echo "launched pid $pid; waiting for the model to load (this takes a minute or two)..."

  local _ h
  for _ in $(seq 1 300); do
    if is_loaded; then
      echo "basalt server is up: $(health)"
      return 0
    fi
    if ! kill -0 "$pid" 2>/dev/null && ! is_running; then
      echo "basalt server exited during start-up. Log tail:" >&2
      tail -15 "$LOG" >&2 2>/dev/null
      return 1
    fi
    # Early failure: a Python traceback in the server log.
    if grep -qaE "Traceback|EngineStartError|address already in use" "$LOG" 2>/dev/null; then
      echo "basalt server failed to start. Log tail:" >&2
      tail -15 "$LOG" >&2 2>/dev/null
      return 1
    fi
    sleep 1
  done
  echo "basalt server did not report loaded within 300s. Log tail:" >&2
  tail -30 "$LOG" >&2 2>/dev/null
  return 1
}

case "${1:-start}" in
  start)   do_start ;;
  stop)    do_stop ;;
  restart) do_stop; do_start ;;
  status)
    h="$(health)"
    if [ -n "$h" ]; then echo "$h"; else echo "basalt server is not answering on :$PORT"; exit 1; fi
    ;;
  *)
    echo "usage: $0 start|stop|restart|status" >&2
    exit 1
    ;;
esac
