# DeCloud

A self-hosted PWA dashboard for audiobooks, AI chat, file browsing, system monitoring, and more. Secure by default, no accounts, no cloud dependencies.

![License](https://img.shields.io/badge/license-MIT-blue)

## Features

- **Audiobooks** — Real-time word highlighting, voice playback (Piper TTS), bookmarks. Reads PDF, JSON, and TXT.
- **AI Chat** — Local LLM via Ollama, or cloud models
- **Files** — Fast file browser with thumbnail previews, image gallery
- **Generate** — AI image generation via ComfyUI (FLUX, SDXL, etc)
- **System Monitor** — CPU, RAM, GPU, network stats in real time
- **AI Model Advisor** — reads your hardware, scores chat/image/video/music
  models from HuggingFace (real file sizes, not guesses), and downloads them
  into the right app folders — split GGUF archives merge automatically and
  chat models import straight into Ollama. No terminal needed.
- **Terminal** — Full interactive web terminal (WebSocket-based)
- **Music** — Browse and play your local music library
- **Privacy Scanner** — Optional OSINT tool to find and remove your data from broker sites
- **Journal** — Optional Obsidian vault integration with voice notes (Whisper STT)

All features are optional — the app works with zero configuration. Features that need external services (Ollama, ComfyUI, Piper) gracefully degrade and show helpful messages until configured.

## Quick Start

### Prerequisites

- Linux or macOS (Linux recommended for GPU features)
- Python 3.10+
- [Tailscale](https://tailscale.com) for secure remote access (recommended)

### Install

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

The installer:
1. Creates a Python virtual environment
2. Installs all dependencies
3. Creates a `.env` config file with a random secret key
4. Sets up a systemd service (auto-starts on boot, auto-restarts on crash)
5. Starts private Tailscale Serve access for devices on your tailnet
6. Prints the URL + QR code for your phone

The installer asks once whether to send an anonymous install count.
The default is no. See [Privacy](#privacy).

### Access from anywhere

DeCloud uses **Tailscale Serve** for private remote access:

- **Permanent URL**: `https://your-machine.tail1234.ts.net`
- **No port forwarding** — works behind NAT/firewalls
- **Encrypted** — WireGuard + HTTPS
- **Tailnet-only** — connect Tailscale on your phone to reach the login screen

The first time you open DeCloud, enter your passcode to unlock (tap ✓ after typing).

> **The passcode unlocks a shell on your machine** (terminal, files,
> updates). **Don't share it** — DeCloud is a single-owner app. Tailscale
> Funnel is a separate public-access option; see [docs/PERMANENT_TUNNEL.md](docs/PERMANENT_TUNNEL.md).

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
- **Local usage stats.** The Usage screen writes activity to a JSON file
  on this computer. The optional install count is separate and off by
  default. See [Privacy](#privacy).

See [docs/security/SECURITY_AUDIT.md](docs/security/SECURITY_AUDIT.md) for the full audit and its
accepted limitations.

Found a vulnerability? Report it privately — see [SECURITY.md](SECURITY.md).
Please don't open a public issue.

## Privacy

The Usage screen stores activity in a JSON file on this computer.

The installer can send an optional install count. It is off unless you opt in.

An interactive install asks once:

```text
Send an anonymous install count (os, arch, version, status)? [y/N]
```

Enter means no. If stdin is not a terminal, the answer is no and the script does not prompt. `CI=true` and `GITHUB_ACTIONS=true` also skip the prompt, so an automated run does not wait.

`DECLOUD_INSTALL_PING=1` opts in without a prompt. `DECLOUD_INSTALL_PING=0` opts out. Any other value opts out.

The count is one HTTP POST when the installer exits. The JSON body has exactly these fields:

| Field | Value |
|---|---|
| `os` | `linux`, `macos`, `wsl`, or `windows` |
| `arch` | CPU architecture, such as `x86_64` or `aarch64` |
| `version` | DeCloud version from `routes/version.py`, such as `0.6.1` |
| `status` | `success` or `fail` |

That is the whole body. It has no IP address, machine id, user id, hostname, filesystem path, or error text. If a field is missing or outside that set, the installer sends nothing.

`DECLOUD_INSTALL_PING_URL` is the endpoint. It is unset in this repository. When it is unset or empty, the installer makes no request, including after you opt in. A failed or slow request does not change the install result. The client stops after 3 seconds. If `curl` is not installed (or `Invoke-WebRequest` fails on Windows), the count is skipped.

`workers/install-counter/` is a Worker you can deploy yourself later. It stores aggregate totals for those four fields. It does not log request headers, IP addresses, hostnames, or ids. This repository does not deploy it. Cloudflare still terminates the connection if you point the URL at a Worker; the Worker code does not copy that metadata into storage. Workers Logs and traces are left off for that reason.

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
