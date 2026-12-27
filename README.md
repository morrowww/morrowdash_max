# morrowdash_max

> **MorrowDash — Maximal Variant**

> **Ethos: Airplane-Dashboard Maximalism** — *Every instrument visible, every telemetry metric live, zero hidden menus.*

**morrowdash_max** *(MorrowDash Maximal)* is the high-density, cockpit-inspired edition of the pitch-dark macOS desktop suite built in native Swift + AppKit. Where its sibling [**morrowdash_min**](https://github.com/morrowww/morrowdash_min) embraces calm whitespace and effortless glanceability, **morrowdash_max** *(MorrowDash Maximal)* leans deliberately into an **airplane-dashboard / Blade Runner instrumentation ethos**: CRT scanline sheen, 20-segment glowing telemetry bars, bordered sub-panels, live wattage & thermal readouts, full atmospheric instrumentation (feels-like, humidity, UV, wind, sunrise/sunset, sync timestamps), and a full-width KDE Plasma–inspired Matrix Dock.

<p align="center">
  <img src="assets/morrowdash-max-desktop.png" alt="morrowdash_max Desktop Preview" width="960" />
</p>

---

## MorrowDash: Two Variants, Two Distinct Ethos

| Edition | Design Ethos | Best For |
| :--- | :--- | :--- |
| **[morrowdash_max](https://github.com/morrowww/morrowdash_max)** *(this repo)* | **Detail & Instrumentation (Airplane Dashboard)** — CRT scanlines, bordered telemetry cards, 20-segment charge bars, full power/cycle/wattage/thermal & atmospheric readouts | Operators who want maximum system visibility and tactical cockpit density on screen at all times |
| **[morrowdash_min](https://github.com/morrowww/morrowdash_min)** | **Simplicity & Clarity** — Borderless typography, high-contrast breathing room, dates-with-events Proton calendar, quiet 1-line summaries, monochrome calm mode (`⌥E`) | Distraction-free reading, calm aesthetics, and ultra-low cognitive load |
| **[morrowdash_linux](https://github.com/morrowww/morrowdash_linux)** | **Fedora KDE Plasma Native** — Automated Linux edition (Antigravity + Calendar + Weather, every window freely movable & resizable) | Fedora KDE Plasma desktops (Wayland & X11) |
| **[betterprotoncalwidget](https://github.com/morrowww/betterprotoncalwidget)** | **iOS Native Scriptable Widget** — Zero-WebView, Lockdown-Mode-safe iPhone widget with travel timezone shifting | iPhone Home Screen companion |

---

## Widget Showcase

<p align="center">
  <img src="assets/morrowdash-max-battery.png" alt="Maximal Battery Telemetry Widget" width="320" />
  &nbsp;&nbsp;
  <img src="assets/morrowdash-max-weather.png" alt="Maximal Weather Telemetry Widget" width="320" />
</p>

### Included Components

1. **Antigravity Widget (`antigravity-widget/`)** — Pitch-dark dual-model desktop terminal client (`xterm.js` + `tmux`) with animated truecolor `GHOST IN THE SHELL` ASCII HUD, live CPU/RAM/Node telemetry, instant two-faced switching (`F2` between Antigravity agent and conversational Gemini CLI), click-to-toggle portrait stillness, and 15-minute idle auto-freeze.
2. **Power // Batteries Telemetry (`battery-widget/`)** — Full cockpit power instrumentation: glowing circular gauges, 20-segment neon charge bars, drag-to-reorder bordered device cards (`MacBook Pro`, `AirPods Pro` L/R/Case, `iPhone`), and a full hardware footer (`SRC`, `HEALTH`, `CYC`, live `DRAW` in watts, `TEMP`, and `SYNC` timestamp).
3. **Weather Telemetry (`weather-widget/`)** — Bordered 7-day Celsius atmospheric HUD with pulsing status indicator, on-widget city picker (Open-Meteo geocoding, zero GPS), bordered Morning / Afternoon / Evening forecast rows, and full instrumentation footer (`FEELS`, `HUMID`, `UV`, `WIND`, `SUN` rise/set, `SYNC`).
4. **Matrix Dock (`matrix-dock/`)** — Pitch-dark full-width bottom dock panel with Kickoff app launcher, native macOS icons, drag-to-pin, window-aware unpinned app auto-hiding, and system tray controls.

---

## Prerequisites

- **macOS 14+** (Apple Silicon or Intel)
- **Xcode Command Line Tools**: `xcode-select --install`
- **For Antigravity Widget**: `brew install tmux node` and [Antigravity CLI](https://antigravity.google) (`agy`), plus optionally `@google/gemini-cli`.

---

## Installation

```bash
git clone https://github.com/morrowww/morrowdash_max.git
cd morrowdash_max

# Install all four cockpit components
./install.sh

# Or pick individual components:
./install.sh --antigravity-widget
./install.sh --battery-widget
./install.sh --weather-widget
./install.sh --matrix-dock
```

---

## Uninstalling

```bash
./uninstall.sh
```

## License

[MIT](LICENSE)
