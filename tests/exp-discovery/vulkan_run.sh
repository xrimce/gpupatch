#!/bin/bash
set -eu
cd "$(dirname "$0")"
trap 'rm -f vulkan_sub.spv vulkan_half.spv' EXIT
for n in sub half; do
 glslangValidator -V --target-env vulkan1.1 -o vulkan_$n.spv vulkan_$n.comp
done
payload=$(tar cf - vulkan_{sub,half}.spv vulkan_probe.cpp vulkan_runner.py | base64 -w0)
devbox-profile work ssh -T wino -- /bin/sh -s <<REMOTE
set -e
cd /Volumes/devbox/workspace/gpupatch/build/exp-discovery
echo '$payload' | base64 -D | tar xf -
export TMPDIR=\$PWD
python3 vulkan_runner.py
REMOTE
