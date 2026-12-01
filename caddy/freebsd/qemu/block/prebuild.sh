#!/usr/bin/env bash
# Build the files of this image in the build context (caddy/src, the
# working directory CI runs this from), where the bunnyfile picks them up:
# the FreeBSD kernel and rootfs.ufs, a UFS2 filesystem with caddy and
# urunit for FreeBSD.
set -euo pipefail

bash rootfs.sh
exec bash "$(git rev-parse --show-toplevel)/scripts/freebsd-kernel.sh" rootfs 64m
