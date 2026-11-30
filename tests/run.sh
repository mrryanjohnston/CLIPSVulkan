#!/bin/sh
# tests/run.sh -- runs the tests of CLIPSVulkan. make test calls it from the
# root of the library.
#
#   tests/run.sh <clips> "<example> ..." "<window example> ..."
#
# The script runs each example as a program of its own. The output goes to
# vendor/tests/<name>.out, and the errors go to vendor/tests/<name>.err.
# Then the script runs tests/test.bat, and its exit status is the status of
# that file.
#
# A window example runs for 60 frames and then ends. The test shows no
# window on the screen when the machine has the tool for it:
#
#   - A program with CLIPSX11 runs on a display that Xvfb makes, when the
#     machine has xvfb-run. With no xvfb-run, it runs on the display of
#     DISPLAY.
#   - A program with CLIPSWayland runs on the compositor of the tests of
#     CLIPSWayland, which has no screen. The variable COMPOSITOR gives its
#     path, and the makefile sets it. With no COMPOSITOR, the example runs
#     on the compositor of WAYLAND_DISPLAY. examples/triangle.bat makes its
#     window with CLIPSX11, and it does not run on this program.
#
# The script does not run a window example in these conditions, and it
# writes the cause to vendor/tests/<name>.skip:
#
#   - the program holds no window library (make WINDOW=none)
#   - the machine has no xvfb-run and no DISPLAY, or no COMPOSITOR and no
#     WAYLAND_DISPLAY
#   - the example needs the other window library
#   - no Vulkan driver of the machine can draw on the display
set -u

usage='usage: tests/run.sh <clips> "<example> ..." "<window example> ..."'
clips=${1:?$usage}
examples=${2-}
windows=${3-}

out=vendor/tests
mkdir -p "$out"

# A program that does not end in 120 seconds stops.
limit=
if command -v timeout >/dev/null 2>&1; then limit='timeout 120'; fi

for name in $examples; do
    $limit "$clips" -f2 "examples/$name.bat" < /dev/null > "$out/$name.out" 2> "$out/$name.err"
done

# The window library of the program, and the cause that stops each window
# example, or nothing.
cause=
printf '(println (if (member$ wayland-connect (get-function-list)) then wayland else (if (member$ x-open-display (get-function-list)) then x11 else none)))\n(exit)\n' > "$out/probe.bat"
window=$("$clips" -f2 "$out/probe.bat" < /dev/null 2>/dev/null)
display=
pid=
runtime=
stop() {
    if [ -n "$pid" ]; then
        kill "$pid" 2>/dev/null
        wait "$pid" 2>/dev/null
        pid=
    fi
    if [ -n "$runtime" ]; then rm -rf "$runtime"; fi
}
trap stop EXIT
trap 'exit 1' INT TERM

case $window in
x11)
    if command -v xvfb-run >/dev/null 2>&1; then
        display='xvfb-run -a'
    elif [ -z "${DISPLAY-}" ]; then
        cause='the machine has no xvfb-run and no DISPLAY'
    fi
    ;;
wayland)
    if [ -n "${COMPOSITOR-}" ] && [ -x "$COMPOSITOR" ]; then
        # The compositor gets a directory of its own for its socket.
        runtime=$(mktemp -d "${TMPDIR:-/tmp}/clips-vulkan.XXXXXX") || exit 1
        chmod 700 "$runtime"
        XDG_RUNTIME_DIR=$runtime
        WAYLAND_DISPLAY=clips-test
        export XDG_RUNTIME_DIR WAYLAND_DISPLAY
        unset WAYLAND_SOCKET WAYLAND_DEBUG
    elif [ -z "${WAYLAND_DISPLAY-}" ]; then
        cause='the machine has no COMPOSITOR and no WAYLAND_DISPLAY'
    fi
    ;;
*)
    cause='the program holds no window library'
    ;;
esac

# Starts a new compositor for 1 example. Its log is vendor/tests/<name>.log.
start() {
    [ -n "$runtime" ] || return 0
    "$COMPOSITOR" "$WAYLAND_DISPLAY" "$out/$1.log" 2>> "$out/compositor.err" &
    pid=$!
    tries=0
    while [ ! -S "$runtime/$WAYLAND_DISPLAY" ]; do
        tries=$((tries + 1))
        if [ "$tries" -gt 100 ] || ! kill -0 "$pid" 2>/dev/null; then
            echo "tests/run.sh: the test compositor did not start" >&2
            exit 1
        fi
        sleep 0.05
    done
}
: > "$out/compositor.err"

for name in $windows; do
    : > "$out/$name.out"
    : > "$out/$name.err"
    if [ -n "$cause" ]; then
        echo "$cause" > "$out/$name.skip"
        continue
    fi
    if [ "$window" = wayland ] && grep -q 'x-open-display' "examples/$name.bat"; then
        echo 'the example makes its window with CLIPSX11' > "$out/$name.skip"
        continue
    fi
    printf '(defglobal ?*frame-limit* = 60)\n(batch* "examples/%s.bat")\n(exit)\n' "$name" > "$out/$name.bat"
    start "$name"
    $limit $display "$clips" -f2 "$out/$name.bat" < /dev/null > "$out/$name.out" 2> "$out/$name.err"
    if [ -n "$pid" ]; then kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null; pid=; rm -f "$runtime/$WAYLAND_DISPLAY" "$runtime/$WAYLAND_DISPLAY.lock"; fi
    if grep -q 'no device can draw in the window' "$out/$name.out"; then
        echo 'no Vulkan driver of the machine can draw on the display' > "$out/$name.skip"
    else
        echo run > "$out/$name.skip"
    fi
done

"$clips" -f2 tests/test.bat < /dev/null
