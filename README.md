# DeCloud

A self-hosted dashboard for audiobooks, AI chat, file browsing, and system monitoring.
It runs on your machine with a passcode, no accounts, and no cloud service required.

![License](https://img.shields.io/badge/license-MIT-blue)

## Quick Start

Clone the repository and run the installer from that directory, as the user who will own DeCloud. The script installs the checkout that contains it. Piping `install.sh` to a shell does not install DeCloud.

### Linux, macOS, and WSL

```bash
git clone https://github.com/realvitali/decloud.git ~/decloud
cd ~/decloud
./install.sh
```

The installer offers a **Host** (the dashboard) or a **Node** (a lightweight
Lab statistics agent). On Linux, you can choose explicitly with
`./install.sh --host` or `./install.sh --node`. Node setup asks you to approve
pairing with the host in the terminal. The node listens on its Tailscale address.
In Lab → Devices, choose **Find Tailscale devices**, then **Set up** and **Pair**
for each Linux computer. Nodes currently report statistics only;
pairing a node does not automatically make its GPU or CPU available for jobs.

With no flag, an interactive terminal asks you to choose. A non-interactive run defaults to a host.

The installer:
1. Creates a Python virtual environment
2. Installs all dependencies
3. Creates a `.env` config file with a random secret key
4. Sets up a systemd service (auto-starts on boot, auto-restarts on crash)
5. Starts private Tailscale Serve access for devices on your tailnet
6. Prints the URL + QR code for your phone

On macOS the service step is a LaunchAgent. On WSL the app is started in the background. Serve starts when Tailscale is already connected. Otherwise the summary still prints a local URL. See [Confirm a host install](#confirm-a-host-install).

### Windows install

```powershell
git clone https://github.com/realvitali/decloud.git $HOME\decloud
cd $HOME\decloud
powershell -ExecutionPolicy Bypass -File .\setup.ps1
```

Use a normal PowerShell window for that command. The web terminal needs Linux or macOS. See [Windows](#windows).

Prerequisites, success checks, and installer errors: [First install](#first-install) and [Troubleshooting](#troubleshooting).

## First install

### Prerequisites

- git
- Python 3.10 or newer. Check with `python3 --version` on Linux, macOS, and WSL, or `py --version` on Windows.
- curl, on Linux, macOS, and WSL, when `uv` is not already on `PATH`. The host installer downloads a pinned `uv`.
- Linux, macOS, or WSL for `./install.sh` (Linux recommended for GPU features). Windows uses `setup.ps1`.
- The account that will own DeCloud. `install.sh` exits if you are root. `setup.ps1` exits if the window is elevated. See [Troubleshooting](#troubleshooting).

[Tailscale](https://tailscale.com) is optional. Without it, a host install still serves `http://localhost:8899`.

A node (`./install.sh --node`) needs Linux, an interactive terminal, `python3` 3.10 or newer, and `systemctl`. The node path creates its virtualenv with `python3 -m venv` (on Debian and Ubuntu, install `python3-venv`). If a requirement is missing, `install.sh` exits 1 and prints one of these lines:

- `Node installation currently requires Linux and a user systemd service.`
- `Node setup needs an interactive terminal for pairing.`
- `Install Python 3 with venv support and systemd before setting up a node.`

On Windows, `setup.ps1` looks for `py`, then `python`, then `python3`. If none of those is on `PATH`, it prints the following and exits 1:

```
X Python 3.10+ is required.
  Install it from the Microsoft Store ('Python 3.12') or python.org,
  then run this script again.
```

### Confirm a host install

A host install is complete when `install.sh` prints `DeCloud installed!` and both of these:

- `LOCAL ACCESS: http://localhost:` plus the port (`DECLOUD_PORT` in `.env`; `.env.example` sets 8899)
- `Your access PIN:` followed by the generated passcode. The same value is the `DECLOUD_PIN` line in `.env`.

The service line just before that summary is one of:

- `✓ Service installed and started` on Linux with systemd
- `✓ LaunchAgent installed and started` on macOS
- `✓ DeCloud started (PID: ` plus a process id, on WSL

Then run:

```bash
./decloud status
```

A working host prints `App:     ✓ running (PID: ` and a process id, or `App:     ✓ responding on port ` and the port, and `Local:   ✓ http://localhost:` and the port. The port is `DECLOUD_PORT`.

Open that local URL. The login screen says `Enter passcode to continue`. Enter the passcode and press the sign-in button.

If private Serve is not up, the install still finishes. `install.sh` prints:

```
⚠ Private Serve not active yet. Local access only:
```

then the local URL indented two spaces (`http://localhost:8899` when the port is 8899), then:

```
  Connect Tailscale, then run: ./decloud start
```

The local URL is the install check. After Tailscale is connected, `./decloud start` turns on private Serve. See [Access from anywhere](#access-from-anywhere).

### Confirm a node install

`./install.sh --node` prints:

```
Setting up the private Tailscale Lab node. This reports device statistics; it does not yet run jobs for the host.
```

The agent then prints that this computer is ready on its Tailscale address. Compare the six-digit number on the host with the number in this terminal before you type `y`. If you press Ctrl+C instead, it prints `Skipped pairing.` and continues. After the automatic-update prompt it prints:

```
Installed: the agent now starts on boot.
```

`systemctl --user is-active decloud-agent` prints `active`.

### Confirm a Windows install

`setup.ps1` prints:

```
DeCloud is running at http://localhost:8899
```

and a line that starts with `Access passcode:`.

Open `http://localhost:8899`, or run `.\decloud.ps1 start`. A responding app prints `OK App responding at http://localhost:` plus the port. That port is `DECLOUD_PORT` from the environment, or 8899 when the variable is unset.

## Access from anywhere

DeCloud uses **Tailscale Serve** for private remote access:

- **Permanent URL**: `https://your-machine.tail1234.ts.net`
- No port forwarding. It works behind NAT and firewalls.
- Encrypted with WireGuard and HTTPS.
- Tailnet-only. Connect Tailscale on your phone to open the login screen.

The first time you open DeCloud, enter your passcode and press the sign-in button.

> **The passcode unlocks a shell on your machine** (terminal, files,
> updates). Don't share it. DeCloud is a single-owner app. Tailscale
> Funnel is a separate public-access option. See [docs/PERMANENT_TUNNEL.md](docs/PERMANENT_TUNNEL.md).

## Troubleshooting

Match the installer line to a block below. Each quoted line is copied from [`install.sh`](install.sh), [`setup.ps1`](setup.ps1), or [`uninstall.sh`](uninstall.sh). Commands that exit 1 stop the install. The voice-file and Tailscale blocks do not.

### Refusing to run as root

`install.sh` prints this and exits 1 when the user id is 0:

```
Refusing to run as root.
install.sh uses sudo only for the steps that need it (packages, linger).
Run it as the user who will own DeCloud: ./install.sh
```

Run `./install.sh` as the user who will own DeCloud. The script calls `sudo` itself for package installs and for `loginctl enable-linger`.

### Refusing to run as Administrator

`setup.ps1` prints this and exits 1 from an elevated PowerShell:

```
X Refusing to run as Administrator.
  setup.ps1 uses your account for the logon task. Run it unelevated,
  as the user who will own DeCloud.
```

Open a non-elevated PowerShell as the user who will use DeCloud, then run:

```powershell
powershell -ExecutionPolicy Bypass -File .\setup.ps1
```

### Python 3.10 required

A host install prints the following and exits 1 when Python is older than 3.10, including 3.2 through 3.9. The shell fills in the version:

```
✗ Python 3.10+ required. You have $PYVER
```

A node install prints the following and exits 1 when Python is older than 3.10. The shell fills in the version:

```
Python 3.10+ required. You have $NODE_PYVER
```

When neither `python3` nor `python` is on `PATH`, a host install prints one of the following and exits 1. On macOS:

```
✗ Python 3 is required.
  Install it: brew install python3
```

On Linux and WSL:

```
✗ Python 3 is required.
  Install it: sudo apt install python3 python3-venv
  Or:         sudo dnf install python3 python3-devel
```

Install Python 3.10 or newer with the command for your OS, then run `./install.sh` again.

On Windows, a missing Python prints the block in [Prerequisites](#prerequisites) and exits 1. An older Python prints the following and exits 1, with the version filled in:

```
X Python 3.10+ required, found $Version
```

Install Python 3.10 or newer, then run `setup.ps1` again. The missing-Python message names the Microsoft Store package `Python 3.12` and python.org.

### Could not download the uv installer

`install.sh` prints this and exits 1:

```
✗ Could not download the uv installer.
```

The download URL is `https://astral.sh/uv/0.13.13/install.sh` (`UV_VERSION=0.13.13` in `install.sh`). Confirm this machine can fetch that URL, then run `./install.sh` again.

To skip the download, install `uv` first. The script uses `uv` when any of these is true: `uv` is on `PATH`, `~/.local/bin/uv` is executable, or `~/.cargo/bin/uv` is executable. If `pipx` is on `PATH`, the script tries `pipx install uv==0.13.13` before the download. A failed pipx install does not exit. The script continues to the pinned download.

### uv installer checksum did not match

`install.sh` prints this and exits 1:

```
✗ uv installer checksum did not match. Refusing to run it.
```

The sha256 of the downloaded file did not match `UV_INSTALLER_SHA256` in `install.sh`. The temp file is removed and the downloaded script is not executed. A file that cannot be hashed takes this same exit.

Run `./install.sh` again in case the download was truncated. If the same line prints again, install `uv` so the script skips the download (see the previous section), then run `./install.sh` again.

### uv is required but was not installed

`install.sh` prints this and exits 1:

```
✗ uv is required but was not installed.
```

The pipx attempt and the pinned installer both finished without leaving `uv` on `PATH`. Install `uv`, confirm `command -v uv` prints a path, then run `./install.sh` again. After the pinned installer runs, `install.sh` adds `~/.local/bin` to `PATH`.

If the pinned installer returns an error of its own, `install.sh` stops there (`set -e`) and does not print the line above. Install `uv` so it is already on `PATH`, then run `./install.sh` again.

### Voice file checksum mismatch

A Piper voice download that does not match its pinned sha256 prints this on stderr. `$(basename "$dest")` is replaced with the filename:

```
  (checksum mismatch for $(basename "$dest"); not saving it)
```

The filenames are `en_US-lessac-high.onnx`, `en_US-lessac-medium.onnx`, `en_US-kathleen-low.onnx`, and the matching `.onnx.json` files. The bad download is not saved. The install continues. Run `./install.sh` again later to retry the voice. If the `.onnx` download fails, audiobook speech uses browser TTS.

A failed config download prints the following, with the voice name and quality filled in (`lessac` `high`, `lessac` `medium`, or `kathleen` `low`):

```
  (voice ${name} ${quality} config download failed)
```

The install continues.

### Tailscale was not started

These warnings do not stop the install. `install.sh` starts private Tailscale Serve only. An installed `cloudflared` binary is not a tunnel this installer will start.

When `cloudflared` is on `PATH` and `tailscale` is not:

```
⚠ cloudflared is installed, but this installer does not start it.
  Remote access is set up only for private Tailscale Serve.
  Install Tailscale: curl -fsSL https://tailscale.com/install.sh | sh
  Then: sudo tailscale up
  (To use Cloudflare instead, configure cloudflared yourself.)
```

When neither client is on `PATH`:

```
⚠ Tailscale is not installed, so remote access stays local for now.
  Install Tailscale: curl -fsSL https://tailscale.com/install.sh | sh
  Then: sudo tailscale up  (login to your account)
  (cloudflared is a manual alternative; this installer will not start it.)
```

Install Tailscale with the command in the message, run `sudo tailscale up`, then run `./decloud start`. The dashboard is still installed. Use the local URL from [Confirm a host install](#confirm-a-host-install) until Serve is active.

To use Cloudflare, configure `cloudflared` yourself. This installer does not start it.

### Uninstall on WSL

`uninstall.sh` stops this checkout's process only. It does not match every `python app.py` on the machine.

On WSL it prints:

```
✓ Process stopped
```

when it signaled a matching process, or:

```
• No DeCloud process found (skip)
```

when it did not. The second line is not a failed uninstall. On WSL the script still removes this checkout's `.venv` and `.env`. Books, files, and music are left in place.

## Features

- **Audiobooks**: Real-time word highlighting, voice playback (Piper TTS), bookmarks. Reads PDF, JSON, and TXT.
- **AI Chat**: Local LLM via Ollama, or cloud models
- **Files**: Fast file browser with thumbnail previews, image gallery
- **Generate**: AI image generation via ComfyUI (FLUX, SDXL, etc)
- **System Monitor**: CPU, RAM, GPU, network stats in real time
- **AI Model Advisor**: reads your hardware, scores chat/image/video/music
  models from HuggingFace (real file sizes, not guesses), and downloads them
  into the right app folders. Split GGUF archives merge automatically and
  chat models import straight into Ollama. No terminal needed.
- **Terminal**: Full interactive web terminal (WebSocket-based)
- **Music**: Browse and play your local music library
- **Privacy Scanner**: Optional OSINT tool to find and remove your data from broker sites
- **Journal**: Optional Obsidian vault integration with voice notes (Whisper STT)

All features are optional. The app works with zero configuration. Features that need external services (Ollama, ComfyUI, Piper) gracefully degrade and show helpful messages until configured.

## Configuration

All configuration is via environment variables in `.env` (see `.env.example`):

| Variable | Default | Description |
|---|---|---|
| `DECLOUD_PORT` | `8899` | Port to run on |
| `DECLOUD_PIN` | *(random)* | Passcode to unlock the app (8+ chars recommended). Unlocks a shell — never share it |
| `DECLOUD_BOOKS_DIR` | `~/Books` | Where your books live |
| `DECLOUD_FILES_DIR` | `~` (home) | Directory for the Files browser |
| `DECLOUD_MUSIC_DIR` | `~/Music` | Music library path |
| `OLLAMA_HOST` | `http://localhost:11434` | Ollama LLM endpoint |
| `DECLOUD_LLM_MODEL` | `llama3.2` | Default LLM model |
| `COMFY_URL` | `http://localhost:8188` | ComfyUI endpoint |
| `DECLOUD_PIPER_DIR` | `~/.local/share/piper` | Piper TTS voice models |

### Optional features

| Variable | Description |
|---|---|
| `DECLOUD_OSINT_DIR` | Path to osint-tools for privacy scanner |
| `DECLOUD_JOURNAL_DIR` | Obsidian vault path for journal features |
| `DECLOUD_HERMES_HOME` | Hermes Agent home for the Agents panel |

## CLI Commands

```bash
./decloud start      # Start app + tunnel
./decloud stop       # Stop everything
./decloud restart    # Restart app + tunnel
./decloud status     # Show what's running
./decloud qr         # Show current URL + QR code
./decloud version    # Show version
```

## Architecture

```
app.py                  # Entry point, SSL/network setup
shared.py               # Config, shared state, helpers
decloud                 # CLI wrapper (start/stop/qr/status)
requirements.txt        # Python dependencies
install.sh              # One-command installer

routes/                 # Flask Blueprints (one per feature)
  __init__.py           # Blueprint registry
  books.py              # Audiobook API
  ollama.py             # AI chat proxy
  lego.py               # File browser
  terminal.py           # WebSocket terminal
  system.py             # System stats
  ...

templates/
  index.html            # Single-page app entry

static/
  css/                  # Stylesheets (liquid glass design)
  js/
    app.js              # Bootstrap
    modules/            # Feature modules (one per app)
  icons/                # PWA icons
  manifest.json         # PWA manifest
  sw.js                 # Service worker
```

### Adding a new feature

1. Create `routes/myfeature.py` with a Blueprint
2. Register it in `routes/__init__.py`
3. Create `static/js/modules/myfeature.js`
4. Add it to the `APPS` array in `static/js/modules/core.js`
5. Bump the cache version in `static/sw.js`

No changes to `app.py` needed.

## Optional Integrations

### Ollama (AI Chat)
```bash
# Install: https://ollama.com
ollama pull llama3.2
```

### AI Model Advisor (HuggingFace downloads)

In the System screen, DeCloud shows which models actually fit your machine
(based on real file sizes from HuggingFace) with **Get** buttons that
download into the right place:

- **Chat** → `~/Models/chat` and auto-imported into Ollama (they appear in
  AI Chat right away; split GGUF archives are merged for you)
- **Image / Video / Music** → your ComfyUI models folders
- Paste any `huggingface.co/...` link to analyze any repo

```env
DECLOUD_MODELS_DIR=~/Models            # where chat models download
DECLOUD_COMFY_MODELS_DIR=~/ComfyUI/models   # image/video/music target
```

### ComfyUI (Image Generation)
```bash
# Install: https://github.com/comfyanonymous/ComfyUI
# Start it, then set COMFY_URL in .env
```

### Piper TTS (Audiobook Voices)
```bash
# Install: pip install piper-tts
# Download voice models to ~/.local/share/piper/
# Get voices from: https://github.com/rhasspy/piper/blob/master/VOICES.md
```

## Design

Liquid glass aesthetic: frosted glass cards, rounded corners (22px), indigo accent (#6366f1). Light mode default with auto dark mode. Mobile-first responsive layout.

## Service Management

```bash
systemctl --user status decloud      # Check status
systemctl --user restart decloud     # Restart after config changes
systemctl --user stop decloud        # Stop
journalctl --user -u decloud -f      # View live logs
```

## Updates

Settings → About → **Check for updates**. The self-updater is designed to
never break your machine:

- Updates are **explicit** — you see the exact version and confirm first
- Refuses to touch a tree with your own local edits
- The new version is **test-booted on a scratch port before anything
  restarts**; failures roll back automatically and your current version
  keeps running
- If the new version still crashes on startup, DeCloud detects it and
  **reverts to the last working version by itself**
- A "Revert last update" button returns you to the previous release
- Requires a git install (see Quick Start); `.env`, books, and settings
  are never touched

## Security

- **Passcode authentication** — the app is locked behind `DECLOUD_PIN`.
  The passcode grants full control of the machine (terminal, files,
  updater), so keep it to yourself. Without a passcode the app refuses
  every API call (open mode needs `DECLOUD_INSECURE_OPEN=1` and is
  localhost-only, never behind Funnel)
  (8 digits generated at install; passphrases up to 64 chars). The
  passcode is only used at login; after that the app uses an opaque
  session token (never the passcode) with a 30-day expiry.
- **CSRF protection** — state-changing requests require a per-session
  CSRF token.
- **Rate limiting + lockout** — 5 login attempts per minute per IP, with
  exponential backoff after repeated failures, plus a global cap of 20
  failed logins per minute across all clients.
- **Origin / Host checks** — cross-site requests and DNS-rebinding hosts
  are refused, including on the terminal WebSocket.
- **Localhost by default** — the app binds to 127.0.0.1 unless you
  explicitly set `DECLOUD_HOST`; binding wider prints a loud warning.
- **Private Tailscale Serve by default** — no third-party relay fallbacks.
  Funnel and cloudflared require separate manual setup and can expose the login publicly.
- **Hardened shell** — quick commands run shell-free from a fixed
  allowlist; the interactive terminal requires the session token,
  including over tunnels.
- **Security headers** — CSP, X-Frame-Options, nosniff, Referrer-Policy,
  and no-store caching on API responses.
- **Local-only usage stats** — the Usage screen logs activity to a local
  JSON file; nothing is tracked externally, nothing leaves your machine.

See [docs/security/SECURITY_AUDIT.md](docs/security/SECURITY_AUDIT.md) for the full audit and its
accepted limitations.

Found a vulnerability? Report it privately — see [SECURITY.md](SECURITY.md).
Please don't open a public issue.

## Testing

```bash
pip install -r requirements-dev.txt
python -m pytest tests/        # 99 security + smoke tests
```

CI runs the suite on Ubuntu, macOS, and Windows.

## Windows

Windows is supported (the app itself runs anywhere Python 3.10+ does):

```powershell
powershell -ExecutionPolicy Bypass -File .\setup.ps1   # install + logon task
.\decloud.ps1 status                                   # manage the app
```

The interactive web terminal requires Linux/macOS (it uses a PTY) and
shows a friendly message on Windows; every other feature works.

## License

MIT — see [LICENSE](LICENSE).
