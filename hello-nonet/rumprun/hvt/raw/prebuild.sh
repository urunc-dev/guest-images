#!/usr/bin/env bash
# Build hello.hvt, the unikernel of this image, in the build context
# (hello-nonet/src, the working directory CI runs this from), where the
# bunnyfile picks it up: hello.c baked with rumprun for solo5-hvt, without
# the network device. urunc's ctr tests run it in a container without a
# network, where solo5-hvt refuses a unikernel that declares one.
set -euo pipefail

exec bash "$(git rev-parse --show-toplevel)/scripts/rumprun.sh" '
	$CC -O2 -Wall -Werror -o hello hello.c
	bake --no-net hvt hello hello.hvt
'
