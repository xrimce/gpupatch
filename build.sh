#!/bin/bash
set -euo pipefail
cd -- "$(dirname -- "$0")"
if [[ $(uname -s) != Darwin ]]; then
  echo 'Metal builds require macOS and the Xcode command-line tools.' >&2
  exit 1
fi
mkdir -p build
stage=$(mktemp -d "$PWD/build/stage.XXXXXX")
# Keep failed staging directories for diagnosis. Never overwrite tracked binaries.
flags=(-Wall -Wextra -Werror -fobjc-arc -framework Foundation -framework Metal -O2)
clang "${flags[@]}" -dynamiclib -arch arm64 -arch arm64e -arch x86_64 -o "$stage/libapple7fix.dylib" apple7fix.m
codesign --force --sign - "$stage/libapple7fix.dylib"
codesign --verify --strict "$stage/libapple7fix.dylib"
for arch in arm64 arm64e x86_64; do lipo "$stage/libapple7fix.dylib" -verify_arch "$arch"; done
for name in apple7test metal3render_test; do
  clang "${flags[@]}" -o "$stage/$name" "$name.m"
done
for name in patch_regression family_array_probe gpu_stress capability_exec_probe icb_probe x86_mask_test; do
  clang "${flags[@]}" -o "$stage/$name" "tests/$name.m"
done
clang "${flags[@]}" -arch arm64 -o "$stage/d3dmetal_probe" tests/d3dmetal_probe.m
clang "${flags[@]}" -arch x86_64 -o "$stage/d3dmetal_probe-x86_64" tests/d3dmetal_probe.m
clang "${flags[@]}" -arch x86_64 -o "$stage/patch_regression-x86_64" tests/patch_regression.m
for name in capability_exec_probe icb_probe; do
  clang "${flags[@]}" -arch x86_64 -o "$stage/$name-x86_64" "tests/$name.m"
done
"$stage/patch_regression"
"$stage/patch_regression" --lod
"$stage/patch_regression" --lod-owned
"$stage/x86_mask_test"
for file in "$stage"/*; do mv -f -- "$file" "build/$(basename -- "$file")"; done
rmdir -- "$stage"
echo 'Build and isolated regression tests passed. Artifacts: build/'
