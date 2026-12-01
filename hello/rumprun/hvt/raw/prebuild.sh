#!/usr/bin/env bash
# Build hello.hvt, the unikernel of this image, in the build context
# (hello/src, the working directory CI runs this from), where the bunnyfile
# picks it up: hello.c baked with rumprun for solo5-hvt.
set -euo pipefail

exec bash "$(git rev-parse --show-toplevel)/scripts/rumprun.sh" '
	$CC -O2 -Wall -Werror -o hello hello.c
	bake hvt hello hello.hvt
'
