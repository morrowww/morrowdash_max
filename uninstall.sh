#!/usr/bin/env bash
# Modular uninstaller for antigravity-macos-suite.
set -euo pipefail

LAUNCH_AGENTS_DIR="$HOME/Library/LaunchAgents"
UID_NUM="$(id -u)"

REMOVE_AGY=0
REMOVE_BATTERY=0
REMOVE_WEATHER=0
REMOVE_DOCK=0

usage() {
    cat << 'EOF'
Usage: ./uninstall.sh [OPTIONS]

Uninstall all components (default when no flag is passed), or pick individual ones:

  --all                   Uninstall all four components (default)
  --antigravity-widget    Uninstall Antigravity Widget
  --agy                   Alias for --antigravity-widget
  --battery-widget        Uninstall Battery Widget
  --battery               Alias for --battery-widget
  --weather-widget        Uninstall Weather Widget
  --weather               Alias for --weather-widget
  --only-weather          Alias for --weather-widget
  --matrix-dock           Uninstall Matrix Dock and restore the native macOS Dock
  --dock                  Alias for --matrix-dock
  -h, --help              Show this help message
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --all)
            REMOVE_AGY=1
            REMOVE_BATTERY=1
            REMOVE_WEATHER=1
            REMOVE_DOCK=1
            ;;
        --antigravity-widget|--agy|--only-antigravity|--only-agy)
            REMOVE_AGY=1
            ;;
        --battery-widget|--battery|--only-battery)
            REMOVE_BATTERY=1
            ;;
        --weather-widget|--weather|--only-weather)
            REMOVE_WEATHER=1
            ;;
        --matrix-dock|--dock|--only-dock)
            REMOVE_DOCK=1
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            exit 1
            ;;
    esac
    shift
done

if [ "$REMOVE_AGY" -eq 0 ] && [ "$REMOVE_BATTERY" -eq 0 ] && [ "$REMOVE_WEATHER" -eq 0 ] && [ "$REMOVE_DOCK" -eq 0 ]; then
    REMOVE_AGY=1
    REMOVE_BATTERY=1
    REMOVE_WEATHER=1
    REMOVE_DOCK=1
fi

stop_and_remove_agent() {
    local label="$1"
    local plist="$LAUNCH_AGENTS_DIR/${label}.plist"
    launchctl bootout "gui/${UID_NUM}/${label}" 2>/dev/null || true
    rm -f "$plist"
}

if [ "$REMOVE_AGY" -eq 1 ]; then
    echo "==> Uninstalling Antigravity Widget..."
    stop_and_remove_agent "com.antigravity.desktop-widget"
    pkill -x AntigravityWidget 2>/dev/null || true
    tmux -L agy-widget kill-server 2>/dev/null || true
    rm -rf "$HOME/Applications/AntigravityWidget.app"
    rm -f "$HOME/.local/bin/agy-ascii-girl.py" \
          "$HOME/.local/bin/agy-toggle-anim.sh" \
          "$HOME/.local/bin/agy-widget-chat.sh" \
          "$HOME/.local/bin/agy-assistant-chat.sh" \
          "$HOME/.local/bin/agy-gemini-pane.sh" \
          "$HOME/.local/bin/agy-toggle-chat.sh"
    echo "Antigravity Widget removed (config in ~/.config/agy-assistant preserved)."
fi

if [ "$REMOVE_BATTERY" -eq 1 ]; then
    echo "==> Uninstalling Battery Widget..."
    stop_and_remove_agent "com.antigravity.battery-widget"
    pkill -x BatteryWidget 2>/dev/null || true
    rm -rf "$HOME/Applications/BatteryWidget.app"
    echo "Battery Widget removed."
fi

if [ "$REMOVE_WEATHER" -eq 1 ]; then
    echo "==> Uninstalling Weather Widget..."
    stop_and_remove_agent "com.antigravity.weather-widget"
    pkill -x WeatherWidget 2>/dev/null || true
    rm -rf "$HOME/Applications/WeatherWidget.app"
    echo "Weather Widget removed."
fi

if [ "$REMOVE_DOCK" -eq 1 ]; then
    echo "==> Uninstalling Matrix Dock and restoring macOS Dock..."
    if [ -x "$HOME/.config/matrix-dock/restore-macos-dock.sh" ]; then
        bash "$HOME/.config/matrix-dock/restore-macos-dock.sh"
    else
        stop_and_remove_agent "com.local.matrixdock"
        pkill -x MatrixDock 2>/dev/null || true
        defaults write com.apple.dock autohide -bool false
        defaults delete com.apple.dock autohide-delay 2>/dev/null || true
        killall Dock 2>/dev/null || true
    fi
    rm -f "$LAUNCH_AGENTS_DIR/com.local.matrixdock.plist"
    rm -rf "$HOME/.config/matrix-dock/MatrixDock.app"
    echo "Matrix Dock removed (config in ~/.config/matrix-dock/config.json preserved)."
fi

echo "Done!"
