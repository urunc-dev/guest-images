#!/usr/bin/env bash
# Build kernel, the unikernel binary of this image, in the build context (this
# image directory, the working directory CI runs this from), where the
# bunnyfile picks it up. It is tutorial/hello-key from mirage-skeleton, built
# for the solo5-hvt target.
set -euo pipefail

exec bash "$(git rev-parse --show-toplevel)/scripts/mirage-unikernel.sh" tutorial/hello-key hvt kernel
