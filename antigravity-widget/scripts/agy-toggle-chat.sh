#!/usr/bin/env bash
# Toggle the bottom pane of the AgyAssistant tmux session between `agy` and
# `gemini` CLI without disturbing the top animated header pane (chat:0.0).
set -euo pipefail
export PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin:$HOME/.npm-global/bin:$PATH"

SOCK_ARG="${1:-agy-assistant}"
SESSION="chat"
BG_WIN="gemini-bg"
GEMINI_LAUNCHER="$HOME/.local/bin/agy-gemini-pane.sh"
HEADER_ROWS=18
TMUX_BIN="$(command -v tmux)"

tmux_cmd() {
    if [[ "$SOCK_ARG" == /* ]]; then
        "$TMUX_BIN" -S "$SOCK_ARG" "$@"
    else
        "$TMUX_BIN" -L "$SOCK_ARG" "$@"
    fi
}

tmux_cmd has-session -t "$SESSION" 2>/dev/null || exit 0

if ! tmux_cmd list-windows -t "$SESSION" -F '#{window_name}' | grep -qx "$BG_WIN"; then
    tmux_cmd set-option -p -t "$SESSION:0.1" @chat_role "agy"
    tmux_cmd new-window -d -t "$SESSION:" -n "$BG_WIN" -c "$HOME" "$GEMINI_LAUNCHER"
    tmux_cmd set-option -p -t "$SESSION:$BG_WIN.0" @chat_role "gemini"
fi

tmux_cmd swap-pane -d -s "$SESSION:0.1" -t "$SESSION:$BG_WIN.0"
tmux_cmd resize-pane -t "$SESSION:0.0" -y "$HEADER_ROWS"
tmux_cmd select-pane -t "$SESSION:0.1"

ROLE="$(tmux_cmd show-option -pqv -t "$SESSION:0.1" @chat_role 2>/dev/null || true)"
MODE_FILE="$HOME/.config/agy-assistant/mode"
mkdir -p "$HOME/.config/agy-assistant"
case "$ROLE" in
    gemini)
        printf 'gemini\n' > "$MODE_FILE"
        tmux_cmd display-message "⇄ Switched to Gemini CLI (F2 or Ctrl+b g to toggle back)"
        ;;
    agy)
        printf 'agy\n' > "$MODE_FILE"
        tmux_cmd display-message "⇄ Switched to Antigravity (F2 or Ctrl+b g to toggle)"
        ;;
    *)
        tmux_cmd display-message "⇄ Toggled chat pane (F2 or Ctrl+b g)"
        ;;
esac
