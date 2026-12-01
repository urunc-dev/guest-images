#!/usr/bin/env bash
# Build kernel, the unikernel binary of this image, in the build context (this
# image directory, the working directory CI runs this from), where the
# bunnyfile picks it up. It is device-usage/block from mirage-skeleton, built
# for the solo5-hvt target. Also create storage.img, the disk the unikernel
# reads and writes. Its contents do not matter, only its size.
set -euo pipefail

rm -f storage.img
truncate -s 16M storage.img

exec bash "$(git rev-parse --show-toplevel)/scripts/mirage-unikernel.sh" device-usage/block hvt kernel
