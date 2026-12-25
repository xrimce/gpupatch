#!/bin/bash
set -eu
cd "$(dirname "$0")"
payload=$(tar cf - compute_main.mm compute_runner.py | base64 -w0)
devbox-profile work ssh -T wino -- /bin/sh -s <<REMOTE
set -e
cd /Volumes/devbox/workspace/gpupatch/build/exp-discovery
echo '$payload' | base64 -D | tar xf -
export TMPDIR=\$PWD
python3 compute_runner.py $*
REMOTE
