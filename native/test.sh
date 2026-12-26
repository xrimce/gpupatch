#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
native/build.sh
for name in probe legacy; do
    clang -arch arm64 -Wno-deprecated-declarations -fobjc-arc "native/$name.m" -framework Cocoa -framework QuartzCore -framework OpenGL -o "build/wmgl/$name"
    ./wmgl "build/wmgl/$name"
done
