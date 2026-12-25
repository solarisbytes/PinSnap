#!/usr/bin/env bash
set -euo pipefail

usage() {
    cat <<'EOF'
Usage: pinsnap-cli.sh <command> [options]

Commands:
  capture                         Start screenshot capture
  capture-ocr                     Start screenshot OCR capture
  delay [seconds]                 Start delayed capture (1-30s, default from app settings)
  pin                             Pin current clipboard content
  pins <toggle|show|hide|close-all|reopen|restore-mouse>
  whiteboard [--color #RRGGBB] [--width 200..2400] [--height 160..1600]
  code-card                       Open Code Snippet Beautifier window
  --help, -h                      Show this help

Security and delivery model:
  This CLI only triggers allowlisted pinsnap:// URL commands. Arbitrary output/file
  paths, duplicate query keys, and script execution flags are rejected. Invocation is
  one-way: exit code 0 means LaunchServices accepted the URL request, not that the app
  finished executing it. Invalid CLI arguments exit with code 2. App-side rejections
  are logged by PinSnap; there is no synchronous result payload or command timeout.
EOF
}

fail_invalid() {
    echo "error: $1" >&2
    exit 2
}

open_url() {
    local url="$1"
    if [[ "${PINSNAP_CLI_DRY_RUN:-0}" == "1" ]]; then
        printf '%s\n' "$url"
        exit 0
    fi
    /usr/bin/open -g "$url"
}

[[ $# -ge 1 ]] || { usage >&2; exit 2; }

cmd="$1"
shift

case "$cmd" in
    --help|-h|help)
        usage
        exit 0
        ;;
    capture)
        [[ $# -eq 0 ]] || fail_invalid "unexpected arguments for capture"
        open_url "pinsnap://capture"
        ;;
    capture-ocr)
        [[ $# -eq 0 ]] || fail_invalid "unexpected arguments for capture-ocr"
        open_url "pinsnap://capture-ocr"
        ;;
    pin)
        [[ $# -eq 0 ]] || fail_invalid "unexpected arguments for pin"
        open_url "pinsnap://pin"
        ;;
    code-card)
        [[ $# -eq 0 ]] || fail_invalid "unexpected arguments for code-card"
        open_url "pinsnap://code-card"
        ;;
    delay)
        if [[ $# -eq 0 ]]; then
            open_url "pinsnap://delay"
        elif [[ $# -eq 1 ]]; then
            secs="$1"
            [[ "$secs" =~ ^[0-9]+$ ]] || fail_invalid "seconds must be an integer between 1 and 30"
            if (( secs < 1 || secs > 30 )); then
                fail_invalid "seconds must be between 1 and 30"
            fi
            open_url "pinsnap://delay?seconds=${secs}"
        else
            fail_invalid "too many arguments for delay"
        fi
        ;;
    pins)
        [[ $# -eq 1 ]] || fail_invalid "pins requires exactly one subcommand"
        sub="$1"
        case "$sub" in
            toggle|show|hide|close-all|reopen|restore-mouse)
                open_url "pinsnap://pins/${sub}"
                ;;
            *)
                fail_invalid "unknown pins subcommand: $sub"
                ;;
        esac
        ;;
    whiteboard)
        query=""
        while [[ $# -gt 0 ]]; do
            case "$1" in
                --color)
                    [[ $# -ge 2 ]] || fail_invalid "--color requires a hex value"
                    raw_color="${2#\#}"
                    [[ "$raw_color" =~ ^[0-9A-Fa-f]{6}$ ]] || fail_invalid "color must be #RRGGBB or RRGGBB"
                    query="${query:+${query}&}color=${raw_color}"
                    shift 2
                    ;;
                --width)
                    [[ $# -ge 2 ]] || fail_invalid "--width requires an integer"
                    w="$2"
                    [[ "$w" =~ ^[0-9]+$ ]] || fail_invalid "width must be an integer"
                    (( w >= 200 && w <= 2400 )) || fail_invalid "width must be between 200 and 2400"
                    query="${query:+${query}&}width=${w}"
                    shift 2
                    ;;
                --height)
                    [[ $# -ge 2 ]] || fail_invalid "--height requires an integer"
                    h="$2"
                    [[ "$h" =~ ^[0-9]+$ ]] || fail_invalid "height must be an integer"
                    (( h >= 160 && h <= 1600 )) || fail_invalid "height must be between 160 and 1600"
                    query="${query:+${query}&}height=${h}"
                    shift 2
                    ;;
                --path|--output|--file|--save|--dir|--exec|--script)
                    fail_invalid "option $1 is forbidden under App Sandbox"
                    ;;
                *)
                    fail_invalid "unknown option: $1"
                    ;;
            esac
        done
        if [[ -n "$query" ]]; then
            open_url "pinsnap://whiteboard?${query}"
        else
            open_url "pinsnap://whiteboard"
        fi
        ;;
    *)
        fail_invalid "unknown command: $cmd"
        ;;
esac
