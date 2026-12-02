#!/bin/bash
# Removes man pages (docs/rp6-slim.md).
#
# ARMADA_SLIM_ROOT: root to operate on (default /).
set -euo pipefail

root=${ARMADA_SLIM_ROOT:-/}
root=${root%/}

rm -rf -- "$root/usr/share/man"
