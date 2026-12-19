"""Opt-in install count: no network unless the user opts in and a URL is set."""
import getpass
import json
import os
import select
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time

try:
    import pty
except ImportError:
    pty = None  # Windows has no termios. The bash cases skip there.
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[1]
INSTALLER = ROOT / "install.sh"
COUNT_SH = ROOT / "scripts" / "install_count.sh"
FIELDS = {"os", "arch", "version", "status"}
bash_only = pytest.mark.skipif(sys.platform == "win32", reason="install.sh is a bash script")

CHOICE_SCRIPT = """
set -euo pipefail
. "$APP_DIR/scripts/install_count.sh"
install_count_begin
printf 'CHOICE=%s\\n' "$INSTALL_COUNT_CHOICE"
"""

SUCCESS_SCRIPT = """
set -euo pipefail
. "$APP_DIR/scripts/install_count.sh"
install_count_begin
INSTALL_COUNT_STATUS=success
exit 0
"""

FAIL_SCRIPT = """
set -euo pipefail
. "$APP_DIR/scripts/install_count.sh"
install_count_begin
false
"""


def base_env(**extra):
    env = os.environ.copy()
    for key in ("DECLOUD_INSTALL_PING", "DECLOUD_INSTALL_PING_URL", "CI", "GITHUB_ACTIONS", "CURL_LOG"):
        env.pop(key, None)
    env["APP_DIR"] = str(ROOT)
    env.update(extra)
    return env


def run_bash(script, env, timeout=10, stdin=""):
    # Default stdin is a closed pipe, so a missed TTY check cannot block on the console.
    return subprocess.run(
        ["bash", "-c", script],
        cwd=ROOT,
        env=env,
        input=stdin,
        capture_output=True,
        text=True,
        timeout=timeout,
    )


def run_pty(script, env, answer=None, timeout=5):
    # pty.fork() makes the child the session leader of the slave. A Popen on a
    # raw pty can stop with SIGTTOU once it has printed, which looks like a hang.
    if pty is None:
        pytest.skip("pty is not available")
    pid, fd = pty.fork()
    if pid == 0:
        try:
            os.chdir(ROOT)
            os.execvpe("bash", ["bash", "-c", script], env)
        finally:
            os._exit(127)
    os.set_blocking(fd, False)
    buf = b""
    sent = answer is None
    deadline = time.time() + timeout
    status = None
    try:
        while time.time() < deadline:
            try:
                wpid, status = os.waitpid(pid, os.WNOHANG)
            except ChildProcessError:
                wpid = pid
            readable, _, _ = select.select([fd], [], [], 0.2)
            if fd in readable:
                try:
                    chunk = os.read(fd, 4096)
                except OSError:
                    chunk = b""
                if chunk:
                    buf += chunk
                    if not sent and b"[y/N]" in buf:
                        os.write(fd, answer)
                        sent = True
            if wpid:
                break
        else:
            try:
                os.kill(pid, 9)
            except OSError:
                pass
            os.waitpid(pid, 0)
            raise AssertionError("prompt hung:\n" + buf.decode("utf-8", "replace"))
        while True:
            try:
                chunk = os.read(fd, 4096)
            except OSError:
                break
            if not chunk:
                break
            buf += chunk
        if status is None:
            _, status = os.waitpid(pid, 0)
        code = os.WEXITSTATUS(status) if os.WIFEXITED(status) else 1
    finally:
        os.close(fd)
    return code, buf.decode("utf-8", "replace")


class _Handler(BaseHTTPRequestHandler):
    def do_POST(self):
        length = int(self.headers.get("Content-Length", "0"))
        body = self.rfile.read(length)
        self.server.requests.append({
            "path": self.path,
            "headers": {key.lower(): value for key, value in self.headers.items()},
            "body": body,
        })
        self.send_response(204)
        self.end_headers()

    def log_message(self, fmt, *args):
        return


@pytest.fixture
def ping_server():
    server = ThreadingHTTPServer(("127.0.0.1", 0), _Handler)
    server.requests = []
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        yield server
    finally:
        server.shutdown()
        server.server_close()


def server_url(server):
    return "http://127.0.0.1:%d/install" % server.server_address[1]


def expected_os_arch():
    """Same mapping as scripts/install_count.sh, for this machine."""
    machine = os.uname().machine
    if machine == "arm64":
        machine = "aarch64"
    if sys.platform == "darwin":
        return "macos", machine
    if "microsoft" in os.uname().release.lower():
        return "wsl", machine
    return "linux", machine


def write_executable(path, text):
    path.write_text(text, encoding="utf-8")
    path.chmod(0o755)


def fake_curl(bin_dir, log_path):
    write_executable(bin_dir / "curl", """#!/bin/sh
printf '%s\\n' "$*" >> "$CURL_LOG"
prev=
for arg in "$@"; do
    if [ "$prev" = "--data-binary" ]; then
        printf '%s' "$arg" > "$CURL_LOG.body"
    fi
    prev=$arg
done
exit 0
""")
    return {"CURL_LOG": str(log_path)}


def fake_uname(bin_dir, kernel, machine, release="test"):
    write_executable(bin_dir / "uname", """#!/bin/sh
case "$1" in
    -s) printf '%%s\\n' "%s" ;;
    -m) printf '%%s\\n' "%s" ;;
    -r) printf '%%s\\n' "%s" ;;
    *) printf '%%s\\n' "%s" ;;
esac
""" % (kernel, machine, release, kernel))


def curl_body(log_path):
    body = Path(str(log_path) + ".body")
    if not body.exists():
        return None
    return body.read_text(encoding="utf-8")


def assert_exact_payload(raw, status):
    assert " " not in raw
    payload = json.loads(raw)
    assert set(payload) == FIELDS
    assert payload["status"] == status
    assert payload["version"] == "0.6.1"
    assert payload["os"] in {"linux", "macos", "wsl", "windows"}
    assert "/" not in payload["arch"] and "\\" not in payload["arch"]
    host = socket.gethostname()
    user = getpass.getuser()
    blob = json.dumps(payload)
    if len(host) >= 3:
        assert host not in blob
    if len(user) >= 3:
        assert user not in blob
    for value in payload.values():
        assert value != host
        assert value != user
    return payload


def assert_request_shape(request, status):
    payload = assert_exact_payload(request["body"].decode("utf-8"), status)
    headers = request["headers"]
    assert headers.get("user-agent") == "decloud-install-count"
    assert headers.get("content-type", "").startswith("application/json")
    host = socket.gethostname()
    user = getpass.getuser()
    for name, value in headers.items():
        assert "forwarded" not in name
        assert name not in {"cookie", "authorization", "x-machine-id"}
        folded = value.lower()
        if len(host) >= 3:
            assert host.lower() not in folded
        if len(user) >= 3:
            assert user.lower() not in folded
    assert request["path"] == "/install"
    return payload


def inet_lines(log_text):
    return [line for line in log_text.splitlines() if "AF_INET" in line or "AF_INET6" in line]


def run_strace(args, env, log_path, timeout=10):
    strace = shutil.which("strace")
    if not strace:
        if sys.platform.startswith("linux"):
            pytest.fail("strace is required on Linux to prove there is no network call")
        return None
    result = subprocess.run(
        [strace, "-f", "-e", "trace=connect", "-o", str(log_path), "--", *args],
        cwd=ROOT,
        env=env,
        stdin=subprocess.DEVNULL,
        capture_output=True,
        text=True,
        timeout=timeout,
    )
    log_text = Path(log_path).read_text(encoding="utf-8", errors="replace")
    return result, inet_lines(log_text)


@bash_only
def test_noninteractive_default_is_no_and_makes_no_request(ping_server):
    env = base_env(DECLOUD_INSTALL_PING_URL=server_url(ping_server))
    result = run_bash(CHOICE_SCRIPT, env, stdin="")
    assert result.returncode == 0, result.stderr
    assert "CHOICE=0" in result.stdout
    assert "[y/N]" not in result.stdout
    assert ping_server.requests == []


@bash_only
def test_env_opt_out_and_unknown_value_make_no_request(ping_server):
    url = server_url(ping_server)
    for flag in ("0", "yes", "true", "y"):
        result = run_bash(SUCCESS_SCRIPT, base_env(DECLOUD_INSTALL_PING=flag, DECLOUD_INSTALL_PING_URL=url))
        assert result.returncode == 0, result.stderr
    assert ping_server.requests == []


@bash_only
def test_opt_in_with_unset_url_makes_no_network_call(tmp_path):
    log = tmp_path / "curl.log"
    bin_dir = tmp_path / "bin"
    bin_dir.mkdir()
    curl_env = fake_curl(bin_dir, log)
    env = base_env(DECLOUD_INSTALL_PING="1", PATH=str(bin_dir) + os.pathsep + os.environ["PATH"], **curl_env)
    env.pop("DECLOUD_INSTALL_PING_URL", None)
    result = run_bash(SUCCESS_SCRIPT, env)
    assert result.returncode == 0, result.stderr
    assert not log.exists()
    traced = run_strace(["bash", "-c", SUCCESS_SCRIPT], env, tmp_path / "strace.log")
    if traced is not None:
        traced_result, inet = traced
        assert traced_result.returncode == 0, traced_result.stderr
        assert inet == []


@bash_only
def test_opt_in_with_empty_url_makes_no_network_call(tmp_path):
    log = tmp_path / "curl.log"
    bin_dir = tmp_path / "bin"
    bin_dir.mkdir()
    curl_env = fake_curl(bin_dir, log)
    env = base_env(
        DECLOUD_INSTALL_PING="1",
        DECLOUD_INSTALL_PING_URL="",
        PATH=str(bin_dir) + os.pathsep + os.environ["PATH"],
        **curl_env,
    )
    result = run_bash(SUCCESS_SCRIPT, env)
    assert result.returncode == 0, result.stderr
    assert not log.exists()
    traced = run_strace(["bash", "-c", SUCCESS_SCRIPT], env, tmp_path / "strace.log")
    if traced is not None:
        traced_result, inet = traced
        assert traced_result.returncode == 0, traced_result.stderr
        assert inet == []


@bash_only
def test_unsafe_urls_are_not_requested(tmp_path):
    log = tmp_path / "curl.log"
    bin_dir = tmp_path / "bin"
    bin_dir.mkdir()
    curl_env = fake_curl(bin_dir, log)
    path = str(bin_dir) + os.pathsep + os.environ["PATH"]
    for url in (
        "file:///etc/passwd",
        "http://user:pass@127.0.0.1/install",
        "http://127.0.0.1/a b",
        "http:///missing-host",
        "ftp://127.0.0.1/install",
        "http://" + ("a" * 300),
    ):
        result = run_bash(
            SUCCESS_SCRIPT,
            base_env(DECLOUD_INSTALL_PING="1", DECLOUD_INSTALL_PING_URL=url, PATH=path, **curl_env),
        )
        assert result.returncode == 0, result.stderr
    assert not log.exists()


@bash_only
def test_opt_in_posts_exact_payload(ping_server):
    env = base_env(DECLOUD_INSTALL_PING="1", DECLOUD_INSTALL_PING_URL=server_url(ping_server))
    result = run_bash(SUCCESS_SCRIPT, env)
    assert result.returncode == 0, result.stderr
    assert len(ping_server.requests) == 1
    payload = assert_request_shape(ping_server.requests[0], "success")
    os_name, arch = expected_os_arch()
    assert payload["os"] == os_name
    assert payload["arch"] == arch
    raw = ping_server.requests[0]["body"].decode("utf-8")
    assert raw == '{"os":"%s","arch":"%s","version":"0.6.1","status":"success"}' % (os_name, arch)


@bash_only
def test_failure_posts_fail_and_keeps_the_exit_code(ping_server):
    env = base_env(DECLOUD_INSTALL_PING="1", DECLOUD_INSTALL_PING_URL=server_url(ping_server))
    result = run_bash(FAIL_SCRIPT, env)
    assert result.returncode == 1
    assert len(ping_server.requests) == 1
    assert_request_shape(ping_server.requests[0], "fail")


@bash_only
def test_curl_failure_does_not_change_a_successful_install(tmp_path):
    sock = socket.socket()
    sock.bind(("127.0.0.1", 0))
    port = sock.getsockname()[1]
    sock.close()
    env = base_env(DECLOUD_INSTALL_PING="1", DECLOUD_INSTALL_PING_URL="http://127.0.0.1:%d/install" % port)
    result = run_bash(SUCCESS_SCRIPT, env)
    assert result.returncode == 0, result.stderr


@bash_only
def test_curl_timeout_does_not_fail_or_hang(tmp_path):
    sock = socket.socket()
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    sock.bind(("127.0.0.1", 0))
    sock.listen(1)
    port = sock.getsockname()[1]
    stop = threading.Event()

    def hold():
        sock.settimeout(0.5)
        while not stop.is_set():
            try:
                conn, _addr = sock.accept()
            except socket.timeout:
                continue
            while not stop.is_set():
                time.sleep(0.05)
            conn.close()
            return

    thread = threading.Thread(target=hold, daemon=True)
    thread.start()
    started = time.time()
    try:
        env = base_env(
            DECLOUD_INSTALL_PING="1",
            DECLOUD_INSTALL_PING_URL="http://127.0.0.1:%d/install" % port,
        )
        result = run_bash(SUCCESS_SCRIPT, env, timeout=8)
    finally:
        stop.set()
        sock.close()
    elapsed = time.time() - started
    assert result.returncode == 0, result.stderr
    assert elapsed >= 1.5
    assert elapsed < 6


@bash_only
def test_payload_is_allowlisted_os_and_arch(tmp_path):
    log = tmp_path / "curl.log"
    bin_dir = tmp_path / "bin"
    bin_dir.mkdir()
    curl_env = fake_curl(bin_dir, log)
    fake_uname(bin_dir, "Darwin", "arm64", "24.0.0")
    env = base_env(
        DECLOUD_INSTALL_PING="1",
        DECLOUD_INSTALL_PING_URL="http://127.0.0.1/install",
        PATH=str(bin_dir) + os.pathsep + os.environ["PATH"],
        **curl_env,
    )
    result = run_bash(SUCCESS_SCRIPT, env)
    assert result.returncode == 0, result.stderr
    recorded = log.read_text(encoding="utf-8")
    assert "--disable" in recorded
    assert "--max-time 3" in recorded
    assert "--connect-timeout 2" in recorded
    assert "--max-redirs 0" in recorded
    assert "decloud-install-count" in recorded
    assert curl_body(log) == '{"os":"macos","arch":"aarch64","version":"0.6.1","status":"success"}'

    wsl = tmp_path / "wsl"
    wsl.mkdir()
    wsl_log = tmp_path / "wsl.log"
    fake_uname(wsl, "Linux", "x86_64", "5.15.0-microsoft-standard-WSL2")
    fake_curl(wsl, wsl_log)
    env = base_env(
        DECLOUD_INSTALL_PING="1",
        DECLOUD_INSTALL_PING_URL="http://127.0.0.1/install",
        PATH=str(wsl) + os.pathsep + os.environ["PATH"],
        CURL_LOG=str(wsl_log),
    )
    result = run_bash(SUCCESS_SCRIPT, env)
    assert result.returncode == 0, result.stderr
    assert curl_body(wsl_log) == '{"os":"wsl","arch":"x86_64","version":"0.6.1","status":"success"}'


@bash_only
def test_unknown_platform_is_not_sent(tmp_path):
    log = tmp_path / "curl.log"
    bin_dir = tmp_path / "bin"
    bin_dir.mkdir()
    curl_env = fake_curl(bin_dir, log)
    path = str(bin_dir) + os.pathsep + os.environ["PATH"]
    fake_uname(bin_dir, "FreeBSD", "amd64", "14.0")
    result = run_bash(
        SUCCESS_SCRIPT,
        base_env(DECLOUD_INSTALL_PING="1", DECLOUD_INSTALL_PING_URL="http://127.0.0.1/install", PATH=path, **curl_env),
    )
    assert result.returncode == 0, result.stderr
    assert not log.exists()
    fake_uname(bin_dir, "Linux", "mips", "6.0")
    result = run_bash(
        SUCCESS_SCRIPT,
        base_env(DECLOUD_INSTALL_PING="1", DECLOUD_INSTALL_PING_URL="http://127.0.0.1/install", PATH=path, **curl_env),
    )
    assert result.returncode == 0, result.stderr
    assert not log.exists()


@bash_only
@pytest.mark.parametrize("answer,choice", [(b"\n", "0"), (b"n\n", "0"), (b"y\n", "1"), (b"yes\n", "1"), (b"Y\n", "1")])
def test_interactive_prompt_defaults_to_no(answer, choice):
    code, out = run_pty(CHOICE_SCRIPT, base_env(), answer=answer)
    assert code == 0
    assert "CHOICE=%s" % choice in out


@bash_only
def test_interactive_prompt_is_skipped_for_automation():
    for extra in ({"CI": "true"}, {"GITHUB_ACTIONS": "true"}, {"DECLOUD_INSTALL_PING": "0"}):
        code, out = run_pty(CHOICE_SCRIPT, base_env(**extra), answer=None, timeout=3)
        assert code == 0
        assert "CHOICE=0" in out
        assert "[y/N]" not in out
    code, out = run_pty(CHOICE_SCRIPT, base_env(DECLOUD_INSTALL_PING="1"), answer=None, timeout=3)
    assert code == 0
    assert "CHOICE=1" in out
    assert "[y/N]" not in out


@bash_only
def test_installer_help_and_bad_args_do_not_ping(ping_server, tmp_path):
    url = server_url(ping_server)
    env = base_env(DECLOUD_INSTALL_PING="1", DECLOUD_INSTALL_PING_URL=url)
    for args in (["--help"], ["--not-a-mode"]):
        traced = run_strace(["bash", str(INSTALLER), *args], env, tmp_path / ("strace-" + args[0].strip("-") + ".log"))
        if traced is not None:
            _result, inet = traced
            assert inet == [], inet
    assert ping_server.requests == []
    help_run = subprocess.run(
        ["bash", str(INSTALLER), "--help"],
        cwd=ROOT,
        env=env,
        stdin=subprocess.DEVNULL,
        capture_output=True,
        text=True,
        timeout=5,
    )
    assert help_run.returncode == 0
    assert "--host" in help_run.stdout


@bash_only
def test_installer_failure_pings_only_when_opted_in_with_a_url(ping_server, tmp_path):
    url = server_url(ping_server)
    opted_out = base_env(DECLOUD_INSTALL_PING_URL=url)
    quiet = run_strace(["bash", str(INSTALLER), "--node"], opted_out, tmp_path / "quiet.log")
    if quiet is not None:
        quiet_result, inet = quiet
        assert quiet_result.returncode != 0
        assert inet == []
    assert ping_server.requests == []

    missing = base_env(DECLOUD_INSTALL_PING="1")
    missing.pop("DECLOUD_INSTALL_PING_URL", None)
    no_url = run_strace(["bash", str(INSTALLER), "--node"], missing, tmp_path / "nourl.log")
    if no_url is not None:
        no_url_result, inet = no_url
        assert no_url_result.returncode != 0
        assert inet == []

    opted_in = base_env(DECLOUD_INSTALL_PING="1", DECLOUD_INSTALL_PING_URL=url)
    failed = subprocess.run(
        ["bash", str(INSTALLER), "--node"],
        cwd=ROOT,
        env=opted_in,
        stdin=subprocess.DEVNULL,
        capture_output=True,
        text=True,
        timeout=10,
    )
    assert failed.returncode != 0
    assert "interactive terminal" in failed.stderr or "requires Linux" in failed.stderr
    assert len(ping_server.requests) == 1
    payload = assert_request_shape(ping_server.requests[0], "fail")
    os_name, arch = expected_os_arch()
    assert payload["os"] == os_name
    assert payload["arch"] == arch
    assert not (ROOT / ".node-venv").exists()


def test_readme_privacy_section():
    text = (ROOT / "README.md").read_text(encoding="utf-8")
    section = text.split("## Privacy", 1)[1].split("\n## ", 1)[0]
    assert "DECLOUD_INSTALL_PING=1" in section
    assert "DECLOUD_INSTALL_PING=0" in section
    assert "DECLOUD_INSTALL_PING_URL" in section
    for field in ("os", "arch", "version", "status"):
        assert "`%s`" % field in section
    assert "off unless you opt in" in section
    assert "makes no request" in section
    assert "\u2014" not in section
    assert "\u2013" not in section
    prompt = "Send an anonymous install count (os, arch, version, status)? [y/N]"
    assert prompt in section
    assert prompt in COUNT_SH.read_text(encoding="utf-8")
    assert prompt in (ROOT / "scripts" / "install_count.ps1").read_text(encoding="utf-8")


def test_counter_scripts_do_not_hardcode_an_endpoint_or_identity():
    shell = COUNT_SH.read_text(encoding="utf-8")
    powershell = (ROOT / "scripts" / "install_count.ps1").read_text(encoding="utf-8")
    installer = INSTALLER.read_text(encoding="utf-8")
    windows = (ROOT / "setup.ps1").read_text(encoding="utf-8")
    for text in (shell, powershell):
        assert "\u2014" not in text
        assert "DECLOUD_INSTALL_PING_URL:-http" not in text
        assert "DECLOUD_INSTALL_PING_URL:=http" not in text
    for token in ("wget", "/dev/tcp", "hostname", "whoami"):
        assert token not in shell
    for token in ("COMPUTERNAME", "USERNAME", "hostname", "Invoke-RestMethod", "WebClient", "curl"):
        assert token not in powershell
    assert powershell.count("Invoke-WebRequest") == 1
    assert "install_count_begin" in installer
    assert installer.count("INSTALL_COUNT_STATUS=success") == 2
    assert 'exec "$APP_DIR/.node-venv/bin/python"' not in installer
    assert "install_count.ps1" in windows
    assert "Send-DecloudInstallCount" in windows
    assert '$script:DecloudInstallCountStatus = "success"' in windows
    worker = (ROOT / "workers" / "install-counter" / "README.md").read_text(encoding="utf-8")
    assert "\u2014" not in worker
    assert "not deployed" in worker


def test_worker_counter_node_tests():
    node = shutil.which("node")
    if not node:
        pytest.skip("node is not installed")
    result = subprocess.run(
        [node, "--test", str(ROOT / "workers" / "install-counter" / "test.mjs")],
        cwd=ROOT,
        capture_output=True,
        text=True,
        timeout=30,
    )
    assert result.returncode == 0, result.stdout + result.stderr


def _powershell():
    if sys.platform == "win32":
        return shutil.which("powershell") or shutil.which("pwsh")
    return shutil.which("pwsh")


def run_powershell(script, env, timeout=30):
    # Windows PowerShell 5.1 re-parses -Command with its own quoting rules, so a
    # multiline script on the command line is not the script we wrote. -File
    # reads the script from disk. Bypass is required for a temp file.
    exe = _powershell()
    if not exe:
        pytest.skip("powershell is not installed")
    handle = tempfile.NamedTemporaryFile(
        "w", suffix=".ps1", delete=False, encoding="utf-8-sig",
    )
    path = handle.name
    try:
        handle.write("trap { Write-Output $_; exit 1 }\n")
        handle.write(script)
        if not script.endswith("\n"):
            handle.write("\n")
        handle.write("exit 0\n")
        handle.close()
        return subprocess.run(
            [exe, "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", path],
            cwd=ROOT,
            env=env,
            capture_output=True,
            text=True,
            timeout=timeout,
        )
    finally:
        if not handle.closed:
            handle.close()
        if os.path.exists(path):
            os.remove(path)


def test_powershell_counter_parses_and_respects_the_switch():
    script = r"""
$ErrorActionPreference = 'Stop'
$errors = $null
$tokens = $null
[void][System.Management.Automation.Language.Parser]::ParseFile($env:COUNT_PS1, [ref]$tokens, [ref]$errors)
if ($errors -and $errors.Count -gt 0) { $errors | ForEach-Object { Write-Output $_.ToString() }; exit 1 }
. $env:COUNT_PS1
if (-not (Test-DecloudInstallCountUrl 'http://127.0.0.1/install')) { throw 'ipv4 url should pass' }
if (Test-DecloudInstallCountUrl '') { throw 'empty url should fail' }
if (Test-DecloudInstallCountUrl 'http://user:pass@127.0.0.1/install') { throw 'userinfo should fail' }
if (Test-DecloudInstallCountUrl 'file:///etc/passwd') { throw 'file url should fail' }
$env:DECLOUD_INSTALL_PING = '1'
if (-not (Get-DecloudInstallCountChoice)) { throw '1 should opt in' }
$env:DECLOUD_INSTALL_PING = '0'
if (Get-DecloudInstallCountChoice) { throw '0 should opt out' }
$env:DECLOUD_INSTALL_PING = 'yes'
if (Get-DecloudInstallCountChoice) { throw 'yes should opt out' }
Remove-Item Env:DECLOUD_INSTALL_PING -ErrorAction SilentlyContinue
$env:CI = 'true'
if (Get-DecloudInstallCountChoice) { throw 'CI should opt out without prompting' }
$ver = Get-DecloudInstallCountVersion -AppDir $env:APP_DIR
if ($ver -ne '0.6.1') { throw "version was $ver" }
$global:DecloudCountBody = $null
function Invoke-DecloudInstallCountRequest { param($Url, $Body) $global:DecloudCountBody = $Body }
$env:DECLOUD_INSTALL_PING_URL = ''
Send-DecloudInstallCount -AppDir $env:APP_DIR -Status 'success' -Choice $true
if ($global:DecloudCountBody) { throw 'empty url must not request' }
$env:DECLOUD_INSTALL_PING_URL = 'http://127.0.0.1/install'
Send-DecloudInstallCount -AppDir $env:APP_DIR -Status 'success' -Choice $false
if ($global:DecloudCountBody) { throw 'opt-out must not request' }
$global:DecloudCountBody = $null
Send-DecloudInstallCount -AppDir $env:APP_DIR -Status 'success' -Choice $true
# Windows PowerShell 5.1 has no $IsWindows. Treat that as Windows.
$onWindows = $true
$isWindowsVar = Get-Variable -Name IsWindows -ErrorAction SilentlyContinue
if ($null -ne $isWindowsVar) { $onWindows = [bool]$isWindowsVar.Value }
if ($onWindows) {
    if (-not $global:DecloudCountBody) { throw 'windows should build a body' }
} elseif ($global:DecloudCountBody) {
    throw 'non-windows must not send a windows count'
}
"""
    env = os.environ.copy()
    env["COUNT_PS1"] = str(ROOT / "scripts" / "install_count.ps1")
    env["APP_DIR"] = str(ROOT)
    result = run_powershell(script, env)
    assert result.returncode == 0, result.stdout + result.stderr


@pytest.mark.skipif(sys.platform != "win32", reason="the Windows payload is sent only on Windows")
def test_powershell_posts_exact_payload_on_windows():
    script = r"""
$ErrorActionPreference = 'Stop'
. $env:COUNT_PS1
$global:DecloudCountBody = $null
function Invoke-DecloudInstallCountRequest { param($Url, $Body) $global:DecloudCountBody = $Body }
if ($env:PROCESSOR_ARCHITECTURE -eq 'AMD64' -or $env:PROCESSOR_ARCHITEW6432 -eq 'AMD64') {
    $arch = 'x86_64'
} elseif ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64' -or $env:PROCESSOR_ARCHITEW6432 -eq 'ARM64') {
    $arch = 'aarch64'
} elseif ($env:PROCESSOR_ARCHITECTURE -eq 'X86') {
    $arch = 'i686'
} else {
    throw "unsupported test arch $($env:PROCESSOR_ARCHITECTURE)"
}
$env:DECLOUD_INSTALL_PING_URL = 'http://127.0.0.1/install'
Send-DecloudInstallCount -AppDir $env:APP_DIR -Status 'fail' -Choice $true
$expected = '{"os":"windows","arch":"' + $arch + '","version":"0.6.1","status":"fail"}'
if ($global:DecloudCountBody -ne $expected) { throw "body was $($global:DecloudCountBody)" }
"""
    env = os.environ.copy()
    # The payload script dot-sources $env:COUNT_PS1. Leaving it unset makes
    # Windows PowerShell fail with "expression after '.' ... was not valid".
    env["COUNT_PS1"] = str(ROOT / "scripts" / "install_count.ps1")
    env["APP_DIR"] = str(ROOT)
    result = run_powershell(script, env)
    assert result.returncode == 0, result.stdout + result.stderr
