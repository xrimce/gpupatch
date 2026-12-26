#!/bin/sh
set -eu
cd "$(dirname "$0")"
export WMGL_DIR="${WMGL_DIR:-$HOME/.local/share/winemetalgl/minecraft}"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
# Give the test client's private copy a conventional install name.
lib="$tmp/libglfw.3.dylib"
cp "$WMGL_DIR/libglfw-real.dylib" "$lib"
chmod u+w "$lib"
install_name_tool -id @loader_path/libglfw.3.dylib "$lib"
codesign -fs - "$lib"
clang -arch arm64 -Wall -Wextra glfw-probe.c "$lib" -o "$tmp/probe"
./run-glfw.py "$tmp/probe"
