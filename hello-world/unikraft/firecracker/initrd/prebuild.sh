#!/usr/bin/env bash
# Build rootfs.cpio, the initrd of this image, in the build context
# (hello-world/src, the working directory CI runs this from), where the
# bunnyfile picks it up: clis, built from clis.c as a static PIE, the kind of
# binary Unikraft's ELF loader runs. The loader runs clis itself, so the
# initrd has no urunit.
set -euo pipefail

scripts="$(git rev-parse --show-toplevel)/scripts"
rm -rf rootfs
mkdir rootfs
PIE=1 bash "$scripts/cc-static.sh" clis.c rootfs/clis
URUNIT=none bash "$scripts/cpio-rootfs.sh" rootfs
