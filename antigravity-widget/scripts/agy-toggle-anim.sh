#!/usr/bin/env bash
# Toggle Antigravity ASCII portrait animation between live ("on") and crisp still ("still").
set -euo pipefail

CFG="$HOME/.config/agy-assistant"
STATE_FILE="$CFG/anim_state"
ACT_FILE="$CFG/last_activity"
PID_FILE="$CFG/anim.pid"

mkdir -p "$CFG"
CUR="$(cat "$STATE_FILE" 2>/dev/null | tr -d '[:space:]' || echo "on")"

if [ "$CUR" = "on" ]; then
    printf 'still\n' > "$STATE_FILE"
else
    printf 'on\n' > "$STATE_FILE"
    date +%s > "$ACT_FILE"
fi

if [ -f "$PID_FILE" ]; then
    PID="$(cat "$PID_FILE" 2>/dev/null | tr -d '[:space:]' || true)"
    if [ -n "$PID" ]; then
        kill -USR1 "$PID" 2>/dev/null || true
    fi
fi
