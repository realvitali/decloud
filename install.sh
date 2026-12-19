#!/bin/bash
# ═══════════════════════════════════════════════════════════════
# DeCloud — Installer
# Works on: Linux (systemd), macOS (launchd), WSL
# From a git clone: ./install.sh
# Piping this file to bash does not install DeCloud. The script installs the
# checkout that contains it (APP_DIR comes from BASH_SOURCE) and does not clone.
# ═══════════════════════════════════════════════════════════════
set -e
set -o pipefail

# True when $1 is a major.minor version >= 3.10.
# [[ "$ver" < "3.10" ]] is lexicographic (shellcheck SC2072): 3.2–3.9 compare
# as greater than 3.10, and a future 10.x compares as less.
python_meets_minimum() {
    local ver="$1" major minor
    case "$ver" in
        ''|*[!0-9.]*) return 1 ;;
    esac
    major=${ver%%.*}
    if [ "$ver" = "$major" ]; then
        minor=0
    else
        minor=${ver#*.}
        minor=${minor%%.*}
    fi
    if [ -z "$major" ] || [ -z "$minor" ]; then
        return 1
    fi
    case "$major$minor" in
        *[!0-9]*) return 1 ;;
    esac
    if [ "$((10#$major))" -gt 3 ]; then
        return 0
    fi
    [ "$((10#$major))" -eq 3 ] && [ "$((10#$minor))" -ge 10 ]
}

# sha256 of a file, or empty if it cannot be hashed. PYBIN is set by the caller.
file_sha256() {
    "$PYBIN" -c 'import hashlib,sys
h = hashlib.sha256()
with open(sys.argv[1], "rb") as fh:
    for chunk in iter(lambda: fh.read(1 << 20), b""):
        h.update(chunk)
print(h.hexdigest())' "$1" 2>/dev/null || true
}

# Kill a pid only when it is this checkout's app.
# Returns 0 when a matching process was signaled.
kill_checkout_pid() {
    local candidate="$1" cmdline cwd=""
    case "$candidate" in
        ''|*[!0-9]*) return 1 ;;
    esac
    [ -r "/proc/${candidate}/cmdline" ] || return 1
    cmdline=$(tr '\0' ' ' < "/proc/${candidate}/cmdline" 2>/dev/null || true)
    cwd=$(readlink -f "/proc/${candidate}/cwd" 2>/dev/null || true)
    # Full path (install.sh nohup), this checkout's venv interpreter, or
    # `python app.py` whose working directory is the checkout (decloud's
    # supervisor). Never a bare "python.*app.py" match.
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

# Stop a previous WSL nohup of this checkout. Never match every "python app.py".
stop_checkout_app() {
    local pid proc killed=0
    if [ -f "$APP_DIR/decloud.pid" ]; then
        pid=$(tr -cd '0-9' < "$APP_DIR/decloud.pid")
        if kill_checkout_pid "$pid"; then
            killed=1
        fi
        rm -f "$APP_DIR/decloud.pid"
    fi
    for proc in /proc/[0-9]*; do
        [ -e "$proc/cmdline" ] || continue
        if kill_checkout_pid "${proc#/proc/}"; then
            killed=1
        fi
    done
    if [ "$killed" -eq 1 ]; then
        sleep 0.5
    fi
}

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVICE_NAME="decloud"
# shellcheck source=scripts/install_count.sh
. "$APP_DIR/scripts/install_count.sh"

# A node runs the lightweight Lab agent; it does not install the dashboard.
INSTALL_MODE=""
case "${1:-}" in
    --host) INSTALL_MODE=host ;;
    --node) INSTALL_MODE=node ;;
    -h|--help)
        echo "Usage: ./install.sh [--host|--node]"
        echo "  --host  Install the DeCloud dashboard and private Tailscale access."
        echo "  --node  Install the Lab monitoring agent on this computer."
        exit 0 ;;
    '') ;;
    *) echo "Unknown option: $1" >&2; echo "Usage: ./install.sh [--host|--node]" >&2; exit 2 ;;
esac
if [ "$#" -gt 1 ]; then
    echo "Usage: ./install.sh [--host|--node]" >&2
    exit 2
fi
if [ "$(id -u)" -eq 0 ]; then
    echo "Refusing to run as root." >&2
    echo "install.sh uses sudo only for the steps that need it (packages, linger)." >&2
    echo "Run it as the user who will own DeCloud: ./install.sh" >&2
    exit 1
fi
if [ -z "$INSTALL_MODE" ] && [ -t 0 ]; then
    echo "Install DeCloud on this computer as:"
    echo "  1. Host — dashboard, libraries and AI apps"
    echo "  2. Node — report this computer's stats to a host"
    read -r -p "Choose 1 or 2 [1]: " choice
    case "$choice" in
        ''|1) INSTALL_MODE=host ;;
        2) INSTALL_MODE=node ;;
        *) echo "Choose 1 or 2." >&2; exit 2 ;;
    esac
fi
INSTALL_MODE=${INSTALL_MODE:-host}
# Ask once. The EXIT trap reports success or fail when this process ends.
install_count_begin
if [ "$INSTALL_MODE" = node ]; then
    if [ "$(uname -s)" != Linux ]; then
        echo "Node installation currently requires Linux and a user systemd service." >&2
        exit 1
    fi
    if [ ! -t 0 ]; then
        echo "Node setup needs an interactive terminal for pairing." >&2
        exit 1
    fi
    if ! command -v python3 >/dev/null || ! command -v systemctl >/dev/null; then
        echo "Install Python 3 with venv support and systemd before setting up a node." >&2
        exit 1
    fi
    NODE_PYVER=$(python3 -c 'import sys; print(f"{sys.version_info.major}.{sys.version_info.minor}")')
    if ! python_meets_minimum "$NODE_PYVER"; then
        echo "Python 3.10+ required. You have $NODE_PYVER" >&2
        exit 1
    fi
    echo "Setting up the private Tailscale Lab node. This reports device statistics; it does not yet run jobs for the host."
    python3 -m venv "$APP_DIR/.node-venv"
    "$APP_DIR/.node-venv/bin/python" -m pip install 'psutil==7.2.2' 'cryptography==50.0.0'
    # Do not exec. The EXIT trap has to run after the node setup returns.
    "$APP_DIR/.node-venv/bin/python" "$APP_DIR/lab_report.py" --install-service --tailnet
    INSTALL_COUNT_STATUS=success
    exit 0
fi

# ─── Detect OS ──────────────────────────────────────────────────
OS_TYPE="linux"
if [[ "$(uname)" == "Darwin" ]]; then
    OS_TYPE="macos"
elif [[ "$(uname -r)" == *microsoft* ]] || [[ "$(uname -r)" == *Microsoft* ]]; then
    OS_TYPE="wsl"
fi

echo "╔══════════════════════════════════════════════╗"
echo "║   DeCloud — Installer                        ║"
echo "╚══════════════════════════════════════════════╝"
echo ""
echo "Detected: $OS_TYPE ($(uname -s) $(uname -r))"
echo ""

# ─── One-click updates require a git clone ───────────────────────
# The in-app updater (Settings → About → Check for updates) checks out new
# versions via git. A ZIP/tarball install works fine but can't self-update.
if ! git -C "$APP_DIR" rev-parse --is-inside-work-tree &>/dev/null 2>&1; then
    echo "⚠ This is NOT a git checkout — the in-app updater will be unavailable."
    echo "  The app installs and runs fine, but for one-click updates reinstall with:"
    echo ""
    echo "    git clone https://github.com/realvitali/decloud ~/decloud"
    echo "    cd ~/decloud && ./install.sh"
    echo ""
fi

# ─── Check Python ───────────────────────────────────────────────
if command -v python3 &>/dev/null; then
    PYBIN=python3
elif command -v python &>/dev/null; then
    PYBIN=python
else
    echo "✗ Python 3 is required."
    if [ "$OS_TYPE" = "macos" ]; then
        echo "  Install it: brew install python3"
    else
        echo "  Install it: sudo apt install python3 python3-venv"
        echo "  Or:         sudo dnf install python3 python3-devel"
    fi
    exit 1
fi
PYVER=$($PYBIN -c 'import sys; print(f"{sys.version_info.major}.{sys.version_info.minor}")')
echo "✓ Python $PYVER found"

if ! python_meets_minimum "$PYVER"; then
    echo "✗ Python 3.10+ required. You have $PYVER"
    exit 1
fi

# ─── Install uv (fast Python package manager) ───────────────────
# Prefer a uv that is already installed (including pipx / the official
# installer's ~/.local/bin and the pre-0.5 ~/.cargo/bin location).
# Otherwise install the pinned release. The standalone install.sh embeds
# per-arch sha256 sums for the uv binary (uv >= 0.11). To bump the pin,
# download https://astral.sh/uv/<version>/install.sh and update both values.
UV_VERSION=0.13.13
UV_INSTALLER_SHA256=6a1d7a83617dc91eaf8a991bc49a9995582d729805fb49eccc4706e9066c0f4d
if ! command -v uv >/dev/null 2>&1; then
    if [ -x "$HOME/.local/bin/uv" ]; then
        export PATH="$HOME/.local/bin:$PATH"
    elif [ -x "$HOME/.cargo/bin/uv" ]; then
        export PATH="$HOME/.cargo/bin:$PATH"
    fi
fi
if ! command -v uv >/dev/null 2>&1 && command -v pipx >/dev/null 2>&1; then
    echo "→ Installing uv ${UV_VERSION} with pipx..."
    if ! pipx install "uv==${UV_VERSION}"; then
        echo "  (pipx install failed — trying the pinned uv installer)"
    fi
    export PATH="$HOME/.local/bin:$PATH"
fi
if ! command -v uv >/dev/null 2>&1; then
    echo "→ Installing uv ${UV_VERSION}..."
    uv_installer=$(mktemp)
    if ! curl --fail --silent --show-error --location \
        --proto '=https' --proto-redir '=https' --tlsv1.2 \
        "https://astral.sh/uv/${UV_VERSION}/install.sh" -o "$uv_installer"; then
        rm -f "$uv_installer"
        echo "✗ Could not download the uv installer." >&2
        exit 1
    fi
    if [ "$(file_sha256 "$uv_installer")" != "$UV_INSTALLER_SHA256" ]; then
        rm -f "$uv_installer"
        echo "✗ uv installer checksum did not match. Refusing to run it." >&2
        exit 1
    fi
    sh "$uv_installer"
    rm -f "$uv_installer"
    export PATH="$HOME/.local/bin:$PATH"
fi
if ! command -v uv >/dev/null 2>&1; then
    echo "✗ uv is required but was not installed." >&2
    exit 1
fi
echo "✓ uv ready"

# ─── Install qrencode (for QR code) ─────────────────────────────
if ! command -v qrencode &>/dev/null; then
    echo "→ Installing qrencode (for phone QR code)..."
    if [ "$OS_TYPE" = "macos" ]; then
        if command -v brew &>/dev/null; then
            brew install qrencode 2>/dev/null || echo "  (optional — skipped)"
        fi
    elif command -v dnf &>/dev/null; then
        sudo dnf install -y qrencode 2>/dev/null || echo "  (optional — skipped)"
    elif command -v apt-get &>/dev/null; then
        sudo apt-get install -y qrencode 2>/dev/null || echo "  (optional — skipped)"
    elif command -v pacman &>/dev/null; then
        sudo pacman -S --noconfirm qrencode 2>/dev/null || echo "  (optional — skipped)"
    elif command -v zypper &>/dev/null; then
        sudo zypper install -y qrencode 2>/dev/null || echo "  (optional — skipped)"
    else
        echo "  (qrencode not found — QR code will be skipped)"
    fi
fi

# ─── Install ffmpeg (audio: Whisper STT + Piper TTS) ─────────────
if ! command -v ffmpeg &>/dev/null; then
    echo "→ Installing ffmpeg (for voice)..."
    if [ "$OS_TYPE" = "macos" ]; then
        command -v brew &>/dev/null && brew install ffmpeg 2>/dev/null || echo "  (optional — skipped)"
    elif command -v dnf &>/dev/null; then
        sudo dnf install -y ffmpeg 2>/dev/null || echo "  (optional — skipped)"
    elif command -v apt-get &>/dev/null; then
        sudo apt-get install -y ffmpeg 2>/dev/null || echo "  (optional — skipped)"
    elif command -v pacman &>/dev/null; then
        sudo pacman -S --noconfirm ffmpeg 2>/dev/null || echo "  (optional — skipped)"
    elif command -v zypper &>/dev/null; then
        sudo zypper install -y ffmpeg 2>/dev/null || echo "  (optional — skipped)"
    else
        echo "  (ffmpeg not found — install it manually for voice)"
    fi
else
    echo "✓ ffmpeg ready"
fi

# ─── Tunnel client (for secure HTTPS access from phone) ──────────
# `decloud start` only turns on private Tailscale Serve. cloudflared is a
# manual alternative: having the binary does not mean a tunnel is ready.
if command -v tailscale &>/dev/null; then
    echo "✓ Tunnel client ready (private Tailscale Serve)"
elif command -v cloudflared &>/dev/null; then
    echo "⚠ cloudflared is installed, but this installer does not start it."
    echo "  Remote access is set up only for private Tailscale Serve."
    echo "  Install Tailscale: curl -fsSL https://tailscale.com/install.sh | sh"
    echo "  Then: sudo tailscale up"
    echo "  (To use Cloudflare instead, configure cloudflared yourself.)"
else
    echo "⚠ Tailscale is not installed, so remote access stays local for now."
    echo "  Install Tailscale: curl -fsSL https://tailscale.com/install.sh | sh"
    echo "  Then: sudo tailscale up  (login to your account)"
    echo "  (cloudflared is a manual alternative; this installer will not start it.)"
fi

# ─── Create venv + install deps ─────────────────────────────────
echo "→ Creating virtual environment..."
cd "$APP_DIR"
uv venv .venv --python "$PYBIN"
echo "→ Installing dependencies (this takes a minute)..."
uv pip install -r requirements.txt
echo "✓ Dependencies installed"

# ─── Create .env from example if none exists ────────────────────
if [ ! -f .env ]; then
    echo "→ Creating .env from template..."
    cp .env.example .env

    # Generate a random secret key
    SECRET=$($PYBIN -c "import secrets; print(secrets.token_hex(32))")
    if [ "$OS_TYPE" = "macos" ]; then
        sed -i '' "s/change-me-to-a-random-string/$SECRET/" .env
    else
        sed -i "s/change-me-to-a-random-string/$SECRET/" .env
    fi
    echo "✓ .env created (edit it to customize paths)"
fi

# Generate a passcode whenever .env has none — not only for a fresh .env:
# a hand-copied .env.example only has a commented-out DECLOUD_PIN line, and
# `decloud start` below must never put a passcode-less app behind Funnel.
if ! grep -qE "^[[:space:]]*DECLOUD_PIN=[\"']?[^[:space:]\"']" .env 2>/dev/null; then
    # Random 8-digit passcode (longer = harder to brute-force; the app
    # warns if you shorten it below 8 characters)
    PIN=$($PYBIN -c "import secrets; print(''.join(str(secrets.randbelow(10)) for _ in range(8)))")
    # Idempotent: replace an existing (empty) DECLOUD_PIN line, else append.
    if grep -q '^DECLOUD_PIN=' .env 2>/dev/null; then
        if [ "$OS_TYPE" = "macos" ]; then
            sed -i '' "s/^DECLOUD_PIN=.*/DECLOUD_PIN=$PIN/" .env
        else
            sed -i "s/^DECLOUD_PIN=.*/DECLOUD_PIN=$PIN/" .env
        fi
    else
        if [ -s .env ] && [ -n "$(tail -c1 .env)" ]; then echo >> .env; fi
        echo "DECLOUD_PIN=$PIN" >> .env
    fi
    echo "✓ Access passcode generated"
fi

# Lock down .env — contains PIN, SECRET_KEY, and any user-supplied tokens.
chmod 600 .env 2>/dev/null || true

# ─── Piper TTS voices (downloaded so speech works out of the box) ──
# `|| true`: a missing key is normal. pipefail would otherwise abort on grep's 1.
PIPER_DIR=$(grep '^DECLOUD_PIPER_DIR=' .env 2>/dev/null | cut -d= -f2- | sed 's/^"//;s/"$//' || true)
if [ -z "$PIPER_DIR" ]; then
    PIPER_DIR="$HOME/.local/share/piper"
fi
PIPER_DIR="${PIPER_DIR/#\~/$HOME}"  # expand a leading ~ (no eval: the value comes from .env)
mkdir -p "$PIPER_DIR"
# rhasspy/piper-voices @ a6a610ca (2026-12-05). onnx hashes are that commit's
# Git LFS oids; json hashes are sha256 of the config files. Download to a temp
# file and publish only after the checksum matches, so an error page is never
# left behind as a model (a later run would otherwise skip it).
PIPER_VOICES_REV=a6a610ca99eea18a5730d7db5b46ad129b80d5ac
_fetch_checked() {
    local url="$1" dest="$2" sha="$3" tmp got
    if [ -f "$dest" ]; then
        got=$(file_sha256 "$dest")
        if [ "$got" = "$sha" ]; then
            return 0
        fi
        rm -f "$dest"
    fi
    tmp=$(mktemp)
    if ! curl --fail --silent --show-error --location \
        --proto '=https' --proto-redir '=https' --tlsv1.2 \
        --retry 3 --retry-delay 1 \
        "$url" -o "$tmp"; then
        rm -f "$tmp"
        return 1
    fi
    got=$(file_sha256 "$tmp")
    if [ "$got" != "$sha" ]; then
        rm -f "$tmp"
        echo "  (checksum mismatch for $(basename "$dest"); not saving it)" >&2
        return 1
    fi
    mv "$tmp" "$dest"
}
_fetch_voice() {
    local name="$1" quality="$2" onnx_sha="$3" json_sha="$4"
    local stem base
    stem="en_US-${name}-${quality}"
    base="https://huggingface.co/rhasspy/piper-voices/resolve/${PIPER_VOICES_REV}/en/en_US/${name}/${quality}/${stem}"
    if [ "$(file_sha256 "$PIPER_DIR/${stem}.onnx")" != "$onnx_sha" ] \
        || [ "$(file_sha256 "$PIPER_DIR/${stem}.onnx.json")" != "$json_sha" ]; then
        echo "→ Downloading Piper voice ${name} (${quality})…"
    fi
    if ! _fetch_checked "${base}.onnx" "$PIPER_DIR/${stem}.onnx" "$onnx_sha"; then
        echo "  (voice ${name} ${quality} download failed — speech will use browser TTS)"
    fi
    if ! _fetch_checked "${base}.onnx.json" "$PIPER_DIR/${stem}.onnx.json" "$json_sha"; then
        echo "  (voice ${name} ${quality} config download failed)"
    fi
}
_fetch_voice "lessac" "high" \
    "4cabf7c3a638017137f34a1516522032d4fe3f38228a843cc9b764ddcbcd9e09" \
    "db42b97d9859f257bc1561b8ed980e7fb2398402050a74ddd6cbec931a92412f"
_fetch_voice "lessac" "medium" \
    "5efe09e69902187827af646e1a6e9d269dee769f9877d17b16b1b46eeaaf019f" \
    "efe19c417bed055f2d69908248c6ba650fa135bc868b0e6abb3da181dab690a0"
_fetch_voice "kathleen" "low" \
    "87adf17f5326bc0782282147a8b9788406236245f0f9b0e68dacb651bc1de8b6" \
    "39ebab88416edce0f63781754651788620cb97b9bb73ddf3c01f28e29a648feb"

# ─── SSL certs not needed — Tailscale Serve handles HTTPS ────────
# The app runs HTTP on localhost only. `decloud start` enables private
# Tailscale Serve. This installer does not start cloudflared.

# ─── Service setup (platform-specific) ──────────────────────────
echo ""
PORT=$(grep DECLOUD_PORT .env 2>/dev/null | cut -d= -f2 || echo "8899")

if [ "$OS_TYPE" = "macos" ]; then
    echo "→ Setting up macOS LaunchAgent..."
    LAUNCH_DIR="$HOME/Library/LaunchAgents"
    mkdir -p "$LAUNCH_DIR"
    PLIST_FILE="$LAUNCH_DIR/com.decloud.app.plist"

    cat > "$PLIST_FILE" << 'PLISTEOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.decloud.app</string>
    <key>WorkingDirectory</key>
    <string>__APP_DIR__</string>
    <key>ProgramArguments</key>
    <array>
        <string>__APP_DIR__/.venv/bin/python</string>
        <string>__APP_DIR__/app.py</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
    <key>StandardOutPath</key>
    <string>__APP_DIR__/decloud.log</string>
    <key>StandardErrorPath</key>
    <string>__APP_DIR__/decloud.log</string>
</dict>
</plist>
PLISTEOF
    sed -i '' "s|__APP_DIR__|${APP_DIR}|g" "$PLIST_FILE"
    launchctl unload "$PLIST_FILE" 2>/dev/null || true
    launchctl load "$PLIST_FILE" 2>/dev/null
    echo "✓ LaunchAgent installed and started"

elif [ "$OS_TYPE" = "wsl" ]; then
    echo "→ Setting up WSL background service..."
    stop_checkout_app
    nohup "$APP_DIR/.venv/bin/python" "$APP_DIR/app.py" > "$APP_DIR/decloud.log" 2>&1 &
    echo "$!" > "$APP_DIR/decloud.pid"
    echo "✓ DeCloud started (PID: $(cat "$APP_DIR/decloud.pid"))"

else
    # Linux: systemd user service
    echo "→ Setting up systemd user service..."
    sudo loginctl enable-linger "$(whoami)" 2>/dev/null || true

    SERVICE_DIR="$HOME/.config/systemd/user"
    mkdir -p "$SERVICE_DIR"
    SERVICE_FILE="$SERVICE_DIR/${SERVICE_NAME}.service"

    cat > "$SERVICE_FILE" << SVCEOF
[Unit]
Description=DeCloud
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=${APP_DIR}
EnvironmentFile=${APP_DIR}/.env
ExecStart=${APP_DIR}/.venv/bin/python ${APP_DIR}/app.py
Restart=always
RestartSec=3

[Install]
WantedBy=default.target
SVCEOF

    systemctl --user daemon-reload
    systemctl --user enable decloud
    systemctl --user restart decloud
    echo "✓ Service installed and started"
fi

# ─── Start DeCloud (app + private Tailscale Serve) ───────────────
echo ""
echo "→ Starting DeCloud..."
chmod +x "$APP_DIR/decloud"

# Put `decloud` on PATH (~/.local/bin) so `decloud update` / `decloud status`
# work from any directory. Most distros already include ~/.local/bin in PATH.
mkdir -p "$HOME/.local/bin"
ln -sf "$APP_DIR/decloud" "$HOME/.local/bin/decloud"
echo "✓ 'decloud' command installed to ~/.local/bin (decloud update, status, qr, …)"

# The wrapper starts the app and private Tailscale Serve together. Without
# Tailscale it exits non-zero; keep going so the summary and passcode still print.
"$APP_DIR/decloud" start || true

# Only report a URL if the wrapper confirmed private Serve is active.
TUNNEL_URL=$("$APP_DIR/decloud" status | grep '^URL:' | cut -d: -f2- | xargs || true)

if [ -n "$TUNNEL_URL" ]; then
    echo "✓ Private Serve active: $TUNNEL_URL"
    ACCESS_URL="$TUNNEL_URL"
else
    echo "⚠ Private Serve not active yet. Local access only:"
    ACCESS_URL="http://localhost:${PORT}"
    echo "  $ACCESS_URL"
    echo "  Connect Tailscale, then run: ./decloud start"
fi

# ─── Done ───────────────────────────────────────────────────────
PIN=$(grep '^DECLOUD_PIN=' .env 2>/dev/null | tail -1 | cut -d= -f2- || echo "")
echo ""
echo ""
echo "╔══════════════════════════════════════════════╗"
echo "║   ✓ DeCloud installed!                       ║"
echo "╚══════════════════════════════════════════════╝"
echo ""
echo "LOCAL ACCESS: http://localhost:${PORT}"
if [ -n "$TUNNEL_URL" ]; then
    echo "PRIVATE TAILNET URL: $TUNNEL_URL"
    echo "   PIN: ${PIN:-set in .env}"
    echo ""
    echo "   Connect your phone to the same Tailscale tailnet to open this URL."
    echo ""
fi
echo ""

# Print PIN
if [ -n "$PIN" ]; then
    echo "Your access PIN: $PIN"
    echo "   It unlocks a shell on this machine — don't share it."
    echo "   (Change it: nano ${APP_DIR}/.env)"
    echo ""
fi

# QR code
if [ -n "$TUNNEL_URL" ] && command -v qrencode &>/dev/null; then
    echo "Scan this QR code with your phone camera:"
    echo ""
    qrencode -t ANSIUTF8 "$TUNNEL_URL" 2>/dev/null || qrencode -t ANSI "$TUNNEL_URL" 2>/dev/null
    echo ""
    echo "Or open manually: $TUNNEL_URL"
    echo "PIN: $PIN"
    echo ""
    echo "   Add to Home Screen for a native app experience:"
    echo "   • iPhone: Safari → Share → Add to Home Screen"
    echo "   • Android: Chrome → ⋮ → Add to Home screen"
elif [ -n "$TUNNEL_URL" ]; then
    echo "Open on your phone: $TUNNEL_URL"
    echo "   PIN: $PIN"
    echo ""
    echo "   Add to Home Screen for a native app experience:"
    echo "   • iPhone: Safari → Share → Add to Home Screen"
    echo "   • Android: Chrome → ⋮ → Add to Home screen"
else
    echo "Install and connect Tailscale on this computer and your phone, then run ./decloud start."
fi

echo ""
echo "Manage DeCloud:"
echo "  ./decloud status   — check what's running"
echo "  ./decloud qr       — show current tunnel URL + QR code"
echo "  ./decloud restart  — restart app + tunnel (new QR if tunnel changed)"
echo ""
echo "System service:"
if [ "$OS_TYPE" = "macos" ]; then
    echo "  launchctl list | grep decloud      # status"
    echo "  launchctl unload $PLIST_FILE       # stop"
    echo "  launchctl load $PLIST_FILE         # start"
elif [ "$OS_TYPE" = "wsl" ]; then
    echo "  ./decloud restart                  # restart everything"
else
    echo "  systemctl --user status decloud    # status"
    echo "  systemctl --user restart decloud   # restart"
    echo "  systemctl --user stop decloud      # stop"
fi
echo ""
echo "Uninstall: ./uninstall.sh"
echo "Edit settings: nano ${APP_DIR}/.env"
# Host install reached the end. Earlier exits stay status=fail.
INSTALL_COUNT_STATUS=success
