#!/usr/bin/env bash
# Build rootfs.ufs, a UFS2 filesystem with caddy and urunit for FreeBSD, in
# the build context (caddy/src, the working directory CI runs this from),
# where the bunnyfile picks it up.
set -euo pipefail

bash rootfs.sh
exec bash "$(git rev-parse --show-toplevel)/scripts/freebsd-ufs.sh" \
	"$(dirname "${BASH_SOURCE[0]}")/bunnyfile-$ARCH" rootfs 64m rootfs.ufs
