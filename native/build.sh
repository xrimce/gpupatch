#!/bin/sh
set -eu
cd "$(dirname "$0")"
if [ -z "${WMGL_SDK:-}" ]; then
    for dir in "$HOME"/work-winemetalgl/winemetalgl-*-arm64-core; do
        if [ -f "$dir/include/winemetalgl/driver.h" ]; then WMGL_SDK=$dir; fi
    done
fi
: "${WMGL_SDK:?Set WMGL_SDK to the unpacked WineMetalGL arm64 core package}"
root=$(cd "$WMGL_SDK" && pwd)
out=$PWD/../build/wmgl
fw=$out/OpenGL.framework
mkdir -p "$fw/Versions/A/Resources"
ln -sfn A "$fw/Versions/Current"
ln -sfn Versions/Current/OpenGL "$fw/OpenGL"
ln -sfn Versions/Current/Resources "$fw/Resources"
cat > "$fw/Resources/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.apple.opengl</string>
<key>CFBundleExecutable</key><string>OpenGL</string>
<key>CFBundlePackageType</key><string>FMWK</string>
</dict></plist>
PLIST
/usr/bin/arch -arm64 /usr/bin/python3 exports.py "$(xcrun --show-sdk-path)" "$root/lib/libwinemetalgl.dylib" "$out"
clang -arch arm64 -Wall -Wextra -Wno-deprecated-declarations -fobjc-arc -O2 -dynamiclib \
    -I"$root/include" -I"$out" -L"$root/lib" -lwinemetalgl -Xlinker -rpath -Xlinker "$root/lib" \
    -framework Cocoa -framework QuartzCore -framework Metal -framework CoreGraphics \
    -install_name @rpath/OpenGL.framework/Versions/A/OpenGL -compatibility_version 1.0 \
    bridge.m "$out/gl.s" -o "$fw/Versions/A/OpenGL"
