#!/usr/bin/env bash
# Modular installer for antigravity-macos-suite.
# Installs all components by default, or individual components via flags.
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$0")" && pwd)"
LAUNCH_AGENTS_DIR="$HOME/Library/LaunchAgents"
UID_NUM="$(id -u)"

INSTALL_AGY=0
INSTALL_BATTERY=0
INSTALL_WEATHER=0
INSTALL_DOCK=0
HIDE_NATIVE_DOCK=1
START_APPS=1

usage() {
    cat << 'EOF'
Usage: ./install.sh [OPTIONS]

Install all components (default when no component flag is passed), or pick individual ones:

  --all                   Install all four components (default)
  --antigravity-widget    Install only Antigravity Widget (dual-model AI chat client + scripts + ASCII portraits)
  --agy                   Alias for --antigravity-widget
  --battery-widget        Install only Battery Widget (live desktop battery HUD)
  --battery               Alias for --battery-widget
  --weather-widget        Install only Weather Widget (7-day Celsius desktop forecast HUD)
  --weather               Alias for --weather-widget
  --only-weather          Alias for --weather-widget
  --matrix-dock           Install only Matrix Dock (KDE Plasma / pitch-dark bottom dock panel)
  --dock                  Alias for --matrix-dock
  --no-hide-dock          When installing Matrix Dock, do not auto-hide the native macOS Dock
  --no-start              Build and install LaunchAgents without launching apps immediately
  -h, --help              Show this help message

Examples:
  ./install.sh
  ./install.sh --weather-widget
  ./install.sh --only-weather
  ./install.sh --matrix-dock
  ./install.sh --antigravity-widget --battery-widget --weather-widget
  ./install.sh --matrix-dock --no-hide-dock
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --all)
            INSTALL_AGY=1
            INSTALL_BATTERY=1
            INSTALL_WEATHER=1
            INSTALL_DOCK=1
            ;;
        --antigravity-widget|--agy|--only-antigravity|--only-agy)
            INSTALL_AGY=1
            ;;
        --battery-widget|--battery|--only-battery)
            INSTALL_BATTERY=1
            ;;
        --weather-widget|--weather|--only-weather)
            INSTALL_WEATHER=1
            ;;
        --matrix-dock|--dock|--only-dock)
            INSTALL_DOCK=1
            ;;
        --no-hide-dock)
            HIDE_NATIVE_DOCK=0
            ;;
        --no-start)
            START_APPS=0
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            echo "Run ./install.sh --help for usage." >&2
            exit 1
            ;;
    esac
    shift
done

if [ "$INSTALL_AGY" -eq 0 ] && [ "$INSTALL_BATTERY" -eq 0 ] && [ "$INSTALL_WEATHER" -eq 0 ] && [ "$INSTALL_DOCK" -eq 0 ]; then
    INSTALL_AGY=1
    INSTALL_BATTERY=1
    INSTALL_WEATHER=1
    INSTALL_DOCK=1
fi

if ! command -v swiftc >/dev/null 2>&1; then
    echo "Error: swiftc not found. Install Xcode Command Line Tools first: xcode-select --install" >&2
    exit 1
fi

mkdir -p "$HOME/Applications" "$LAUNCH_AGENTS_DIR"

write_launch_agent() {
    local label="$1"
    local binary="$2"
    local keep_alive="$3"
    local log_prefix="$4"
    local plist="$LAUNCH_AGENTS_DIR/${label}.plist"
    local keep_alive_xml

    if [ "$keep_alive" = "crash" ]; then
        keep_alive_xml=$'    <dict>\n        <key>SuccessfulExit</key>\n        <false/>\n    </dict>'
    else
        keep_alive_xml="    <${keep_alive}/>"
    fi

    cat > "$plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>${label}</string>
    <key>ProgramArguments</key>
    <array>
        <string>${binary}</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
${keep_alive_xml}
    <key>ProcessType</key>
    <string>Interactive</string>
    <key>StandardOutPath</key>
    <string>/tmp/${log_prefix}.out.log</string>
    <key>StandardErrorPath</key>
    <string>/tmp/${log_prefix}.err.log</string>
</dict>
</plist>
EOF
}

restart_launch_agent() {
    local label="$1"
    local plist="$LAUNCH_AGENTS_DIR/${label}.plist"
    launchctl bootout "gui/${UID_NUM}/${label}" 2>/dev/null || true
    launchctl bootstrap "gui/${UID_NUM}" "$plist" 2>/dev/null || true
    launchctl kickstart -k "gui/${UID_NUM}/${label}" 2>/dev/null || true
    sleep 0.3
    launchctl kickstart "gui/${UID_NUM}/${label}" 2>/dev/null || true
}

install_antigravity_widget() {
    echo ""
    echo "==> Installing Antigravity Widget..."
    if ! command -v tmux >/dev/null 2>&1; then
        echo "Warning: tmux not found. Install with: brew install tmux" >&2
    fi
    if ! command -v npm >/dev/null 2>&1; then
        echo "Error: npm is required to bundle xterm.js. Install with: brew install node" >&2
        exit 1
    fi

    mkdir -p "$HOME/.local/bin" "$HOME/.config/agy-assistant"
    chmod 700 "$HOME/.config/agy-assistant"

    cp "$REPO_DIR/antigravity-widget/scripts/"* "$HOME/.local/bin/"
    chmod +x "$HOME/.local/bin/agy-ascii-girl.py" \
             "$HOME/.local/bin/agy-toggle-anim.sh" \
             "$HOME/.local/bin/agy-widget-chat.sh" \
             "$HOME/.local/bin/agy-assistant-chat.sh" \
             "$HOME/.local/bin/agy-gemini-pane.sh" \
             "$HOME/.local/bin/agy-toggle-chat.sh"

    cp "$REPO_DIR/antigravity-widget/config/tmux.conf" "$HOME/.config/agy-assistant/tmux.conf"
    cp "$REPO_DIR/antigravity-widget/config/portrait.json" "$HOME/.config/agy-assistant/portrait.json"
    cp "$REPO_DIR/antigravity-widget/config/portrait-agy.json" "$HOME/.config/agy-assistant/portrait-agy.json"

    bash "$REPO_DIR/antigravity-widget/build.sh"

    write_launch_agent \
        "com.antigravity.desktop-widget" \
        "$HOME/Applications/AntigravityWidget.app/Contents/MacOS/AntigravityWidget" \
        "crash" \
        "antigravity-widget"

    if [ "$START_APPS" -eq 1 ]; then
        restart_launch_agent "com.antigravity.desktop-widget"
    fi
    echo "Antigravity Widget installed."
}

install_battery_widget() {
    echo ""
    echo "==> Installing Battery Widget..."
    bash "$REPO_DIR/battery-widget/build.sh"

    write_launch_agent \
        "com.antigravity.battery-widget" \
        "$HOME/Applications/BatteryWidget.app/Contents/MacOS/BatteryWidget" \
        "crash" \
        "battery-widget"

    if [ "$START_APPS" -eq 1 ]; then
        restart_launch_agent "com.antigravity.battery-widget"
    fi
    echo "Battery Widget installed."
}

install_weather_widget() {
    echo ""
    echo "==> Installing Weather Widget..."
    bash "$REPO_DIR/weather-widget/build.sh"

    write_launch_agent \
        "com.antigravity.weather-widget" \
        "$HOME/Applications/WeatherWidget.app/Contents/MacOS/WeatherWidget" \
        "crash" \
        "weather-widget"

    if [ "$START_APPS" -eq 1 ]; then
        restart_launch_agent "com.antigravity.weather-widget"
    fi
    echo "Weather Widget installed."
}

install_matrix_dock() {
    echo ""
    echo "==> Installing Matrix Dock..."
    local dock_dir="$HOME/.config/matrix-dock"
    mkdir -p "$dock_dir/src"

    cp "$REPO_DIR/matrix-dock/src/MatrixDock.swift" "$dock_dir/src/MatrixDock.swift"
    if [ -f "$REPO_DIR/matrix-dock/cacodemon-avatar.png" ]; then
        cp "$REPO_DIR/matrix-dock/cacodemon-avatar.png" "$dock_dir/cacodemon-avatar.png"
    fi
    cp "$REPO_DIR/matrix-dock/hide-macos-dock.sh" "$dock_dir/hide-macos-dock.sh"
    cp "$REPO_DIR/matrix-dock/restore-macos-dock.sh" "$dock_dir/restore-macos-dock.sh"
    chmod +x "$dock_dir/hide-macos-dock.sh" "$dock_dir/restore-macos-dock.sh"

    if [ ! -f "$dock_dir/config.json" ]; then
        cp "$REPO_DIR/matrix-dock/config.example.json" "$dock_dir/config.json"
    else
        echo "Preserving existing $dock_dir/config.json"
    fi

    bash "$REPO_DIR/matrix-dock/build.sh"

    write_launch_agent \
        "com.local.matrixdock" \
        "$dock_dir/MatrixDock.app/Contents/MacOS/MatrixDock" \
        "true" \
        "matrixdock"

    if [ "$START_APPS" -eq 1 ]; then
        if [ "$HIDE_NATIVE_DOCK" -eq 1 ]; then
            bash "$dock_dir/hide-macos-dock.sh"
        else
            restart_launch_agent "com.local.matrixdock"
        fi
    fi
    echo "Matrix Dock installed."
}

[ "$INSTALL_AGY" -eq 1 ] && install_antigravity_widget
[ "$INSTALL_BATTERY" -eq 1 ] && install_battery_widget
[ "$INSTALL_WEATHER" -eq 1 ] && install_weather_widget
[ "$INSTALL_DOCK" -eq 1 ] && install_matrix_dock

echo ""
echo "Done!"
