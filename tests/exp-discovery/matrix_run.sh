#!/bin/bash
set -eu
cd "$(dirname "$0")"
payload=$(tar cf - matrix_main.mm matrix_runner.py | base64 -w0)
devbox-profile work ssh -T wino -- /bin/sh -s <<REMOTE
set -e
cd /Volumes/devbox/workspace/gpupatch/build/exp-discovery
echo '$payload' | base64 -D | tar xf -
export TMPDIR=\$PWD
python3 matrix_runner.py $*
REMOTE
