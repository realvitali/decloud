#!/bin/bash
# ═══════════════════════════════════════════════════════════════
# DeCloud — Uninstaller
# Removes the service, tunnel, venv, and config files.
# Your books/files/music are NOT touched — only DeCloud's own files.
# Works on: Linux (systemd), macOS (launchd), WSL
# ═══════════════════════════════════════════════════════════════
set -e

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVICE_NAME="decloud"

# Kill a pid only when it is this checkout's app.
# Same scope as install.sh — never pkill every "python app.py" on the machine.
kill_checkout_pid() {
    local candidate="$1" cmdline cwd=""
    case "$candidate" in
        ''|*[!0-9]*) return 1 ;;
    esac
    [ -r "/proc/${candidate}/cmdline" ] || return 1
    cmdline=$(tr '\0' ' ' < "/proc/${candidate}/cmdline" 2>/dev/null || true)
    cwd=$(readlink -f "/proc/${candidate}/cwd" 2>/dev/null || true)
    case "$cmdline" in
        *"${APP_DIR}/app.py"*|*"${APP_DIR}/.venv/bin/python"*app.py*)
            ;;
        *python*app.py*)
            [ "$cwd" = "$(readlink -f "$APP_DIR" 2>/dev/null || echo "$APP_DIR")" ] || return 1
            ;;
        *)
            return 1
            ;;
    esac
    kill "$candidate" 2>/dev/null || return 1
    return 0
}

stop_checkout_app() {
    local pid proc stopped=0
    if [ -f "$APP_DIR/decloud.pid" ]; then
        pid=$(tr -cd '0-9' < "$APP_DIR/decloud.pid")
        if kill_checkout_pid "$pid"; then
            stopped=1
        fi
        rm -f "$APP_DIR/decloud.pid"
    fi
    for proc in /proc/[0-9]*; do
        [ -e "$proc/cmdline" ] || continue
        if kill_checkout_pid "${proc#/proc/}"; then
            stopped=1
        fi
    done
    if [ "$stopped" -eq 1 ]; then
        echo "✓ Process stopped"
    else
        echo "• No DeCloud process found (skip)"
    fi
}

# Detect OS
OS_TYPE="linux"
if [[ "$(uname)" == "Darwin" ]]; then
    OS_TYPE="macos"
elif [[ "$(uname -r)" == *microsoft* ]] || [[ "$(uname -r)" == *Microsoft* ]]; then
    OS_TYPE="wsl"
fi

echo "╔══════════════════════════════════════════════╗"
echo "║   DeCloud — Uninstaller                      ║"
echo "╚══════════════════════════════════════════════╝"
echo ""

# ─── Stop app + Tailscale funnel (started by ./decloud start) ───
echo "→ Stopping app + tunnel..."
"$APP_DIR/decloud" stop >/dev/null 2>&1 || true
echo "✓ App + tunnel stopped"

# ─── Stop and remove service ────────────────────────────────────
if [ "$OS_TYPE" = "macos" ]; then
    PLIST_FILE="$HOME/Library/LaunchAgents/com.decloud.app.plist"
    if [ -f "$PLIST_FILE" ]; then
        echo "→ Removing LaunchAgent..."
        launchctl unload "$PLIST_FILE" 2>/dev/null || true
        rm -f "$PLIST_FILE"
        echo "✓ LaunchAgent removed"
    else
        echo "• No LaunchAgent found (skip)"
    fi

elif [ "$OS_TYPE" = "wsl" ]; then
    echo "→ Stopping WSL background process..."
    stop_checkout_app

else
    if systemctl --user list-unit-files 2>/dev/null | grep -q "$SERVICE_NAME"; then
        echo "→ Stopping user service..."
        systemctl --user stop "$SERVICE_NAME" 2>/dev/null || true
        systemctl --user disable "$SERVICE_NAME" 2>/dev/null || true
        rm -f "$HOME/.config/systemd/user/${SERVICE_NAME}.service"
        systemctl --user daemon-reload
        echo "✓ Service removed"
    else
        echo "• No service found (skip)"
    fi
fi

# ─── Remove venv ────────────────────────────────────────────────
if [ -d "$APP_DIR/.venv" ]; then
    echo "→ Removing virtual environment..."
    rm -rf "$APP_DIR/.venv"
    echo "✓ venv removed"
else
    echo "• No venv found (skip)"
fi

# ─── Remove .env ────────────────────────────────────────────────
if [ -f "$APP_DIR/.env" ]; then
    echo "→ Removing .env config..."
    rm -f "$APP_DIR/.env"
    echo "✓ .env removed"
else
    echo "• No .env found (skip)"
fi

# ─── Remove cached/runtime files ────────────────────────────────
echo "→ Cleaning cache files..."
rm -rf "$APP_DIR/audio_cache" 2>/dev/null || true
rm -rf "$APP_DIR/thumb_cache" 2>/dev/null || true
rm -rf "$APP_DIR/text_cache" 2>/dev/null || true
rm -rf "$APP_DIR/voice_clips" 2>/dev/null || true
rm -rf "$APP_DIR/voices" 2>/dev/null || true
rm -rf "$APP_DIR/telemetry" 2>/dev/null || true
rm -rf "$APP_DIR/decloud.log" 2>/dev/null || true
rm -rf "$APP_DIR/decloud.pid" 2>/dev/null || true
rm -rf "$APP_DIR/tunnel.log" 2>/dev/null || true
rm -rf "$APP_DIR/tunnel.pid" 2>/dev/null || true
rm -f "$APP_DIR/app.pid" "$APP_DIR/app.log" "$APP_DIR/tunnel.url" "$APP_DIR/sessions.json" 2>/dev/null || true
rm -rf "$APP_DIR/__pycache__" 2>/dev/null || true
rm -rf "$APP_DIR/routes/__pycache__" 2>/dev/null || true
echo "✓ Caches cleared"

echo ""
echo "╔══════════════════════════════════════════════╗"
echo "║   ✓ Uninstall complete!                      ║"
echo "╚══════════════════════════════════════════════╝"
echo ""
echo "Your books, files, and music were NOT touched."
echo "To fully remove DeCloud, delete this folder:"
echo "  rm -rf $APP_DIR"