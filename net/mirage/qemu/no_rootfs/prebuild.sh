#!/usr/bin/env bash
# Build kernel, the unikernel binary of this image, in the build context (this
# image directory, the working directory CI runs this from), where the
# bunnyfile picks it up. It is device-usage/network from mirage-skeleton,
# built for the solo5 virtio target, which qemu boots.
set -euo pipefail

exec bash "$(git rev-parse --show-toplevel)/scripts/mirage-unikernel.sh" device-usage/network virtio kernel
