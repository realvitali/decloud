# shellcheck shell=bash
# Opt-in anonymous install count. Sourced by install.sh. Do not execute it.
# Off unless DECLOUD_INSTALL_PING=1. No HTTP call when DECLOUD_INSTALL_PING_URL
# is unset or empty. A failed ping never changes the installer's exit code.

install_count_interactive() {
    [ -t 0 ] || return 1
    case "${CI-}" in
        1|true|TRUE|True) return 1 ;;
    esac
    case "${GITHUB_ACTIONS-}" in
        true|TRUE|True) return 1 ;;
    esac
    return 0
}

# 0 = send the count, 1 = do not. Never prompts unless stdin is a terminal
# and neither CI nor DECLOUD_INSTALL_PING is set.
install_count_wants() {
    case "${DECLOUD_INSTALL_PING-}" in
        1) return 0 ;;
        0) return 1 ;;
        "") ;;
        *) return 1 ;;
    esac
    if ! install_count_interactive; then
        return 1
    fi
    local reply=""
    # EOF (Ctrl-D) is a no, same as Enter.
    read -r -p "Send an anonymous install count (os, arch, version, status)? [y/N] " reply || reply=""
    case "$reply" in
        y|Y|yes|YES) return 0 ;;
        *) return 1 ;;
    esac
}

install_count_os() {
    local kernel="" release=""
    kernel=$(uname -s 2>/dev/null) || return 1
    case "$kernel" in
        Darwin)
            printf '%s' macos
            return 0
            ;;
        Linux) ;;
        *) return 1 ;;
    esac
    release=$(uname -r 2>/dev/null) || release=""
    case "$release" in
        *[Mm]icrosoft*) printf '%s' wsl ;;
        *) printf '%s' linux ;;
    esac
}

install_count_arch() {
    local machine=""
    machine=$(uname -m 2>/dev/null) || return 1
    case "$machine" in
        arm64) machine=aarch64 ;;
        x86_64|aarch64|armv7l|armv6l|i686|i386|riscv64|ppc64le|s390x) ;;
        *) return 1 ;;
    esac
    printf '%s' "$machine"
}

# 0 when $1 is 1 to 6 digits.
install_count_digits() {
    local part="$1"
    case "$part" in
        ""|*[!0-9]*) return 1 ;;
    esac
    [ "${#part}" -le 6 ]
}

install_count_version() {
    local file="${APP_DIR-}/routes/version.py" line="" major="" minor="" patch="" rest=""
    [ -n "${APP_DIR-}" ] && [ -f "$file" ] || return 1
    # One sed invocation: no pipe, so pipefail cannot turn SIGPIPE into a failed install.
    line=$(sed -n 's/^VERSION = "\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\)"$/\1/p' "$file") || return 1
    line=${line%%$'\n'*}
    major=${line%%.*}
    rest=${line#*.}
    minor=${rest%%.*}
    patch=${rest#*.}
    install_count_digits "$major" || return 1
    install_count_digits "$minor" || return 1
    install_count_digits "$patch" || return 1
    [ "$line" = "$major.$minor.$patch" ] || return 1
    printf '%s' "$line"
}

# http(s) only, no userinfo, no whitespace, no quotes or shell metacharacters.
install_count_url_ok() {
    local url="$1" i=0 ch=""
    [ -n "$url" ] || return 1
    [ "${#url}" -le 256 ] || return 1
    case "$url" in
        http://[A-Za-z0-9]*|https://[A-Za-z0-9]*|http://\[*|https://\[*) ;;
        *) return 1 ;;
    esac
    while [ "$i" -lt "${#url}" ]; do
        ch=${url:$i:1}
        case "$ch" in
            [[:space:]@\$\`\'\"\\]) return 1 ;;
        esac
        i=$((i + 1))
    done
    return 0
}

install_count_send() {
    local status="${1-}" url="" os="" arch="" version="" payload=""
    [ "${INSTALL_COUNT_CHOICE:-0}" = 1 ] || return 0
    url="${DECLOUD_INSTALL_PING_URL-}"
    [ -n "$url" ] || return 0
    install_count_url_ok "$url" || return 0
    case "$status" in
        success|fail) ;;
        *) return 0 ;;
    esac
    os=$(install_count_os) || return 0
    arch=$(install_count_arch) || return 0
    version=$(install_count_version) || return 0
    case "$os$arch$version$status" in
        *[!A-Za-z0-9._-]*) return 0 ;;
    esac
    payload=$(printf '{"os":"%s","arch":"%s","version":"%s","status":"%s"}' \
        "$os" "$arch" "$version" "$status") || return 0
    command -v curl >/dev/null 2>&1 || return 0
    # --disable must be first so ~/.curlrc cannot add headers or a trace file.
    # --max-redirs 0 keeps the body from following a redirect.
    curl --disable --silent --output /dev/null \
        --connect-timeout 2 --max-time 3 \
        --max-redirs 0 \
        --proto '=http,https' --proto-redir '=http,https' \
        --user-agent 'decloud-install-count' \
        --header 'Content-Type: application/json' \
        --request POST \
        --data-binary "$payload" \
        -- "$url" >/dev/null 2>&1 || true
    return 0
}

install_count_on_exit() {
    code=$?
    set +e
    if [ "${INSTALL_COUNT_DONE:-0}" != 1 ]; then
        INSTALL_COUNT_DONE=1
        install_count_send "${INSTALL_COUNT_STATUS:-fail}"
    fi
    exit "$code"
}

install_count_begin() {
    INSTALL_COUNT_STATUS=fail
    INSTALL_COUNT_CHOICE=0
    INSTALL_COUNT_DONE=0
    if install_count_wants; then
        INSTALL_COUNT_CHOICE=1
    fi
    trap install_count_on_exit EXIT
    return 0
}
