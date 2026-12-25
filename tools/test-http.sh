#!/bin/sh
set -eu

if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then
    printf 'Usage: sh %s blood-or-absolute-path [port]\n' "$0" >&2
    exit 2
fi

blood=$1
port=${2:-18080}
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d)
pid=
startup_pid=
await_exit() {
    for _ in $(seq 1 60); do
        if ! kill -0 "$1" 2>/dev/null; then return 0; fi
        sleep 0.1
    done
    ! kill -0 "$1" 2>/dev/null
}

cleanup() {
    status=$?
    for child in $startup_pid $pid; do
        kill -TERM "$child" 2>/dev/null || true
        if ! await_exit "$child"; then kill -KILL "$child" 2>/dev/null || true; fi
        wait "$child" 2>/dev/null || true
    done
    if [ "$status" -ne 0 ]; then
        for file in server.log reply.json startup.log; do
            if [ -f "$work/$file" ]; then tail -n 30 "$work/$file" >&2; fi
        done
    fi
    rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

export BLOOD_TOOLCHAIN=local BLOOD_TOOLCHAIN_AUTO=0
cd "$root"
"$blood" build bloodml.main --release -o "$work/microgpt-server"
base="http://127.0.0.1:$port"
start_server() {
    "$work/microgpt-server" models/microgpt-fp32.bin "$port" > "$work/server.log" 2>&1 &
    pid=$!
    for _ in $(seq 1 40); do
        if ! kill -0 "$pid" 2>/dev/null; then
            printf 'Server exited before it was ready\n' >&2
            return 1
        fi
        if grep -qxF "Listening on 127.0.0.1:$port" "$work/server.log" &&
            curl --noproxy '*' -fsS --connect-timeout 0.2 --max-time 0.5 \
                "$base/v1/models" > "$work/models.json" 2>/dev/null; then
            jq -e '.object == "list" and [.data[].id] == ["microgpt"] and .data[0].object == "model"' "$work/models.json" >/dev/null
            return
        fi
        sleep 0.25
    done
    printf 'Server did not become ready\n' >&2
    return 1
}

stop_server() {
    kill -s "$1" "$pid"
    if ! await_exit "$pid"; then
        printf 'Server did not exit after SIG%s\n' "$1" >&2
        return 1
    fi
    status=0
    wait "$pid" || status=$?
    pid=
    if [ "$status" -ne 0 ]; then
        printf 'Expected exit 0 after SIG%s, got %s\n' "$1" "$status" >&2
        return 1
    fi
}

start_server

post() {
    body=$1
    shift
    if [ "$#" -eq 0 ]; then set -- -H 'Content-Type: application/json'; fi
    curl --noproxy '*' -sS --connect-timeout 1 --max-time 5 \
        -o "$work/reply.json" -w '%{http_code}' "$@" \
        --data-binary "$body" "$base/v1/completions"
}

check_completion() {
    status=$(post '{"model":"microgpt","prompt":"mar","max_tokens":13}' "$@")
    [ "$status" = 200 ]
    jq -e '.model == "microgpt" and .object == "text_completion" and
        .choices == [{text: "ian", index: 0, finish_reason: "stop"}] and
        .usage == {prompt_tokens: 3, completion_tokens: 3, total_tokens: 6}' "$work/reply.json" >/dev/null
}

expect_unsupported_media_type() {
    label=$1
    shift
    status=$(post '{"model":"microgpt","prompt":"mar","max_tokens":13}' "$@")
    if [ "$status" != 415 ]; then
        printf 'Expected 415 for %s, got %s\n' "$label" "$status" >&2
        return 1
    fi
    jq -e '.code == "unsupported_media_type"' "$work/reply.json" >/dev/null
}

check_completion
expect_unsupported_media_type 'conflicting Content-Type fields' \
    -H 'Content-Type: application/json ' -H 'X-Test: separate' -H 'cOnTeNt-TyPe: text/plain'
expect_unsupported_media_type 'identical Content-Type fields' \
    -H 'Content-Type: application/json' -H 'Content-Type: application/json'
expect_unsupported_media_type 'multiple media types in one field' \
    -H 'Content-Type: application/json, text/plain'
expect_unsupported_media_type 'media type with parameters' \
    -H 'Content-Type: application/json; charset=utf-8'
expect_unsupported_media_type 'missing Content-Type' -H 'Content-Type:'
check_completion -H 'cOnTeNt-TyPe: Application/JSON '
for invalid in '{' \
    '{"model":"microgpt","prompt":"mar","max_tokens":13,"stream":true}' \
    '{"model":"microgpt","prompt":"mar","max_tokens":13,"temperature":0}' \
    '{"model":"microgpt","prompt":"mar","max_tokens":13,"max_tokens":1}' \
    '{"model":"microgpt","prompt":"mar","max_tokens":"13"}' \
    '{"model":"microgpt","prompt":"mar","max_tokens":13.0}' \
    '{"model":"microgpt","prompt":"mar","max_tokens":13} null' \
    '{"model":"microgpt","prompt":"Mar","max_tokens":13}' \
    '{"model":"other","prompt":"mar","max_tokens":13}' \
    '{"model":"microgpt","prompt":"mar","max_tokens":14}'; do
    status=$(post "$invalid")
    [ "$status" = 400 ]
    jq -e '(.code | type == "string") and (.message | type == "string")' "$work/reply.json" >/dev/null
done
status=$(post "$(awk 'BEGIN { printf "%4097s", " " }')")
[ "$status" = 413 ]
check_completion
status=$(post '{"model":"microgpt","prompt":"mar","max_tokens":1}')
[ "$status" = 200 ]
jq -e '.choices == [{text: "i", index: 0, finish_reason: "length"}] and
    .usage == {prompt_tokens: 3, completion_tokens: 1, total_tokens: 4}' "$work/reply.json" >/dev/null
expect_startup_failure() {
    "$1" "$2" "$port" > "$work/startup.log" 2>&1 &
    startup_pid=$!
    if ! await_exit "$startup_pid"; then
        printf 'Startup did not exit: %s\n' "$3" >&2
        return 1
    fi
    status=0
    wait "$startup_pid" || status=$?
    startup_pid=
    if [ "$status" -ne 1 ] || ! grep -qxF "$3" "$work/startup.log" ||
        grep -q '^Listening on ' "$work/startup.log"; then
        printf 'Expected startup failure without readiness: %s (exit %s)\n' "$3" "$status" >&2
        return 1
    fi
}

kill -0 "$pid"
expect_startup_failure "$work/microgpt-server" "$work/missing.bin" "Could not read checkpoint: $work/missing.bin"
printf 'bad checkpoint' > "$work/invalid.bin"
expect_startup_failure "$work/microgpt-server" "$work/invalid.bin" "Invalid microGPT checkpoint: $work/invalid.bin"
expect_startup_failure "$work/microgpt-server" models/microgpt-fp32.bin "Could not listen on 127.0.0.1:$port"

mkdir "$work/bad-shader"
cp package.blood package.lock "$work/bad-shader/"
cp -R src "$work/bad-shader/"
awk '{ edits += sub(/c"microgpt_complete"/, "c\"missing_microgpt_complete\""); print }
    END { if (edits != 1) exit 1 }' src/microgpt.blood > "$work/bad-shader/src/microgpt.blood"
(cd "$work/bad-shader" && "$blood" build bloodml.main --release -o "$work/microgpt-bad-shader")
expect_startup_failure "$work/microgpt-bad-shader" "$root/models/microgpt-fp32.bin" \
    'Could not initialize Metal inference: shader function'
stop_server TERM
start_server
check_completion
stop_server INT
printf 'microGPT loopback API, startup, and shutdown checks passed\n'
