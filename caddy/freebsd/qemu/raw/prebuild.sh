#!/usr/bin/env bash
# Build rootfs/, with caddy and urunit for FreeBSD, in the build context
# (caddy/src, the working directory CI runs this from), where the bunnyfile
# picks it up.
set -euo pipefail

exec bash rootfs.sh
