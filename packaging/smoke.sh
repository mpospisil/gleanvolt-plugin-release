#!/usr/bin/env bash
# Starts a plugin binary the way its service would and checks that GET / answers 200.
# Usage: smoke.sh BINARY PORT
# Runs under bash on Linux and on Windows (Git Bash); there BINARY is the .exe.
set -u

binary="${1:?usage: smoke.sh BINARY PORT}"
port="${2:?usage: smoke.sh BINARY PORT}"

data_dir="$(mktemp -d)"
log="$(mktemp)"
pid=""

# shellcheck disable=SC2329 # run by the EXIT trap
cleanup() {
    if [ -n "$pid" ]; then
        kill "$pid" 2>/dev/null || true
        wait "$pid" 2>/dev/null || true
    fi
    rm -rf "$data_dir" "$log"
}
trap cleanup EXIT

fail() {
    echo "smoke: $1" >&2
    echo "--- last 50 lines of the plugin's output ---" >&2
    tail -n 50 "$log" >&2
    exit 1
}

Urls="http://127.0.0.1:$port" \
DataDirectory="$data_dir" \
Gleanvolt__Endpoint="http://127.0.0.1:9" \
    "$binary" >"$log" 2>&1 &
pid=$!

deadline=$((SECONDS + 30))
while [ "$SECONDS" -lt "$deadline" ]; do
    if ! kill -0 "$pid" 2>/dev/null; then
        fail "the process exited before answering"
    fi
    code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 "http://127.0.0.1:$port/" 2>/dev/null || true)"
    if [ "$code" = "200" ]; then
        kill -0 "$pid" 2>/dev/null || fail "the process died after answering"
        echo "smoke: GET / answered 200 on port $port"
        exit 0
    fi
    sleep 1
done
fail "GET / did not answer 200 within 30 s (last status: ${code:-none})"
