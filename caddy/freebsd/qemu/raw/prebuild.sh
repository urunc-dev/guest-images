#!/usr/bin/env bash
# Build the files of this image in the build context (caddy/src, the
# working directory CI runs this from), where the bunnyfile picks them up:
# rootfs/, with caddy and urunit for FreeBSD, and the FreeBSD kernel.
set -euo pipefail

bash rootfs.sh
exec bash "$(git rev-parse --show-toplevel)/scripts/freebsd-kernel.sh"
